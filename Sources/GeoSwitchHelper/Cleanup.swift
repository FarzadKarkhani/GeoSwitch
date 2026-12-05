import Foundation
import GeoSwitchCore

/// `geoswitch-helper cleanup`: removes every block without needing the daemon. Used by recovery and uninstall.
enum Cleanup {
    static func run() -> Int32 {
        var failed = false
        var state = StateStore.load() ?? PersistedState()

        let hosts = HostsManager()
        do {
            if try hosts.sync(domains: []) { print("removed GeoSwitch section from /etc/hosts") }
            else { print("/etc/hosts had no GeoSwitch section") }
            HostsManager.flushDNSCache()
        } catch {
            print("could not clean /etc/hosts: \(error)")
            failed = true
        }

        let pf = PFManager()
        pf.flush()
        print("flushed pf anchor \(GeoSwitchPaths.pfAnchor)")
        if let token = state.pfToken { pf.release(token: token); print("released pf token") }

        state.blocking = false
        state.precautionary = false
        state.blockedSince = nil
        state.blockedV4 = []; state.blockedV6 = []
        state.pfToken = nil; state.pfBootTime = nil
        state.config.protectionEnabled = false
        StateStore.save(state)
        return failed ? 1 : 0
    }
}
