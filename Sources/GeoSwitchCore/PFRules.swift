import Foundation

public enum PFRuleBuilder {
    public static let tableV4 = "geoswitch_v4"
    public static let tableV6 = "geoswitch_v6"

    /// Builds the anchor ruleset. Every address is re-validated here, so nothing but canonical IPs reaches pfctl.
    /// Uses tables (cheap for hundreds of CDN addresses) and `return` so blocked apps fail fast instead of hanging.
    public static func rules(ipv4: [String], ipv6: [String]) -> String {
        let v4 = Array(Set(ipv4.compactMap { IPUtil.canonicalIPv4($0) }.filter(IPUtil.isBlockable))).sorted()
        let v6 = Array(Set(ipv6.compactMap { IPUtil.canonicalIPv6($0) }.filter(IPUtil.isBlockable))).sorted()
        var lines = ["# Managed by GeoSwitch. Do not edit; this anchor is rewritten automatically."]
        if !v4.isEmpty {
            lines.append("table <\(tableV4)> persist { \(v4.joined(separator: ", ")) }")
            lines.append("block return out quick inet from any to <\(tableV4)>")
        }
        if !v6.isEmpty {
            lines.append("table <\(tableV6)> persist { \(v6.joined(separator: ", ")) }")
            lines.append("block return out quick inet6 from any to <\(tableV6)>")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Filters a resolved set down to what may be blocked: valid, blockable, not a protected detector/resolver address.
    public static func filter(_ addresses: [String], protected: Set<String>) -> (v4: [String], v6: [String]) {
        var v4 = Set<String>(), v6 = Set<String>()
        let prot = Set(protected.compactMap { IPUtil.canonicalIPv4($0) ?? IPUtil.canonicalIPv6($0) })
        for a in addresses {
            if let c = IPUtil.canonicalIPv4(a), IPUtil.isBlockable(c), !prot.contains(c) { v4.insert(c) }
            else if let c = IPUtil.canonicalIPv6(a), IPUtil.isBlockable(c), !prot.contains(c) { v6.insert(c) }
        }
        return (v4.sorted(), v6.sorted())
    }

    /// Parses `Token : 12345` from `pfctl -E` output.
    public static func parseToken(_ output: String) -> String? {
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("token") else { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !value.isEmpty, value.count <= 20, value.allSatisfy({ $0.isASCII && $0.isNumber }) { return value }
        }
        return nil
    }
}
