import Foundation

/// Strict hostname validation. Everything that can reach /etc/hosts or pf goes through here,
/// so a domain can never contain whitespace, newlines, comment characters or shell syntax.
public enum DomainValidator {
    /// Domains the app itself needs for detection. They may not be blocked, nor may their parents or children.
    public static let protectedDomains: [String] = [
        "cloudflare.com", "one.one.one.one", "ipinfo.io", "country.is", "api.country.is",
    ]

    public static let maxLength = 253

    /// Normalizes user input (pasted URLs, uppercase, `www.`, trailing dot) and validates it.
    /// Returns the registrable form without a leading `www.` (the helper adds `www.` itself).
    public static func validate(_ raw: String) throws -> String {
        let name = try normalize(raw)
        try checkSyntax(name)
        try checkNotProtected(name)
        return name
    }

    public static func normalize(_ raw: String) throws -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { throw ValidationError.invalid("Enter a domain name.") }
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        // drop path, query, fragment
        if let i = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { s = String(s[..<i]) }
        // drop credentials and port
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if let colon = s.lastIndex(of: ":"), !s.contains("]") {
            let port = s[s.index(after: colon)...]
            if !port.isEmpty, port.allSatisfy({ $0.isASCII && $0.isNumber }) { s = String(s[..<colon]) }
        }
        while s.hasSuffix(".") { s.removeLast() }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        guard !s.isEmpty else { throw ValidationError.invalid("Enter a domain name.") }
        return s
    }

    static func checkSyntax(_ name: String) throws {
        guard name.utf8.count <= maxLength else { throw ValidationError.invalid("Domain is too long.") }
        guard name.unicodeScalars.allSatisfy({ $0.isASCII }) else {
            throw ValidationError.invalid("Use the ASCII (punycode, xn--) form for international domain names.")
        }
        if name.contains("*") { throw ValidationError.invalid("Wildcards are not supported. Add each subdomain explicitly.") }
        if IPUtil.canonicalIPv4(name) != nil || IPUtil.canonicalIPv6(name) != nil || name.allSatisfy({ $0.isNumber || $0 == "." }) {
            throw ValidationError.invalid("Enter a domain name, not an IP address.")
        }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { throw ValidationError.invalid("“\(name)” needs a top-level domain, such as example.com.") }
        for label in labels {
            guard !label.isEmpty, label.utf8.count <= 63 else { throw ValidationError.invalid("“\(name)” is not a valid domain name.") }
            guard !label.hasPrefix("-"), !label.hasSuffix("-") else { throw ValidationError.invalid("Labels cannot start or end with a hyphen.") }
            for b in label.utf8 {
                let ok = (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) || b == 0x2D
                guard ok else { throw ValidationError.invalid("“\(name)” contains characters that are not allowed in a domain name.") }
            }
        }
        let tld = String(labels.last!)
        guard tld.utf8.count >= 2, (tld.allSatisfy({ $0.isLetter }) || tld.hasPrefix("xn--")) else {
            throw ValidationError.invalid("“\(name)” does not end in a valid top-level domain.")
        }
        let reservedTLDs: Set<String> = ["local", "localhost", "internal", "lan", "home", "arpa", "invalid", "test"]
        guard !reservedTLDs.contains(tld) else {
            throw ValidationError.invalid("“\(name)” is a local or reserved name and cannot be blocked.")
        }
    }

    static func checkNotProtected(_ name: String) throws {
        for p in protectedDomains {
            if name == p || name.hasSuffix("." + p) || p.hasSuffix("." + name) {
                throw ValidationError.invalid("“\(name)” is used by GeoSwitch to detect your location and cannot be blocked.")
            }
        }
    }

    /// The hostnames written to /etc/hosts for one configured domain.
    public static func hostNames(for domain: String) -> [String] { [domain, "www." + domain] }
}
