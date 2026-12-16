import AppKit
import SwiftUI

struct TrackView: View {
    let track: CaptionTrack
    let translated: Bool
    let size: Double
    @State private var follow = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(translated ? "译文" : "原文")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(translated ? Theme.accent(scheme) : Color.secondary)
                Spacer()
                Button {
                    follow.toggle()
                } label: {
                    Label(follow ? "自动滚动" : "回到最新", systemImage: follow ? "arrow.down.to.line" : "arrow.down.circle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(follow ? Color.secondary : Theme.accent(scheme))
                }.buttonStyle(.plain).disabled(track.isEmpty)
            }.padding(.horizontal, 22).padding(.vertical, 14)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if track.isEmpty {
                            Text(translated ? "等待译文…" : "等待原文…")
                                .foregroundStyle(.secondary).font(.system(size: 15))
                        }
                        ForEach(track.lines) { line in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(line.timestamp)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(verbatim: line.trimmed)
                                    .font(.system(size: size, weight: translated ? .medium : .regular))
                                    .lineSpacing(5)
                                    .foregroundStyle(.primary.opacity(translated ? 1 : 0.79))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 3).id("bottom")
                    }.padding(.horizontal, 22)
                }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: track.latest) { _, _ in if follow { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: track.lines.count) { _, _ in if follow { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: follow) { _, yes in if yes { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 12)
    }
}

struct OverlayTransparencySlider: View {
    @Binding var value: Double

    var body: some View {
        HStack {
            // Round the value without crowding the track with 101 tick marks.
            Slider(value: Binding(get: { value }, set: { value = $0.rounded() }), in: 0...100)
                .accessibilityLabel("悬浮字幕背景透明度")
                .accessibilityValue("\(Int(value))%")
                .help("0% 为不透明，100% 为全透明。字幕和按钮不受影响。")
            Text("\(Int(value))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

private extension View {
    // A tight halo keeps white glyphs legible over bright video as the background fades.
    func subtitleShadow(transparency: Double) -> some View {
        let strength = transparency / 100
        return shadow(color: .black.opacity(strength * strength), radius: 0.9)
            .shadow(color: .black.opacity(strength), radius: 1.5, y: 1)
    }
}

struct SubtitleControls: View {
    @ObservedObject var studio: Studio
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            button(studio.adjustingOverlayTransparency ? "checkmark" : "circle.lefthalf.filled",
                   studio.adjustingOverlayTransparency ? "完成背景透明度调整" : "调整背景透明度") {
                studio.adjustingOverlayTransparency.toggle()
            }
            button("arrow.counterclockwise", "恢复默认大小并移至屏幕底部", reset)
            button(studio.active ? "stop.fill" : "play.fill", studio.buttonText) { studio.toggle() }
            button("xmark", "收起悬浮字幕") { studio.showOverlay = false }
        }
        .fixedSize()
        .font(.system(size: 12, weight: .semibold))
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.85))
        .subtitleShadow(transparency: studio.overlayTransparency)
        .environment(\.colorScheme, .dark)
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 26, height: 24).contentShape(Rectangle())
        }.help(label).accessibilityLabel(label)
    }
}

struct FloatingCaptions: View {
    @ObservedObject var studio: Studio
    let controlsWidth: CGFloat
    private var original: String { studio.mode == .translation ? "" : studio.captions.original.latest }
    private var translated: String { studio.mode == .original ? "" : studio.captions.translated.latest }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 24).padding(.top, SubtitleGeometry.edgeWidth)

            GeometryReader { space in
                text(height: space.size.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 18).padding(.bottom, 10)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .subtitleShadow(transparency: studio.overlayTransparency)
        .background(Color(red: 0.045, green: 0.047, blue: 0.079).opacity(studio.overlayBackgroundOpacity),
                    in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.16)))
        .overlay(alignment: .bottomTrailing) {
            Path { path in
                for d in [6, 11] {
                    path.move(to: CGPoint(x: 12 - d, y: 12))
                    path.addLine(to: CGPoint(x: 12, y: 12 - d))
                }
            }
            .stroke(.white.opacity(0.58), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .frame(width: 12, height: 12).padding(8)
            .accessibilityHidden(true)
        }
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        GeometryReader { space in
            let trailing = controlsWidth + SubtitleGeometry.cornerWidth
            let buttonsX = space.size.width - trailing
            let sliderWidth = SubtitleGeometry.transparencyWidth(before: buttonsX)
            HStack(spacing: 0) {
                if !studio.adjustingOverlayTransparency || buttonsX - sliderWidth >= 120 {
                    Circle().fill(studio.active ? Color.green : Color.gray)
                        .frame(width: 7, height: 7).padding(.trailing, 7)
                    Text(studio.status).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if studio.adjustingOverlayTransparency { transparencyControls(width: sliderWidth) }
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.leading, 17).padding(.trailing, trailing)
            .frame(height: space.size.height)
            .overlay {
                if !studio.adjustingOverlayTransparency {
                    Capsule().fill(.white.opacity(0.38)).frame(maxWidth: 38, maxHeight: 4)
                        .padding(.horizontal, trailing + 8)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func transparencyControls(width: CGFloat) -> some View {
        HStack(spacing: 6) {
            if width >= 280 { Text("背景透明度") }
            OverlayTransparencySlider(value: $studio.overlayTransparency)
            if width >= 200 {
                Button("恢复默认") { studio.overlayTransparency = Studio.defaultOverlayTransparency }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent(.dark))
                    .disabled(studio.overlayTransparency == Studio.defaultOverlayTransparency)
            }
        }
        .controlSize(.small).tint(Theme.accent(.dark))
        .padding(.horizontal, 8).frame(width: width, height: 24)
        .background(Theme.surface(.dark), in: Capsule())
    }

    private func text(height: CGFloat) -> some View {
        // Reserve room for both languages even at minimum height and large user font sizes.
        let both = !original.isEmpty && !translated.isEmpty
        let size = min(studio.fontSize, max(13, both ? (height - 3) / 3.05 : height / 1.85))
        let pairHeight = size * 3.05
        let pairs = max(1, Int((height - 3) / pairHeight))
        let roomForTranslation = height - 3 - CGFloat(pairs) * pairHeight >= size * 1.65
        return VStack(spacing: 3) {
            if !original.isEmpty {
                Text(verbatim: original)
                    .font(.system(size: size * (studio.mode == .original ? 1.25 : 0.9), weight: .medium))
                    .foregroundStyle(.white.opacity(studio.mode == .original ? 1 : 0.8))
                    .lineLimit(both ? pairs : nil)
            }
            if !translated.isEmpty {
                Text(verbatim: translated)
                    .font(.system(size: size * 1.29, weight: .semibold))
                    .lineLimit(both ? pairs + (roomForTranslation ? 1 : 0) : nil)
            }
            if original.isEmpty && translated.isEmpty {
                Text(studio.warning ?? (studio.active ? "等待字幕…" : "开始翻译后，字幕会显示在这里"))
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                if height >= 78, !studio.active, studio.warning == nil {
                    Text("拖动字幕移动 · 拉动边框或四角调整大小")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.64))
                        .lineLimit(1).padding(.top, 4)
                }
            }
        }
        .minimumScaleFactor(0.72)
        .truncationMode(.head)
    }
}
