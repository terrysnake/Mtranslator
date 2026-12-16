import XCTest
@testable import Mtranslator

final class StudioTests: XCTestCase {
    @MainActor
    func testOverlayTransparencyPreservesDefaultAndRestoresBothEndpoints() throws {
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let studio = Studio(preferences: preferences, hasStoredKey: { false })
        XCTAssertEqual(studio.overlayTransparency, 12)
        XCTAssertEqual(studio.overlayBackgroundOpacity, 0.88)

        for (percent, opacity) in [(0.0, 1.0), (37.0, 0.63), (100.0, 0.0), (12.0, 0.88)] {
            studio.overlayTransparency = percent
            XCTAssertEqual(studio.overlayBackgroundOpacity, opacity)
            let reopened = Studio(preferences: preferences, hasStoredKey: { false })
            XCTAssertEqual(reopened.overlayTransparency, percent)
            XCTAssertEqual(reopened.overlayBackgroundOpacity, opacity)
        }
    }

    @MainActor
    func testInvalidOverlayTransparencyFallsBackToOriginalBackground() throws {
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        for invalid in [-1, 101, Double.nan, Double.infinity] {
            preferences.set(invalid, forKey: "overlayTransparency")
            let studio = Studio(preferences: preferences, hasStoredKey: { false })
            XCTAssertEqual(studio.overlayBackgroundOpacity, 0.88)
        }
    }

    @MainActor
    func testFreshInstallWithoutKeyUsesLocalWhenAvailable() throws {
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let studio = Studio(preferences: preferences, hasStoredKey: { false })
        XCTAssertFalse(studio.active)
        XCTAssertFalse(studio.hasKey)
        XCTAssertEqual(studio.spoken, .en)
        XCTAssertEqual(studio.target, .zh)
        if #available(macOS 26, *) {
            XCTAssertEqual(studio.engine, .appleFast)
            XCTAssertFalse(studio.needsKey)
        } else {
            XCTAssertEqual(studio.engine, .openAI)
            XCTAssertTrue(studio.needsKey)
        }
    }

    @MainActor
    func testExistingKeyAndExplicitLocalChoiceOnLaunch() throws {
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let cloud = Studio(preferences: preferences, hasStoredKey: { true })
        XCTAssertEqual(cloud.engine, .openAI)
        XCTAssertFalse(cloud.needsKey)
        XCTAssertFalse(cloud.active)

        guard #available(macOS 26, *) else { return }
        cloud.selectEngine(.appleFast)
        let local = Studio(preferences: preferences) {
            XCTFail("A saved local engine must not touch Keychain")
            return true
        }
        XCTAssertEqual(local.engine, .appleFast)
        XCTAssertFalse(local.needsKey)
    }

    @MainActor
    func testCancellationDuringKeychainPromptDiscardsLateResult() async throws {
        let requested = expectation(description: "keychain request started")
        let gate = AsyncStream<Void>.makeStream()
        let studio = Studio(hasKey: true) {
            requested.fulfill()
            // Model a system dialog that can ignore task cancellation.
            await Task.detached { for await _ in gate.stream { break } }.value
            throw Failure("A cancelled result should never reach the UI")
        }
        studio.start(usingSample: true)
        await fulfillment(of: [requested], timeout: 2)
        XCTAssertEqual(studio.phase, .unlocking)
        studio.toggle()
        XCTAssertFalse(studio.active)
        gate.continuation.finish()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(studio.phase, .idle)
        XCTAssertNil(studio.warning)
        XCTAssertEqual(studio.elapsed, 0)
    }

    @MainActor
    func testNoSourceIsOpenedUntilKeyConfigured() {
        let studio = Studio(hasKey: false) {
            XCTFail("Must not read a missing key")
            throw CancellationError()
        }
        studio.start()
        XCTAssertTrue(studio.showSettings)
        XCTAssertFalse(studio.active)
    }
}
