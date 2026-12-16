import XCTest
@testable import Mtranslator

private final class Loopback: SocketTransport {
    let incoming = AsyncStream<Data>.makeStream()
    var sent: [String] = []
    var stopped = false
    var iterator: AsyncStream<Data>.Iterator
    var blocking = false

    init() { iterator = incoming.stream.makeAsyncIterator() }
    func resume() { push(#"{"type":"session.created"}"#) }
    func push(_ text: String) { incoming.continuation.yield(Data(text.utf8)) }
    func send(_ text: String) async throws {
        sent.append(text)
        if text.contains("session.update") {
            push(#"{"type":"session.updated"}"#)
        } else if text == TranslationWire.close {
            push(#"{"type":"session.output_transcript.delta","delta":"尾句","elapsed_ms":800}"#)
            push(#"{"type":"session.closed"}"#)
        } else if blocking { try await Task.sleep(for: .seconds(60)) }
    }

    func receive() async throws -> Data {
        guard let data = await iterator.next() else { throw CancellationError() }
        return data
    }
    func cancel() { stopped = true; incoming.continuation.finish() }
}

final class RealtimeTests: XCTestCase {
    func testRequestUsesOnlyTheCurrentCredentialInTheAuthorizationHeader() throws {
        // Construct the handshake locally without opening a socket or reading Keychain.
        for _ in 0..<2 {
            let marker = UUID().uuidString
            let request = TranslationWire.request(key: marker)
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.scheme, "wss")
            XCTAssertEqual(url.host, "api.openai.com")
            XCTAssertEqual(url.path, "/v1/realtime/translations")
            XCTAssertEqual(url.query, "model=gpt-realtime-translate")
            XCTAssertFalse(url.absoluteString.contains(marker))
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(marker)")
            XCTAssertEqual(request.allHTTPHeaderFields?.count, 1)
        }
    }

    func testAllTargetCodesAndSourceTranscription() throws {
        XCTAssertEqual(Set(Language.allCases.map(\.rawValue)), ["zh","en","ko","ja","es","fr","de","it","pt","vi","ru","id","hi"])
        for language in Language.allCases {
            let payload = try TranslationWire.update(language, denoise: false)
            let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? NSDictionary)
            XCTAssertEqual(object.value(forKeyPath: "session.audio.output.language") as? String, language.rawValue)
            XCTAssertEqual(object.value(forKeyPath: "session.audio.input.transcription.model") as? String, "gpt-realtime-whisper")
            XCTAssertNil(object.value(forKeyPath: "session.audio.input.noise_reduction"))
        }
        XCTAssertTrue(try TranslationWire.update(.zh, denoise: true).contains("far_field"))
    }

    func testAudioAndDeltaDecoding() throws {
        let packet = TranslationWire.append(Data([0, 128, 255]))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(packet.utf8)) as? [String: String])
        XCTAssertEqual(object["type"], "session.input_audio_buffer.append")
        XCTAssertEqual(object["audio"], "AID/")
        let speech = Data(#"{"type":"session.output_audio.delta","delta":"AAABAA=="}"#.utf8)
        XCTAssertEqual(try TranslationWire.parse(speech, wantSpeech: true), .speech(Data([0,0,1,0])))
        XCTAssertEqual(try TranslationWire.parse(speech, wantSpeech: false), .other)
        let source = Data(#"{"type":"session.input_transcript.delta","delta":" hi","elapsed_ms":600}"#.utf8)
        XCTAssertEqual(try TranslationWire.parse(source, wantSpeech: false), .original(" hi", 600))
    }

    func testErrorsSanitized() {
        let marker = UUID().uuidString
        let data = Data(#"{"type":"error","error":{"code":"invalid_api_key","message":"\#(marker)"}}"#.utf8)
        XCTAssertThrowsError(try TranslationWire.parse(data, wantSpeech: false)) { error in
            XCTAssertFalse(error.localizedDescription.contains(marker))
            XCTAssertTrue(error.localizedDescription.contains("密钥"))
        }
        XCTAssertThrowsError(try TranslationWire.parse(Data("not JSON".utf8), wantSpeech: false))
    }

    @MainActor
    func testFinishDrainsTailAndCancels() async {
        let socket = Loopback()
        let session = TranslationSession(socket: socket)
        let done = expectation(description: "close acknowledged")
        var events: [TranslationWire.Event] = []
        session.onEvent = { [weak session] event in
            events.append(event)
            if event == .ready {
                session?.submit(Data([1,2]))
                session?.submit(Data([3,4]))
                session?.finish()
                session?.submit(Data([5,6]))
                session?.finish()
            }
            if event == .closed { done.fulfill() }
        }
        session.onFailure = { error in XCTFail(error.localizedDescription) }
        session.start(target: .zh, denoise: false)
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(events, [.ready, .translation("尾句", 800), .closed])
        XCTAssertEqual(Array(socket.sent.dropFirst()), [TranslationWire.append(Data([1,2])),
                                                        TranslationWire.append(Data([3,4])), TranslationWire.close])
        XCTAssertTrue(socket.stopped)
    }

    @MainActor
    func testBackpressureStopsSession() async {
        let socket = Loopback()
        socket.blocking = true
        let session = TranslationSession(socket: socket)
        let done = expectation(description: "slow socket cancelled")
        session.onEvent = { [weak session] event in
            if event == .ready { for _ in 0..<22 { session?.submit(Data(count: 9600)) } }
        }
        session.onFailure = { error in
            XCTAssertTrue(error.localizedDescription.contains("过慢"))
            done.fulfill()
        }
        session.start(target: .en, denoise: true)
        await fulfillment(of: [done], timeout: 2)
        XCTAssertTrue(socket.stopped)
    }
}
