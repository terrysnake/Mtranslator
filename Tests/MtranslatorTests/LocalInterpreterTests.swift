import XCTest
@testable import Mtranslator

final class LocalInterpreterTests: XCTestCase {
    private func phrase(_ text: String, _ start: Int = 0, _ end: Int = 1000, final: Bool = true) -> LocalPhrase {
        LocalPhrase(start: start, end: end, text: text, final: final)
    }

    func testRevisionsReplaceOneRowAndKeepOriginalTimingInBothTracks() throws {
        var captions = Captions()
        captions.original.append("Earlier.", at: 500)
        captions.split()
        captions.original.update(phrase("The tray", 0, 2000, final: false), offset: 3000)
        let id = try XCTUnwrap(captions.original.lines.last?.id)
        captions.original.update(phrase("The train.", 0, 1050), offset: 3000)
        XCTAssertEqual(id, captions.original.lines.last?.id)
        captions.translated.update(phrase("火", 0, 2000, final: false), offset: 3000)
        captions.translated.update(phrase("火车。", 0, 1050), offset: 3000)
        captions.original.update(phrase("Next.", 1050, 2000), offset: 3000)
        captions.translated.update(phrase("下一句。", 1050, 2000), offset: 3000)
        XCTAssertEqual(captions.original.plainText, "Earlier.\nThe train.\nNext.")
        XCTAssertEqual(captions.translated.plainText, "火车。\n下一句。")
        XCTAssertEqual(captions.original.lines.map(\.start), [500, 3000, 4050])
        XCTAssertEqual(captions.translated.lines.map(\.start), [3000, 4050])
        XCTAssertTrue(captions.translated.srt.contains("00:00:03,000 --> 00:00:04,050\n火车。"))
        XCTAssertTrue(captions.translated.srt.hasSuffix("00:00:04,050 --> 00:00:05,000\n下一句。\n"))
        XCTAssertFalse(captions.bilingual.contains("tray"))
        XCTAssertEqual(captions.lastTime, 5000)
    }

    func testInterruptedDraftCannotReplaceTextInAnotherSession() {
        var track = CaptionTrack()
        track.update(phrase("First", final: false), offset: 0)
        track.split()
        track.update(phrase("Second"), offset: 2000)
        track.split()
        track.append("Third", at: 4000)
        XCTAssertEqual(track.plainText, "First\nSecond\nThird")
    }

    @MainActor
    func testCoalescesLivePreviewsAndReusesIdenticalFinalTranslation() async {
        let preview = expectation(description: "latest preview")
        let closed = expectation(description: "closed")
        var calls: [String] = []
        var results: [LocalPhrase] = []
        let interpreter = LocalInterpreter(previewInterval: .milliseconds(10)) { text in
            calls.append(text)
            return "译文"
        } emit: { event in
            switch event {
            case .translation(let result):
                results.append(result)
                if !result.final { preview.fulfill() }
            case .closed: closed.fulfill()
            default: break
            }
        }
        interpreter.receive(phrase("Hello", final: false))
        interpreter.receive(phrase("Hello world", final: false))
        await fulfillment(of: [preview], timeout: 1)
        interpreter.receive(phrase("Hello world", 0, 850))
        interpreter.finish()
        await fulfillment(of: [closed], timeout: 1)
        XCTAssertEqual(calls, ["Hello world"])
        XCTAssertEqual(results, [phrase("译文", final: false), phrase("译文", 0, 850)])
    }

    @MainActor
    func testSlowPreviewCannotOverwriteCorrectionsAndStopFlushesLastDraft() async {
        let busy = expectation(description: "preview in progress")
        let closed = expectation(description: "drained")
        let gate = AsyncStream<Void>.makeStream()
        var translations: [LocalPhrase] = []
        let interpreter = LocalInterpreter(previewInterval: .milliseconds(5)) { text in
            if text == "preview" {
                busy.fulfill()
                for await _ in gate.stream { break }
            }
            return text.uppercased()
        } emit: { event in
            if case .translation(let value) = event { translations.append(value) }
            if event == .closed { closed.fulfill() }
        }
        interpreter.receive(phrase("preview", final: false))
        await fulfillment(of: [busy], timeout: 1)
        interpreter.receive(phrase("corrected"))
        interpreter.receive(phrase("tail", 1000, 1800, final: false))
        interpreter.finish()
        interpreter.finish()
        interpreter.receive(phrase("too late"))
        gate.continuation.finish()
        await fulfillment(of: [closed], timeout: 1)
        XCTAssertEqual(translations, [phrase("CORRECTED"), phrase("TAIL", 1000, 1800)])
    }

    @MainActor
    func testFinalizationBoundaryCommitsUnchangedPhraseBeforeNextSentence() async {
        let done = expectation(description: "flushed adjacent phrases")
        var captions = Captions()
        let interpreter = LocalInterpreter(previewInterval: .seconds(1), translate: { $0.uppercased() }) { event in
            switch event {
            case .original(let phrase): captions.original.update(phrase, offset: 0)
            case .translation(let phrase): captions.translated.update(phrase, offset: 0)
            case .closed: done.fulfill()
            case .failed(let failure): XCTFail(failure.message)
            }
        }
        interpreter.receive(phrase("Hello.", final: false))
        interpreter.receive(phrase("Two", 1000, 2500, final: false), finalizedThrough: 1000)
        interpreter.receive(phrase("Two!", 1000, 2000), finalizedThrough: 2000)
        interpreter.finish()
        await fulfillment(of: [done], timeout: 1)
        XCTAssertEqual(captions.original.plainText, "Hello.\nTwo!")
        XCTAssertEqual(captions.translated.plainText, "HELLO.\nTWO!")
        XCTAssertFalse(captions.original.lines.contains(where: \.isDraft))
    }

    @MainActor
    func testCancellationDropsSlowTranslation() async {
        let started = expectation(description: "translator started")
        let done = expectation(description: "late return")
        let gate = AsyncStream<Void>.makeStream()
        var events: [LocalEvent] = []
        let interpreter = LocalInterpreter(previewInterval: .seconds(1)) { _ in
            started.fulfill()
            await Task.detached { for await _ in gate.stream { break } }.value
            done.fulfill()
            return "Too late"
        } emit: { events.append($0) }
        interpreter.receive(phrase("One"))
        await fulfillment(of: [started], timeout: 1)
        interpreter.cancel()
        gate.continuation.finish()
        await fulfillment(of: [done], timeout: 1)
        XCTAssertEqual(events, [.original(phrase("One"))])
    }

    @MainActor
    func testFailedFinalTranslationStopsWithoutRetryingOrClosingNormally() async {
        let failed = expectation(description: "one error")
        let error = Failure("语言包不可用")
        var events: [LocalEvent] = []
        let interpreter = LocalInterpreter(previewInterval: .seconds(1), translate: { _ in throw error }) {
            events.append($0)
            if $0 == .failed(error) { failed.fulfill() }
        }
        interpreter.receive(phrase("One"))
        interpreter.finish()
        await fulfillment(of: [failed], timeout: 1)
        XCTAssertEqual(events, [.original(phrase("One")), .failed(error)])
    }
}
