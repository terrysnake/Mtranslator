import XCTest
@testable import Mtranslator

final class CaptionTests: XCTestCase {
    func testFragmentsDoNotInventWhitespaceOrDropSameTimeDeltas() {
        var track = CaptionTrack()
        for (text, ms) in [(" Hel", 0), ("lo", 200), (" world", 200), ("!", 200), (" Next.", 400)] {
            track.append(text, at: ms)
        }
        XCTAssertEqual(track.plainText, "Hello world!\nNext.")
        XCTAssertEqual(track.lastTime, 400)
    }

    func testCJKAndNewlinesAndPauses() {
        var track = CaptionTrack()
        track.append("今", at: 0)
        track.append("天上午。", at: 200)
        track.append("我", at: 400)
        track.append("们\n  出发", at: 600)
        track.append("啦", at: 3_000)
        XCTAssertEqual(track.plainText, "今天上午。\n我们\n出发\n啦")
        XCTAssertEqual(track.lines.map(\.start), [0, 400, 600, 3000])
    }

    func testTracksKeepTheirOwnTimes() {
        var captions = Captions()
        captions.translated.append("你好", at: 2000)
        captions.original.append("Hello", at: 400)
        captions.original.append("!", at: 200)
        XCTAssertEqual(captions.bilingual, "[00:00 原文] Hello!\n[00:02 译文] 你好")
        XCTAssertEqual(captions.lastTime, 2000)
        captions.split()
        captions.translated.append("再见", at: 2100)
        XCTAssertEqual(captions.translated.lines.count, 2)
    }

    func testSRTNonOverlappingTimesAndHours() {
        var track = CaptionTrack()
        track.append("First.", at: 200)
        track.append(" More", at: 800)
        XCTAssertEqual(track.srt, "1\n00:00:00,200 --> 00:00:00,800\nFirst.\n\n2\n00:00:00,800 --> 00:00:02,000\nMore\n")
        XCTAssertEqual(ClockText.srt(3_666_045), "01:01:06,045")
        XCTAssertEqual(ClockText.duration(3_666_045), "01:01:06")
        XCTAssertEqual(ClockText.duration(-2), "00:00")
    }

    func testLanguageIdentification() {
        var track = CaptionTrack()
        track.append("Good morning, the train to London leaves at nine.", at: 200)
        XCTAssertEqual(track.detectedLanguage, "英语")
    }
}
