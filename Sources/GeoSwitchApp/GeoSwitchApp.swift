import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--render-screenshots"), i + 1 < CommandLine.arguments.count {
            ScreenshotRenderer.run(directory: CommandLine.arguments[i + 1])
            return
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Closing the window keeps the menu bar item (and the app) alive.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Launching the app again (Finder, Spotlight) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        for w in NSApp.windows where w.title == "GeoSwitch" { w.makeKeyAndOrderFront(nil) }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
}

@main
struct GeoSwitchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            Text(model.menuBarTitle)
        }
        .menuBarExtraStyle(.menu)

        Window("GeoSwitch", id: "main") {
            MainView(model: model, topInset: 30)
                .frame(minWidth: 420, idealWidth: 440, maxWidth: 520, minHeight: 560)
        }
        .defaultSize(width: 440, height: 780)
    }
}
