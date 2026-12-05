import Foundation

/// Static description of the detectors plus parsers for their responses.
public struct DetectorSpec: Sendable {
    public let id: DetectorID
    public let url: String
    /// Minimum seconds between queries in periodic mode (rate limits). Event-driven checks ignore it.
    public let minInterval: TimeInterval
}

public enum DetectorCatalog {
    public static let all: [DetectorSpec] = [
        // IP literals pin the address family and need no DNS, so hosts/pf changes can never break them.
        DetectorSpec(id: .cloudflareV4, url: "https://1.1.1.1/cdn-cgi/trace", minInterval: 0),
        DetectorSpec(id: .cloudflareV6, url: "https://[2606:4700:4700::1111]/cdn-cgi/trace", minInterval: 0),
        DetectorSpec(id: .countryIs, url: "https://api.country.is/", minInterval: 15),
        DetectorSpec(id: .ipinfo, url: "https://ipinfo.io/json", minInterval: 120),
    ]

    /// Hostnames (not literals) the detectors contact. Their IPs are never put in the pf block list.
    public static let hostnames = ["api.country.is", "ipinfo.io"]
    /// Literal addresses of the detectors/resolvers, never blocked.
    public static let protectedAddresses: Set<String> = [
        "1.1.1.1", "1.0.0.1", "8.8.8.8", "8.8.4.4", "9.9.9.9", "149.112.112.112",
        "2606:4700:4700::1111", "2606:4700:4700::1001", "2001:4860:4860::8888", "2620:fe::fe",
    ]

    public static func spec(_ id: DetectorID) -> DetectorSpec { all.first { $0.id == id }! }
}

public enum DetectorParser {
    /// Parses `key=value` lines from Cloudflare's /cdn-cgi/trace. `loc=XX` / `T1` are "unknown".
    public static func parseCloudflareTrace(_ body: String, detector: DetectorID, expectV6: Bool, at: Date = Date()) -> Observation {
        var ip: String?
        var loc: String?
        for line in body.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq]
            let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if key == "ip" { ip = value }
            if key == "loc" { loc = value }
        }
        return build(detector: detector, ip: ip, country: loc, expectV6: expectV6, at: at)
    }

    /// Parses `{"ip": "...", "country": "XX"}` (api.country.is and ipinfo.io both use these keys).
    public static func parseJSON(_ data: Data, detector: DetectorID, at: Date = Date()) -> Observation {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return Observation(detector: detector, error: "Unexpected response", at: at)
        }
        let ip = obj["ip"] as? String
        let country = obj["country"] as? String
        return build(detector: detector, ip: ip, country: country, expectV6: nil, at: at)
    }

    static func build(detector: DetectorID, ip: String?, country: String?, expectV6: Bool?, at: Date) -> Observation {
        guard let ip else { return Observation(detector: detector, error: "No IP in response", at: at) }
        let canonical = IPUtil.canonicalIPv4(ip) ?? IPUtil.canonicalIPv6(ip)
        guard let canonical else { return Observation(detector: detector, error: "Invalid IP in response", at: at) }
        if let expectV6 {
            if expectV6 != IPUtil.isIPv6(canonical) {
                return Observation(detector: detector, ip: canonical, error: "Unexpected address family", at: at)
            }
        }
        guard let country else { return Observation(detector: detector, ip: canonical, error: "No country in response", at: at) }
        let cc = country.trimmingCharacters(in: .whitespaces).uppercased()
        guard CountryCatalog.isValid(cc) else {
            return Observation(detector: detector, ip: canonical, error: "Country unknown (\(cc))", at: at)
        }
        return Observation(detector: detector, ip: canonical, country: cc, at: at)
    }
}
