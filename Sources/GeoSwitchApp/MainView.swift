import SwiftUI
import GeoSwitchCore

enum PanelTab: Hashable {
    case countries, domains, options, log
}

struct MainView: View {
    @ObservedObject var model: AppModel
    @State private var tab: PanelTab
    /// Screenshots render without a scroll view so the whole panel is visible.
    var scrolling: Bool

    init(model: AppModel, tab: PanelTab = .countries, scrolling: Bool = true) {
        self.model = model
        self.scrolling = scrolling
        _tab = State(initialValue: tab)
    }

    var body: some View {
        Group {
            if scrolling { ScrollView { content } } else { content }
        }
        .background(Theme.window)
    }

    private var content: some View {
        VStack(spacing: 10) {
            HeaderBar(model: model) { tab = .options }
            if let message = model.busyMessage {
                Banner(text: message, systemImage: "hourglass", color: Theme.accent, spinner: true)
            }
            if let error = model.errorMessage {
                Banner(text: error, systemImage: "exclamationmark.triangle.fill", color: Theme.crit)
            }
            HelperBanner(model: model)
            if let proxy = model.proxyWarning {
                Banner(text: proxy, systemImage: "network.badge.shield.half.filled", color: Theme.warn)
            }
            MetricGrid(model: model)
            StatRow(model: model)
            SegmentedPills(items: [(value: PanelTab.countries, title: "Countries"), (value: PanelTab.domains, title: "Domains"),
                                   (value: PanelTab.options, title: "Options"), (value: PanelTab.log, title: "Log")],
                           selection: $tab)
                .padding(.top, 4)
            switch tab {
            case .countries: CountriesTab(model: model)
            case .domains: DomainsTab(model: model)
            case .options: OptionsTab(model: model)
            case .log: LogTab(model: model)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Header

struct HeaderBar: View {
    @ObservedObject var model: AppModel
    var openOptions: () -> Void

    private var subtitle: String {
        guard model.connection == .running, let s = model.status else { return "Helper not running" }
        let place = s.country.map(countryName)
        if s.isBlocking { return "Blocking \(s.config.domains.count) domain\(s.config.domains.count == 1 ? "" : "s")" + (place.map { " · \($0)" } ?? "") }
        return model.stateLabel + (place.map { " · \($0)" } ?? "")
    }

    private var symbol: String {
        if model.connection != .running { return "exclamationmark.shield.fill" }
        return model.isBlocking ? "lock.shield.fill" : "checkmark.shield.fill"
    }

    private var tint: Color {
        if model.connection != .running { return Theme.warn }
        return model.isBlocking ? Theme.crit : Theme.ok
    }

    var body: some View {
        HStack(spacing: 10) {
            IconTile { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint) }
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text("GeoSwitch").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text1)
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.text2).lineLimit(1)
            }
            Spacer(minLength: 8)
            if model.status?.checking == true { ProgressView().controlSize(.small) }
            IconButton(systemName: "arrow.clockwise", help: "Check now") { model.checkNow() }
                .disabled(model.connection != .running)
            IconButton(systemName: "lock.open", help: "Unblock everything") { model.unblockEverything() }
                .disabled(model.busyMessage != nil)
            IconButton(systemName: "gearshape", help: "Options", action: openOptions)
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - Metric cards

struct MetricCard: View {
    let label: String
    var badge: (text: String, color: Color)?
    let value: String
    var valueSize: CGFloat = 30
    var monospaced = false
    let caption: String
    let color: Color
    var ring: Double?

    var body: some View {
        ZStack(alignment: .bottom) {
            // A flat tinted band at the bottom, like the graph area of a monitoring tile.
            VStack(spacing: 0) {
                Rectangle().fill(color).frame(height: 1.5)
                Rectangle().fill(LinearGradient(colors: [color.opacity(0.32), color.opacity(0.10)], startPoint: .top, endPoint: .bottom))
            }
            .frame(height: 24)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    CapsLabel(label)
                    if let badge { StatusPill(text: badge.text, color: badge.color) }
                    Spacer(minLength: 0)
                    if let ring { Ring(progress: ring, color: color) }
                }
                .frame(height: 22)
                Text(value)
                    .font(monospaced ? .system(size: valueSize, weight: .semibold, design: .rounded).monospacedDigit() : .figure(valueSize))
                    .foregroundStyle(Theme.text1)
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .padding(.top, 2)
                Text(caption).font(.system(size: 11.5)).foregroundStyle(Theme.text2).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.top, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: 124)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}

struct MetricGrid: View {
    @ObservedObject var model: AppModel

    private var running: Bool { model.connection == .running }

    var body: some View {
        let s = model.status
        let blocking = model.isBlocking
        let stateColor: Color = !running ? Theme.warn : (blocking ? Theme.crit : Theme.ok)
        let answered = s?.observations.filter { $0.isSuccess }.count ?? 0
        let total = s?.observations.count ?? 0

        let badge: (text: String, color: Color)? = !running ? nil : (blocking ? (text: "Blocked", color: Theme.crit) : (text: "Allowed", color: Theme.ok))

        VStack(spacing: 8) {
            HStack(spacing: 8) {
                MetricCard(label: "Location",
                           badge: badge,
                           value: s?.country.map { "\(CountryCatalog.flag(for: $0)) \($0)" } ?? "—",
                           caption: s?.country.map(countryName) ?? "Location unknown",
                           color: stateColor)
                MetricCard(label: "IP address",
                           value: s?.ipv4 ?? "—", valueSize: 21, monospaced: true,
                           caption: s?.ipv6.map { "IPv6 " + $0 } ?? (s == nil ? "No data" : "No IPv6 address"),
                           color: Theme.accent)
            }
            HStack(spacing: 8) {
                MetricCard(label: "Protection",
                           value: !running ? "No helper" : (!(s?.config.protectionEnabled ?? false) ? "Off" : (blocking ? "Blocking" : "Watching")),
                           valueSize: 26,
                           caption: modeCaption,
                           color: stateColor,
                           ring: nextCheckProgress)
                MetricCard(label: "Detectors",
                           value: total == 0 ? "—" : "\(answered)/\(total)",
                           caption: total == 0 ? "Waiting for the first check" : (answered == total ? "All answered" : "\(total - answered) did not answer"),
                           color: Theme.violet,
                           ring: total == 0 ? 0 : Double(answered) / Double(total))
            }
        }
    }

    private var modeCaption: String {
        let c = model.config
        let n = c.countries.count
        if n == 0 { return "No countries selected" }
        return (c.mode == .blockIn ? "Block in " : "Allow only in ") + "\(n) countr\(n == 1 ? "y" : "ies")"
    }

    private var nextCheckProgress: Double? {
        guard running, let t = model.status?.lastCheck else { return nil }
        let interval = Double(max(1, model.config.intervalSeconds))
        return min(1, max(0, Date().timeIntervalSince(t) / interval))
    }
}

struct StatRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let s = model.status
        HStack(spacing: 0) {
            item("doc.text", "Hosts " + (s?.hostsActive == true ? "on" : "off"))
            Spacer(minLength: 4)
            item("flame", "Firewall " + (s?.firewallActive == true ? "\(s?.blockedAddressCount ?? 0) IPs" : "off"))
            Spacer(minLength: 4)
            item("clock", "Every \(model.config.intervalSeconds) s")
            Spacer(minLength: 4)
            lastCheck
        }
        .padding(.horizontal, 4)
    }

    private func item(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10.5)).foregroundStyle(Theme.text3)
            Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.text2).lineLimit(1)
        }
    }

    @ViewBuilder private var lastCheck: some View {
        if let t = model.status?.lastCheck {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                item("checkmark.circle", "\(Int(max(0, ctx.date.timeIntervalSince(t)))) s ago")
            }
        } else {
            item("checkmark.circle", "Not checked")
        }
    }
}

// MARK: - Banners

struct Banner: View {
    let text: String
    let systemImage: String
    let color: Color
    var spinner = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if spinner { ProgressView().controlSize(.small) } else { Image(systemName: systemImage).foregroundStyle(color) }
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.text1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(color.opacity(0.35), lineWidth: 1))
    }
}

struct HelperBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        switch model.connection {
        case .running, .unknown:
            EmptyView()
        case .notInstalled:
            Card("Install the helper", subtitle: "GeoSwitch needs a small background helper to edit /etc/hosts and the firewall. macOS asks for your administrator password once; the helper only accepts typed commands from your user account.") {
                Button("Install helper…") { model.installHelper() }
                    .buttonStyle(PillButtonStyle(kind: .prominent)).disabled(model.busyMessage != nil)
            }
        case .notRunning:
            Card("The helper is not responding", subtitle: "It is installed but not running.") {
                HStack {
                    Button("Reinstall helper…") { model.installHelper() }.buttonStyle(PillButtonStyle(kind: .prominent))
                    Button("Emergency unblock…") { model.unblockEverything() }.buttonStyle(PillButtonStyle())
                }
                .disabled(model.busyMessage != nil)
            }
        case .wrongUser:
            Card("This helper belongs to another user", subtitle: "Only the user who installed it may control it.") {
                Button("Reinstall for me…") { model.installHelper() }
                    .buttonStyle(PillButtonStyle(kind: .prominent)).disabled(model.busyMessage != nil)
            }
        case .versionMismatch(let message):
            Card("Helper update needed", subtitle: message) {
                Button("Reinstall helper…") { model.installHelper() }
                    .buttonStyle(PillButtonStyle(kind: .prominent)).disabled(model.busyMessage != nil)
            }
        }
    }
}

// MARK: - Rows

struct ListRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var monospacedTitle = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            IconTile { leading }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(monospacedTitle ? .system(size: 12.5, weight: .medium, design: .monospaced) : .system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text1).lineLimit(1)
                if let subtitle { Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.text3).lineLimit(2) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.text2)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}

// MARK: - Countries

struct CountriesTab: View {
    @ObservedObject var model: AppModel
    @State private var showPicker = false

    var body: some View {
        VStack(spacing: 8) {
            SegmentedPills(items: [(value: BlockMode.blockIn, title: "Block in selected"), (value: BlockMode.allowOnly, title: "Allow only selected")],
                           selection: Binding(get: { model.config.mode }, set: { m in model.update { $0.mode = m } }))
            if model.config.countries.isEmpty {
                EmptyNote(text: model.config.mode == .blockIn ? "No countries selected: nothing is blocked." : "No countries selected: everything is blocked everywhere.")
            } else {
                RowList {
                    ForEach(model.config.countries, id: \.self) { code in
                        ListRow(title: countryName(code), subtitle: code) {
                            Text(CountryCatalog.flag(for: code)).font(.system(size: 16))
                        } trailing: {
                            IconButton(systemName: "xmark", help: "Remove \(countryName(code))") { model.toggleCountry(code) }
                        }
                        if code != model.config.countries.last { RowDivider() }
                    }
                }
            }
            HStack {
                Button { showPicker = true } label: { Label("Add or remove countries…", systemImage: "plus") }
                    .buttonStyle(PillButtonStyle())
                    .popover(isPresented: $showPicker, arrowEdge: .bottom) { CountryPicker(model: model) }
                Spacer()
            }
        }
    }
}

struct CountryPicker: View {
    @ObservedObject var model: AppModel
    @State private var query = ""

    private var countries: [(code: String, name: String)] {
        let all = CountryCatalog.codes.map { (code: $0, name: countryName($0)) }.sorted { $0.name < $1.name }
        guard !query.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.code.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 8) {
            TextField("Search countries", text: $query).textFieldStyle(.roundedBorder)
            List(countries, id: \.code) { c in
                Button { model.toggleCountry(c.code) } label: {
                    HStack {
                        Text(CountryCatalog.flag(for: c.code))
                        Text(c.name)
                        Text(c.code).foregroundStyle(.secondary).font(.caption)
                        Spacer()
                        if model.config.countries.contains(c.code) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
        .padding(12)
        .frame(width: 340, height: 420)
    }
}

// MARK: - Domains

struct DomainsTab: View {
    @ObservedObject var model: AppModel
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("example.com", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Theme.card))
                    .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(PillButtonStyle(kind: .prominent))
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error { Text(error).font(.system(size: 11.5)).foregroundStyle(Theme.crit).frame(maxWidth: .infinity, alignment: .leading) }
            if model.config.domains.isEmpty {
                EmptyNote(text: "No domains yet. Each entry blocks the domain and www; subdomains and wildcards are not matched.")
            } else {
                RowList {
                    ForEach(model.config.domains, id: \.self) { d in
                        ListRow(title: d, monospacedTitle: true) {
                            Image(systemName: "globe").font(.system(size: 13)).foregroundStyle(Theme.text2)
                        } trailing: {
                            IconButton(systemName: "trash", help: "Remove \(d)") { model.removeDomain(d) }
                        }
                        if d != model.config.domains.last { RowDivider() }
                    }
                }
            }
        }
    }

    private func add() {
        do {
            try model.addDomain(text)
            text = ""
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Options

struct OptionRow: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text1)
                if let subtitle { Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(PillSwitchStyle())
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
}

struct OptionsTab: View {
    @ObservedObject var model: AppModel
    @State private var interval: Double = 10
    @State private var confirmUninstall = false

    var body: some View {
        VStack(spacing: 8) {
            RowList {
                OptionRow(title: "Protection", isOn: Binding(get: { model.config.protectionEnabled }, set: { v in model.update { $0.protectionEnabled = v } }))
                RowDivider(inset: 12)
                OptionRow(title: "Firewall layer",
                          subtitle: "Also blocks the resolved IP addresses (pf), not only the hosts entries.",
                          isOn: Binding(get: { model.config.firewallLayer }, set: { v in model.update { $0.firewallLayer = v } }))
                RowDivider(inset: 12)
                OptionRow(title: "Fail closed",
                          subtitle: "Block when the location is unknown, and block first after network changes or wake.",
                          isOn: Binding(get: { model.config.failClosed }, set: { v in model.update { $0.failClosed = v } }))
                RowDivider(inset: 12)
                OptionRow(title: "Notifications", isOn: Binding(get: { model.notificationsEnabled }, set: { model.setNotificationsEnabled($0) }))
                RowDivider(inset: 12)
                OptionRow(title: "Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                RowDivider(inset: 12)
                HStack(spacing: 12) {
                    Text("Check every").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text1)
                    FlatSlider(value: $interval, range: 5...300, step: 5) {
                        model.update { $0.intervalSeconds = Int(interval) }
                    }
                    Text("\(Int(interval)) s").font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.text2).frame(width: 44, alignment: .trailing)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
            }
            if model.notificationsEnabled && model.notificationAuth == .denied {
                Text("Notifications are turned off for GeoSwitch in System Settings › Notifications.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.warn).frame(maxWidth: .infinity, alignment: .leading)
            }
            Card {
                HStack(spacing: 8) {
                    Circle().fill(model.connection == .running ? Theme.ok : Theme.warn).frame(width: 8, height: 8)
                    Text(model.connection == .running ? "Helper \(model.status?.helperVersion ?? "") is running" : "Helper is not running")
                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text1)
                }
                ForEach(model.status?.warnings ?? [], id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle").font(.system(size: 11.5)).foregroundStyle(Theme.warn)
                }
                HStack(spacing: 8) {
                    Button { model.unblockEverything() } label: { Label("Unblock all", systemImage: "lock.open").lineLimit(1) }
                        .buttonStyle(PillButtonStyle())
                    if model.connection == .running {
                        Button("Reinstall helper…") { model.installHelper() }.buttonStyle(PillButtonStyle())
                    }
                    Spacer(minLength: 0)
                    Button("Uninstall…") { confirmUninstall = true }
                        .buttonStyle(PillButtonStyle(kind: .destructive))
                        .disabled(model.connection == .notInstalled)
                }
                .disabled(model.busyMessage != nil)
                Text("Unblock everything removes all blocks and turns protection off. Uninstall also removes the helper. If the app cannot reach the helper, run the recovery script (see the README).")
                    .font(.system(size: 11)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { interval = Double(model.config.intervalSeconds) }
        .onChange(of: model.config.intervalSeconds) { interval = Double($0) }
        .confirmationDialog("Uninstall GeoSwitch's helper?", isPresented: $confirmUninstall) {
            Button("Remove all blocks and uninstall", role: .destructive) { model.uninstallHelper() }
        } message: {
            Text("All blocks are removed and the helper is deleted. You will be asked for your administrator password.")
        }
    }
}

// MARK: - Log

struct LogTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 8) {
            if let obs = model.status?.observations, !obs.isEmpty {
                RowList {
                    ForEach(obs, id: \.detector) { o in
                        ListRow(title: o.detector.displayName, subtitle: o.isSuccess ? (o.ip ?? "") : (o.error ?? "failed")) {
                            Text(o.isSuccess ? CountryCatalog.flag(for: o.country) : "—").font(.system(size: 15)).foregroundStyle(Theme.text3)
                        } trailing: {
                            Text(o.isSuccess ? (o.country ?? "?") : "failed")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(o.isSuccess ? Theme.text1 : Theme.text3)
                        }
                        if o.detector != obs.last?.detector { RowDivider() }
                    }
                }
            }
            let recent = Array(model.events.suffix(40).reversed())
            if recent.isEmpty {
                EmptyNote(text: "No activity yet.")
            } else {
                RowList {
                    ForEach(recent) { e in
                        ListRow(title: e.message, subtitle: nil) {
                            Image(systemName: icon(e.kind)).font(.system(size: 12.5)).foregroundStyle(color(e.kind))
                        } trailing: {
                            Text(e.date, style: .time).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.text3)
                        }
                        if e.id != recent.last?.id { RowDivider() }
                    }
                }
            }
        }
    }

    private func icon(_ k: EventKind) -> String {
        switch k {
        case .blocked: return "lock.fill"
        case .unblocked: return "lock.open.fill"
        case .ipChanged: return "arrow.triangle.2.circlepath"
        case .countryChanged: return "globe.europe.africa.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle"
        }
    }

    private func color(_ k: EventKind) -> Color {
        switch k {
        case .blocked, .error: return Theme.crit
        case .unblocked: return Theme.ok
        case .warning: return Theme.warn
        case .ipChanged, .countryChanged: return Theme.accent
        case .info: return Theme.text2
        }
    }
}
