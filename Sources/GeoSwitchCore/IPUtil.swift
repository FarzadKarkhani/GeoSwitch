import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum IPUtil {
    /// Returns the canonical dotted-quad form if `s` is a valid IPv4 address, else nil.
    public static func canonicalIPv4(_ s: String) -> String? {
        guard s.utf8.count <= 15, s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
        var addr = in_addr()
        guard inet_pton(AF_INET, s, &addr) == 1 else { return nil }
        return ntop(AF_INET, &addr, size: Int(INET_ADDRSTRLEN))
    }

    /// Returns the canonical compressed IPv6 text if `s` is a valid IPv6 address, else nil.
    public static func canonicalIPv6(_ s: String) -> String? {
        guard s.utf8.count <= 45, s.contains(":"),
              s.allSatisfy({ $0.isASCII && ($0.isHexDigit || $0 == ":" || $0 == ".") }) else { return nil }
        var addr = in6_addr()
        guard inet_pton(AF_INET6, s, &addr) == 1 else { return nil }
        return ntop(AF_INET6, &addr, size: Int(INET6_ADDRSTRLEN))
    }

    public static func isIPv4(_ s: String) -> Bool { canonicalIPv4(s) != nil }
    public static func isIPv6(_ s: String) -> Bool { canonicalIPv6(s) != nil }

    private static func ntop<T>(_ family: Int32, _ addr: inout T, size: Int) -> String? {
        var buf = [CChar](repeating: 0, count: size)
        let ok = withUnsafePointer(to: &addr) { p in
            inet_ntop(family, UnsafeRawPointer(p), &buf, socklen_t(size)) != nil
        }
        return ok ? String(cString: buf) : nil
    }

    /// Addresses that must never go into a block list: loopback, unspecified, link-local, private, multicast.
    /// Blocking those would break the machine rather than a remote site (and 0.0.0.0 is what hosts entries resolve to).
    public static func isBlockable(_ ip: String) -> Bool {
        if let v4 = canonicalIPv4(ip) {
            let p = v4.split(separator: ".").compactMap { Int($0) }
            guard p.count == 4 else { return false }
            if p[0] == 0 || p[0] == 127 || p[0] == 10 || p[0] >= 224 { return false }
            if p[0] == 169 && p[1] == 254 { return false }
            if p[0] == 172 && (16...31).contains(p[1]) { return false }
            if p[0] == 192 && p[1] == 168 { return false }
            if p[0] == 100 && (64...127).contains(p[1]) { return false } // CGNAT / Tailscale
            return true
        }
        if let v6 = canonicalIPv6(ip) {
            let l = v6.lowercased()
            if l == "::" || l == "::1" { return false }
            if l.hasPrefix("fe8") || l.hasPrefix("fe9") || l.hasPrefix("fea") || l.hasPrefix("feb") { return false } // link-local
            if l.hasPrefix("fc") || l.hasPrefix("fd") { return false } // unique local
            if l.hasPrefix("ff") { return false } // multicast
            if l.hasPrefix("::ffff:") { return false } // v4-mapped: handled via the v4 path
            return true
        }
        return false
    }
}
