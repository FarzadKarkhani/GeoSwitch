import SwiftUI
import AppKit
import GeoSwitchCore

struct MenuBarContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let s = model.status, model.connection == .running {
            Text("\(CountryCatalog.flag(for: s.country)) \(s.country.map(countryName) ?? "Unknown")")
            Text(s.ipv4 ?? "No IPv4 address")
            Text(model.stateLabel)
            if let t = s.lastCheck { Text("Checked \(t.formatted(date: .omitted, time: .standard))") }
        } else {
            Text("Helper not running")
        }
        if let w = model.proxyWarning { Text("⚠︎ " + w.prefix(60) + "…") }
        if let u = model.availableUpdate {
            Divider()
            Button("Update available: \(u.version) — Download") { model.openUpdate() }
        }
        Divider()
        Button("Check now") { model.checkNow() }.disabled(model.connection != .running)
        if model.connection == .running, model.isBlocking, model.isStrict, model.pausedUntil == nil {
            Button("Pause blocking for 60 s") { model.pause(seconds: 60) }
        } else if model.pausedUntil != nil {
            Button("Resume blocking now") { model.endPause() }
        }
        Toggle("Protection", isOn: Binding(get: { model.config.protectionEnabled }, set: { v in model.update { $0.protectionEnabled = v } }))
            .disabled(model.connection != .running)
        Button("Unblock everything") { model.unblockEverything() }
        Divider()
        Button("Check for Updates…") { model.checkForUpdate(manual: true) }
        Button("Open GeoSwitch") { showMainWindow(openWindow) }
        Button("Quit GeoSwitch") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

func showMainWindow(_ openWindow: OpenWindowAction) {
    openWindow(id: "main")
    NSApp.activate(ignoringOtherApps: true)
}
