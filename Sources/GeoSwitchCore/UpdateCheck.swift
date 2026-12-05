import Foundation

/// A newer GeoSwitch release found on GitHub.
public struct AvailableUpdate: Equatable, Sendable {
    public let version: String
    public let url: URL

    public init(version: String, url: URL) {
        self.version = version
        self.url = url
    }
}

/// Pure logic for the "a new version is available" notice: compare versions and read GitHub's
/// `releases/latest` answer. The app does the network request; nothing here touches the network.
public enum UpdateCheck {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/FarzadKarkhani/GeoSwitch/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/FarzadKarkhani/GeoSwitch/releases/latest")!

    /// The release page we are willing to open for the user. Anything else in the answer is ignored.
    static let allowedHost = "github.com"
    static let allowedPathPrefix = "/FarzadKarkhani/GeoSwitch/"

    struct Version: Equatable {
        var numbers: [Int]
        var pre: String   // "" for a final release, e.g. "rc1" for a pre-release
    }

    /// "1.2.3", "v1.2.3" and "1.2.3-rc1" are accepted; anything else is not a version.
    static func parse(_ text: String) -> Version? {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        let parts = s.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let core = parts.first, !core.isEmpty else { return nil }
        let nums = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard nums.count >= 1, nums.count <= 4, !nums.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
        let pre = parts.count > 1 ? String(parts[1]) : ""
        if parts.count > 1 && pre.isEmpty { return nil }
        return Version(numbers: nums.map { $0! }, pre: pre)
    }

    /// True when `candidate` is a newer version than `current`. Unparseable input is never "newer".
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = parse(candidate), let b = parse(current) else { return false }
        let n = max(a.numbers.count, b.numbers.count)
        for i in 0..<n {
            let x = i < a.numbers.count ? a.numbers[i] : 0
            let y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x > y }
        }
        if a.pre == b.pre { return false }
        if a.pre.isEmpty { return true }    // 1.0.0 is newer than 1.0.0-rc1
        if b.pre.isEmpty { return false }
        return a.pre > b.pre
    }

    /// Reads GitHub's `releases/latest` JSON. Returns nil for drafts, pre-releases, odd tags,
    /// or a page address that is not on this project's GitHub pages.
    public static func parseLatest(_ data: Data) -> AvailableUpdate? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String,
              let page = object["html_url"] as? String,
              (object["draft"] as? Bool) != true,
              (object["prerelease"] as? Bool) != true,
              let version = parse(tag), version.pre.isEmpty,
              let url = URL(string: page),
              url.scheme == "https", url.host == allowedHost, url.path.hasPrefix(allowedPathPrefix)
        else { return nil }
        let clean = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        return AvailableUpdate(version: clean, url: url)
    }
}
