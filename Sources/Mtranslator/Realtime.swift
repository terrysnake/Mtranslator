import Foundation

/// The translation endpoint has its own event protocol. There are no conversation turns.
enum TranslationWire {
    static let endpoint = URL(string: "wss://api.openai.com/v1/realtime/translations?model=gpt-realtime-translate")!
    static let frameBytes = InputPCM.realtime.frameBytes

    static func request(key: String) -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func update(_ target: Language, denoise: Bool) throws -> String {
        var input: [String: Any] = ["transcription": ["model": "gpt-realtime-whisper"]]
        if denoise { input["noise_reduction"] = ["type": "far_field"] }
        let payload: [String: Any] = [
            "type": "session.update",
            "session": ["audio": ["input": input, "output": ["language": target.rawValue]]]
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    }

    static func append(_ pcm: Data) -> String {
        #"{"type":"session.input_audio_buffer.append","audio":"\#(pcm.base64EncodedString())"}"#
    }

    static let close = #"{"type":"session.close"}"#

    enum Event: Equatable {
        case created, ready, closed, other
        case original(String, Int?), translation(String, Int?), speech(Data)
    }

    private struct Envelope: Decodable {
        let type: String
        let elapsed_ms: Int?
        let delta: String?
        let error: Detail?
        struct Detail: Decodable {
            let code: String?
            let type: String?
        }
    }

    static func parse(_ data: Data, wantSpeech: Bool) throws -> Event {
        let event = try JSONDecoder().decode(Envelope.self, from: data)
        switch event.type {
        case "session.created": return .created
        case "session.updated": return .ready
        case "session.closed": return .closed
        case "session.input_transcript.delta":
            return .original(event.delta ?? "", event.elapsed_ms)
        case "session.output_transcript.delta":
            return .translation(event.delta ?? "", event.elapsed_ms)
        case "session.output_audio.delta":
            if wantSpeech, let value = event.delta, let bytes = Data(base64Encoded: value), !bytes.isEmpty {
                return .speech(bytes)
            }
            return .other
        case "error", "session.error":
            throw failure(event.error?.code ?? event.error?.type ?? "unknown")
        default: return .other
        }
    }

    // Do not expose upstream error messages. They can contain part of a credential.
    static func failure(_ code: String) -> Failure {
        switch code {
        case "401", "invalid_api_key", "invalid_api_key_error", "authentication_error":
            return Failure("OpenAI 密钥无效，请在设置中更新。")
        case "403", "permission_denied", "model_not_found", "insufficient_permissions":
            return Failure("当前项目无法使用实时翻译。请检查密钥的实时接口权限、模型访问权限和服务地区。")
        case "429", "insufficient_quota", "rate_limit_exceeded", "rate_limit_error":
            return Failure("OpenAI 额度不足或达到速率上限，请检查用量或稍后再试。")
        case "404", "400", "invalid_request_error":
            return Failure("实时翻译请求未被接受（\(code)），请检查项目和语言设置。")
        default:
            let safeCode = code.range(of: "^[a-zA-Z0-9_]{1,45}$", options: .regularExpression) != nil ? code : "unknown"
            return Failure("OpenAI 实时翻译中断（\(safeCode)）。请稍后重试。")
        }
    }
}

protocol SocketTransport: AnyObject {
    func resume()
    func send(_ text: String) async throws
    func receive() async throws -> Data
    func cancel()
}

final class LiveSocket: SocketTransport {
    private let session: URLSession
    private let socket: URLSessionWebSocketTask

    init(key: String) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        session = URLSession(configuration: config)
        socket = session.webSocketTask(with: TranslationWire.request(key: key))
    }

    func resume() { socket.resume() }

    func send(_ text: String) async throws {
        try await socket.send(.string(text))
    }

    func receive() async throws -> Data {
        do {
            switch try await socket.receive() {
            case .data(let data): return data
            case .string(let text): return Data(text.utf8)
            @unknown default: throw Failure("收到未支持的实时消息。")
            }
        } catch {
            if let http = socket.response as? HTTPURLResponse, http.statusCode >= 400 {
                throw TranslationWire.failure(String(http.statusCode))
            }
            throw error
        }
    }

    func cancel() {
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }
}

/// Serializes the upload stream. A slow connection is terminated instead of
/// building an unbounded queue of old audio or replaying it after reconnecting.
@MainActor
final class OpenAISession: AudioSession {
    typealias Event = TranslationWire.Event
    private let socket: SocketTransport
    private var reader: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var queue: [Data] = []
    private var closing = false
    private var active = true
    private var ready = false
    var playSpeech = false
    var onEvent: (Event) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }

    init(socket: SocketTransport) { self.socket = socket }

    func start(target: Language, denoise: Bool) {
        socket.resume()
        armTimeout(18, "连接 OpenAI 超时，请检查网络和 WebSocket 访问。")
        reader = Task { [weak self, socket] in
            do {
                while !Task.isCancelled {
                    let data = try await socket.receive()
                    guard let self, self.active else { return }
                    let event = try TranslationWire.parse(data, wantSpeech: self.playSpeech)
                    switch event {
                    case .created:
                        try await socket.send(TranslationWire.update(target, denoise: denoise))
                    case .ready:
                        if !self.ready {
                            self.watchdog?.cancel()
                            self.ready = true
                            self.onEvent(.ready)
                        }
                    case .closed:
                        if self.closing {
                            self.cancel()
                            self.onEvent(.closed)
                        } else {
                            self.fail(Failure("实时会话已结束，请重新开始翻译。"))
                        }
                        return
                    case .other: break
                    default: self.onEvent(event)
                    }
                }
            } catch { self?.fail(error) }
        }
    }

    func submit(_ frame: Data) {
        guard active, ready, !closing, !frame.isEmpty else { return }
        guard queue.count < 15 else {
            fail(Failure("网络上传过慢，已停止采集以避免字幕持续延迟。"))
            return
        }
        queue.append(frame)
        pump()
    }

    func finish() {
        guard active, !closing else { return }
        closing = true
        armTimeout(18, "等待最后一段译文超时，已保留收到的字幕。")
        pump()
    }

    func cancel() {
        guard active else { return }
        active = false
        reader?.cancel()
        writer?.cancel()
        watchdog?.cancel()
        queue.removeAll()
        socket.cancel()
    }

    private func pump() {
        guard writer == nil else { return }
        writer = Task { [weak self] in
            guard let self else { return }
            defer { self.writer = nil }
            do {
                while self.active, !self.queue.isEmpty {
                    let packet = self.queue.removeFirst()
                    try await self.socket.send(TranslationWire.append(packet))
                }
                if self.active, self.closing {
                    try await self.socket.send(TranslationWire.close)
                }
            } catch { self.fail(error) }
        }
    }

    private func armTimeout(_ seconds: Int, _ message: String) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.fail(Failure(message))
        }
    }

    private func fail(_ error: Error) {
        guard active else { return }
        cancel()
        onFailure(error)
    }
}
