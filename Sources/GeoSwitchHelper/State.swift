import Foundation
import GeoSwitchCore

/// What survives restarts, crashes and reboots. Stored root-only in the support directory.
struct PersistedState: Codable {
    var config = Config()
    var blocking = false
    var precautionary = false
    var blockedSince: Date?
    var blockedV4: [String] = []
    var blockedV6: [String] = []
    /// Last resolved addresses, kept after unblocking so a fail-closed "block first" can use the firewall layer at once.
    var knownV4: [String] = []
    var knownV6: [String] = []
    /// Addresses that stay reachable in "block everything" mode (location checks, DNS); kept so a block can be restored offline.
    var allowV4: [String] = []
    var allowV6: [String] = []
    /// While in the future, blocking is paused (a VPN or proxy is reconnecting).
    var pausedUntil: Date?
    var pfToken: String?
    var pfBootTime: Int?
    var reason = ""
    var snapshot: Snapshot?
    var lastEventID = 0

    init() {}

    enum CodingKeys: String, CodingKey {
        case config, blocking, precautionary, blockedSince, blockedV4, blockedV6, knownV4, knownV6, allowV4, allowV6, pausedUntil, pfToken, pfBootTime, reason, snapshot, lastEventID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        config = try c.decodeIfPresent(Config.self, forKey: .config) ?? Config()
        blocking = try c.decodeIfPresent(Bool.self, forKey: .blocking) ?? false
        precautionary = try c.decodeIfPresent(Bool.self, forKey: .precautionary) ?? false
        blockedSince = try c.decodeIfPresent(Date.self, forKey: .blockedSince)
        blockedV4 = try c.decodeIfPresent([String].self, forKey: .blockedV4) ?? []
        blockedV6 = try c.decodeIfPresent([String].self, forKey: .blockedV6) ?? []
        knownV4 = try c.decodeIfPresent([String].self, forKey: .knownV4) ?? []
        knownV6 = try c.decodeIfPresent([String].self, forKey: .knownV6) ?? []
        allowV4 = try c.decodeIfPresent([String].self, forKey: .allowV4) ?? []
        allowV6 = try c.decodeIfPresent([String].self, forKey: .allowV6) ?? []
        pausedUntil = try c.decodeIfPresent(Date.self, forKey: .pausedUntil)
        pfToken = try c.decodeIfPresent(String.self, forKey: .pfToken)
        pfBootTime = try c.decodeIfPresent(Int.self, forKey: .pfBootTime)
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        snapshot = try c.decodeIfPresent(Snapshot.self, forKey: .snapshot)
        lastEventID = try c.decodeIfPresent(Int.self, forKey: .lastEventID) ?? 0
    }
}

enum StateStore {
    static func load() -> PersistedState? {
        guard let data = FileManager.default.contents(atPath: GeoSwitchPaths.stateFile) else { return nil }
        guard var s = try? Coding.decoder().decode(PersistedState.self, from: data) else {
            Log.write("state.json is unreadable; starting from defaults")
            return nil
        }
        // Never trust persisted values blindly: re-validate everything that will reach hosts or pf.
        if let c = try? s.config.validated() { s.config = c } else { s.config = Config() }
        s.blockedV4 = s.blockedV4.compactMap { IPUtil.canonicalIPv4($0) }
        s.blockedV6 = s.blockedV6.compactMap { IPUtil.canonicalIPv6($0) }
        s.knownV4 = s.knownV4.compactMap { IPUtil.canonicalIPv4($0) }
        s.knownV6 = s.knownV6.compactMap { IPUtil.canonicalIPv6($0) }
        s.allowV4 = s.allowV4.compactMap { IPUtil.canonicalIPv4($0) }
        s.allowV6 = s.allowV6.compactMap { IPUtil.canonicalIPv6($0) }
        if let p = s.pausedUntil, p > Date().addingTimeInterval(Double(Config.maxPauseSeconds) + 5) { s.pausedUntil = nil }
        if let t = s.pfToken, !t.allSatisfy({ $0.isASCII && $0.isNumber }) { s.pfToken = nil }
        return s
    }

    static func save(_ s: PersistedState) {
        do {
            let e = Coding.encoder()
            e.outputFormatting = [.sortedKeys, .prettyPrinted]
            try AtomicFile.write(try e.encode(s), to: GeoSwitchPaths.stateFile, mode: 0o600)
        } catch {
            Log.write("could not save state: \(error)")
        }
    }

    static func loadEvents() -> [LogEvent] {
        guard let data = FileManager.default.contents(atPath: GeoSwitchPaths.eventsFile),
              let e = try? Coding.decoder().decode([LogEvent].self, from: data) else { return [] }
        return e
    }

    static func saveEvents(_ events: [LogEvent]) {
        if let data = try? Coding.encoder().encode(events) {
            try? AtomicFile.write(data, to: GeoSwitchPaths.eventsFile, mode: 0o600)
        }
    }
}
