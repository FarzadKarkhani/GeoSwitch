import Foundation
import GeoSwitchCore

// geoswitchctl: tiny command-line client for the GeoSwitch helper. It speaks the same typed
// protocol as the app, so it can do nothing the app cannot. Used for diagnostics and CI smoke tests.

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data(("geoswitchctl: " + message + "\n").utf8))
    exit(code)
}

func usage() -> Never {
    print("""
    usage: geoswitchctl [--socket PATH] <command> [options]

      ping
      status [--json]
      events [--since ID]
      check
      unblock-all
      set-config [--protection on|off] [--mode block-in|allow-only] [--countries CC,CC]
                 [--domains a.com,b.com] [--firewall on|off] [--fail-closed on|off] [--interval SECONDS]
                 [--scope domains|everything]
      pause SECONDS     lift the block for 1-300 s (0 ends a pause)
    """)
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
var socketPath = GeoSwitchPaths.socketPath
if args.first == "--socket" {
    guard args.count >= 2 else { usage() }
    socketPath = args[1]
    args.removeFirst(2)
}
guard let command = args.first else { usage() }
args.removeFirst()

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func flag(_ name: String) -> Bool { args.contains(name) }
func onOff(_ name: String) -> Bool? {
    guard let v = option(name) else { return nil }
    switch v.lowercased() {
    case "on", "true", "yes", "1": return true
    case "off", "false", "no", "0": return false
    default: fail("\(name) expects on or off")
    }
}
func list(_ name: String) -> [String]? {
    guard let v = option(name) else { return nil }
    return v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

let client = HelperClient(path: socketPath, timeoutSeconds: 15)

func printStatus(_ s: HelperStatus, json: Bool) {
    if json {
        let e = Coding.encoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        print(String(data: (try? e.encode(s)) ?? Data(), encoding: .utf8) ?? "{}")
        return
    }
    print("blocking:   \(s.isBlocking)\(s.precautionary ? " (precautionary)" : "")")
    print("reason:     \(s.reason)")
    print("ipv4:       \(s.ipv4 ?? "-")")
    print("ipv6:       \(s.ipv6 ?? "-")")
    print("country:    \(s.country ?? "-")")
    print("hosts:      \(s.hostsActive ? "active" : "inactive")")
    print("firewall:   \(s.firewallActive ? "active" : "inactive") (\(s.blockedAddressCount) addresses)")
    print("protection: \(s.config.protectionEnabled ? "on" : "off"), mode \(s.config.mode.rawValue), countries \(s.config.countries.joined(separator: ","))")
    print("domains:    \(s.config.domains.joined(separator: ","))")
    print("scope:      \(s.config.blockScope.rawValue)")
    if let p = s.pausedUntil { print("paused:     until \(ISO8601DateFormatter().string(from: p))") }
    for w in s.warnings { print("warning:    \(w)") }
}

do {
    switch command {
    case "ping":
        let r = try client.call(.ping)
        print(r.message ?? "pong")
    case "status":
        let r = try client.call(.getStatus)
        guard let s = r.status else { fail("no status in response") }
        printStatus(s, json: flag("--json"))
    case "events":
        let since = Int(option("--since") ?? "0") ?? 0
        let r = try client.call(.getEvents(since: since))
        let f = ISO8601DateFormatter()
        for e in r.events ?? [] { print("\(e.id)\t\(f.string(from: e.date))\t\(e.kind.rawValue)\t\(e.message)") }
    case "check":
        _ = try client.call(.checkNow)
        print("check requested")
    case "unblock-all":
        let r = try client.call(.unblockAll)
        print(r.message ?? "unblocked")
    case "pause":
        guard let n = args.first.flatMap({ Int($0) }) else { fail("pause expects a number of seconds") }
        let r = try client.call(.pause(seconds: n))
        print(r.message ?? "ok")
    case "set-config":
        guard let current = try client.call(.getStatus).status?.config else { fail("no status in response") }
        var c = current
        if let v = onOff("--protection") { c.protectionEnabled = v }
        if let v = onOff("--firewall") { c.firewallLayer = v }
        if let v = onOff("--fail-closed") { c.failClosed = v }
        if let v = option("--mode") {
            switch v {
            case "block-in": c.mode = .blockIn
            case "allow-only": c.mode = .allowOnly
            default: fail("--mode expects block-in or allow-only")
            }
        }
        if let v = option("--scope") {
            switch v {
            case "domains": c.blockScope = .domains
            case "everything": c.blockScope = .everything
            default: fail("--scope expects domains or everything")
            }
        }
        if let v = list("--countries") { c.countries = v }
        if let v = list("--domains") { c.domains = v }
        if let v = option("--interval") {
            guard let n = Int(v) else { fail("--interval expects a number") }
            c.intervalSeconds = n
        }
        let r = try client.call(.setConfig(c))
        if let s = r.status { printStatus(s, json: false) }
    default:
        usage()
    }
} catch {
    fail("\(error.localizedDescription)")
}
