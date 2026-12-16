import AVFoundation

/// Local diagnostics never open a microphone or a system tap.
enum SampleSpeech {
    static func example(_ language: Language) -> (voice: String, text: String) {
        switch language {
        case .en: ("Samantha", "Good morning. The train to London leaves at nine.")
        case .zh: ("Tingting", "早上好，去上海的火车九点出发。")
        case .ja: ("Kyoko", "おはようございます。東京行きの電車は九時に出発します。")
        case .ko: ("Yuna", "안녕하세요. 서울로 가는 기차는 아홉 시에 출발합니다.")
        case .fr: ("Thomas", "Bonjour. Le train pour Paris part à neuf heures.")
        case .de: ("Anna", "Guten Morgen. Der Zug nach Berlin fährt um neun Uhr ab.")
        case .es: ("Mónica", "Buenos días. El tren a Madrid sale a las nueve.")
        case .pt: ("Luciana", "Bom dia. O trem para São Paulo sai às nove horas.")
        case .it: ("Alice", "Buongiorno. Il treno per Roma parte alle nove.")
        case .ru: ("Milena", "Доброе утро. Поезд в Москву отправляется в девять часов.")
        case .hi: ("Lekha", "सुप्रभात। दिल्ली जाने वाली ट्रेन नौ बजे निकलती है।")
        case .id: ("Damayanti", "Selamat pagi. Kereta ke Jakarta berangkat pukul sembilan.")
        case .vi: ("Linh", "Chào buổi sáng. Tàu đi Hà Nội khởi hành lúc chín giờ.")
        }
    }

    static func make(source: Language, pcm: InputPCM) throws -> Data {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("sample.caf")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        let sample = example(source)
        process.arguments = ["-v", sample.voice, "-o", file.path, sample.text]
        try process.run()
        process.waitUntilExit()
        let audio = try AVAudioFile(forReading: file)
        guard process.terminationStatus == 0, audio.length > 0,
              Double(audio.length) <= audio.processingFormat.sampleRate * 8,
              let samples = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: UInt32(audio.length))
        else { throw Failure("未能合成测试音频。请检查系统的朗读语音。") }
        try audio.read(into: samples)
        let converter = Resampler(pcm: pcm)
        var data = try converter.convert(samples)
        data.append(try converter.finish())
        guard AudioFeed.peak(data) > 0.001 else { throw Failure("测试音频没有声音。") }
        // Pad the final frame and let the interpreter hear the end of the phrase.
        let frame = pcm.frameBytes
        data.append(Data(count: (frame - data.count % frame) % frame + 5 * frame))
        return data
    }
}

@MainActor
final class VoicePlayer {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var queuedFrames = 0
    private var generation = 0
    private var finishWhenEmpty = false

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func enqueue(_ audio: Data) throws {
        let count = audio.count / 2
        guard count > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(count)),
              let samples = pcm.floatChannelData?[0] else { return }
        if queuedFrames > 24_000 * 6 { stop() }
        pcm.frameLength = UInt32(count)
        audio.withUnsafeBytes { raw in
            let integers = raw.bindMemory(to: Int16.self)
            for index in 0..<count { samples[index] = Float(integers[index]) / 32_768 }
        }
        if !engine.isRunning { try engine.start() }
        finishWhenEmpty = false
        queuedFrames += count
        let token = generation
        player.scheduleBuffer(pcm, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.queuedFrames -= count
                if self.finishWhenEmpty, self.queuedFrames <= 0 { self.stop() }
            }
        }
        if !player.isPlaying { player.play() }
    }

    func finish() {
        finishWhenEmpty = true
        if queuedFrames <= 0 { stop() }
    }

    func stop() {
        generation &+= 1
        queuedFrames = 0
        player.stop()
        engine.stop()
    }
}

/// Render into memory and use our own output node, so the Core Audio tap
/// excludes this app's narration. Serialize utterances to preserve their order.
@MainActor
final class LocalNarrator {
    private let synthesizer = AVSpeechSynthesizer()
    private let phrases = AsyncStream<(String, Language)>.makeStream(bufferingPolicy: .bufferingNewest(3))
    private let worker: Task<Void, Never>

    init(player: VoicePlayer, onFailure: @escaping () -> Void) {
        worker = Task { [synthesizer, phrases] in
            do {
                for await (text, language) in phrases.stream {
                    let samples = try await Self.render(text, language: language, using: synthesizer)
                    try Task.checkCancellation()
                    try player.enqueue(samples)
                }
                if !Task.isCancelled { player.finish() }
            } catch {
                if !Task.isCancelled { onFailure() }
            }
        }
    }

    func say(_ text: String, language: Language) { phrases.continuation.yield((text, language)) }
    func finish() { phrases.continuation.finish() }
    func cancel() {
        worker.cancel()
        finish()
        synthesizer.stopSpeaking(at: .immediate)
    }

    static func render(_ text: String, language: Language, using synthesizer: AVSpeechSynthesizer) async throws -> Data {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language == language.speechLocale && $0.identifier.hasPrefix("com.apple.")
        }
        let name = SampleSpeech.example(language).voice
        guard let voice = voices.first(where: { $0.name == name || $0.identifier.hasSuffix("." + name) }) ?? voices.first
        else { throw Failure("没有可用的本地朗读语音。") }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let buffers = AsyncThrowingStream<Data, Error>.makeStream()
        synthesizer.write(utterance, toBufferCallback: callback(buffers.continuation))
        var result = Data()
        for try await data in buffers.stream { result.append(data) }
        guard !result.isEmpty else { throw Failure("未能生成本地译音。") }
        return result
    }

    // Convert synchronously on the synthesizer's callback queue before the
    // borrowed buffers are reused. A zero-length buffer marks completion.
    private nonisolated static func callback(_ output: AsyncThrowingStream<Data, Error>.Continuation)
        -> AVSpeechSynthesizer.BufferCallback {
        let converter = Resampler()
        return { buffer in
            do {
                guard let pcm = buffer as? AVAudioPCMBuffer else { throw Failure("无法读取本地译音。") }
                if pcm.frameLength == 0 {
                    output.yield(try converter.finish())
                    output.finish()
                } else {
                    output.yield(try converter.convert(pcm))
                }
            } catch { output.finish(throwing: error) }
        }
    }
}
