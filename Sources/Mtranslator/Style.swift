import SwiftUI

enum Theme {
    static let indigo = Color(red: 0.34, green: 0.32, blue: 0.92)
    static let purple = Color(red: 0.50, green: 0.30, blue: 0.94)
    static let blue = Color(red: 0.20, green: 0.47, blue: 1)
    static let gradient = LinearGradient(colors: [blue, indigo, purple], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let action = LinearGradient(colors: [Color(red: 0.29, green: 0.37, blue: 0.95),
                                                Color(red: 0.42, green: 0.25, blue: 0.90)],
                                        startPoint: .leading, endPoint: .trailing)

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.147) : .white
    }

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.085, green: 0.087, blue: 0.11)
            : Color(red: 0.952, green: 0.957, blue: 0.979)
    }
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.65, green: 0.63, blue: 1) : Color(red: 0.29, green: 0.26, blue: 0.87)
    }
}

struct WaveMark: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(Theme.gradient)
            HStack(spacing: size * 0.046) {
                ForEach([0.22, 0.46, 0.65, 0.35, 0.54, 0.24].indices, id: \.self) { i in
                    Capsule().fill(.white)
                        .frame(width: size * 0.074, height: size * [0.22, 0.46, 0.65, 0.35, 0.54, 0.24][i])
                }
            }
        }.frame(width: size, height: size)
    }
}

struct Doodle: View {
    let listening: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Ellipse()
                .fill(RadialGradient(colors: [Theme.indigo.opacity(0.13), .clear],
                                     center: .center, startRadius: 0, endRadius: 106))
                .frame(width: 270, height: 145)
            HStack(spacing: 5) {
                ForEach(0..<41, id: \.self) { index in
                    let x = min(index, 40-index)
                    let height: CGFloat = [4, 9, 21, 11, 32, 55, 28, 43, 20, 11, 22, 8, 6][x % 13]
                    Capsule()
                        .fill((index < 20 ? Theme.blue : Theme.purple).opacity(0.13 + Double(x) * 0.022))
                        .frame(width: 3.5, height: height)
                        .offset(y: listening ? CGFloat((x % 3) - 1) * 5 : 0)
                }
            }
            bubble("A", primary: false)
                .rotationEffect(.degrees(-9)).offset(x: -27, y: -13)
            bubble("文", primary: true)
                .rotationEffect(.degrees(7)).offset(x: 30, y: 13)
            Image(systemName: "sparkle").font(.system(size: 17)).foregroundStyle(Theme.indigo.opacity(0.70))
                .offset(x: 63, y: -44)
            Image(systemName: "sparkle").font(.system(size: 10)).foregroundStyle(Theme.blue.opacity(0.6))
                .offset(x: -74, y: 43)
        }
        .frame(width: 360, height: 128)
        .accessibilityHidden(true)
    }

    private func bubble(_ label: String, primary: Bool) -> some View {
        ZStack {
            Image(systemName: "bubble.left.fill")
                .resizable()
                .foregroundStyle(primary ? AnyShapeStyle(Theme.gradient) :
                                    AnyShapeStyle(scheme == .dark ? Color(white: 0.33) : .white))
                .frame(width: 90, height: 83)
                .scaleEffect(x: primary ? -1 : 1)
                .shadow(color: Theme.indigo.opacity(0.17), radius: 9, y: 5)
            Text(label).font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(primary ? .white : Theme.indigo)
                .offset(y: -7)
        }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var active = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 32, height: 30)
                .foregroundStyle(active ? Theme.accent(scheme) : Color.primary.opacity(enabled ? 0.76 : 0.25))
                .background(hover && enabled || active ? Color.primary.opacity(0.06) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(label).accessibilityLabel(label)
    }
}

struct ChoiceStrip<Item: Identifiable & Hashable>: View {
    @Binding var selected: Item
    let items: [Item]
    let title: (Item) -> String
    var icon: ((Item) -> String)? = nil
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        HStack(spacing: 1) {
            ForEach(items) { item in
                let chosen = selected == item
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) { selected = item }
                } label: {
                    HStack(spacing: 7) {
                        if let icon {
                            Image(systemName: icon(item)).frame(width: 16)
                        }
                        Text(title(item))
                    }
                    .font(.system(size: compact ? 12 : 13, weight: chosen ? .semibold : .medium))
                    .foregroundStyle(chosen ? Theme.accent(scheme) : Color.secondary)
                    .frame(minWidth: compact ? 47 : 99, minHeight: compact ? 26 : 33)
                    .background {
                        if chosen {
                            RoundedRectangle(cornerRadius: compact ? 6 : 9)
                                .fill(scheme == .dark ? Color(white: 0.27) : .white)
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.048),
                    in: RoundedRectangle(cornerRadius: compact ? 9 : 12))
        .opacity(enabled ? 1 : 0.75)
    }
}

struct Surface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .background(Theme.surface(scheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.primary.opacity(0.07), lineWidth: 1))
            .shadow(color: .black.opacity(0.035), radius: 7, y: 3)
    }
}
