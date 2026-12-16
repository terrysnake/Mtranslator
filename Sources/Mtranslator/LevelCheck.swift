import Combine
import Foundation

/// A short, local-only level check. No API credentials or network connection.
@MainActor
final class LevelCheck: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var level = 0.0
    @Published private(set) var result = ""
    private var task: Task<Void, Never>?
    private var device: AudioCapture?

    func start(_ source: Source) {
        guard !active else { return }
        let capture = AudioCapture()
        device = capture
        active = true
        level = 0
        result = "正在申请\(source.name)权限…"
        task = Task { [weak self] in
            do {
                try await capture.start(source)
                guard let self, !Task.isCancelled else { return }
                capture.feed.begin()
                self.result = source == .system ? "请播放一段声音。" : "请对着麦克风说话。"
                var maximum = 0.0
                for _ in 0..<50 {
                    try await Task.sleep(for: .milliseconds(200))
                    let peak = AudioFeed.peak(try capture.feed.take())
                    maximum = max(maximum, peak)
                    self.level = min(1, sqrt(peak) * 1.8)
                    if maximum >= 0.001 { self.result = "已检测到声音。" }
                }
                self.stop()
                self.result = maximum >= 0.001 ? "\(source.name)正常。" : "未检测到声音，请检查输入设备、音量和系统授权。"
            } catch {
                if Task.isCancelled { return }
                self?.stop()
                self?.result = (error as? Failure)?.message ?? "检测失败，请检查录音权限。"
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        device?.stop()
        device = nil
        level = 0
        active = false
        result = ""
    }
}
