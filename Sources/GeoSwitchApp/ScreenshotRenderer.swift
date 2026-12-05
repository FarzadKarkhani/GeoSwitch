import SwiftUI
import AppKit
import GeoSwitchCore

/// `GeoSwitch --render-screenshots DIR` renders the real SwiftUI panel with demo data (light and dark)
/// as a three-panel hero image and exits. Used to produce the README screenshots on a CI runner; no screen access is needed.
@MainActor
enum ScreenshotRenderer {
    static func run(directory: String) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        // A regular, active app so that controls draw in their active (accent colour) state.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let allowed = AppModel(demoStatus: demoStatus(blocked: false), events: demoEvents, proxyWarning: nil)
        let vpn = AppModel(demoStatus: demoStatus(blocked: false), events: demoEvents, proxyWarning: nil, vpnActive: true)
        let strict = AppModel(demoStatus: demoStatus(blocked: true, everything: true), events: demoEvents, proxyWarning: nil, vpnActive: true)
        for dark in [false, true] {
            let hero = HeroView(dark: dark, left: vpn, middle: strict, right: allowed)
            render(hero, width: 1500, dark: dark, to: "\(directory)/hero-\(dark ? "dark" : "light").png")
        }
        NSApp.terminate(nil)
    }

    private static func render<V: View>(_ root: V, width: CGFloat, dark: Bool, to path: String) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: root.frame(width: width).environment(\.glassFlat, true))
        hosting.appearance = appearance
        let height = max(hosting.fittingSize.height, 400)
        let size = NSSize(width: width, height: height)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        defer { window.orderOut(nil) }
        hosting.frame = NSRect(origin: .zero, size: size)
        // Kept far off-screen; the app draws its own switches and sliders, so no active-window state is needed.
        window.setFrameOrigin(NSPoint(x: -30000, y: 0))
        window.makeKeyAndOrderFront(nil)
        hosting.layoutSubtreeIfNeeded()
        // Give SwiftUI a moment to lay out and load symbols.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
            print("wrote \(path)")
        }
    }

    private static func demoStatus(blocked: Bool, everything: Bool = false) -> HelperStatus {
        let cc = blocked ? "RU" : "DE"
        let ip = blocked ? "203.0.113.57" : "198.51.100.23"
        let now = Date()
        let obs = [
            Observation(detector: .cloudflareV4, ip: ip, country: cc, at: now),
            Observation(detector: .cloudflareV6, error: "Cannot connect", at: now),
            Observation(detector: .countryIs, ip: ip, country: cc, at: now),
            Observation(detector: .ipinfo, ip: ip, country: cc, at: now),
        ]
        var cfg = Config(mode: .blockIn, countries: ["CN", "IR", "RU"], domains: ["example.com", "example.org", "tracker.example.net"])
        cfg.intervalSeconds = 10
        if everything { cfg.blockScope = .everything }
        return HelperStatus(
            helperVersion: "1.1.0", config: cfg,
            isBlocking: blocked,
            reason: blocked ? "Cloudflare (IPv4) reports RU (203.0.113.57): RU is on your block list."
                            : "DE is not on your block list.",
            blockedSince: blocked ? now : nil,
            ipv4: ip, country: cc, observations: obs,
            lastCheck: now.addingTimeInterval(-4),
            hostsActive: blocked && !everything, firewallActive: blocked, blockedAddressCount: blocked && !everything ? 7 : 0,
            lastEventID: 4
        )
    }

    private static var demoEvents: [LogEvent] {
        let now = Date()
        return [
            LogEvent(id: 1, date: now.addingTimeInterval(-3600), kind: .info, message: "Restored the previous block after the helper started."),
            LogEvent(id: 2, date: now.addingTimeInterval(-1800), kind: .countryChanged, message: "Country changed: 🇩🇪 DE → 🇳🇱 NL (IPv4 198.51.100.23 → 192.0.2.80)", notify: true),
            LogEvent(id: 3, date: now.addingTimeInterval(-600), kind: .blocked, message: "Blocked 3 domains. Cloudflare (IPv4) reports RU: RU is on your block list.", notify: true),
            LogEvent(id: 4, date: now.addingTimeInterval(-120), kind: .unblocked, message: "Unblocked. DE is not on your block list.", notify: true),
        ]
    }
}

/// Three real panels on a soft gradient, for the README.
struct HeroView: View {
    let dark: Bool
    let left: AppModel
    let middle: AppModel
    let right: AppModel

    var body: some View {
        ZStack {
            LinearGradient(
                colors: dark ? [Color(red: 0.05, green: 0.08, blue: 0.20), Color(red: 0.16, green: 0.18, blue: 0.42), Color(red: 0.20, green: 0.14, blue: 0.38)]
                             : [Color(red: 0.80, green: 0.88, blue: 1.00), Color(red: 0.74, green: 0.90, blue: 0.93), Color(red: 0.82, green: 0.80, blue: 1.00)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(alignment: .top, spacing: 36) {
                framed(MainView(model: left, scrolling: false, topInset: 12))
                framed(MainView(model: middle, scrolling: false, topInset: 12))
                framed(MainView(model: right, settingsOpen: true, scrolling: false, topInset: 12))
            }
            .padding(.horizontal, 64).padding(.vertical, 72)
        }
    }

    private func framed<V: View>(_ v: V) -> some View {
        v.frame(width: 440)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.white.opacity(dark ? 0.22 : 0.7), lineWidth: 1))
            .shadow(color: .black.opacity(dark ? 0.5 : 0.18), radius: 28, y: 14)
    }
}
