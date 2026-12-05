import Foundation
import Darwin
import GeoSwitchCore

/// Reads and atomically rewrites /etc/hosts. Only the marked GeoSwitch section is ever touched.
struct HostsManager {
    let path: String
    let backupPath: String

    init(path: String = GeoSwitchPaths.hostsFile, backupPath: String = GeoSwitchPaths.hostsBackup) {
        self.path = path
        self.backupPath = backupPath
    }

    func read() throws -> String {
        guard let data = FileManager.default.contents(atPath: path) else { throw HelperError.io("cannot read \(path)") }
        guard let text = String(data: data, encoding: .utf8) else {
            throw HelperError.failed("\(path) is not valid UTF-8; refusing to modify it")
        }
        return text
    }

    func hasBlock() -> Bool { ((try? read()).map(HostsEditor.containsBlock)) ?? false }

    /// Makes the managed section match `domains` (empty removes it). Returns true if the file changed.
    @discardableResult
    func sync(domains: [String]) throws -> Bool {
        let current = try read()
        let updated = HostsEditor.applying(domains: domains, to: current)
        if updated == current { return false }
        try backupIfNeeded()
        try write(updated)
        return true
    }

    /// One-time copy of the pristine file, before the first change.
    func backupIfNeeded() throws {
        var st = stat()
        if lstat(backupPath, &st) == 0 { return }
        guard let data = FileManager.default.contents(atPath: path) else { throw HelperError.io("cannot read \(path) for backup") }
        try AtomicFile.write(data, to: backupPath, mode: 0o644)
    }

    func write(_ content: String) throws {
        let real = (path as NSString).resolvingSymlinksInPath
        var st = stat()
        var mode: mode_t = 0o644
        var uid: uid_t = 0
        var gid: gid_t = 0
        if stat(real, &st) == 0 { mode = st.st_mode & 0o7777; uid = st.st_uid; gid = st.st_gid }
        try AtomicFile.write(Data(content.utf8), to: real, mode: mode, uid: uid, gid: gid)
    }

    static func flushDNSCache() {
        _ = SystemTools.run(SystemTools.dscacheutil, ["-flushcache"], timeout: 10)
        _ = SystemTools.run(SystemTools.killall, ["-HUP", "mDNSResponder"], timeout: 10)
    }
}
