import AVFoundation
import XCTest
@testable import Mtranslator

final class AudioTests: XCTestCase {
    private func tone(rate: Double, channels: UInt32, interleaved: Bool = false) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                           channels: channels, interleaved: interleaved))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(rate / 10)))
        buffer.frameLength = buffer.frameCapacity
        for ch in 0..<Int(channels) {
            for index in 0..<Int(buffer.frameLength) {
                buffer.floatChannelData![ch][index * buffer.stride] = Float(sin(Double(index) * 440 * 2 * .pi / rate) * 0.5)
            }
        }
        return buffer
    }

    func testRatesAndChannelLayouts() throws {
        for (rate, channels, packed) in [(48_000.0, 2, true), (44_100, 2, false), (16_000, 1, false), (24_000, 1, true)] {
            let buffer = try tone(rate: rate, channels: UInt32(channels), interleaved: packed)
            let converter = Resampler()
            var pcm = Data()
            for _ in 0..<10 { pcm.append(try converter.convert(buffer)) }
            pcm.append(try converter.finish())
            XCTAssertEqual(pcm.count, 48_000, accuracy: 128)
            XCTAssertEqual(AudioFeed.peak(pcm), 0.50, accuracy: 0.06)
        }
    }

    func testAudioQueueAndPartialFinalFrame() throws {
        let buffer = try tone(rate: 48_000, channels: 2, interleaved: true)
        let feed = AudioFeed()
        feed.push(buffer.audioBufferList, format: buffer.format)
        feed.begin()
        for _ in 0..<3 { feed.push(buffer.audioBufferList, format: buffer.format) }
        let block = try feed.take()
        XCTAssertEqual(block.count, 9600)
        XCTAssertTrue(try feed.take().isEmpty)
        let last = try feed.take(remaining: true)
        XCTAssertEqual(last.count, 4800, accuracy: 128)
        XCTAssertEqual(AudioFeed.peak(last), 0.50, accuracy: 0.06)
        feed.push(buffer.audioBufferList, format: buffer.format)
        XCTAssertTrue(try feed.take(remaining: true).isEmpty)
    }

    func testLocalSpeechFrameTimingAndDrain() throws {
        let format = InputPCM(rate: 16_000)
        let buffer = try tone(rate: 48_000, channels: 2, interleaved: true)
        let feed = AudioFeed(pcm: format)
        feed.begin()
        for _ in 0..<3 { feed.push(buffer.audioBufferList, format: buffer.format) }
        let block = try feed.take()
        XCTAssertEqual(block.count, 6_400)
        XCTAssertEqual(format.milliseconds(for: block.count), 200)
        XCTAssertEqual(AudioFeed.peak(block), 0.5, accuracy: 0.06)
        let tail = try feed.take(remaining: true)
        XCTAssertEqual(format.milliseconds(for: tail.count), 100, accuracy: 2)
        XCTAssertEqual(InputPCM.realtime.milliseconds(for: 9_600), 200)
    }

    func testPeakHandlesNegativeInt16LimitAndSilence() {
        XCTAssertEqual(AudioFeed.peak(Data([0, 128])), 1)
        XCTAssertEqual(AudioFeed.peak(Data(count: 9_600)), 0)
    }

    func testSmallSystemAudioCallbacksKeepTheirTotalDuration() throws {
        let converter = Resampler()
        let buffer = try tone(rate: 48_000, channels: 2, interleaved: true)
        buffer.frameLength = 512
        var pcm = Data()
        for _ in 0..<375 {
            pcm.append(try converter.convert(buffer))
        }
        pcm.append(try converter.finish())
        XCTAssertEqual(pcm.count, 4 * 48_000, accuracy: 2)
        XCTAssertTrue(try converter.finish().isEmpty)
    }

    func testBufferedSilenceStillProducesRealtimeFrames() throws {
        let feed = AudioFeed()
        let buffer = try tone(rate: 44_100, channels: 1)
        memset(buffer.floatChannelData![0], 0, Int(buffer.frameLength) * MemoryLayout<Float>.stride)
        feed.begin()
        for _ in 0..<3 { feed.push(buffer.audioBufferList, format: buffer.format) }
        let frame = try feed.take()
        XCTAssertEqual(frame.count, TranslationWire.frameBytes)
        XCTAssertLessThan(AudioFeed.peak(frame), 0.001)
    }
}
