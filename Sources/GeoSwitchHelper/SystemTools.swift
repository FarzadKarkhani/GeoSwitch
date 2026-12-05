import Foundation
import Darwin
import GeoSwitchCore

struct ProcessResult {
    var status: Int32
    var output: String
    var timedOut: Bool
    var ok: Bool { status == 0 && !timedOut }
}

/// The helper never invokes a shell. The only programs it ever runs are the fixed system tools below,
/// at absolute paths, with argument lists it builds itself from validated data.
enum SystemTools {
    static let pfctl = "/sbin/pfctl"
    static let dscacheutil = "/usr/bin/dscacheutil"
    static let killall = "/usr/bin/killall"

    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 20) -> ProcessResult {
        guard SecurityCheck.isRootOwnedAndLocked(path) else {
            return ProcessResult(status: -1, output: "refusing to run \(path): not root-owned or writable by others", timedOut: false)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            return ProcessResult(status: -1, output: "failed to launch \(path): \(error)", timedOut: false)
        }
        let flag = TimeoutFlag()
        let watchdog = DispatchWorkItem {
            if p.isRunning { flag.set(); p.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        watchdog.cancel()
        let text = String(data: data, encoding: .utf8) ?? ""
        return ProcessResult(status: p.terminationStatus, output: text, timedOut: flag.value)
    }
}

final class TimeoutFlag {
    private let lock = NSLock()
    private var v = false
    func set() { lock.lock(); v = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return v }
}

enum SecurityCheck {
    /// Owned by root and not writable by group or others.
    static func isRootOwnedAndLocked(_ path: String) -> Bool {
        var st = stat()
        guard stat(path, &st) == 0 else { return false }
        return st.st_uid == 0 && (st.st_mode & 0o022) == 0
    }

    /// Checks the running binary, its directory and the support directory. Returns a problem description or nil.
    static func verifyInstallation() -> String? {
        let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
        if !isRootOwnedAndLocked(exe) { return "helper binary \(exe) is not root-owned or is writable by others" }
        let dir = (exe as NSString).deletingLastPathComponent
        if !isRootOwnedAndLocked(dir) { return "helper directory \(dir) is not root-owned or is writable by others" }

        let support = GeoSwitchPaths.supportDir
        var st = stat()
        if lstat(support, &st) != 0 {
            if mkdir(support, 0o755) != 0 { return "cannot create \(support)" }
            chown(support, 0, 0)
            chmod(support, 0o755)
        } else if (st.st_mode & S_IFMT) != S_IFDIR || !isRootOwnedAndLocked(support) {
            return "\(support) is not a root-owned directory"
        }
        return nil
    }

    static func bootTime() -> Int? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return nil }
        return Int(tv.tv_sec)
    }
}

enum Log {
    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}

/// Atomic root-only file writes (write temp in the same directory, fsync, rename).
enum AtomicFile {
    static func write(_ data: Data, to path: String, mode: mode_t = 0o600, uid: uid_t = 0, gid: gid_t = 0) throws {
        let dir = (path as NSString).deletingLastPathComponent
        let tmp = dir + "/.geoswitch-tmp-\(getpid())-\(UInt32.random(in: 0...UInt32.max))"
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw HelperError.io("cannot create \(tmp) (errno \(errno))") }
        var ok = true
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off)
                if n < 0 { if errno == EINTR { continue }; ok = false; return }
                off += n
            }
        }
        if ok { ok = fchmod(fd, mode) == 0 && fchown(fd, uid, gid) == 0 && fsync(fd) == 0 }
        close(fd)
        guard ok else { unlink(tmp); throw HelperError.io("cannot write \(tmp) (errno \(errno))") }
        guard rename(tmp, path) == 0 else {
            let e = errno
            unlink(tmp)
            throw HelperError.io("cannot replace \(path) (errno \(e))")
        }
    }
}

enum HelperError: Error, CustomStringConvertible {
    case io(String)
    case failed(String)
    var description: String {
        switch self { case .io(let m), .failed(let m): return m }
    }
}
