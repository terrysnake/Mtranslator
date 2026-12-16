import SwiftUI

struct PreferencesView: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var draft = ""
    @State private var message: String?
    @State private var deleting = false
    @State private var saved = false
    @State private var busy = false
    @StateObject private var check = LevelCheck()

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("设置").font(.title2.bold())
                Spacer()
                Button("完成") {
                    if draft.isEmpty { dismiss() }
                    else { save(draft, close: true) }
                }.keyboardShortcut(.defaultAction).disabled(busy)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("翻译引擎", systemImage: "waveform.and.mic").font(.headline)
                    Spacer()
                    EngineMenu(studio: studio).disabled(busy || !draft.isEmpty)
                }
                Text(studio.engine.hint).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if studio.engine.isLocal {
                    Divider()
                    Text("在主窗口选择原文和目标语言。首次使用时，按提示下载模型。翻译语言包可在“系统设置 → 通用 → 语言与地区”中管理。")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Divider()
                    keyControls
                }
            }.padding(18).modifier(Surface())

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("本地音量检查", systemImage: "waveform")
                        Spacer()
                        Button(check.active ? "停止检测" : "检测\(studio.source.name)") {
                            if check.active { check.stop() } else { check.start(studio.source) }
                        }.disabled(studio.active)
                    }
                    if check.active { ProgressView(value: check.level).progressViewStyle(.linear) }
                    Text(check.result.isEmpty ? "仅检测 10 秒，不发送音频，不收取 API 费用。" : check.result)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                HStack {
                    Label("连续静音后自动停止", systemImage: "timer")
                    Spacer()
                    Picker("时长", selection: $studio.silenceLimit) {
                        Text("30 秒").tag(30)
                        Text("2 分钟").tag(120)
                        Text("5 分钟").tag(300)
                        Text("从不").tag(0)
                    }.labelsHidden().frame(width: 123)
                }
                Divider()
                HStack {
                    Label("字幕字号", systemImage: "textformat.size")
                    Spacer()
                    Slider(value: $studio.fontSize, in: 15...32, step: 1).frame(width: 150)
                    Text("\(Int(studio.fontSize))").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                Divider()
                HStack {
                    Label("悬浮字幕背景透明度", systemImage: "circle.lefthalf.filled")
                    Spacer()
                    OverlayTransparencySlider(value: $studio.overlayTransparency).frame(width: 202)
                }
            }.padding(18).modifier(Surface())

            VStack(alignment: .leading, spacing: 8) {
                Label("音频与隐私", systemImage: "lock.shield").font(.headline)
                if studio.engine.isLocal {
                    Text("语音识别、翻译和朗读均在 Mac 上完成，无需 API 密钥。语言包就绪后可离线使用。不会自动切换到 OpenAI。")
                } else {
                    Text("翻译使用 GPT-Realtime-Translate，原文使用 GPT-Realtime-Whisper。静音期间也会上传音频并计费。")
                }
                Text("系统音频包含其他应用的声音，请确认录音授权。应用不保存录音，只有导出时才写入字幕文件。")
                HStack(spacing: 17) {
                    if !studio.engine.isLocal {
                        Link("用量与账单 ↗", destination: URL(string: "https://platform.openai.com/usage")!)
                        Link("API 价格 ↗", destination: URL(string: "https://openai.com/api/pricing/")!)
                    }
                    Button("打开系统隐私设置") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!)
                    }.buttonStyle(.link)
                }
            }
            .lineSpacing(3).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24).frame(width: 505)
        .background(Theme.canvas(scheme))
        .interactiveDismissDisabled(busy)
        .alert("移除本机密钥？", isPresented: $deleting) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        try await Task.detached { try Credentials.remove() }.value
                        studio.hasKey = false
                        message = nil
                        draft = ""
                    } catch { saved = false; message = error.localizedDescription }
                }
            }
        } message: { Text("只会删除 Mtranslator 的钥匙串记录。要撤销密钥，请前往 OpenAI 控制台。") }
        .onDisappear { check.stop(); draft = "" }
    }

    private var keyControls: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill").foregroundStyle(Theme.accent(scheme))
                Text("OpenAI API 密钥").font(.headline)
                Spacer()
                if studio.hasKey {
                    Label("已存入钥匙串", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                }
            }
            HStack(spacing: 8) {
                SecureField(studio.hasKey ? "输入新密钥以替换" : "sk-…", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .onSubmit { save(draft) }
                Button("保存") { save(draft) }.disabled(draft.isEmpty)
            }.disabled(studio.active)
            HStack {
                Button("从剪贴板导入并清空") { importKey() }
                    .disabled(studio.active)
                    .help("仅在成功保存 API 密钥后清空剪贴板。")
                Link("获取密钥 ↗", destination: URL(string: "https://platform.openai.com/api-keys")!)
                Spacer()
                if studio.hasKey {
                    Button("移除本机密钥", role: .destructive) { deleting = true }.disabled(studio.active)
                }
            }
            .font(.callout).buttonStyle(.link)
            if busy {
                HStack { ProgressView().controlSize(.small); Text("正在访问钥匙串…").font(.callout) }
            } else if let message {
                Text(message).foregroundStyle(saved ? Color.green : .orange).font(.callout)
            }
        }.disabled(busy)
    }

    private func importKey() {
        let pasteboard = NSPasteboard.general
        let revision = pasteboard.changeCount
        guard let value = pasteboard.string(forType: .string) else {
            saved = false
            message = "剪贴板中没有密钥。"
            return
        }
        save(value, clearClipboardRevision: revision)
    }

    private func save(_ text: String, close: Bool = false, clearClipboardRevision: Int? = nil) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Task.detached { try Credentials.save(text) }.value
                studio.hasKey = true
                draft = ""
                saved = true
                message = "密钥已保存在本机钥匙串。"
                studio.warning = nil
                if let clearClipboardRevision, NSPasteboard.general.changeCount == clearClipboardRevision {
                    NSPasteboard.general.clearContents()
                    message = "密钥已保存，剪贴板已清空。"
                }
                if close { dismiss() }
            } catch {
                saved = false
                message = error.localizedDescription
            }
        }
    }
}
