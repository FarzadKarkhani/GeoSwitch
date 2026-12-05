import Foundation

/// Pure text transformations for /etc/hosts. File I/O lives in the helper.
public enum HostsEditor {
    public static let begin = GeoSwitchPaths.hostsBeginMarker
    public static let end = GeoSwitchPaths.hostsEndMarker

    /// The managed block for the given (already validated) domains: IPv4 and IPv6, domain plus www.
    public static func block(for domains: [String]) -> String {
        var lines = [begin]
        for d in domains.sorted() {
            for host in DomainValidator.hostNames(for: d) {
                lines.append("0.0.0.0 \(host)")
                lines.append(":: \(host)")
            }
        }
        lines.append(end)
        return lines.joined(separator: "\n") + "\n"
    }

    /// Removes our managed section (if any), leaving every other byte of the file alone.
    public static func removingBlock(from content: String) -> String {
        var lines = content.components(separatedBy: "\n")
        // Remove every well-formed BEGIN..END section (normally just one).
        while let b = lines.firstIndex(where: { $0 == begin }) {
            if let e = lines[(b + 1)...].firstIndex(where: { $0 == end }) {
                lines.removeSubrange(b...e)
            } else {
                // Unterminated section: remove only the lines we would have generated, so nothing foreign is lost.
                var stop = b + 1
                while stop < lines.count, isGeneratedLine(lines[stop]) { stop += 1 }
                lines.removeSubrange(b..<stop)
            }
        }
        // The block we add is preceded by one blank separator line when the file does not end in a newline;
        // trim a single trailing blank line that only exists because of our section.
        return lines.joined(separator: "\n")
    }

    static func isGeneratedLine(_ line: String) -> Bool {
        line.hasPrefix("0.0.0.0 ") || line.hasPrefix(":: ")
    }

    /// Returns `content` with the managed block replaced by one for `domains`. Empty `domains` removes it.
    public static func applying(domains: [String], to content: String) -> String {
        var base = removingBlock(from: content)
        guard !domains.isEmpty else { return base }
        if !base.isEmpty, !base.hasSuffix("\n") { base += "\n" }
        return base + block(for: domains)
    }

    public static func containsBlock(_ content: String) -> Bool {
        content.components(separatedBy: "\n").contains(begin)
    }

    /// True if the content already holds exactly the managed block that `applying` would write.
    public static func isUpToDate(content: String, domains: [String]) -> Bool {
        applying(domains: domains, to: content) == content
    }
}
