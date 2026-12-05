import Foundation

/// Tells whether a VPN looks active from the list of network interfaces (the app collects the list;
/// this part is pure so it can be tested anywhere).
public enum TunnelDetector {
    public struct Interface: Equatable, Sendable {
        public var name: String
        public var isUp: Bool
        public var hasIPv4: Bool
        public init(name: String, isUp: Bool, hasIPv4: Bool) {
            self.name = name
            self.isUp = isUp
            self.hasIPv4 = hasIPv4
        }
    }

    static let prefixes = ["utun", "ppp", "ipsec", "tun", "tap", "wg"]

    /// macOS keeps several `utun` interfaces for itself (iCloud, Continuity) but those only carry IPv6 link-local
    /// addresses. A VPN gives its tunnel an IPv4 address, so "up with an IPv4 address" is the tell.
    public static func vpnActive(_ interfaces: [Interface]) -> Bool {
        interfaces.contains { i in
            i.isUp && i.hasIPv4 && prefixes.contains { i.name.hasPrefix($0) }
        }
    }
}
