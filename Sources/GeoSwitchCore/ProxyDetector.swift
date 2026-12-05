import Foundation

/// Interprets the dictionary from `CFNetworkCopySystemProxySettings()`.
public enum ProxyDetector {
    /// Which kinds of system proxy are switched on ("HTTP", "SOCKS", …); empty when none.
    public static func kinds(from settings: [String: Any]?) -> [String] {
        guard let s = settings else { return [] }
        func on(_ key: String) -> Bool {
            if let n = s[key] as? NSNumber { return n.intValue != 0 }
            if let i = s[key] as? Int { return i != 0 }
            return false
        }
        var kinds: [String] = []
        if on("HTTPEnable") { kinds.append("HTTP") }
        if on("HTTPSEnable") { kinds.append("HTTPS") }
        if on("SOCKSEnable") { kinds.append("SOCKS") }
        if on("ProxyAutoConfigEnable") { kinds.append("auto-config (PAC)") }
        if on("ProxyAutoDiscoveryEnable") { kinds.append("auto-discovery (WPAD)") }
        return kinds
    }

    public static func warning(from settings: [String: Any]?) -> String? {
        let k = kinds(from: settings)
        guard !k.isEmpty else { return nil }
        return "A system proxy is active (\(k.joined(separator: ", ")))."
    }
}
