import SwiftUI
import AppKit

/// Design tokens: a dark and a light palette, card surfaces, one accent, status colours.
enum Theme {
    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func dynamic(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    private static func ink(_ alpha: CGFloat) -> NSColor { NSColor(srgbRed: 10 / 255, green: 20 / 255, blue: 40 / 255, alpha: alpha) }
    private static func white(_ alpha: CGFloat) -> NSColor { NSColor(white: 1, alpha: alpha) }

    // Surfaces
    static let window = dynamic(dark: rgb(0x1B1C21), light: rgb(0xF4F5F8))
    static let card = dynamic(dark: white(0.055), light: ink(0.045))
    static let card2 = dynamic(dark: white(0.10), light: ink(0.08))
    static let line = dynamic(dark: white(0.09), light: ink(0.10))
    static let surface = dynamic(dark: rgb(0x33353C), light: rgb(0xFFFFFF))

    // Text
    static let text1 = dynamic(dark: white(0.95), light: NSColor(srgbRed: 8 / 255, green: 12 / 255, blue: 20 / 255, alpha: 0.92))
    static let text2 = dynamic(dark: white(0.68), light: NSColor(srgbRed: 8 / 255, green: 12 / 255, blue: 20 / 255, alpha: 0.66))
    static let text3 = dynamic(dark: white(0.50), light: NSColor(srgbRed: 8 / 255, green: 12 / 255, blue: 20 / 255, alpha: 0.52))

    // Accent and status colours
    static let accent = dynamic(dark: rgb(0x4C9BFF), light: rgb(0x0A6CFF))
    static let ok = dynamic(dark: rgb(0x62D9A6), light: rgb(0x12935D))
    static let crit = dynamic(dark: rgb(0xFF7468), light: rgb(0xC9291D))
    static let warn = dynamic(dark: rgb(0xFFB647), light: rgb(0x9A5A00))
    static let violet = dynamic(dark: rgb(0xA98BFF), light: rgb(0x6B46D6))

    // Legacy names used by banners
    static let green = ok
    static let red = crit
    static let orange = warn
}

// MARK: - Type helpers

extension Font {
    static func figure(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

struct CapsLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Theme.text3)
    }
}

// MARK: - Building blocks

/// A rounded container, optionally titled (used for banners and grouped rows).
struct Card<Content: View>: View {
    let title: String?
    let subtitle: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text1)
                    if let subtitle { Text(subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true) }
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16)))
    }
}

/// A thin ring gauge (0...1).
struct Ring: View {
    let progress: Double
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            Circle().stroke(Theme.card2, lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.04, min(1, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

/// A square tile that holds an emoji or a symbol (list rows, header icon).
struct IconTile: View {
    let content: AnyView
    var size: CGFloat = 30
    init<V: View>(@ViewBuilder _ content: () -> V) { self.content = AnyView(content()) }
    var body: some View {
        content
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card2))
    }
}

struct IconButton: View {
    let systemName: String
    let help: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.text2)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PillButtonStyle: ButtonStyle {
    enum Kind { case normal, prominent, destructive }
    var kind: Kind = .normal
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let fg: Color = kind == .prominent ? .white : (kind == .destructive ? Theme.crit : Theme.text1)
        let bg: Color = kind == .prominent ? Theme.accent : (kind == .destructive ? Theme.crit.opacity(0.14) : Theme.card2)
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(bg))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// The tab bar: a capsule of text pills with the selected one raised.
struct SegmentedPills<T: Hashable>: View {
    let items: [(value: T, title: String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let on = item.value == selection
                Button { selection = item.value } label: {
                    Text(item.title)
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Theme.text1 : Theme.text2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(on ? Theme.surface : Color.clear))
                        .overlay(Capsule().stroke(on ? Theme.line : Color.clear, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.card))
        .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
    }
}

/// An on/off switch drawn by the app, so it looks the same whether or not the window is active.
struct PillSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Theme.ok : Theme.card2)
                .frame(width: 38, height: 22)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(Color.white).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).padding(2)
                }
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
    }
}

/// A slider drawn by the app (same reason as the switch).
struct FlatSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var onCommit: () -> Void

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            let frac = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.card2).frame(height: 6)
                Capsule().fill(Theme.accent).frame(width: max(6, (w - 16) * frac + 8), height: 6)
                Circle().fill(Color.white).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .frame(width: 16, height: 16)
                    .offset(x: (w - 16) * frac)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let f = min(max((v.location.x - 8) / max(1, w - 16), 0), 1)
                        let raw = range.lowerBound + f * (range.upperBound - range.lowerBound)
                        value = min(max((raw / step).rounded() * step, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in onCommit() }
            )
        }
        .frame(height: 20)
    }
}

/// A grouped list: rows on a card, hairlines between them.
struct RowList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}

struct RowDivider: View {
    var inset: CGFloat = 52
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, inset) }
}

func countryName(_ code: String) -> String {
    Locale.current.localizedString(forRegionCode: code) ?? code
}
