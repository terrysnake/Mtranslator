import XCTest
@testable import Mtranslator

@MainActor
private final class FakeLocalSession: LocalSession {
    var onEvent: (LocalEvent) -> Void = { _ in }
    var requestedPlan: LocalPlan?
    var downloads: [ModelDownload] = []
    var prepared = false
    var cancelled = false

    func prepare(_ plan: LocalPlan,
                 requestDownload: @MainActor (ModelDownload) async throws -> Void) async throws -> InputPCM {
        requestedPlan = plan
        for model in downloads { try await requestDownload(model) }
        prepared = true
        // Stay in preparation so the test never opens a real capture device.
        try await Task.sleep(for: .seconds(10))
        throw Failure("Unexpected timeout")
    }

    func submit(_ pcm: Data) { XCTFail("Unexpected audio") }
    func finish() { onEvent(.closed) }
    func cancel() { cancelled = true }
}

final class LocalSessionTests: XCTestCase {
    @MainActor
    private func makeStudio(session: FakeLocalSession, preferences: UserDefaults) -> Studio {
        Studio(hasKey: false, engine: .appleFast, preferences: preferences, makeLocal: { session }) {
            XCTFail("Local sessions must never access OpenAI credentials")
            throw Failure("Unexpected keychain access")
        }
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for state change")
    }

    @MainActor
    func testSwappingLanguagesPersistsWithoutUsingSamePair() throws {
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let session = FakeLocalSession()
        let studio = makeStudio(session: session, preferences: preferences)
        XCTAssertEqual(studio.spoken, .en)
        XCTAssertEqual(studio.target, .zh)
        studio.selectSpoken(.zh)
        XCTAssertEqual(studio.target, .en)
        studio.selectTarget(.zh)
        XCTAssertEqual(studio.spoken, .en)
        studio.selectSpoken(.ja)
        let restored = makeStudio(session: session, preferences: preferences)
        XCTAssertEqual(restored.spoken, .ja)
        XCTAssertEqual(restored.target, .zh)
        XCTAssertFalse(restored.needsKey)
        XCTAssertEqual(restored.buttonText, "开始翻译")
    }

    @MainActor
    func testNoKeyRequiredAndAStoppedSessionIgnoresLateEvents() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Apple 本地模式需要 macOS 26") }
        let session = FakeLocalSession()
        let studio = makeStudio(session: session, preferences: UserDefaults())
        studio.start(usingSample: true)
        XCTAssertEqual(studio.phase, .models)
        XCTAssertFalse(studio.showSettings)
        try await waitFor { session.prepared }
        let requestedPlan = LocalPlan(engine: .appleFast, source: studio.spoken, target: studio.target)
        XCTAssertEqual(session.requestedPlan, requestedPlan)
        studio.selectEngine(.openAI)
        studio.selectTarget(.ja)
        XCTAssertEqual(studio.engine, .appleFast)
        XCTAssertEqual(studio.target, requestedPlan.target)
        let phrase = LocalPhrase(start: 0, end: 900, text: "Hello!", final: true)
        session.onEvent(.original(phrase))
        session.onEvent(.translation(phrase.replacingText("你好！")))
        XCTAssertEqual(studio.captions.bilingual, "[00:00 原文] Hello!\n[00:00 译文] 你好！")
        studio.cancel()
        XCTAssertTrue(session.cancelled)
        session.onEvent(.original(phrase))
        session.onEvent(.failed(Failure("late error")))
        XCTAssertEqual(studio.captions.original.lines.count, 1)
        XCTAssertNil(studio.warning)
        XCTAssertEqual(studio.phase, .idle)
    }

    @MainActor
    func testCancelDuringModelRequestInvalidatesTheReply() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Apple 本地模式需要 macOS 26") }
        let session = FakeLocalSession()
        let studio = makeStudio(session: session, preferences: UserDefaults())
        session.downloads = [.speech(.en)]
        studio.start()
        try await waitFor { studio.downloadRequest != nil }
        let id = try XCTUnwrap(studio.downloadRequest?.id)
        XCTAssertEqual(studio.phase, .downloading)
        studio.toggle()
        studio.resolveDownload(id, result: .success(()))
        await Task.yield()
        XCTAssertTrue(session.cancelled)
        XCTAssertFalse(session.prepared)
        XCTAssertNil(studio.downloadRequest)
        XCTAssertEqual(studio.phase, .idle)
        XCTAssertNil(studio.warning)
        XCTAssertFalse(studio.showSettings)
    }

    @MainActor
    func testSequentialDownloadsAndFailedPreparationNeverStartCapture() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Apple 本地模式需要 macOS 26") }
        let session = FakeLocalSession()
        let studio = makeStudio(session: session, preferences: UserDefaults())
        let plan = LocalPlan(engine: .appleFast, source: studio.spoken, target: studio.target)
        session.downloads = [.translation(plan), .speech(plan.source)]
        studio.start()
        try await waitFor { studio.downloadRequest?.model == .translation(plan) }
        let first = try XCTUnwrap(studio.downloadRequest?.id)
        studio.resolveDownload(first, result: .success(()))
        try await waitFor { studio.downloadRequest?.model == .speech(plan.source) }
        let second = try XCTUnwrap(studio.downloadRequest?.id)
        XCTAssertNotEqual(first, second)
        studio.resolveDownload(first, result: .success(()))
        XCTAssertEqual(studio.downloadRequest?.id, second)
        studio.resolveDownload(second, result: .failure(Failure("下载失败")))
        try await waitFor { !studio.active }
        XCTAssertFalse(session.prepared)
        XCTAssertTrue(session.cancelled)
        XCTAssertEqual(studio.warning, "下载失败")
        XCTAssertEqual(studio.elapsed, 0)
        XCTAssertEqual(studio.engine, .appleFast)
    }
}
