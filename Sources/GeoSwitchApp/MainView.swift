import SwiftUI
import GeoSwitchCore

struct MainView: View {
    @ObservedObject var model: AppModel
    /// Screenshots render without a scroll view so the whole window is visible.
    var scrolling = true

    var body: some View {
        Group {
            if scrolling {
                ScrollView { content }
            } else {
                content
            }
        }
        .background(Theme.background)
    }

    private var content: some View {
        VStack(spacing: 14) {
            if let message = model.busyMessage {
                Banner(text: message, systemImage: "hourglass", color: .accentColor, spinner: true)
            }
            if let error = model.errorMessage {
                Banner(text: error, systemImage: "exclamationmark.triangle.fill", color: Theme.red)
            }
            HelperBanner(model: model)
            if let proxy = model.proxyWarning {
                Banner(text: proxy, systemImage: "network.badge.shield.half.filled", color: Theme.orange)
            }
            StatusCard(model: model)
            RulesCard(model: model)
            DomainsCard(model: model)
            OptionsCard(model: model)
            ActivityCard(model: model)
            FooterCard(model: model)
        }
        .padding(20)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
    }
}

struct Banner: View {
    let text: String
    let systemImage: String
    let color: Color
    var spinner = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if spinner { ProgressView().controlSize(.small) } else { Image(systemName: systemImage).foregroundStyle(color) }
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.12)))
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
            Card("Install the helper", subtitle: "GeoSwitch needs a small background helper to edit /etc/hosts and the firewall.") {
                Text("macOS will ask for your administrator password once. The helper is installed in root-owned folders and only accepts typed commands from your user account.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Install helper…") { model.installHelper() }
                    .buttonStyle(.borderedProminent).disabled(model.busyMessage != nil)
            }
        case .notRunning:
            Card("The helper is not responding", subtitle: "It is installed but not running.") {
                HStack {
                    Button("Reinstall helper…") { model.installHelper() }.disabled(model.busyMessage != nil)
                    Button("Emergency unblock…") { model.unblockEverything() }.disabled(model.busyMessage != nil)
                }
            }
        case .wrongUser:
            Card("This helper belongs to another user", subtitle: "Only the user who installed it may control it.") {
                Button("Reinstall for me…") { model.installHelper() }.disabled(model.busyMessage != nil)
            }
        case .versionMismatch(let message):
            Card("Helper update needed", subtitle: message) {
                Button("Reinstall helper…") { model.installHelper() }.disabled(model.busyMessage != nil)
            }
        }
    }
}

// MARK: - Status

struct StatusCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let s = model.status
        Card {
            HStack(alignment: .center, spacing: 16) {
                Text(CountryCatalog.flag(for: s?.country))
                    .font(.system(size: 64))
                    .frame(width: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text(s?.country.map(countryName) ?? "Location unknown")
                        .font(.title2.weight(.semibold))
                    Text(s?.ipv4 ?? "No IPv4 address")
                        .font(.system(.title3, design: .monospaced))
                        .textSelection(.enabled)
                    if let v6 = s?.ipv6 {
                        Text(v6).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
                statePill
            }
            if let reason = s?.reason, !reason.isEmpty {
                Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let obs = s?.observations, !obs.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(obs, id: \.detector) { o in
                        Text(chip(o))
                            .font(.caption)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.secondary.opacity(o.isSuccess ? 0.12 : 0.06)))
                            .foregroundStyle(o.isSuccess ? Color.primary : Color.secondary)
                            .help(o.error ?? (o.ip ?? ""))
                    }
                }
            }
            HStack {
                if let t = s?.lastCheck {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("Checked \(Int(max(0, ctx.date.timeIntervalSince(t)))) s ago")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Not checked yet").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if s?.checking == true { ProgressView().controlSize(.small) }
                Button("Check now") { model.checkNow() }
                    .disabled(model.connection != .running)
            }
        }
    }

    private func chip(_ o: Observation) -> String {
        o.isSuccess ? "\(o.detector.displayName): \(o.country ?? "?")" : "\(o.detector.displayName): \(o.error ?? "failed")"
    }

    @ViewBuilder private var statePill: some View {
        switch model.connection {
        case .running:
            if model.isBlocking {
                Pill(text: model.status?.precautionary == true ? "Blocked · verifying" : "Blocked", color: Theme.red, systemImage: "lock.fill")
            } else if model.config.protectionEnabled && !model.config.domains.isEmpty {
                Pill(text: "Not blocking", color: Theme.green, systemImage: "checkmark.shield.fill")
            } else {
                Pill(text: model.stateLabel, color: .secondary, systemImage: "pause.circle")
            }
        default:
            Pill(text: "No helper", color: Theme.orange, systemImage: "exclamationmark.triangle.fill")
        }
    }
}

// MARK: - Rules

struct RulesCard: View {
    @ObservedObject var model: AppModel
    @State private var showPicker = false

    var body: some View {
        Card("Countries", subtitle: "Domains are blocked whenever any detector reports a forbidden country.") {
            Picker("Mode", selection: Binding(get: { model.config.mode }, set: { m in model.update { $0.mode = m } })) {
                Text("Block in selected countries").tag(BlockMode.blockIn)
                Text("Allow only in selected countries").tag(BlockMode.allowOnly)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if model.config.countries.isEmpty {
                Text(model.config.mode == .blockIn ? "No countries selected: nothing is blocked." : "No countries selected: everything is blocked everywhere.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(model.config.countries, id: \.self) { code in
                        Button { model.toggleCountry(code) } label: {
                            HStack(spacing: 6) {
                                Text(CountryCatalog.flag(for: code))
                                Text(code).font(.subheadline.weight(.medium))
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(countryName(code))")
                    }
                }
            }
            Button { showPicker = true } label: { Label("Add or remove countries…", systemImage: "plus.circle") }
                .popover(isPresented: $showPicker, arrowEdge: .bottom) { CountryPicker(model: model) }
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
                        if model.config.countries.contains(c.code) { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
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

struct DomainsCard: View {
    @ObservedObject var model: AppModel
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        Card("Domains", subtitle: "Each entry blocks the domain and www. Subdomains and wildcards are not matched.") {
            HStack {
                TextField("example.com", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error { Text(error).font(.caption).foregroundStyle(Theme.red) }
            if model.config.domains.isEmpty {
                Text("No domains yet.").font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.config.domains, id: \.self) { d in
                        HStack {
                            Image(systemName: "globe").foregroundStyle(.secondary)
                            Text(d).font(.system(.body, design: .monospaced))
                            Spacer()
                            Button { model.removeDomain(d) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).help("Remove \(d)")
                        }
                        .padding(.vertical, 6)
                        if d != model.config.domains.last { Divider() }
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
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).tint(Theme.green)
        }
    }
}

struct OptionsCard: View {
    @ObservedObject var model: AppModel
    @State private var interval: Double = 10

    var body: some View {
        Card("Options") {
            OptionRow(title: "Protection", isOn: Binding(get: { model.config.protectionEnabled }, set: { v in model.update { $0.protectionEnabled = v } }))
            Divider()
            OptionRow(title: "Firewall layer (pf)",
                      subtitle: "Also blocks the resolved IP addresses, not only the hosts entries.",
                      isOn: Binding(get: { model.config.firewallLayer }, set: { v in model.update { $0.firewallLayer = v } }))
            Divider()
            OptionRow(title: "Fail closed",
                      subtitle: "Block when the location is unknown, and block first after network changes or wake.",
                      isOn: Binding(get: { model.config.failClosed }, set: { v in model.update { $0.failClosed = v } }))
            Divider()
            OptionRow(title: "Notifications", isOn: Binding(get: { model.notificationsEnabled }, set: { model.setNotificationsEnabled($0) }))
            if model.notificationsEnabled && model.notificationAuth == .denied {
                Text("Notifications are turned off for GeoSwitch in System Settings › Notifications.")
                    .font(.caption).foregroundStyle(Theme.orange)
            }
            Divider()
            OptionRow(title: "Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            Divider()
            HStack {
                Text("Check every")
                Slider(value: $interval, in: 5...300, step: 5) { editing in
                    if !editing { model.update { $0.intervalSeconds = Int(interval) } }
                }
                Text("\(Int(interval)) s").monospacedDigit().frame(width: 52, alignment: .trailing)
            }
        }
        .onAppear { interval = Double(model.config.intervalSeconds) }
        .onChange(of: model.config.intervalSeconds) { interval = Double($0) }
    }
}

// MARK: - Activity

struct ActivityCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Card("Activity") {
            if model.events.isEmpty {
                Text("Nothing yet.").font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.events.suffix(40).reversed()) { e in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: icon(e.kind)).foregroundStyle(color(e.kind)).frame(width: 18)
                            Text(e.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text(e.date, style: .time).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.vertical, 5)
                        if e.id != model.events.suffix(40).first?.id { Divider() }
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
        case .blocked, .error: return Theme.red
        case .unblocked: return Theme.green
        case .warning: return Theme.orange
        case .ipChanged, .countryChanged: return .accentColor
        case .info: return .secondary
        }
    }
}

// MARK: - Footer

struct FooterCard: View {
    @ObservedObject var model: AppModel
    @State private var confirmUninstall = false

    var body: some View {
        Card("Helper & recovery") {
            HStack(spacing: 6) {
                Circle().fill(model.connection == .running ? Theme.green : Theme.orange).frame(width: 8, height: 8)
                Text(model.connection == .running ? "Helper \(model.status?.helperVersion ?? "") is running" : "Helper is not running")
                    .font(.callout)
                Spacer()
                if let s = model.status, model.connection == .running {
                    Text("hosts \(s.hostsActive ? "on" : "off") · firewall \(s.firewallActive ? "on (\(s.blockedAddressCount))" : "off")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(model.status?.warnings ?? [], id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.orange)
            }
            HStack {
                Button { model.unblockEverything() } label: { Label("Unblock everything", systemImage: "lock.open") }
                    .disabled(model.busyMessage != nil)
                Spacer()
                if model.connection == .running {
                    Button("Reinstall helper…") { model.installHelper() }.disabled(model.busyMessage != nil)
                }
                Button("Uninstall…", role: .destructive) { confirmUninstall = true }
                    .disabled(model.busyMessage != nil || model.connection == .notInstalled)
            }
            Text("Unblock everything removes all blocks and turns protection off. Uninstall also removes the helper. If the app cannot reach the helper, run the standalone recovery script (see the README).")
                .font(.caption).foregroundStyle(.secondary)
        }
        .confirmationDialog("Uninstall GeoSwitch's helper?", isPresented: $confirmUninstall) {
            Button("Remove all blocks and uninstall", role: .destructive) { model.uninstallHelper() }
        } message: {
            Text("All blocks are removed and the helper is deleted. You will be asked for your administrator password.")
        }
    }
}
