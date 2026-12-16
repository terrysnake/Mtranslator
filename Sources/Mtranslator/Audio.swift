import AVFoundation
import CoreAudio
import Foundation

/// Both backends consume 200 ms frames of signed 16-bit mono PCM.
struct InputPCM: Equatable, Sendable {
    static let realtime = Self(rate: 24_000)
    let rate: Int
    var frameBytes: Int { rate * 2 / 5 }
    func milliseconds(for bytes: Int) -> Int { bytes * 500 / rate }
}

/// AVAudioConverter must survive across callbacks to preserve its resampling state.
final class Resampler {
    private let output: AVAudioFormat
    private var converter: AVAudioConverter?

    init(pcm: InputPCM = .realtime) {
        output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(pcm.rate),
                               channels: 1, interleaved: true)!
    }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> Data {
        guard buffer.frameLength > 0 else { return Data() }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: output)
            converter?.downmix = true
        }
        guard let converter else { throw Failure("无法转换音频格式，请更换音频设备。") }
        let capacity = ceil(Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: self.output, frameCapacity: UInt32(capacity))
        else { throw Failure("无法分配音频缓冲区。") }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, let samples = output.int16ChannelData?[0]
        else { throw Failure("音频格式转换失败。") }
        return Data(bytes: samples, count: Int(output.frameLength) * 2)
    }

    func finish() throws -> Data {
        guard let converter else { return Data() }
        defer { self.converter = nil }
        var tail = Data()
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 4096)
        else { throw Failure("无法分配音频缓冲区。") }
        while true {
            var error: NSError?
            buffer.frameLength = 0
            let status = converter.convert(to: buffer, error: &error) { _, status in
                status.pointee = .endOfStream
                return nil
            }
            guard status != .error, error == nil, let samples = buffer.int16ChannelData?[0]
            else { throw Failure("读取最后一段音频时出错。") }
            tail.append(Data(bytes: samples, count: Int(buffer.frameLength) * 2))
            if status == .endOfStream || buffer.frameLength == 0 { break }
        }
        return tail
    }
}

/// The audio callbacks borrow memory from Core Audio. Copy before returning,
/// resample outside the I/O thread and bound both the work and PCM queues.
final class AudioFeed: @unchecked Sendable {
    private let worker = DispatchQueue(label: "app.mtranslator.resample", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 48)
    private let converter: Resampler
    private let frameBytes: Int
    private var bytes = Data()
    private var failure: Error?
    private var accepting = false

    init(pcm: InputPCM = .realtime) {
        converter = Resampler(pcm: pcm)
        frameBytes = pcm.frameBytes
    }

    func begin() {
        worker.sync {
            bytes.removeAll()
            accepting = true
        }
    }

    func push(_ list: UnsafePointer<AudioBufferList>, format: AVAudioFormat) {
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        let stride = format.streamDescription.pointee.mBytesPerFrame
        guard !source.isEmpty, stride > 0, source[0].mDataByteSize > 0 else { return }
        let frames = source[0].mDataByteSize / stride
        guard slots.wait(timeout: .now()) == .success else { return }
        guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            slots.signal()
            return
        }
        copy.frameLength = frames
        let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard destination.count == source.count else { slots.signal(); return }
        for index in source.indices {
            guard let input = source[index].mData, let output = destination[index].mData,
                  source[index].mDataByteSize == destination[index].mDataByteSize else {
                slots.signal()
                return
            }
            memcpy(output, input, Int(destination[index].mDataByteSize))
        }
        worker.async { [self] in
            defer { slots.signal() }
            guard accepting, failure == nil else { return }
            do {
                bytes.append(try converter.convert(copy))
                if bytes.count > frameBytes * 15 {
                    failure = Failure("音频积压超过 3 秒，请重新开始翻译。")
                }
            } catch { failure = error }
        }
    }

    func take(remaining: Bool = false) throws -> Data {
        try worker.sync {
            if let failure { throw failure }
            if remaining {
                accepting = false
                defer { bytes = Data() }
                bytes.append(try converter.finish())
                return bytes
            }
            guard bytes.count >= frameBytes else { return Data() }
            let block = bytes.prefix(frameBytes)
            bytes.removeFirst(frameBytes)
            return Data(block)
        }
    }

    static func peak(_ data: Data) -> Double {
        data.withUnsafeBytes { raw -> Double in
            var peak = 0
            for sample in raw.bindMemory(to: Int16.self) { peak = max(peak, abs(Int(sample))) }
            return Double(peak) / 32_768
        }
    }
}

final class AudioCapture: @unchecked Sendable {
    let feed: AudioFeed
    init(pcm: InputPCM = .realtime) { feed = AudioFeed(pcm: pcm) }
    // Read on the main actor only after start() has completed.
    private(set) var excludesPlayer = true
    private let control = DispatchQueue(label: "app.mtranslator.capture")
    private var engine: AVAudioEngine?
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?
    private var cancelled = false

    func start(_ source: Source) async throws {
        if source == .microphone {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                throw Failure("未获麦克风权限。请在“系统设置 → 隐私与安全性 → 麦克风”中允许 Mtranslator。")
            }
        }
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            control.async { [self] in
                do {
                    if cancelled { throw CancellationError() }
                    switch source {
                    case .system: try startSystem()
                    case .microphone: try startMicrophone()
                    }
                    continuation.resume()
                } catch {
                    tearDown()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        control.async { [self] in
            cancelled = true
            tearDown()
        }
    }

    private func tearDown() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        if let callback {
            AudioDeviceStop(device, callback)
            AudioDeviceDestroyIOProcID(device, callback)
            self.callback = nil
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }

    private func startMicrophone() throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw Failure("未找到可用的麦克风，请检查系统默认输入设备。")
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [feed] buffer, _ in
            feed.push(buffer.audioBufferList, format: buffer.format)
        }
        self.engine = engine
        engine.prepare()
        try engine.start()
    }

    private func check(_ status: OSStatus) throws {
        guard status == noErr else {
            throw Failure("系统音频采集失败（\(status)）。请检查“隐私与安全性 → 录屏与系统录音”中的权限，再重新打开应用。")
        }
    }

    private func startSystem() throws {
        // Exclude this process so that the translated voice is never fed back into the tap.
        var pid = getpid()
        var ownProcess = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property,
                                       UInt32(MemoryLayout<pid_t>.size), &pid, &size, &ownProcess)
        excludesPlayer = ownProcess != kAudioObjectUnknown
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: excludesPlayer ? [ownProcess] : [])
        description.name = "Mtranslator"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap))

        property.mSelector = kAudioTapPropertyFormat
        var asbd = AudioStreamBasicDescription()
        size = UInt32(MemoryLayout.size(ofValue: asbd))
        try check(AudioObjectGetPropertyData(tap, &property, 0, nil, &size, &asbd))
        guard let format = AVAudioFormat(streamDescription: &asbd), format.sampleRate > 0 else {
            throw Failure("无法读取系统输出设备的音频格式。")
        }
        let subTap: [String: Any] = [kAudioSubTapUIDKey: description.uuid.uuidString,
                                     kAudioSubTapDriftCompensationKey: true]
        let properties: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Mtranslator Audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [subTap]
        ]
        try check(AudioHardwareCreateAggregateDevice(properties as CFDictionary, &device))
        try check(AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { [feed] _, input, _, _, _ in
            feed.push(input, format: format)
        })
        try check(AudioDeviceStart(device, callback))
    }
}
