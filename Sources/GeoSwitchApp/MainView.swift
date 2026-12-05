import SwiftUI
import GeoSwitchCore

/// One scrolling page: status first, then the two things you edit (countries, domains),
/// then Settings and Activity folded away until you want them.
struct MainView: View {
    @ObservedObject var model: AppModel
    @State private var settingsOpen: Bool
    @State private var activityOpen: Bool
    /// Screenshots render without a scroll view so the whole panel is visible.
    var scrolling: Bool
    /// Space for the window's traffic-light buttons, which sit on top of the content.
    var topInset: CGFloat

    init(model: AppModel, settingsOpen: Bool = false, activityOpen: Bool = false, scrolling: Bool = true, topInset: CGFloat = 0) {
        self.model = model
        self.scrolling = scrolling
        self.topInset = topInset
        _settingsOpen = State(initialValue: settingsOpen)
        _activityOpen = State(initialValue: activityOpen)
    }

    var body: some View {
        Group {
            if scrolling { ScrollView { content } } else { content }
        }
        .background(AmbientBackground())
        .overlay(alignment: .top) {
            if scrolling, topInset > 0 { WindowChrome().frame(height: topInset) }
        }
    }

    private var content: some View {
        VStack(spacing: 16) {
            if let message = model.busyMessage {
                Banner(text: message, systemImage: "hourglass", color: Theme.accent, spinner: true)
            }
            if let error = model.errorMessage {
                Banner(text: error, systemImage: "exclamationmark.triangle.fill", color: Theme.crit)
            }
            UpdateBanner(model: model)
            HelperBanner(model: model)
            BypassBanner(model: model)
            if !model.bypassRisk, let proxy = model.proxyWarning {
                Banner(text: proxy, systemImage: "network.badge.shield.half.filled", color: Theme.warn)
            }
            StatusCard(model: model)
            CountriesSection(model: model)
            ScopeSection(model: model)
            if !model.isStrict { DomainsSection(model: model) }
            Collapsible(title: "Settings", open: $settingsOpen) { SettingsContent(model: model) }
            Collapsible(title: "Activity", open: $activityOpen) { ActivityContent(model: model) }
        }
        .padding(16)
        .padding(.top, topInset)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Status

struct StatusCard: View {
    @ObservedObject var model: AppModel

    private var running: Bool { model.connection == .running }

    /// What to tell the user, in one place: title, explanation, colour, symbol.
    private var state: (title: String, detail: String, color: Color, symbol: String) {
        guard running, let s = model.status else {
            return ("Helper not running", "GeoSwitch can't block anything until the helper is running.", Theme.warn, "exclamationmark.triangle.fill")
        }
        if model.pausedUntil != nil {
            return ("Paused", "Blocking is lifted for a moment so your VPN or proxy can reconnect. It comes back by itself.", Theme.warn, "pause.circle.fill")
        }
        if s.isBlocking {
            let title = s.config.blockScope == .everything ? "All internet blocked" : "Blocked"
            return (s.precautionary ? "\(title) while verifying" : title, s.reason, Theme.crit, "lock.fill")
        }
        if !s.config.protectionEnabled {
            return ("Protection is off", "Nothing is blocked.", Theme.text2, "pause.circle.fill")
        }
        if !s.config.hasTargets {
            return ("Nothing to block yet", "Add a domain below to get started.", Theme.text2, "plus.circle.fill")
        }
        return ("Not blocking", s.reason, Theme.ok, "checkmark.shield.fill")
    }

    var body: some View {
        let s = model.status
        let st = state
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text(CountryCatalog.flag(for: s?.country)).font(.system(size: 46))
                VStack(alignment: .leading, spacing: 3) {
                    Text(s?.country.map(countryName) ?? "Location unknown")
                        .font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text1).lineLimit(1)
                    Text(s?.ipv4 ?? "No IPv4 address")
                        .font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.text2).textSelection(.enabled)
                    if let v6 = s?.ipv6 {
                        Text(v6).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text3)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: st.symbol).font(.system(size: 15)).foregroundStyle(st.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(st.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text1)
                    if !st.detail.isEmpty {
                        Text(st.detail).font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(st.color.opacity(0.16)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(st.color.opacity(0.28), lineWidth: 1))

            PauseRow(model: model)

            HStack {
                Text("Protection").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text1)
                Spacer()
                Toggle("Protection", isOn: Binding(get: { model.config.protectionEnabled }, set: { v in model.update { $0.protectionEnabled = v } }))
                    .labelsHidden().toggleStyle(PillSwitchStyle())
                    .disabled(!running)
            }

            HStack {
                lastCheck
                Spacer()
                if s?.checking == true { ProgressView().controlSize(.small) }
                Button("Check now") { model.checkNow() }
                    .buttonStyle(PillButtonStyle())
                    .disabled(!running)
            }
        }
        .padding(16)
        .glass(20)
    }

    @ViewBuilder private var lastCheck: some View {
        if let t = model.status?.lastCheck {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("Checked \(Int(max(0, ctx.date.timeIntervalSince(t)))) s ago")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
            }
        } else {
            Text("Not checked yet").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
        }
    }
}

// MARK: - Pause (strict mode)

/// Strict mode also cuts a VPN's own connection. Pause lifts the block for a minute so it can reconnect.
struct PauseRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if model.connection == .running, let s = model.status {
            if let until = model.pausedUntil {
                HStack(spacing: 10) {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("Blocking returns in \(max(0, Int(until.timeIntervalSince(ctx.date).rounded(.up)))) s")
                            .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Theme.text2)
                    }
                    Spacer(minLength: 0)
                    Button("Resume now") { model.endPause() }.buttonStyle(PillButtonStyle())
                }
            } else if s.isBlocking, s.config.blockScope == .everything {
                HStack(spacing: 10) {
                    Text("Need your VPN to reconnect or switch country?")
                        .font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Pause 60 s") { model.pause(seconds: 60) }.buttonStyle(PillButtonStyle(kind: .prominent))
                }
            }
        }
    }
}

/// Shown when a VPN or proxy is active but only the listed domains are blocked.
struct BypassBanner: View {
    @ObservedObject var model: AppModel

    private var who: String {
        switch (model.vpnActive, model.proxyWarning != nil) {
        case (true, true): return "A VPN and a proxy are"
        case (true, false): return "A VPN is"
        default: return "A proxy is"
        }
    }

    var body: some View {
        if model.bypassRisk {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.shield.fill").font(.system(size: 18)).foregroundStyle(Theme.warn)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(who) in use").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text1)
                        Text("Traffic sent through it can reach your listed sites without GeoSwitch ever seeing their address, so blocking by domain may not stop it. Blocking all internet does.")
                            .font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                Button("Block all internet") { model.setScope(.everything) }.buttonStyle(PillButtonStyle(kind: .prominent))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(16, tint: Theme.warn)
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(16, tint: color)
    }
}

/// Shown when GitHub has a newer release than the one installed.
struct UpdateBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let u = model.availableUpdate {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 24)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("GeoSwitch \(u.version) is available").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text1)
                        Text("You have \(model.currentVersion ?? "an older version"). Download the new one and drag it over the old app in Applications.")
                            .font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Button("Download") { model.openUpdate() }.buttonStyle(PillButtonStyle(kind: .prominent))
                    Button("Later") { model.dismissUpdate() }.buttonStyle(PillButtonStyle())
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(16, tint: Theme.accent)
        }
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

// MARK: - Countries

struct SectionBlock<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CapsLabel(title).padding(.horizontal, 4)
            content
        }
    }
}

struct CountriesSection: View {
    @ObservedObject var model: AppModel
    @State private var showPicker = false

    private var hint: String {
        switch model.config.mode {
        case .blockIn: return "Your domains are blocked while you are in one of these countries."
        case .allowOnly: return "Your domains are blocked unless you are in one of these countries."
        }
    }

    var body: some View {
        SectionBlock(title: "Countries") {
            VStack(alignment: .leading, spacing: 12) {
                SegmentedPills(items: [(value: BlockMode.blockIn, title: "Block these"), (value: BlockMode.allowOnly, title: "Allow only these")],
                               selection: Binding(get: { model.config.mode }, set: { m in model.update { $0.mode = m } }))
                Text(hint).font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                FlowLayout(spacing: 6) {
                    ForEach(model.config.countries, id: \.self) { code in
                        Button { model.toggleCountry(code) } label: {
                            HStack(spacing: 6) {
                                Text(CountryCatalog.flag(for: code))
                                Text(countryName(code)).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text1)
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.text3)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(Theme.card2))
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(countryName(code))")
                    }
                    Button { showPicker = true } label: {
                        Label(model.config.countries.isEmpty ? "Add a country" : "Add", systemImage: "plus")
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .overlay(Capsule().stroke(Theme.accent.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showPicker, arrowEdge: .bottom) { CountryPicker(model: model) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glass(16)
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

// MARK: - What to block

struct ScopeSection: View {
    @ObservedObject var model: AppModel

    private var hint: String {
        switch model.config.blockScope {
        case .domains:
            return "Only the sites you list below. A VPN or proxy that looks names up for you can carry traffic around this."
        case .everything:
            return "All internet traffic stops while the rule applies. Your own network and this Mac still work. Your VPN is cut too, so use Pause when it needs to reconnect."
        }
    }

    var body: some View {
        SectionBlock(title: "What to block") {
            VStack(alignment: .leading, spacing: 12) {
                SegmentedPills(items: [(value: BlockScope.domains, title: "Listed domains"), (value: BlockScope.everything, title: "All internet")],
                               selection: Binding(get: { model.config.blockScope }, set: { v in model.setScope(v) }))
                Text(hint).font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glass(16)
        }
    }
}

// MARK: - Domains

struct DomainsSection: View {
    @ObservedObject var model: AppModel
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        SectionBlock(title: "Domains") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("example.com", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(Theme.card2.opacity(0.6)))
                        .onSubmit(add)
                    Button("Add", action: add)
                        .buttonStyle(PillButtonStyle(kind: .prominent))
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let error { Text(error).font(.system(size: 11.5)).foregroundStyle(Theme.crit) }
                if model.config.domains.isEmpty {
                    Text("No domains yet. Each one also covers www.").font(.system(size: 12)).foregroundStyle(Theme.text2)
                } else {
                    VStack(spacing: 0) {
                        ForEach(model.config.domains, id: \.self) { d in
                            HStack {
                                Text(d).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(Theme.text1)
                                Spacer()
                                IconButton(systemName: "trash", help: "Remove \(d)") { model.removeDomain(d) }
                            }
                            .padding(.vertical, 2)
                            if d != model.config.domains.last { RowDivider(inset: 0) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glass(16)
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

// MARK: - Folding sections

struct Collapsible<Content: View>: View {
    let title: String
    @Binding var open: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack {
                    CapsLabel(title)
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text3)
                }
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content }
        }
    }
}

// MARK: - Settings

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

struct SettingsContent: View {
    @ObservedObject var model: AppModel
    @State private var interval: Double = 10
    @State private var confirmUninstall = false

    var body: some View {
        VStack(spacing: 10) {
            RowList {
                OptionRow(title: "Fail closed",
                          subtitle: "Block when the location is unknown, and block first after network changes or wake.",
                          isOn: Binding(get: { model.config.failClosed }, set: { v in model.update { $0.failClosed = v } }))
                RowDivider(inset: 12)
                OptionRow(title: "Firewall layer",
                          subtitle: "Also block the sites' IP addresses, not only the hosts entries.",
                          isOn: Binding(get: { model.config.firewallLayer }, set: { v in model.update { $0.firewallLayer = v } }))
                RowDivider(inset: 12)
                OptionRow(title: "Notifications", isOn: Binding(get: { model.notificationsEnabled }, set: { model.setNotificationsEnabled($0) }))
                RowDivider(inset: 12)
                OptionRow(title: "Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                RowDivider(inset: 12)
                OptionRow(title: "Check for updates",
                          subtitle: model.updateStatus.isEmpty ? "Asks GitHub every few hours if a newer version exists. Nothing else is sent." : model.updateStatus,
                          isOn: Binding(get: { model.updateChecksEnabled }, set: { model.updateChecksEnabled = $0 }))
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
                Text("Unblock all removes every block and turns protection off. If the app can't reach the helper, run the recovery script (see the README).")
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

// MARK: - Activity

struct ActivityContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            if let obs = model.status?.observations, !obs.isEmpty {
                RowList {
                    ForEach(obs, id: \.detector) { o in
                        HStack(spacing: 10) {
                            Text(o.detector.displayName).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text1)
                            Spacer(minLength: 8)
                            Text(o.isSuccess ? "\(CountryCatalog.flag(for: o.country)) \(o.country ?? "?") · \(o.ip ?? "")" : (o.error ?? "failed"))
                                .font(.system(size: 11.5)).foregroundStyle(o.isSuccess ? Theme.text2 : Theme.text3)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        if o.detector != obs.last?.detector { RowDivider(inset: 12) }
                    }
                }
            }
            let recent = Array(model.events.suffix(40).reversed())
            if recent.isEmpty {
                EmptyNote(text: "No activity yet.")
            } else {
                RowList {
                    ForEach(recent) { e in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: icon(e.kind)).font(.system(size: 12)).foregroundStyle(color(e.kind)).frame(width: 16)
                            Text(e.message).font(.system(size: 12)).foregroundStyle(Theme.text1).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text(e.date, style: .time).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.text3)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        if e.id != recent.last?.id { RowDivider(inset: 12) }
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

struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.text2)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .glass(16)
    }
}
