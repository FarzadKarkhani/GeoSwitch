import Foundation
import Darwin
import GeoSwitchCore

// geoswitch-helper: root LaunchDaemon. Owns /etc/hosts, the pf anchor and the monitoring loop.
//   daemon --owner-uid N   run the daemon (what launchd does)
//   cleanup                remove every block without a running daemon (used by the recovery script)
//   version

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = CommandLine.arguments

func exitWith(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

guard arguments.count >= 2 else { exitWith("usage: geoswitch-helper daemon --owner-uid N | cleanup | version", code: 64) }

switch arguments[1] {
case "version":
    print(Engine.version)
    exit(0)

case "cleanup":
    guard geteuid() == 0 else { exitWith("cleanup must run as root", code: 77) }
    exit(Cleanup.run())

case "daemon":
    guard geteuid() == 0 else { exitWith("the helper must run as root", code: 77) }
    guard let i = arguments.firstIndex(of: "--owner-uid"), i + 1 < arguments.count,
          let owner = UInt32(arguments[i + 1]) else {
        exitWith("daemon requires --owner-uid N", code: 64)
    }
    if let problem = SecurityCheck.verifyInstallation() {
        Log.write("refusing to start: \(problem)")
        exit(78)
    }

    let engine = Engine()
    let handler = CommandHandler(engine: engine)
    let server = UnixSocketServer(
        path: GeoSwitchPaths.socketPath,
        allowedUIDs: [0, uid_t(owner)],
        socketOwner: uid_t(owner)
    ) { data, _ in handler.handle(data) }
    server.onRejected = { uid in Log.write("rejected connection from uid \(uid.map(String.init) ?? "?")") }
    do { try server.start() } catch { exitWith("cannot open control socket: \(error)", code: 71) }

    engine.start()

    let queue = DispatchQueue(label: "geoswitch.monitors")
    let power = PowerMonitor()
    power.onWake = { Log.write("system woke from sleep"); engine.requestCheck(.wake) }
    power.start(queue: queue)
    let network = NetworkWatcher()
    network.onChange = { sig in Log.write("network path changed: \(sig)"); engine.requestCheck(.network) }
    network.start(queue: queue)

    Log.write("geoswitch-helper \(Engine.version) running, owner uid \(owner)")
    dispatchMain()

default:
    exitWith("unknown command \(arguments[1])", code: 64)
}
