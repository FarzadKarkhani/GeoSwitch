import Foundation
import Network
import IOKit
import IOKit.pwr_mgt

/// Sleep/wake notifications straight from IOKit; works in a LaunchDaemon with no GUI session.
final class PowerMonitor {
    var onWake: (() -> Void)?
    var onSleep: (() -> Void)?

    // IOKit message constants (iokit_common_msg(x) == 0xe0000000 | x); written out because Swift cannot import the macros.
    private static let canSystemSleep: UInt32 = 0xe000_0270
    private static let systemWillSleep: UInt32 = 0xe000_0280
    private static let systemHasPoweredOn: UInt32 = 0xe000_0300

    private var port: IONotificationPortRef?
    private var rootPort: io_connect_t = 0
    private var notifier: io_object_t = 0

    func start(queue: DispatchQueue) {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(refcon, &port, { refcon, _, messageType, messageArgument in
            guard let refcon else { return }
            let me = Unmanaged<PowerMonitor>.fromOpaque(refcon).takeUnretainedValue()
            me.handle(messageType, messageArgument)
        }, &notifier)
        guard rootPort != 0, let port else {
            Log.write("could not register for power notifications; falling back to timer-based wake detection")
            return
        }
        IONotificationPortSetDispatchQueue(port, queue)
        Log.write("registered for sleep/wake notifications")
    }

    private func handle(_ type: UInt32, _ arg: UnsafeMutableRawPointer?) {
        switch type {
        case PowerMonitor.canSystemSleep:
            IOAllowPowerChange(rootPort, Int(bitPattern: arg))
        case PowerMonitor.systemWillSleep:
            onSleep?()
            IOAllowPowerChange(rootPort, Int(bitPattern: arg))
        case PowerMonitor.systemHasPoweredOn:
            onWake?()
        default:
            break
        }
    }
}

/// NWPathMonitor wrapper that fires only when the set of usable interfaces or reachability really changes.
final class NetworkWatcher {
    var onChange: ((String) -> Void)?
    private let monitor = NWPathMonitor()
    private var lastSignature: String?

    func start(queue: DispatchQueue) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let names = path.availableInterfaces.map { $0.name }.sorted().joined(separator: ",")
            let signature = "\(path.status)|\(names)|v4:\(path.supportsIPv4)|v6:\(path.supportsIPv6)"
            defer { self.lastSignature = signature }
            guard let last = self.lastSignature, last != signature else { return } // first callback = baseline
            self.onChange?(signature)
        }
        monitor.start(queue: queue)
    }
}
