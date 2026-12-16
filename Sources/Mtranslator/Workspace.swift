import SwiftUI

struct Workspace: View {
    @ObservedObject var studio: Studio
    @Environment(\.colorScheme) private var scheme
    @State private var clearConfirmation = false
    @State private var sizing = false
    @State private var overlay = SubtitlePanel()

    var body: some View {
        VStack(spacing: 17) {
            header
            inputBar
            VStack(spacing: 0) {
                toolbar
                Divider().opacity(0.7)
                if let message = studio.warning ?? studio.notice {
                    messageBar(message, error: studio.warning != nil)
                }
                if studio.captions.isEmpty { empty }
                else { tracks }
            }
            .modifier(Surface())
            controls
        }
        .padding(.horizontal, 25)
        .padding(.top, 7)
        .padding(.bottom, 21)
        .frame(minWidth: 755, idealWidth: 926, minHeight: 546, idealHeight: 672)
        .background(Theme.canvas(scheme).ignoresSafeArea())
        .tint(Theme.accent(scheme))
        .background {
            if #available(macOS 26, *), let request = studio.downloadRequest {
                ModelDownloadView(studio: studio, request: request).id(request.id)
            }
        }
        .sheet(isPresented: $studio.showSettings) { PreferencesView(studio: studio) }
        .alert("清空本次字幕？", isPresented: $clearConfirmation) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { studio.clear() }
        } message: { Text("未导出的原文与译文将丢失。") }
        .onChange(of: studio.showOverlay) { _, visible in
            if visible { overlay.present(studio) } else { overlay.hide() }
        }
        .onDisappear {
            studio.cancel()
            studio.showOverlay = false
            overlay.hide()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            if studio.active {
                studio.cancel()
                studio.notice = "Mac 即将睡眠，已停止翻译。"
            }
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            WaveMark(size: 33)
            Text("译声").font(.system(size: 21, weight: .bold))
            Text("Mtranslator").font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary).padding(.leading, -4)
            Spacer()
            Button {
                studio.showOverlay.toggle()
            } label: {
                Label(studio.showOverlay ? "收起悬浮字幕" : "悬浮字幕", systemImage: "pip")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(studio.showOverlay ? Theme.accent(scheme) : Color.primary.opacity(0.8))
                    .padding(.horizontal, 12).frame(height: 31)
                    .background(Theme.surface(scheme).opacity(0.88), in: Capsule())
                    .overlay(Capsule().stroke(.primary.opacity(0.07)))
            }.buttonStyle(.plain).keyboardShortcut("l", modifiers: [.command, .shift])
                .help(studio.showOverlay ? "收起悬浮字幕，不会停止翻译" : "打开悬浮字幕。拖动字幕移动，拖动边框或四角调整大小。")
            IconButton(symbol: "gearshape", label: "设置  ⌘,") { studio.showSettings = true }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 12) {
            ChoiceStrip(selected: $studio.source, items: Source.allCases,
                        title: { $0.name }, icon: { $0.symbol })
                .disabled(studio.active)
            Divider().frame(height: 24)
            EngineMenu(studio: studio)
            Spacer(minLength: 2)
            LanguageControls(studio: studio)
        }
        .padding(.horizontal, 17).padding(.vertical, 14)
        .modifier(Surface())
    }

    private var toolbar: some View {
        HStack(spacing: 7) {
            Image(systemName: "captions.bubble").font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.accent(scheme))
            Text(studio.isSample ? "示例试译" : "实时字幕").font(.system(size: 15, weight: .semibold))
            Spacer()
            ChoiceStrip(selected: $studio.mode, items: DisplayMode.allCases, title: { $0.rawValue }, compact: true)
            Divider().frame(height: 18).padding(.horizontal, 5)
            IconButton(symbol: "textformat.size", label: "字幕字号", active: sizing) { sizing.toggle() }
                .popover(isPresented: $sizing) {
                    HStack {
                        Text("A").font(.system(size: 12))
                        Slider(value: $studio.fontSize, in: 15...32, step: 1).frame(width: 135)
                        Text("A").font(.system(size: 20))
                        Text("\(Int(studio.fontSize))").monospacedDigit().frame(width: 24)
                    }.padding()
                }
            exportMenu
            IconButton(symbol: "trash", label: "清空字幕") { clearConfirmation = true }
                .disabled(studio.active || studio.captions.isEmpty)
        }.padding(.horizontal, 19).frame(height: 57)
    }

    private var exportMenu: some View {
        Menu {
            Button("复制双语字幕") { studio.copy(studio.captions.bilingual) }
            Button("复制译文") { studio.copy(studio.captions.translated.plainText) }
                .disabled(studio.captions.translated.isEmpty)
            Button("复制原文") { studio.copy(studio.captions.original.plainText) }
                .disabled(studio.captions.original.isEmpty)
            Divider()
            Button("导出双语文本 (.txt)…") { studio.export(studio.captions.bilingual, name: "双语", ext: "txt") }
            Button("导出译文字幕 (.srt)…") { studio.export(studio.captions.translated.srt, name: "译文", ext: "srt") }
                .disabled(studio.captions.translated.isEmpty)
            Button("导出原文字幕 (.srt)…") { studio.export(studio.captions.original.srt, name: "原文", ext: "srt") }
                .disabled(studio.captions.original.isEmpty)
        } label: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 30)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("复制或导出字幕").accessibilityLabel("复制或导出字幕")
        .disabled(studio.captions.isEmpty)
    }

    private func messageBar(_ message: String, error: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: error ? "exclamationmark.triangle" : "info.circle")
            Text(message).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if error {
                Button("设置") { studio.showSettings = true }.buttonStyle(.link)
            }
            IconButton(symbol: "xmark", label: "关闭提示") {
                if error { studio.warning = nil } else { studio.notice = nil }
            }
        }
        .padding(.horizontal, 17).padding(.vertical, 4)
        .background((error ? Color.orange : Theme.indigo).opacity(0.09))
    }

    private var empty: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                Spacer(minLength: 2)
                if proxy.size.height > 180 {
                    Doodle(listening: studio.phase == .listening)
                        .scaleEffect(min(1, proxy.size.height / 300))
                        .frame(height: min(138, proxy.size.height * 0.46))
                }
                Text(studio.active ? studio.status : "准备开始翻译")
                    .font(.system(size: 21, weight: .semibold)).padding(.top, 9)
                Text(studio.active ? listenHint : studio.source.hint)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.top, 8)
                if !studio.active {
                    Button {
                        studio.start(usingSample: true)
                    } label: {
                        Label(studio.needsKey ? "连接 OpenAI" : "试译示例音频", systemImage: studio.needsKey ? "key" : "play.circle")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.accent(scheme))
                    }
                    .buttonStyle(.plain).padding(.top, 17)
                    .help(sampleHint)
                } else if studio.phase != .listening {
                    ProgressView().controlSize(.small).padding(.top, 15)
                }
                Spacer(minLength: 8)
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private var sampleHint: String {
        if studio.needsKey { return "在本机钥匙串中配置 OpenAI 密钥。" }
        if studio.engine.isLocal { return "使用本机合成的\(studio.spoken.name)试译，不开启录音，不消耗 API 用量。" }
        return "仅发送合成语音，不开启录音。按 OpenAI API 用量计费。"
    }

    private var listenHint: String {
        if studio.phase == .models { return "正在检查本机的语音识别与翻译模型，尚未开始录音。" }
        if studio.phase == .downloading { return "首次使用可能需要联网下载语言包，请按系统提示操作。" }
        if studio.phase == .unlocking { return "如有 macOS 钥匙串弹窗，请在该弹窗中允许 Mtranslator 读取密钥。" }
        if studio.isSample { return sampleHint }
        switch studio.phase {
        case .preparing: return "首次使用时，请在系统弹窗中允许访问\(studio.source.name)。"
        case .connecting: return "正在建立 OpenAI 实时翻译会话。"
        case .finishing: return "已停止采集，正在等待最后一段字幕。"
        default: return studio.source == .system ? "请在 Mac 上播放带有人声的音频。" : "请对着麦克风说话。"
        }
    }

    private var tracks: some View {
        HStack(spacing: 0) {
            if studio.mode != .translation {
                TrackView(track: studio.captions.original, translated: false, size: studio.fontSize)
            }
            if studio.mode == .bilingual { Divider().opacity(0.7) }
            if studio.mode != .original {
                TrackView(track: studio.captions.translated, translated: true, size: studio.fontSize)
            }
        }
    }

    private var voiceHint: String {
        if !studio.voiceAvailable { return "当前音源无法排除本应用的声音，暂时关闭译音以防回声。" }
        return studio.engine.isLocal ? "使用 Mac 的语音朗读定稿译文。使用麦克风时建议佩戴耳机。" :
            "播放 OpenAI 返回的实时译音。使用麦克风时建议佩戴耳机。"
    }

    private var controls: some View {
        ZStack {
            HStack(spacing: 10) {
                Circle().fill(studio.active ? .green : Color.secondary.opacity(0.65)).frame(width: 8, height: 8)
                Text(studio.status).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Text(ClockText.duration(studio.elapsed)).font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                if studio.phase == .listening {
                    HStack(spacing: 2) {
                        ForEach(0..<19, id: \.self) { i in
                            Capsule().fill(Theme.accent(scheme)).frame(width: 2, height: 3 + 21 * studio.levels[i])
                        }
                    }.animation(.easeOut(duration: 0.17), value: studio.levels)
                }
                Spacer()
                Toggle(isOn: $studio.playVoice) {
                    Label("朗读译文", systemImage: studio.playVoice ? "speaker.wave.2" : "speaker.slash")
                        .font(.system(size: 13, weight: .medium))
                }.toggleStyle(.switch).controlSize(.small)
                    .disabled(!studio.voiceAvailable)
                    .help(voiceHint)
            }.padding(.horizontal, 6)
            Button { studio.toggle() } label: {
                HStack(spacing: 9) {
                    Image(systemName: studio.active ? "stop.fill" : (studio.needsKey ? "key.fill" : "waveform"))
                    Text(studio.buttonText)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 198, height: 47)
                .background(studio.active ? AnyShapeStyle(Color(red: 0.87, green: 0.24, blue: 0.31)) :
                                AnyShapeStyle(Theme.action), in: Capsule())
                .shadow(color: (studio.active ? Color.red : Theme.indigo).opacity(0.20), radius: 7, y: 3)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .help("开始或停止翻译  ⌘↩")
        }
        .padding(.top, 3)
    }
}
