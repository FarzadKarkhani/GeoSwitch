import SwiftUI
import AppKit
import GeoSwitchCore

/// `GeoSwitch --render-screenshots DIR` renders the real SwiftUI window with demo data (light and dark)
/// to PNG files and exits. Used to produce the README screenshots on a CI runner; no screen access is needed.
@MainActor
enum ScreenshotRenderer {
    static func run(directory: String) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        // A regular, active app so that controls draw in their active (accent colour) state.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let scenarios: [(name: String, model: AppModel)] = [
            ("allowed", AppModel(demoStatus: demoStatus(blocked: false), events: demoEvents, proxyWarning: nil)),
            ("blocked", AppModel(demoStatus: demoStatus(blocked: true), events: demoEvents, proxyWarning: nil)),
        ]
        for (name, model) in scenarios {
            for dark in [false, true] {
                render(model: model, dark: dark, to: "\(directory)/\(name)-\(dark ? "dark" : "light").png")
            }
        }
        NSApp.terminate(nil)
    }

    private static func render(model: AppModel, dark: Bool, to path: String) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let root = MainView(model: model, scrolling: false).frame(width: 720)
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = appearance
        let height = max(hosting.fittingSize.height, 600)
        let size = NSSize(width: 720, height: height)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        defer { window.orderOut(nil) }
        hosting.frame = NSRect(origin: .zero, size: size)
        // Key (and active) so controls draw with the accent colour instead of the inactive grey; kept far off-screen.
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

    private static func demoStatus(blocked: Bool) -> HelperStatus {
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
        return HelperStatus(
            helperVersion: "1.0.0", config: cfg,
            isBlocking: blocked,
            reason: blocked ? "Cloudflare (IPv4) reports RU (203.0.113.57): RU is on your block list."
                            : "DE is not on your block list.",
            blockedSince: blocked ? now : nil,
            ipv4: ip, country: cc, observations: obs,
            lastCheck: now.addingTimeInterval(-4),
            hostsActive: blocked, firewallActive: blocked, blockedAddressCount: blocked ? 7 : 0,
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
