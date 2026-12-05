import Foundation

public struct Verdict: Equatable, Sendable {
    public var forbidden: Bool
    public var reason: String
    /// True when no detector produced a usable result.
    public var unknownLocation: Bool
    /// The observation used as "the" current IP/country.
    public var primary: Observation?
    /// True when successful detectors reported different countries.
    public var disagreement: Bool
}

public enum Policy {
    /// Detector preference when picking the displayed IP/country.
    static let primaryOrder: [DetectorID] = [.cloudflareV4, .countryIs, .ipinfo, .cloudflareV6]

    /// The observation shown as "the" current IP and country.
    public static func primaryObservation(in observations: [Observation]) -> Observation? {
        let successes = observations.filter { $0.isSuccess }
        return primaryOrder.compactMap { id in successes.first { $0.detector == id } }.first
    }

    public static func isForbidden(country: String, config: Config) -> Bool {
        let listed = config.countries.contains(country)
        switch config.mode {
        case .blockIn: return listed
        case .allowOnly: return !listed
        }
    }

    /// Decides whether the domains must be blocked. If ANY successful observation is forbidden, block.
    public static func evaluate(config: Config, observations: [Observation]) -> Verdict {
        let successes = observations.filter { $0.isSuccess }
        let primary = primaryOrder.compactMap { id in successes.first { $0.detector == id } }.first
        let countries = Set(successes.compactMap { $0.country })
        let disagreement = countries.count > 1

        func v(_ forbidden: Bool, _ reason: String, unknown: Bool = false) -> Verdict {
            Verdict(forbidden: forbidden, reason: reason, unknownLocation: unknown, primary: primary, disagreement: disagreement)
        }

        guard config.protectionEnabled else { return v(false, "Protection is turned off.", unknown: successes.isEmpty) }
        guard !config.domains.isEmpty else { return v(false, "No domains are on the list.", unknown: successes.isEmpty) }

        if successes.isEmpty {
            if config.failClosed {
                return v(true, "Location unknown (no detector answered). Blocking because fail-closed is on.", unknown: true)
            }
            return v(false, "Location unknown (no detector answered). Not blocking because fail-closed is off.", unknown: true)
        }

        // Prefer reporting the forbidden detector with the highest priority.
        let forbiddenOnes = primaryOrder.compactMap { id in
            successes.first { $0.detector == id && isForbidden(country: $0.country!, config: config) }
        }
        if let first = forbiddenOnes.first {
            let cc = first.country!
            let why: String
            switch config.mode {
            case .blockIn: why = "\(cc) is on your block list"
            case .allowOnly: why = "\(cc) is not on your allow list"
            }
            var reason = "\(first.detector.displayName) reports \(cc) (\(first.ip ?? "?")): \(why)."
            if disagreement { reason += " Detectors disagree; blocking if any result is forbidden." }
            return v(true, reason)
        }

        let cc = primary?.country ?? "?"
        var reason: String
        switch config.mode {
        case .blockIn: reason = "\(cc) is not on your block list."
        case .allowOnly: reason = "\(cc) is on your allow list."
        }
        if disagreement { reason += " Detectors disagree, but every reported country is allowed." }
        return v(false, reason)
    }
}

/// What the user sees as "the current identity" of the connection.
public struct Snapshot: Codable, Equatable, Sendable {
    public var ipv4: String?
    public var ipv6: String?
    public var country: String?
    public init(ipv4: String? = nil, ipv6: String? = nil, country: String? = nil) {
        self.ipv4 = ipv4; self.ipv6 = ipv6; self.country = country
    }

    public static func from(observations: [Observation], primary: Observation?) -> Snapshot {
        let ok = observations.filter { $0.isSuccess }
        let v4 = ok.first { $0.detector == .cloudflareV4 }?.ip
            ?? ok.compactMap { $0.ip }.first(where: { IPUtil.isIPv4($0) })
        let v6 = ok.first { $0.detector == .cloudflareV6 }?.ip
            ?? ok.compactMap { $0.ip }.first(where: { IPUtil.isIPv6($0) })
        return Snapshot(ipv4: v4, ipv6: v6, country: primary?.country)
    }
}

public enum Change: Equatable, Sendable {
    case ipv4(from: String, to: String)
    case ipv6(from: String, to: String)
    case country(from: String, to: String)
}

public enum ChangeDetector {
    /// Only fields that are known in `new` are compared, so a failed detector never looks like a change.
    public static func diff(old: Snapshot?, new: Snapshot) -> [Change] {
        guard let old else { return [] }
        var out: [Change] = []
        if let a = old.ipv4, let b = new.ipv4, a != b { out.append(.ipv4(from: a, to: b)) }
        if let a = old.ipv6, let b = new.ipv6, a != b { out.append(.ipv6(from: a, to: b)) }
        if let a = old.country, let b = new.country, a != b { out.append(.country(from: a, to: b)) }
        return out
    }

    /// Merge: keep old values for fields that are unknown in `new`.
    public static func merge(old: Snapshot?, new: Snapshot) -> Snapshot {
        Snapshot(ipv4: new.ipv4 ?? old?.ipv4, ipv6: new.ipv6 ?? old?.ipv6, country: new.country ?? old?.country)
    }
}
