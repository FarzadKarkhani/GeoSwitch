import Foundation
import SwiftUI
import ServiceManagement
import UserNotifications
import CFNetwork
import GeoSwitchCore

enum HelperConnection: Equatable {
    case unknown
    case notInstalled
    case notRunning
    case wrongUser
    case running
    case versionMismatch(String)
}

@MainActor
final class AppModel: ObservableObject {
    @Published var connection: HelperConnection = .unknown
    @Published var status: HelperStatus?
    @Published var events: [LogEvent] = []
    @Published var busyMessage: String?
    @Published var errorMessage: String?
    @Published var proxyWarning: String?
    @Published var launchAtLogin = false
    @Published var notificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: Keys.notifications) }
    }
    @Published var notificationAuth: UNAuthorizationStatus = .notDetermined

    private enum Keys {
        static let notifications = "notificationsEnabled"
        static let seenEvent = "lastSeenEventID"
    }

    private let client = HelperClient(timeoutSeconds: 8)
    private var timer: Timer?
    private var inFlight = false
    private var primed = false
    private var tick = 0
    private var lastLocalChange = Date.distantPast
    private let isDemo: Bool

    init() {
        isDemo = false
        let d = UserDefaults.standard
        notificationsEnabled = d.object(forKey: Keys.notifications) as? Bool ?? true
        Notifier.shared.setUp()
        refreshLaunchAtLogin()
        refreshNotificationAuth()
        refreshProxy()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickOnce() }
        }
        refresh()
    }

    /// Static model for screenshots and previews.
    init(demoStatus: HelperStatus, events: [LogEvent], proxyWarning: String? = nil) {
        isDemo = true
        notificationsEnabled = true
        connection = .running
        status = demoStatus
        self.events = events
        self.proxyWarning = proxyWarning
        launchAtLogin = true
    }

    // MARK: derived

    var isBlocking: Bool { status?.isBlocking ?? false }
    var config: Config { status?.config ?? Config() }

    var menuBarTitle: String {
        switch connection {
        case .notInstalled, .notRunning, .wrongUser, .versionMismatch: return "GeoSwitch ⚠︎"
        case .unknown: return "🌐 …"
        case .running: break
        }
        guard let s = status else { return "🌐 …" }
        let flag = CountryCatalog.flag(for: s.country)
        let code = s.country ?? "??"
        if s.isBlocking { return "🔒 \(flag) \(code) · Blocked" }
        if !s.config.protectionEnabled { return "\(flag) \(code) · Off" }
        return "\(flag) \(code)"
    }

    var stateLabel: String {
        guard let s = status else { return "Connecting…" }
        if s.isBlocking { return s.precautionary ? "Blocked (verifying)" : "Blocked" }
        if !s.config.protectionEnabled { return "Protection off" }
        if s.config.domains.isEmpty { return "Nothing to block" }
        return "Not blocking"
    }

    // MARK: polling

    private func tickOnce() {
        tick += 1
        refresh()
        if tick % 5 == 0 { refreshProxy() }
    }

    func refresh() {
        guard !isDemo, !inFlight else { return }
        inFlight = true
        let client = self.client
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<Response, Error> = Result { try client.call(.getStatus) }
            Task { @MainActor [weak self] in self?.handle(result) }
        }
    }

    private func handle(_ result: Result<Response, Error>) {
        inFlight = false
        switch result {
        case .success(let r):
            guard let s = r.status else { return }
            if s.protocolVersion != GeoSwitchPaths.protocolVersion {
                connection = .versionMismatch("Helper speaks protocol \(s.protocolVersion), this app needs \(GeoSwitchPaths.protocolVersion). Reinstall the helper.")
                return
            }
            connection = .running
            // A poll that raced a local edit carries the old config; ignore it so controls do not flicker back.
            if Date().timeIntervalSince(lastLocalChange) < 2, let current = status, current.config != s.config { return }
            status = s
            syncEvents(upTo: s.lastEventID)
        case .failure(let error):
            switch error as? IPCError {
            case .permissionDenied?, .closed?: connection = .wrongUser
            default: connection = HelperInstaller.helperIsInstalled ? .notRunning : .notInstalled
            }
            primed = false
        }
    }

    private func syncEvents(upTo latest: Int) {
        let defaults = UserDefaults.standard
        var seen = defaults.integer(forKey: Keys.seenEvent)
        if !primed {
            // First contact: load history for the log, but never replay old events as notifications.
            primed = true
            if latest < seen { seen = 0 }
            fetchEvents(since: 0, notifyAfter: latest) // history only
            defaults.set(latest, forKey: Keys.seenEvent)
            return
        }
        guard latest > seen else { return }
        defaults.set(latest, forKey: Keys.seenEvent)
        fetchEvents(since: seen, notifyAfter: seen)
    }

    /// Fetches events newer than `since`; those with id > `notifyAfter` may raise notifications.
    private func fetchEvents(since: Int, notifyAfter: Int) {
        let client = self.client
        DispatchQueue.global(qos: .userInitiated).async {
            let r = try? client.call(.getEvents(since: since))
            Task { @MainActor [weak self] in
                do {
                    guard let self, let new = r?.events, !new.isEmpty else { return }
                    let known = Set(self.events.map { $0.id })
                    self.events.append(contentsOf: new.filter { !known.contains($0.id) })
                    self.events.sort { $0.id < $1.id }
                    if self.events.count > 300 { self.events.removeFirst(self.events.count - 300) }
                    for e in new where e.notify && e.id > notifyAfter && self.notificationsEnabled {
                        Notifier.shared.post(title: Self.title(for: e), body: e.message)
                    }
                }
            }
        }
    }

    private static func title(for e: LogEvent) -> String {
        switch e.kind {
        case .blocked: return "GeoSwitch: blocking"
        case .unblocked: return "GeoSwitch: unblocked"
        case .countryChanged: return "GeoSwitch: country changed"
        case .ipChanged: return "GeoSwitch: IP changed"
        case .warning, .error: return "GeoSwitch: warning"
        case .info: return "GeoSwitch"
        }
    }

    // MARK: commands

    func checkNow() {
        send(.checkNow)
    }

    /// Applies a change to the helper's config. The UI updates immediately; the helper has the final say.
    func update(_ mutate: (inout Config) -> Void) {
        guard var s = status else { return }
        mutate(&s.config)
        status = s
        lastLocalChange = Date()
        send(.setConfig(s.config))
    }

    func addDomain(_ raw: String) throws {
        let d = try DomainValidator.validate(raw)
        guard !config.domains.contains(d) else { throw ValidationError.invalid("\(d) is already on the list.") }
        update { $0.domains = ($0.domains + [d]).sorted() }
    }

    func removeDomain(_ d: String) { update { $0.domains.removeAll { $0 == d } } }

    func toggleCountry(_ code: String) {
        update { c in
            if let i = c.countries.firstIndex(of: code) { c.countries.remove(at: i) } else { c.countries = (c.countries + [code]).sorted() }
        }
    }

    func unblockEverything() {
        if connection == .running {
            send(.unblockAll)
        } else {
            runAdmin("Removing all blocks…") { try HelperInstaller.emergencyRecovery() }
        }
    }

    func installHelper() { runAdmin("Installing the helper…") { try HelperInstaller.install() } }
    func uninstallHelper() { runAdmin("Uninstalling…") { try HelperInstaller.uninstall() } }

    private func send(_ command: Command) {
        guard !isDemo else { return }
        let client = self.client
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<Response, Error> = Result { try client.call(command) }
            Task { @MainActor [weak self] in
                do {
                    guard let self else { return }
                    switch result {
                    case .success(let r):
                        self.errorMessage = nil
                        if let s = r.status { self.status = s }
                    case .failure(let e):
                        self.errorMessage = e.localizedDescription
                        self.refresh()
                    }
                }
            }
        }
    }

    private func runAdmin(_ message: String, _ work: @escaping () throws -> Void) {
        guard !isDemo, busyMessage == nil else { return }
        busyMessage = message
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<Void, Error> = Result { try work() }
            Task { @MainActor [weak self] in
                do {
                    guard let self else { return }
                    self.busyMessage = nil
                    switch result {
                    case .success: self.errorMessage = nil
                    case .failure(let e):
                        if case HelperInstaller.InstallError.cancelled = e { self.errorMessage = nil } else { self.errorMessage = e.localizedDescription }
                    }
                    self.primed = false
                    self.refresh()
                }
            }
        }
    }

    // MARK: system integration

    func setNotificationsEnabled(_ on: Bool) {
        notificationsEnabled = on
        if on { Notifier.shared.requestAuthorization { [weak self] _ in Task { @MainActor in self?.refreshNotificationAuth() } } }
    }

    func refreshNotificationAuth() {
        Notifier.shared.authorizationStatus { [weak self] s in Task { @MainActor in self?.notificationAuth = s } }
    }

    func refreshLaunchAtLogin() {
        guard Notifier.isAvailable else { return }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        guard Notifier.isAvailable else { errorMessage = "Launch at login only works from the installed GeoSwitch.app."; return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            errorMessage = nil
        } catch {
            errorMessage = "Launch at login: \(error.localizedDescription)"
        }
        refreshLaunchAtLogin()
    }

    func refreshProxy() {
        let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]
        proxyWarning = ProxyDetector.warning(from: settings)
    }
}
