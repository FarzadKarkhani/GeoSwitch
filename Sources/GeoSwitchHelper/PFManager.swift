import Foundation
import Darwin
import GeoSwitchCore

/// Drives pfctl for the single anchor `com.apple/geoswitch`. Never touches the main ruleset or other anchors,
/// and enables/releases pf through a reference token so other users of pf are left alone.
struct PFManager {
    let anchor = GeoSwitchPaths.pfAnchor

    func isEnabled() -> Bool {
        SystemTools.run(SystemTools.pfctl, ["-s", "info"]).output.contains("Status: Enabled")
    }

    struct EnableResult { var token: String?; var boot: Int?; var error: String? }

    /// Ensures pf is on. Reuses our token if it is still valid for this boot, otherwise takes a new one.
    func ensureEnabled(token: String?, tokenBoot: Int?) -> EnableResult {
        let boot = SecurityCheck.bootTime()
        if let token, tokenBoot == boot, isEnabled() { return EnableResult(token: token, boot: boot, error: nil) }
        if let token, tokenBoot == boot { release(token: token) } // stale reference from a disabled pf
        let r = SystemTools.run(SystemTools.pfctl, ["-E"])
        guard r.ok else { return EnableResult(token: nil, boot: boot, error: "pfctl -E failed: \(clip(r.output))") }
        let newToken = PFRuleBuilder.parseToken(r.output)
        if newToken == nil { return EnableResult(token: nil, boot: boot, error: "pf enabled but no token was returned") }
        return EnableResult(token: newToken, boot: boot, error: nil)
    }

    func release(token: String) {
        guard token.allSatisfy({ $0.isASCII && $0.isNumber }), !token.isEmpty else { return }
        _ = SystemTools.run(SystemTools.pfctl, ["-X", token])
    }

    func load(rules: String) throws {
        try AtomicFile.write(Data(rules.utf8), to: GeoSwitchPaths.pfRulesFile, mode: 0o600)
        let r = SystemTools.run(SystemTools.pfctl, ["-a", anchor, "-f", GeoSwitchPaths.pfRulesFile])
        guard r.ok else { throw HelperError.failed("pfctl load failed: \(clip(r.output))") }
    }

    func flush() {
        _ = SystemTools.run(SystemTools.pfctl, ["-a", anchor, "-F", "all"])
    }

    func anchorHasRules() -> Bool {
        let r = SystemTools.run(SystemTools.pfctl, ["-a", anchor, "-s", "rules"])
        return r.ok && r.output.contains("block")
    }

    /// Drops existing connections to the given addresses (pf keeps state for established flows).
    func killStates(v4: [String], v6: [String], limit: Int = 100) {
        var n = 0
        for ip in v4 where n < limit {
            guard IPUtil.canonicalIPv4(ip) != nil else { continue }
            _ = SystemTools.run(SystemTools.pfctl, ["-k", "0.0.0.0/0", "-k", ip], timeout: 10)
            n += 1
        }
        for ip in v6 where n < limit {
            guard IPUtil.canonicalIPv6(ip) != nil else { continue }
            _ = SystemTools.run(SystemTools.pfctl, ["-k", "::/0", "-k", ip], timeout: 10)
            n += 1
        }
    }

    private func clip(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 200 ? String(t.prefix(200)) + "…" : t
    }
}
