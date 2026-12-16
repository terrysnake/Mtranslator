import AVFoundation
import Speech
import Translation

@available(macOS 26, *)
typealias AppleTranslator = Translation.TranslationSession

@available(macOS 26, *)
extension LocalPlan {
    @available(macOS 26.4, *)
    var strategy: AppleTranslator.Strategy {
        engine == .appleQuality ? .highFidelity : .lowLatency
    }

    var availability: LanguageAvailability {
        if #available(macOS 26.4, *) { return LanguageAvailability(preferredStrategy: strategy) }
        return LanguageAvailability()
    }

    func installedSession() -> AppleTranslator {
        if #available(macOS 26.4, *) {
            return .init(installedSource: source.translationLanguage, target: target.translationLanguage,
                         preferredStrategy: strategy)
        }
        return .init(installedSource: source.translationLanguage, target: target.translationLanguage)
    }
}

/// The only inputs to this session are local audio frames and Apple language
/// assets. There is deliberately no credential, socket or cloud fallback.
@available(macOS 26, *)
@MainActor
final class AppleSession: LocalSession {
    var onEvent: (LocalEvent) -> Void = { _ in }
    private var analyzer: SpeechAnalyzer?
    private var translator: AppleTranslator?
    private var interpreter: LocalInterpreter?
    private var format: AVAudioFormat?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var reader: Task<Void, Never>?
    private var finalizer: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var closing = false
    private var stopped = false

    func prepare(_ plan: LocalPlan,
                 requestDownload: @MainActor (ModelDownload) async throws -> Void) async throws -> InputPCM {
        guard plan.source != plan.target else { throw Failure("请选择不同的原文和译文语言。") }
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: plan.source.speechLocale))
        else { throw Failure("本机暂不支持\(plan.source.name)语音识别，请更换原文语言。") }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        try Task.checkCancellation()
        let status = await plan.availability.status(from: plan.source.translationLanguage, to: plan.target.translationLanguage)
        try Task.checkCancellation()
        switch status {
        case .installed: break
        case .supported: try await requestDownload(.translation(plan))
        default: throw Failure("Apple 本地翻译不支持\(plan.source.name)译\(plan.target.name)，请更换语言。")
        }

        try Task.checkCancellation()
        let session = plan.installedSession()
        translator = session
        guard await session.isReady else {
            throw Failure("翻译语言包尚未就绪。请在“系统设置 → 通用 → 语言与地区 → 翻译语言”中检查下载状态。")
        }
        try Task.checkCancellation()
        if let installation = try await installationRequest(for: transcriber, locale: locale) {
            try Task.checkCancellation()
            try await requestDownload(.speech(plan.source))
            try Task.checkCancellation()
            do {
                try await withTaskCancellationHandler {
                    try await installation.downloadAndInstall()
                } onCancel: {
                    installation.progress.cancel()
                }
            } catch {
                throw Failure("未能安装\(plan.source.name)语音识别模型，请检查网络和可用空间后重试。")
            }
        }

        try Task.checkCancellation()
        let formats = await transcriber.availableCompatibleAudioFormats
        guard let format = formats.filter({ $0.channelCount == 1 && $0.commonFormat == .pcmFormatInt16 })
            .max(by: { $0.sampleRate < $1.sampleRate }) else {
            throw Failure("本机的语音模型没有可用的音频格式。")
        }
        self.format = format
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        try Task.checkCancellation()
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()

        interpreter = LocalInterpreter(
            previewInterval: plan.engine == .appleQuality ? .milliseconds(1300) : .milliseconds(750),
            translate: { text in
                do { return try await session.translate(text).targetText }
                catch TranslationError.nothingToTranslate { return text }
            },
            emit: { [weak self] event in self?.onEvent(event) }
        )

        let stream = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(15))
        input = stream.continuation
        reader = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, !self.stopped else { return }
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let start = result.range.start.seconds
                    let end = result.range.end.seconds
                    let finalized = result.resultsFinalizationTime.seconds
                    guard start.isFinite, end.isFinite else { continue }
                    let phrase = LocalPhrase(start: Int((start * 1000).rounded()), end: Int((end * 1000).rounded()),
                                             text: text, final: result.isFinal)
                    self.interpreter?.receive(phrase, finalizedThrough: finalized.isFinite ? Int((finalized * 1000).rounded()) : 0)
                }
                guard let self, !self.stopped else { return }
                if self.closing { self.interpreter?.finish() }
                else { self.fail("本地语音识别意外结束，请重新开始。") }
            } catch { self?.fail("本地语音识别中断，请检查语音模型后重试。") }
        }
        try await analyzer.start(inputSequence: stream.stream)
        try Task.checkCancellation()
        return InputPCM(rate: Int(format.sampleRate))
    }

    private func installationRequest(for transcriber: SpeechTranscriber,
                                     locale: Locale) async throws -> AssetInstallationRequest? {
        do {
            return try await AssetInventory.assetInstallationRequest(supporting: [transcriber])
        } catch {
            // Speech automatically reserves each locale for this app. At the
            // system limit, give up one unused reservation so switching to a
            // new language still works. macOS manages the shared assets.
            let reserved = await AssetInventory.reservedLocales
            guard reserved.count >= AssetInventory.maximumReservedLocales,
                  !reserved.contains(locale), let unused = reserved.first else { throw error }
            try Task.checkCancellation()
            guard await AssetInventory.release(reservedLocale: unused) else { throw error }
            try Task.checkCancellation()
            return try await AssetInventory.assetInstallationRequest(supporting: [transcriber])
        }
    }

    func submit(_ pcm: Data) {
        guard !stopped, !closing, let input, let format, !pcm.isEmpty else { return }
        let count = pcm.count / MemoryLayout<Int16>.size
        guard count > 0, pcm.count.isMultiple(of: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.int16ChannelData?[0] else {
            fail("无法分配本地识别音频缓冲区。")
            return
        }
        buffer.frameLength = buffer.frameCapacity
        pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: samples, count: pcm.count))
        if case .dropped = input.yield(AnalyzerInput(buffer: buffer)) {
            fail("本地语音识别积压超过 3 秒，已停止采集。请重新开始。")
        }
    }

    func finish() {
        guard !closing, !stopped, let analyzer else { return }
        closing = true
        input?.finish()
        finalizer = Task { [weak self] in
            do { try await analyzer.finalizeAndFinishThroughEndOfInput() }
            catch { self?.fail("未能完成最后一段本地识别，已保留现有字幕。") }
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(18)) } catch { return }
            self?.fail("等待最后一段本地译文超时，已保留现有字幕。")
        }
    }

    func cancel() {
        guard !stopped else { return }
        stopped = true
        timeout?.cancel()
        input?.finish()
        finalizer?.cancel()
        reader?.cancel()
        interpreter?.cancel()
        translator?.cancel()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }

    private func fail(_ message: String) {
        guard !stopped else { return }
        cancel()
        onEvent(.failed(Failure(message)))
    }
}
