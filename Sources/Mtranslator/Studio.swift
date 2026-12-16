import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
final class Studio: ObservableObject {
    enum Phase {
        case idle, unlocking, models, downloading, preparing, connecting, listening, finishing
    }

    struct DownloadRequest: Identifiable {
        let id = UUID()
        let model: ModelDownload
    }

    @Published private(set) var engine: TranslationEngine
    @Published private(set) var spoken: Language
    @Published private(set) var target: Language
    @Published private(set) var downloadRequest: DownloadRequest?
    private var downloadReply: CheckedContinuation<Void, Error>?
    private let preferences: UserDefaults
    private let makeLocal: @MainActor () throws -> any LocalSession

    @Published var source = Source(rawValue: UserDefaults.standard.string(forKey: "source") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(source.rawValue, forKey: "source") }
    }
    @Published var mode = DisplayMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .bilingual {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode") }
    }
    @Published var fontSize = UserDefaults.standard.object(forKey: "fontSize") as? Double ?? 19 {
        didSet { UserDefaults.standard.set(fontSize, forKey: "fontSize") }
    }
    static let defaultOverlayTransparency = 12.0
    @Published var overlayTransparency: Double {
        didSet { preferences.set(overlayTransparency, forKey: "overlayTransparency") }
    }
    var overlayBackgroundOpacity: Double { (100 - overlayTransparency) / 100 }

    @Published var silenceLimit = UserDefaults.standard.object(forKey: "silence") as? Int ?? 120 {
        didSet { UserDefaults.standard.set(silenceLimit, forKey: "silence") }
    }
    @Published private(set) var voiceAvailable = true
    @Published var playVoice = false {
        didSet {
            (connection as? OpenAISession)?.playSpeech = playVoice
            if !playVoice { stopVoice() }
        }
    }
    @Published var showSettings = false
    @Published var showOverlay = false
    @Published var adjustingOverlayTransparency = false
    @Published var hasKey: Bool
    @Published var notice: String?
    @Published var warning: String?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var captions = Captions()
    @Published private(set) var isSample = false
    @Published private(set) var elapsed = 0
    @Published private(set) var levels = [Double](repeating: 0, count: 19)
    @Published private(set) var detected: String?
    @Published private(set) var quiet = false

    private var starting: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var connection: (any AudioSession)?
    private var pcm = InputPCM.realtime
    private var capture: AudioCapture?
    private var sample = Data()
    private var sessionOffset = 0
    private var silentFrames = 0
    private var missingFrames = 0
    private var token = UUID()
    private var voice: VoicePlayer?
    private var narrator: LocalNarrator?
    private var activity: NSObjectProtocol?
    private let readKey: @Sendable () async throws -> String

    convenience init(preferences: UserDefaults = .standard,
                     hasStoredKey: () -> Bool = { Credentials.hasKey }) {
        let saved = preferences.string(forKey: "translationEngine").flatMap(TranslationEngine.init)
        let hasKey = saved?.isLocal == true ? false : hasStoredKey()
        let engine = saved ?? (!hasKey && TranslationEngine.appleFast.requirement == nil ? .appleFast : .openAI)
        self.init(hasKey: hasKey, engine: engine, preferences: preferences) {
            try await Task.detached { try Credentials.read() }.value
        }
    }

    init(hasKey: Bool, engine: TranslationEngine = .openAI, preferences: UserDefaults = .standard,
         makeLocal: @escaping @MainActor () throws -> any LocalSession = {
             if #available(macOS 26, *) { return AppleSession() }
             throw Failure("Apple 本地翻译需要 macOS 26 或更高版本。")
         }, readKey: @escaping @Sendable () async throws -> String) {
        self.engine = engine
        self.preferences = preferences
        if let saved = preferences.object(forKey: "overlayTransparency") as? Double, (0...100).contains(saved) {
            self.overlayTransparency = saved.rounded()
        } else {
            self.overlayTransparency = Self.defaultOverlayTransparency
        }
        let target = preferences.string(forKey: "target").flatMap(Language.init) ?? .zh
        self.target = target
        let spoken = preferences.string(forKey: "spokenLanguage").flatMap(Language.init) ?? .en
        self.spoken = spoken == target ? (target == .en ? .zh : .en) : spoken
        self.hasKey = hasKey
        self.readKey = readKey
        self.makeLocal = makeLocal
    }

    func selectEngine(_ value: TranslationEngine) {
        guard !active, engine != value, value.requirement == nil else { return }
        engine = value
        preferences.set(value.rawValue, forKey: "translationEngine")
        if !value.isLocal { hasKey = Credentials.hasKey }
        resetOptions()
    }

    func selectSpoken(_ language: Language) {
        guard !active, engine.isLocal, spoken != language else { return }
        if target == language { target = spoken }
        spoken = language
        resetOptions()
    }

    func selectTarget(_ language: Language) {
        guard !active, language != target else { return }
        if spoken == language {
            spoken = engine.isLocal ? target : (language == .en ? .zh : .en)
        }
        target = language
        resetOptions()
    }

    private func resetOptions() {
        stopVoice()
        preferences.set(target.rawValue, forKey: "target")
        preferences.set(spoken.rawValue, forKey: "spokenLanguage")
        if isSample { clear() }
        detected = nil
        warning = nil
        notice = nil
    }

    var active: Bool { phase != .idle }
    var needsKey: Bool { !engine.isLocal && !hasKey }
    var status: String {
        switch phase {
        case .idle:
            if needsKey { return "尚未配置密钥" }
            if isSample && !captions.isEmpty { return "试译结束" }
            return captions.isEmpty ? "就绪" : "已停止"
        case .unlocking: return "等候钥匙串授权"
        case .models: return "正在准备本地模型"
        case .downloading: return "正在准备语言包"
        case .preparing: return isSample ? "正在合成示例" : "正在准备音频"
        case .connecting: return "正在连接"
        case .listening:
            if isSample { return "正在试译" }
            return quiet ? "等待声音" : "正在聆听"
        case .finishing: return "接收最后的译文"
        }
    }

    var buttonText: String {
        switch phase {
        case .idle: return needsKey ? "设置 API 密钥" : "开始翻译"
        case .models, .downloading: return "取消准备"
        case .preparing: return "取消准备"
        case .unlocking, .connecting: return "取消连接"
        case .listening: return isSample ? "停止试译" : "停止翻译"
        case .finishing: return "结束等待"
        }
    }

    func toggle() {
        switch phase {
        case .idle: start()
        case .listening: finish()
        default: cancel()
        }
    }

    func start(usingSample: Bool = false) {
        guard !active, !showSettings else { return }
        guard !needsKey else { showSettings = true; return }
        if let requirement = engine.requirement { warning = requirement; return }
        if usingSample && !captions.isEmpty && !isSample { return }
        if isSample { clear() }
        stopVoice()
        isSample = usingSample
        notice = nil
        warning = nil
        silentFrames = 0
        missingFrames = 0
        detected = nil
        sessionOffset = max(elapsed, captions.lastTime)
        captions.split()
        phase = engine.isLocal ? .models : .unlocking
        token = UUID()
        let id = token
        let plan = LocalPlan(engine: engine, source: spoken, target: target)
        starting = Task { [weak self] in
            guard let self, self.token == id else { return }
            do {
                // Do not open an input until the selected backend is available.
                // A late permission reply must not start a cancelled session.
                let format: InputPCM
                if plan.engine.isLocal {
                    let session = try self.makeLocal()
                    self.connection = session
                    session.onEvent = { [weak self] event in
                        guard let self, self.token == id else { return }
                        self.handleLocal(event)
                    }
                    format = try await session.prepare(plan) { [weak self] model in
                        guard let self, self.token == id else { throw CancellationError() }
                        try await self.requestDownload(model)
                    }
                } else {
                    let key = try await self.readKey()
                    guard self.token == id else { return }
                    self.connection = OpenAISession(socket: LiveSocket(key: key))
                    format = .realtime
                }
                guard self.token == id else { return }
                self.pcm = format
                self.phase = .preparing
                if usingSample {
                    let sampleLanguage = plan.engine.isLocal ? plan.source : (plan.target == .en ? .zh : .en)
                    let data = try await Task.detached { try SampleSpeech.make(source: sampleLanguage, pcm: format) }.value
                    guard self.token == id else { return }
                    self.sample = data
                } else {
                    // Register our own audio output before creating the system tap
                    // so it can exclude this process even if voice is enabled later.
                    if self.source == .system && self.voice == nil { self.voice = VoicePlayer() }
                    let capture = AudioCapture(pcm: format)
                    self.capture = capture
                    try await capture.start(self.source)
                    guard self.token == id else { return }
                    self.voiceAvailable = capture.excludesPlayer
                    if !self.voiceAvailable && self.playVoice {
                        self.playVoice = false
                        self.notice = "无法从系统音频中排除本应用。为避免回声，本次仅显示字幕。"
                    }
                }
                guard self.token == id else { return }
                if plan.engine.isLocal {
                    self.handle(.ready)
                    return
                }
                guard let session = self.connection as? OpenAISession else { return }
                self.phase = .connecting
                session.playSpeech = self.playVoice
                session.onEvent = { [weak self] event in
                    guard let self, self.token == id else { return }
                    self.handle(event)
                }
                session.onFailure = { [weak self] error in
                    guard let self, self.token == id else { return }
                    self.fail(error)
                }
                session.start(target: plan.target, denoise: self.source == .microphone && !usingSample)
            } catch {
                if self.token == id { self.fail(error) }
            }
        }
    }

    private func requestDownload(_ model: ModelDownload) async throws {
        phase = .downloading
        try await withCheckedThrowingContinuation { reply in
            downloadReply = reply
            downloadRequest = DownloadRequest(model: model)
        }
        try Task.checkCancellation()
        if case .translation = model { phase = .models }
    }

    func resolveDownload(_ id: UUID, result: Result<Void, Error>) {
        guard downloadRequest?.id == id else { return }
        let reply = downloadReply
        downloadReply = nil
        downloadRequest = nil
        reply?.resume(with: result)
    }

    private func handleLocal(_ event: LocalEvent) {
        switch event {
        case .original(let phrase): captions.original.update(phrase, offset: sessionOffset)
        case .translation(let phrase):
            captions.translated.update(phrase, offset: sessionOffset)
            if phrase.final && playVoice {
                if narrator == nil {
                    let player = voice ?? VoicePlayer()
                    voice = player
                    narrator = LocalNarrator(player: player) { [weak self] in
                        self?.playVoice = false
                        self?.warning = "无法朗读译文，已切换为字幕。请检查 Mac 上的朗读语音与输出设备。"
                    }
                }
                narrator?.say(phrase.text, language: target)
            }
        case .failed(let failure): fail(failure)
        case .closed:
            if isSample && captions.translated.isEmpty {
                warning = "未能试译示例。请检查本机语音模型和翻译语言包。"
            }
            cancel(drainVoice: true)
        }
    }

    private func handle(_ event: TranslationWire.Event) {
        switch event {
        case .ready:
            phase = .listening
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                             reason: "实时翻译")
            capture?.feed.begin()
            let id = token
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard let self, self.token == id, self.phase == .listening else { return }
                    self.tick()
                }
            }
        case let .original(delta, ms):
            captions.original.append(delta, at: ms.map { sessionOffset + $0 } ?? elapsed)
            if let language = captions.original.detectedLanguage { detected = language }
        case let .translation(delta, ms):
            captions.translated.append(delta, at: ms.map { sessionOffset + $0 } ?? elapsed)
        case .speech(let bytes):
            if playVoice {
                if voice == nil { voice = VoicePlayer() }
                do { try voice?.enqueue(bytes) } catch {
                    playVoice = false
                    warning = "无法播放译音，已切换为字幕。请检查声音输出设备。"
                }
            }
        case .closed:
            if isSample && captions.translated.isEmpty {
                warning = "未收到示例译文，请检查项目权限及网络。"
            } else if !isSample && captions.translated.isEmpty && !captions.original.isEmpty {
                notice = "仅收到原文。原语种与目标语种相同时，模型可能跳过翻译。"
            }
            cancel(drainVoice: true)
        default: break
        }
    }

    private func tick() {
        do {
            let frame: Data
            if isSample {
                if sample.isEmpty { finish(); return }
                if missingFrames == 0 { missingFrames = 1; return }
                missingFrames = 0
                frame = Data(sample.prefix(pcm.frameBytes))
                sample.removeFirst(frame.count)
            } else {
                guard let feed = capture?.feed else { return }
                frame = try feed.take()
                if frame.isEmpty {
                    missingFrames += 1
                    if missingFrames > 70 {
                        throw Failure("设备没有返回音频。请检查系统录音权限和音频设备，然后重新开始。")
                    }
                    return
                }
                missingFrames = 0
            }
            send(frame)
            if !isSample && silenceLimit > 0 && silentFrames >= silenceLimit * 5 {
                notice = "持续静音，已自动停止。可在设置中调整时长。"
                finish()
            } else if !isSample && silentFrames == 50 {
                notice = source == .system ? "未检测到声音。请播放音频，并确认系统录音权限已开启。" : "未检测到声音。请检查默认麦克风及输入音量。"
            }
        } catch { fail(error) }
    }

    private func send(_ block: Data) {
        guard !block.isEmpty else { return }
        let peak = AudioFeed.peak(block)
        levels.removeFirst()
        levels.append(min(1, sqrt(peak) * 1.8))
        silentFrames = peak < 0.001 ? silentFrames + 1 : 0
        quiet = silentFrames >= 15
        if silentFrames == 0 && voiceAvailable { notice = nil }
        elapsed += pcm.milliseconds(for: block.count)
        connection?.submit(block)
    }

    func finish() {
        guard phase == .listening else { return }
        phase = .finishing
        timer?.cancel()
        capture?.stop()
        do {
            if let remaining = try capture?.feed.take(remaining: true) { send(remaining) }
            capture = nil
            connection?.finish()
        } catch { fail(error) }
    }

    func cancel(drainVoice: Bool = false) {
        token = UUID()
        starting?.cancel()
        starting = nil
        if let request = downloadRequest { resolveDownload(request.id, result: .failure(CancellationError())) }
        timer?.cancel()
        timer = nil
        capture?.stop()
        capture = nil
        connection?.cancel()
        connection = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        if !drainVoice { stopVoice() }
        else if let narrator { narrator.finish() }
        else { voice?.finish() }
        voiceAvailable = true
        sample.removeAll()
        quiet = false
        levels = [Double](repeating: 0, count: 19)
        phase = .idle
    }

    private func stopVoice() {
        narrator?.cancel()
        narrator = nil
        voice?.stop()
    }

    private func fail(_ error: Error) {
        cancel()
        if let failure = error as? Failure { warning = failure.message }
        else if engine.isLocal {
            warning = "无法启动本地翻译（\((error as NSError).code)）。请检查语音模型和翻译语言包后重试。"
        }
        else if let urlError = error as? URLError {
            warning = "连接中断（\(urlError.errorCode)）。请检查网络、代理和 OpenAI 实时接口访问权限。"
        } else { warning = "未能完成翻译（\((error as NSError).code)）。请检查音频设备与网络。" }
    }

    func clear() {
        guard !active else { return }
        captions = Captions()
        isSample = false
        elapsed = 0
        detected = nil
        notice = nil
        warning = nil
    }

    func export(_ text: String, name: String, ext: String) {
        guard !text.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
        // NSSavePanel appends the required extension. Supplying it twice can
        // produce "captions.srt.srt" when Finder hides filename extensions.
        panel.nameFieldStringValue = "Mtranslator-\(name)"
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try text.write(to: url, atomically: true, encoding: .utf8) }
        catch { warning = "导出失败，请检查保存位置和写入权限。" }
    }

    func copy(_ text: String) {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
