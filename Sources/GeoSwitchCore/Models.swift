import Foundation

public enum BlockMode: String, Codable, Sendable, CaseIterable {
    /// Block the domains while the public IP is in one of the selected countries.
    case blockIn
    /// Block the domains unless the public IP is in one of the selected countries.
    case allowOnly
}

public enum BlockScope: String, Codable, Sendable, CaseIterable {
    /// Block only the listed domains (hosts file plus the sites' IP addresses).
    case domains
    /// Cut all internet traffic, except this Mac's own network and GeoSwitch's location checks.
    /// The only way to stop proxies and VPNs, which look the names up somewhere else.
    case everything
}

public struct Config: Codable, Equatable, Sendable {
    public static let intervalRange = 5...300
    public static let defaultInterval = 10
    public static let maxDomains = 200

    public var protectionEnabled: Bool
    public var mode: BlockMode
    public var countries: [String]
    public var domains: [String]
    public var firewallLayer: Bool
    public var failClosed: Bool
    public var intervalSeconds: Int
    public var blockScope: BlockScope

    /// How long "pause" may last at most, in seconds (time to reconnect a VPN or switch its country).
    public static let maxPauseSeconds = 300

    /// Something to block: the listed domains, or everything.
    public var hasTargets: Bool { blockScope == .everything || !domains.isEmpty }

    public init(
        protectionEnabled: Bool = true,
        mode: BlockMode = .blockIn,
        countries: [String] = [],
        domains: [String] = [],
        firewallLayer: Bool = true,
        failClosed: Bool = true,
        intervalSeconds: Int = Config.defaultInterval,
        blockScope: BlockScope = .domains
    ) {
        self.protectionEnabled = protectionEnabled
        self.mode = mode
        self.countries = countries
        self.domains = domains
        self.firewallLayer = firewallLayer
        self.failClosed = failClosed
        self.intervalSeconds = intervalSeconds
        self.blockScope = blockScope
    }

    enum CodingKeys: String, CodingKey {
        case protectionEnabled, mode, countries, domains, firewallLayer, failClosed, intervalSeconds, blockScope
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.protectionEnabled = try c.decodeIfPresent(Bool.self, forKey: .protectionEnabled) ?? true
        self.mode = try c.decodeIfPresent(BlockMode.self, forKey: .mode) ?? .blockIn
        self.countries = try c.decodeIfPresent([String].self, forKey: .countries) ?? []
        self.domains = try c.decodeIfPresent([String].self, forKey: .domains) ?? []
        self.firewallLayer = try c.decodeIfPresent(Bool.self, forKey: .firewallLayer) ?? true
        self.failClosed = try c.decodeIfPresent(Bool.self, forKey: .failClosed) ?? true
        self.intervalSeconds = try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? Config.defaultInterval
        self.blockScope = try c.decodeIfPresent(BlockScope.self, forKey: .blockScope) ?? .domains
    }

    /// Validates and normalizes everything. Used by the helper for every config that arrives over IPC.
    public func validated() throws -> Config {
        var out = self
        guard Config.intervalRange.contains(intervalSeconds) else {
            throw ValidationError.invalid("Check interval must be between \(Config.intervalRange.lowerBound) and \(Config.intervalRange.upperBound) seconds.")
        }
        var seenCountries = Set<String>()
        var normalizedCountries: [String] = []
        for raw in countries {
            let code = try CountryCatalog.normalize(raw)
            if seenCountries.insert(code).inserted { normalizedCountries.append(code) }
        }
        out.countries = normalizedCountries.sorted()

        guard domains.count <= Config.maxDomains else {
            throw ValidationError.invalid("At most \(Config.maxDomains) domains are supported.")
        }
        var seenDomains = Set<String>()
        var normalizedDomains: [String] = []
        for raw in domains {
            let d = try DomainValidator.validate(raw)
            if seenDomains.insert(d).inserted { normalizedDomains.append(d) }
        }
        out.domains = normalizedDomains.sorted()
        return out
    }
}

public enum ValidationError: Error, Equatable, LocalizedError {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let m): return m }
    }
}

// MARK: - Detection

public enum DetectorID: String, Codable, Sendable, CaseIterable {
    case cloudflareV4
    case cloudflareV6
    case countryIs
    case ipinfo

    public var displayName: String {
        switch self {
        case .cloudflareV4: return "Cloudflare (IPv4)"
        case .cloudflareV6: return "Cloudflare (IPv6)"
        case .countryIs: return "api.country.is"
        case .ipinfo: return "ipinfo.io"
        }
    }
}

public struct Observation: Codable, Equatable, Sendable {
    public var detector: DetectorID
    public var ip: String?
    public var country: String?
    public var error: String?
    public var at: Date

    public init(detector: DetectorID, ip: String? = nil, country: String? = nil, error: String? = nil, at: Date = Date()) {
        self.detector = detector
        self.ip = ip
        self.country = country
        self.error = error
        self.at = at
    }

    /// A usable result: a valid IP and a valid two-letter country.
    public var isSuccess: Bool { ip != nil && country != nil && error == nil }
}

// MARK: - Events

public enum EventKind: String, Codable, Sendable {
    case ipChanged, countryChanged, blocked, unblocked, info, warning, error
}

public struct LogEvent: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var date: Date
    public var kind: EventKind
    public var message: String
    /// Whether the app should raise a native notification for this event.
    public var notify: Bool

    public init(id: Int, date: Date = Date(), kind: EventKind, message: String, notify: Bool = false) {
        self.id = id
        self.date = date
        self.kind = kind
        self.message = message
        self.notify = notify
    }
}

// MARK: - Status

public struct HelperStatus: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var helperVersion: String
    public var config: Config
    public var isBlocking: Bool
    /// Human readable reason for the current state ("Cloudflare (IPv4) reports RU, which is blocked.").
    public var reason: String
    public var blockedSince: Date?
    /// True when the block was applied as a precaution while the location is being verified.
    public var precautionary: Bool
    public var ipv4: String?
    public var ipv6: String?
    public var country: String?
    public var observations: [Observation]
    public var lastCheck: Date?
    public var checking: Bool
    public var hostsActive: Bool
    public var firewallActive: Bool
    public var blockedAddressCount: Int
    public var lastEventID: Int
    public var warnings: [String]
    /// While set (and in the future), blocking is paused so a VPN or proxy can reconnect; it re-checks at that time.
    public var pausedUntil: Date?

    public init(
        protocolVersion: Int = GeoSwitchPaths.protocolVersion,
        helperVersion: String,
        config: Config,
        isBlocking: Bool = false,
        reason: String = "",
        blockedSince: Date? = nil,
        precautionary: Bool = false,
        ipv4: String? = nil,
        ipv6: String? = nil,
        country: String? = nil,
        observations: [Observation] = [],
        lastCheck: Date? = nil,
        checking: Bool = false,
        hostsActive: Bool = false,
        firewallActive: Bool = false,
        blockedAddressCount: Int = 0,
        lastEventID: Int = 0,
        warnings: [String] = [],
        pausedUntil: Date? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.helperVersion = helperVersion
        self.config = config
        self.isBlocking = isBlocking
        self.reason = reason
        self.blockedSince = blockedSince
        self.precautionary = precautionary
        self.ipv4 = ipv4
        self.ipv6 = ipv6
        self.country = country
        self.observations = observations
        self.lastCheck = lastCheck
        self.checking = checking
        self.hostsActive = hostsActive
        self.firewallActive = firewallActive
        self.blockedAddressCount = blockedAddressCount
        self.lastEventID = lastEventID
        self.warnings = warnings
        self.pausedUntil = pausedUntil
    }
}
