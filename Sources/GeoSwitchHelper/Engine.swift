import Foundation
import GeoSwitchCore

enum Trigger: Int, Comparable {
    case periodic = 0, config, manual, network, wake, startup

    static func < (a: Trigger, b: Trigger) -> Bool { a.rawValue < b.rawValue }

    /// With fail-closed on, these block first and verify afterwards.
    var blocksFirst: Bool { self == .network || self == .wake || self == .startup }
    var settleDelay: TimeInterval {
        switch self {
        case .network: return 1.5
        case .wake: return 3
        case .startup: return 0.5
        default: return 0
        }
    }
    var label: String {
        switch self {
        case .periodic: return "scheduled check"
        case .config: return "settings change"
        case .manual: return "manual check"
        case .network: return "network change"
        case .wake: return "wake from sleep"
        case .startup: return "helper start"
        }
    }
}

/// Owns the monitoring loop and every change to /etc/hosts and pf.
final class Engine {
    static let version = "1.0.0"
    private static let reresolveInterval: TimeInterval = 120
    private static let maxAddressesPerFamily = 512

    // MARK: state (guarded by `lock`)
    private let lock = NSRecursiveLock()
    private var state: PersistedState
    private var latest: [DetectorID: Observation] = [:]
    private var lastCheck: Date?
    private var checking = false
    private var events: [LogEvent]
    private var warnings: [String: String] = [:]
    private var hostsActive = false
    private var firewallActive = false
    private var lastQuery: [DetectorID: Date] = [:]
    private var lastResolve = Date.distantPast
    private var resolvedDomains: [String] = []
    private var lastRules = ""

    /// Serializes every modification of hosts/pf (monitor thread, IPC handler, cleanup).
    private let systemLock = NSLock()
    private let hosts = HostsManager()
    private let pf = PFManager()

    // MARK: trigger queue
    private let cond = NSCondition()
    private var pending: Trigger?
    private var nextDue = Date()

    init() {
        state = StateStore.load() ?? PersistedState()
        events = StateStore.loadEvents()
        state.lastEventID = max(state.lastEventID, events.last?.id ?? 0)
    }

    // MARK: lifecycle

    func start() {
        // Blocks persist across restarts and reboots: put them back before doing anything slow.
        if state.blocking { restoreBlock() }
        let t = Thread { [weak self] in self?.monitorLoop() }
        t.name = "geoswitch-monitor"
        t.start()
        requestCheck(.startup)
    }

    func requestCheck(_ trigger: Trigger) {
        cond.lock()
        if pending == nil || trigger > pending! { pending = trigger }
        cond.signal()
        cond.unlock()
    }

    private func monitorLoop() {
        var lastWake = Date()
        while true {
            cond.lock()
            while pending == nil && Date() < nextDue { cond.wait(until: nextDue) }
            var trigger = pending ?? .periodic
            pending = nil
            cond.unlock()

            // Fallback wake detection: if the timer fired far later than planned, the machine slept.
            let interval = withLock { Double(state.config.intervalSeconds) }
            if trigger == .periodic, Date().timeIntervalSince(lastWake) > interval * 3 + 10 { trigger = .wake }
            runCycle(trigger)
            lastWake = Date()
        }
    }

    // MARK: IPC-facing API

    func status() -> HelperStatus {
        withLock {
            let obs = DetectorID.allCases.compactMap { latest[$0] }
            let primary = Policy.primaryObservation(in: obs)
            let snap = Snapshot.from(observations: obs, primary: primary)
            return HelperStatus(
                helperVersion: Engine.version,
                config: state.config,
                isBlocking: state.blocking,
                reason: state.reason,
                blockedSince: state.blockedSince,
                precautionary: state.precautionary,
                ipv4: snap.ipv4, ipv6: snap.ipv6, country: snap.country,
                observations: obs,
                lastCheck: lastCheck,
                checking: checking,
                hostsActive: hostsActive,
                firewallActive: firewallActive,
                blockedAddressCount: state.blockedV4.count + state.blockedV6.count,
                lastEventID: state.lastEventID,
                warnings: warnings.keys.sorted().compactMap { warnings[$0] }
            )
        }
    }

    func events(since id: Int) -> [LogEvent] { withLock { events.filter { $0.id > id } } }

    func setConfig(_ requested: Config) throws {
        let c = try requested.validated()
        var needsRelease = false
        var blocking = false
        withLock {
            state.config = c
            needsRelease = !c.protectionEnabled || c.domains.isEmpty
            blocking = state.blocking
            persist()
            addEvent(.info, "Settings updated.")
        }
        if needsRelease && blocking {
            releaseBlock(reason: c.protectionEnabled ? "No domains are on the list." : "Protection is turned off.", notify: false)
        } else if blocking {
            DispatchQueue.global().async { [self] in reapplyCurrent() }
        }
        requestCheck(.config)
    }

    func unblockAll() {
        withLock {
            state.config.protectionEnabled = false
            persist()
        }
        releaseBlock(reason: "Unblocked manually. Protection is off.", notify: false, force: true)
        withLock { addEvent(.info, "Everything unblocked by you. Protection is turned off.") }
        requestCheck(.config)
    }

    // MARK: cycle

    private func runCycle(_ trigger: Trigger) {
        withLock { checking = true }
        defer { withLock { checking = false } }

        let cfg0 = withLock { state.config }
        let canBlock = cfg0.protectionEnabled && !cfg0.domains.isEmpty
        if trigger.blocksFirst && cfg0.failClosed && canBlock { precautionBlock(trigger: trigger) }
        if trigger.settleDelay > 0 { Thread.sleep(forTimeInterval: trigger.settleDelay) }

        let fresh = detect(trigger: trigger)
        let cfg = withLock { state.config }
        let verdict = Policy.evaluate(config: cfg, observations: fresh)

        withLock {
            for o in fresh { latest[o.detector] = o }
            lastCheck = Date()
            recordChanges(fresh: fresh, primary: verdict.primary)
            if verdict.disagreement { warnings["disagree"] = "Detectors report different countries." } else { warnings["disagree"] = nil }
        }

        if verdict.forbidden {
            applyBlock(reason: verdict.reason, trigger: trigger)
        } else {
            releaseBlock(reason: verdict.reason, notify: true)
        }

        let interval = withLock { Double(state.config.intervalSeconds) }
        let retry = verdict.unknownLocation && cfg.protectionEnabled
        cond.lock()
        nextDue = Date().addingTimeInterval(retry ? min(interval, 3) : interval)
        cond.unlock()
    }

    private func detect(trigger: Trigger) -> [Observation] {
        let now = Date()
        let due = DetectorCatalog.all.filter { spec in
            trigger != .periodic || now.timeIntervalSince(withLock { lastQuery[spec.id] } ?? .distantPast) >= spec.minInterval
        }
        var results = query(due)
        let skipped = DetectorCatalog.all.filter { s in !due.contains { $0.id == s.id } }
        if !skipped.isEmpty,
           let v4 = results.first(where: { $0.detector == .cloudflareV4 && $0.isSuccess })?.ip,
           let old = withLock({ state.snapshot?.ipv4 }), v4 != old {
            results += query(skipped) // the address changed: cross-check with every detector right away
        }
        return results
    }

    private func query(_ specs: [DetectorSpec]) -> [Observation] {
        let group = DispatchGroup()
        let l = NSLock()
        var out: [Observation] = []
        for spec in specs {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let o = Detector.fetch(spec)
                l.lock(); out.append(o); l.unlock()
                group.leave()
            }
        }
        group.wait()
        let now = Date()
        withLock { for s in specs { lastQuery[s.id] = now } }
        return DetectorID.allCases.compactMap { id in out.first { $0.detector == id } }
    }

    /// Must be called with `lock` held.
    private func recordChanges(fresh: [Observation], primary: Observation?) {
        let new = Snapshot.from(observations: fresh, primary: primary)
        let changes = ChangeDetector.diff(old: state.snapshot, new: new)
        if !changes.isEmpty {
            var ipText: [String] = []
            var countryText: String?
            for c in changes {
                switch c {
                case .ipv4(let a, let b): ipText.append("IPv4 \(a) → \(b)")
                case .ipv6(let a, let b): ipText.append("IPv6 \(a) → \(b)")
                case .country(let a, let b): countryText = "\(CountryCatalog.flag(for: a)) \(a) → \(CountryCatalog.flag(for: b)) \(b)"
                }
            }
            if let countryText {
                addEvent(.countryChanged, "Country changed: \(countryText)" + (ipText.isEmpty ? "" : " (\(ipText.joined(separator: ", ")))"), notify: true)
            } else {
                addEvent(.ipChanged, "IP address changed: \(ipText.joined(separator: ", "))", notify: true)
            }
        }
        let merged = ChangeDetector.merge(old: state.snapshot, new: new)
        if merged != state.snapshot { state.snapshot = merged; persist() }
    }

    // MARK: blocking

    /// Fail-closed fast path: hosts + previously known addresses, no network access needed.
    private func precautionBlock(trigger: Trigger) {
        systemLock.lock(); defer { systemLock.unlock() }
        let (cfg, already) = withLock { (state.config, state.blocking) }
        guard !already else { return }
        syncHosts(domains: cfg.domains)
        if cfg.firewallLayer {
            let known = withLock { (state.blockedV4.isEmpty && state.blockedV6.isEmpty) ? (state.knownV4, state.knownV6) : (state.blockedV4, state.blockedV6) }
            withLock { state.blockedV4 = known.0; state.blockedV6 = known.1 }
            syncFirewall(v4: known.0, v6: known.1, previous: ([], []))
        }
        withLock {
            state.blocking = true
            state.precautionary = true
            state.blockedSince = Date()
            state.reason = "Blocked as a precaution after a \(trigger.label) while the location is verified."
            persist()
            addEvent(.info, "Precautionary block (fail-closed): verifying location after \(trigger.label).")
        }
    }

    private func applyBlock(reason: String, trigger: Trigger) {
        systemLock.lock(); defer { systemLock.unlock() }
        let (cfg, wasBlocking, wasPrecaution) = withLock { (state.config, state.blocking, state.precautionary) }
        guard cfg.protectionEnabled, !cfg.domains.isEmpty else { return }

        syncHosts(domains: cfg.domains)
        if cfg.firewallLayer {
            let needResolve = !wasBlocking || wasPrecaution
                || Date().timeIntervalSince(lastResolve) > Engine.reresolveInterval
                || resolvedDomains != cfg.domains
            let previous = withLock { (state.blockedV4, state.blockedV6) }
            var v4 = previous.0, v6 = previous.1
            if needResolve {
                let r = DNSResolver.resolve(domains: cfg.domains)
                let protected = DetectorCatalog.protectedAddresses.union(protectedDetectorHostAddresses())
                let f = PFRuleBuilder.filter(Array(r.addresses), protected: protected)
                if f.v4.isEmpty && f.v6.isEmpty {
                    withLock { warnings["resolve"] = "Could not resolve any addresses for the firewall layer; hosts entries only." }
                } else {
                    withLock { warnings["resolve"] = nil }
                    // Union with earlier results: CDNs rotate addresses, and a stale-but-listed address costs nothing.
                    v4 = Array(Set(v4).union(f.v4)); v6 = Array(Set(v6).union(f.v6))
                    if v4.count > Engine.maxAddressesPerFamily { v4 = f.v4 }
                    if v6.count > Engine.maxAddressesPerFamily { v6 = f.v6 }
                    v4.sort(); v6.sort()
                }
                lastResolve = Date()
                resolvedDomains = cfg.domains
            }
            withLock { state.blockedV4 = v4; state.blockedV6 = v6; state.knownV4 = v4; state.knownV6 = v6 }
            syncFirewall(v4: v4, v6: v6, previous: previous)
        } else {
            releaseFirewall()
        }

        withLock {
            state.blocking = true
            state.precautionary = false
            if !wasBlocking || wasPrecaution { state.blockedSince = state.blockedSince ?? Date() }
            if !wasBlocking || state.reason != reason { state.reason = reason }
            persist()
            if !wasBlocking || wasPrecaution {
                addEvent(.blocked, "Blocked \(cfg.domains.count) domain\(cfg.domains.count == 1 ? "" : "s"). \(reason)", notify: true)
            }
        }
    }

    /// Re-applies the current block after a settings change, without waiting for the next check.
    private func reapplyCurrent() {
        let (blocking, reason) = withLock { (state.blocking, state.reason) }
        guard blocking else { return }
        applyBlock(reason: reason, trigger: .config)
    }

    private func releaseBlock(reason: String, notify: Bool, force: Bool = false) {
        systemLock.lock(); defer { systemLock.unlock() }
        let (wasBlocking, wasPrecaution, hadToken, fwActive) = withLock { (state.blocking, state.precautionary, state.pfToken != nil, firewallActive) }
        // Even when nothing should be blocked, make sure no stale section or rule survived (crash, manual edits).
        if wasBlocking || force || hosts.hasBlock() { syncHosts(domains: []) }
        if wasBlocking || force || hadToken || fwActive { releaseFirewall(force: true) }
        withLock {
            if wasBlocking {
                state.blocking = false
                state.precautionary = false
                state.blockedSince = nil
                state.blockedV4 = []; state.blockedV6 = []
                lastResolve = .distantPast
                resolvedDomains = []
                warnings["resolve"] = nil
                state.reason = reason
                persist()
                if wasPrecaution {
                    addEvent(.info, "Verified: \(reason) Precautionary block released.")
                } else {
                    addEvent(.unblocked, "Unblocked. \(reason)", notify: notify)
                }
            } else if state.reason != reason {
                state.reason = reason
                persist()
            }
        }
    }

    private func restoreBlock() {
        systemLock.lock(); defer { systemLock.unlock() }
        let (cfg, v4, v6) = withLock { (state.config, state.blockedV4, state.blockedV6) }
        guard cfg.protectionEnabled, !cfg.domains.isEmpty else { return }
        syncHosts(domains: cfg.domains)
        if cfg.firewallLayer { syncFirewall(v4: v4, v6: v6, previous: (v4, v6)) }
        withLock { addEvent(.info, "Restored the previous block after the helper started.") }
    }

    /// Addresses of the detector hostnames, so overlapping CDN IPs never cut off location detection.
    private func protectedDetectorHostAddresses() -> Set<String> {
        var s = Set<String>()
        for h in DetectorCatalog.hostnames { s.formUnion(DNSResolver.systemLookup(h)) }
        return s
    }

    // MARK: low-level helpers (call with systemLock held)

    private func syncHosts(domains: [String]) {
        do {
            let changed = try hosts.sync(domains: domains)
            if changed { HostsManager.flushDNSCache() }
            withLock { hostsActive = !domains.isEmpty; warnings["hosts"] = nil }
        } catch {
            withLock { hostsActive = false; warnings["hosts"] = "Hosts file: \(error)" }
            Log.write("hosts sync failed: \(error)")
        }
    }

    private func syncFirewall(v4: [String], v6: [String], previous: ([String], [String])) {
        if v4.isEmpty && v6.isEmpty {
            releaseFirewall()
            return
        }
        let (token, boot) = withLock { (state.pfToken, state.pfBootTime) }
        let en = pf.ensureEnabled(token: token, tokenBoot: boot)
        withLock { state.pfToken = en.token; state.pfBootTime = en.boot }
        if let err = en.error {
            withLock { warnings["pf"] = "Firewall: \(err)" }
            if en.token == nil && !pf.isEnabled() { firewallActiveSet(false); return }
        }
        let rules = PFRuleBuilder.rules(ipv4: v4, ipv6: v6)
        let present = lastRules == rules && pf.anchorHasRules()
        if !present {
            do {
                try pf.load(rules: rules)
                lastRules = rules
                let newV4 = v4.filter { !previous.0.contains($0) }
                let newV6 = v6.filter { !previous.1.contains($0) }
                if !newV4.isEmpty || !newV6.isEmpty { pf.killStates(v4: newV4, v6: newV6) }
                if en.error == nil { withLock { warnings["pf"] = nil } }
            } catch {
                withLock { warnings["pf"] = "Firewall: \(error)" }
                Log.write("pf load failed: \(error)")
                firewallActiveSet(false)
                return
            }
        }
        firewallActiveSet(true)
    }

    /// Removes our pf rules and releases our reference. Without `force` this is a no-op when nothing is active,
    /// so it can be called every cycle without spawning pfctl.
    private func releaseFirewall(force: Bool = false) {
        let active = withLock { state.pfToken != nil || firewallActive }
        guard force || active else { return }
        pf.flush()
        let token = withLock { state.pfToken }
        if let token { pf.release(token: token) }
        lastRules = ""
        withLock {
            state.pfToken = nil
            state.pfBootTime = nil
            firewallActive = false
            warnings["pf"] = nil
        }
    }

    private func firewallActiveSet(_ v: Bool) { withLock { firewallActive = v } }

    // MARK: persistence and events

    private func persist() { withLock { StateStore.save(state) } }

    private func addEvent(_ kind: EventKind, _ message: String, notify: Bool = false) {
        withLock {
            state.lastEventID += 1
            events.append(LogEvent(id: state.lastEventID, kind: kind, message: message, notify: notify))
            if events.count > 300 { events.removeFirst(events.count - 300) }
            StateStore.saveEvents(events)
            StateStore.save(state)
        }
        Log.write("[\(kind.rawValue)] \(message)")
    }

    @discardableResult
    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }
}
