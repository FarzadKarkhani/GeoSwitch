import SwiftUI
import AppKit

/// Design tokens: a dark and a light palette, card surfaces, one accent, status colours.
enum Theme {
    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func rgbColor(_ hex: UInt32) -> Color { Color(nsColor: rgb(hex)) }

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

    // Legacy names used by banners
    static let green = ok
    static let red = crit
    static let orange = warn
}

// MARK: - Liquid Glass

private struct GlassFlatKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True when rendering screenshots: system glass can't be drawn without a window server, so a flat look is used.
    var glassFlat: Bool {
        get { self[GlassFlatKey.self] }
        set { self[GlassFlatKey.self] = newValue }
    }
}

/// A translucent, softly lit surface. On macOS 26 and later (when built with Xcode 26) it is the system's Liquid Glass;
/// on earlier systems it is a blurred material with a light edge and a gentle highlight.
struct GlassSurface: ViewModifier {
    var radius: CGFloat
    var tint: Color?
    @Environment(\.glassFlat) private var flat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), !flat {
            content.glassEffect(tint.map { Glass.regular.tint($0.opacity(0.30)) } ?? Glass.regular, in: shape)
        } else {
            fallback(content, shape)
        }
        #else
        fallback(content, shape)
        #endif
    }

    private func fallback(_ content: Content, _ shape: RoundedRectangle) -> some View {
        let dark = scheme == .dark
        let top = Color.white.opacity(dark ? 0.15 : 0.62)
        let bottom = Color.white.opacity(dark ? 0.05 : 0.28)
        return content
            .background {
                ZStack {
                    if !flat { shape.fill(.ultraThinMaterial) }
                    shape.fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                    if let tint { shape.fill(tint.opacity(0.16)) }
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(dark ? 0.38 : 0.95), Color.white.opacity(dark ? 0.06 : 0.25), Color.white.opacity(dark ? 0.16 : 0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
            )
            .shadow(color: .black.opacity(dark ? 0.28 : 0.08), radius: 14, y: 6)
    }
}

extension View {
    func glass(_ radius: CGFloat = 16, tint: Color? = nil) -> some View {
        modifier(GlassSurface(radius: radius, tint: tint))
    }
}

/// The colourful backdrop the glass sits on: a soft gradient with a few glowing light spots.
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var scheme

    private func glow(_ color: Color, _ size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: size / 2)
            .frame(width: size, height: size)
            .offset(x: x, y: y)
    }

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(
                colors: dark ? [Theme.rgbColor(0x0E1426), Theme.rgbColor(0x1A1840), Theme.rgbColor(0x0D2230)]
                             : [Theme.rgbColor(0xD9E7FF), Theme.rgbColor(0xE7E1FF), Theme.rgbColor(0xD5F0EE)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            glow(Color(red: 0.25, green: 0.52, blue: 1.0).opacity(dark ? 0.55 : 0.50), 420, x: -140, y: -230)
            glow(Color(red: 0.62, green: 0.38, blue: 1.0).opacity(dark ? 0.45 : 0.40), 380, x: 170, y: 40)
            glow(Color(red: 0.18, green: 0.78, blue: 0.70).opacity(dark ? 0.38 : 0.42), 360, x: -110, y: 330)
        }
        .clipped()
        .ignoresSafeArea()
    }
}

/// Makes the title bar part of the window: transparent, no title text, content runs underneath it.
struct WindowChrome: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func viewDidMoveToWindow() {
            guard let w = window else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
        }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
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
        .glass(16)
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
            .glass(16)
    }
}

struct RowDivider: View {
    var inset: CGFloat = 52
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, inset) }
}

func countryName(_ code: String) -> String {
    Locale.current.localizedString(forRegionCode: code) ?? code
}

/// Wrapping layout for the country chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > width, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}
