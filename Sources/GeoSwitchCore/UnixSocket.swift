import Foundation
#if canImport(Darwin)
import Darwin
private let sockStream = SOCK_STREAM
#else
import Glibc
private let sockStream = Int32(SOCK_STREAM.rawValue)
#endif

public enum IPCError: Error, LocalizedError, Equatable {
    case notRunning(String)
    case permissionDenied
    case timeout
    /// The peer closed the connection: it rejected our UID, or the helper is restarting.
    case closed
    case protocolError(String)
    case remote(String)

    public var errorDescription: String? {
        switch self {
        case .notRunning(let m): return m
        case .permissionDenied: return "Permission denied: this user may not talk to the helper."
        case .timeout: return "The helper did not answer in time."
        case .closed: return "The helper closed the connection (access denied, or it is restarting)."
        case .protocolError(let m): return "Protocol error: \(m)"
        case .remote(let m): return m
        }
    }
}

enum SocketIO {
    static let maxFrame = 4 * 1024 * 1024

    static func makeAddr(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let cap = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < cap else { throw IPCError.protocolError("socket path too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        #if canImport(Darwin)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        return addr
    }

    static func setTimeout(_ fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        #if canImport(Darwin)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    static func readExactly(_ fd: Int32, _ count: Int) throws -> Data? {
        var out = Data(capacity: count)
        var buf = [UInt8](repeating: 0, count: min(count, 64 * 1024))
        while out.count < count {
            let want = min(buf.count, count - out.count)
            let n = read(fd, &buf, want)
            if n == 0 { return nil } // EOF
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { throw IPCError.timeout }
                if errno == ECONNRESET { throw IPCError.closed }
                throw IPCError.protocolError("read failed (errno \(errno))")
            }
            out.append(buf, count: n)
        }
        return out
    }

    static func writeAll(_ fd: Int32, _ data: Data) throws {
        var sent = 0
        let bytes = [UInt8](data)
        while sent < bytes.count {
            #if canImport(Darwin)
            let n = write(fd, Array(bytes[sent...]), bytes.count - sent)
            #else
            let n = send(fd, Array(bytes[sent...]), bytes.count - sent, Int32(MSG_NOSIGNAL))
            #endif
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { throw IPCError.timeout }
                if errno == EPIPE || errno == ECONNRESET { throw IPCError.closed }
                throw IPCError.protocolError("write failed (errno \(errno))")
            }
            sent += n
        }
    }

    /// Reads one length-prefixed frame. Returns nil on clean EOF before any byte.
    static func readFrame(_ fd: Int32) throws -> Data? {
        guard let head = try readExactly(fd, 4) else { return nil }
        let len = head.reduce(0) { ($0 << 8) | Int($1) }
        guard len > 0, len <= maxFrame else { throw IPCError.protocolError("bad frame length \(len)") }
        guard let body = try readExactly(fd, len) else { throw IPCError.protocolError("truncated frame") }
        return body
    }

    static func writeFrame(_ fd: Int32, _ payload: Data) throws {
        guard payload.count <= maxFrame else { throw IPCError.protocolError("frame too large") }
        var head = Data()
        let n = UInt32(payload.count)
        head.append(contentsOf: [UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
        try writeAll(fd, head + payload)
    }

    static func peerUID(_ fd: Int32) -> uid_t? {
        #if canImport(Darwin)
        var uid: uid_t = 0, gid: gid_t = 0
        return getpeereid(fd, &uid, &gid) == 0 ? uid : nil
        #else
        // glibc hides `struct ucred` unless _GNU_SOURCE is set, so mirror its layout.
        struct LinuxUcred { var pid: Int32 = 0; var uid: UInt32 = 0; var gid: UInt32 = 0 }
        var cred = LinuxUcred()
        var len = socklen_t(MemoryLayout<LinuxUcred>.size)
        return getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &len) == 0 ? uid_t(cred.uid) : nil
        #endif
    }
}

/// Length-prefixed request/response server on a Unix domain socket.
/// Access control is two-layered: the socket file is owned by the allowed user with mode 0600,
/// and every accepted connection's peer UID is checked again against `allowedUIDs`.
public final class UnixSocketServer {
    public typealias Handler = (_ request: Data, _ peerUID: uid_t) -> Data

    private let path: String
    private let allowedUIDs: Set<uid_t>
    private let socketOwner: uid_t?
    private let handler: Handler
    private var listenFD: Int32 = -1
    private var running = false
    private let lock = NSLock()
    private let slots = DispatchSemaphore(value: 16)
    public var onRejected: ((uid_t?) -> Void)?

    public init(path: String, allowedUIDs: Set<uid_t>, socketOwner: uid_t? = nil, handler: @escaping Handler) {
        self.path = path
        self.allowedUIDs = allowedUIDs
        self.socketOwner = socketOwner
        self.handler = handler
    }

    public func start() throws {
        signal(SIGPIPE, SIG_IGN)
        unlink(path)
        let fd = socket(AF_UNIX, sockStream, 0)
        guard fd >= 0 else { throw IPCError.protocolError("socket() failed (errno \(errno))") }
        var addr = try SocketIO.makeAddr(path)
        let oldMask = umask(0o177)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(oldMask)
        guard rc == 0 else { close(fd); throw IPCError.protocolError("bind() failed (errno \(errno))") }
        chmod(path, 0o600)
        if let owner = socketOwner, geteuid() == 0 {
            chown(path, owner, gid_t.max)
        }
        guard listen(fd, 16) == 0 else { close(fd); throw IPCError.protocolError("listen() failed (errno \(errno))") }
        lock.lock(); listenFD = fd; running = true; lock.unlock()
        let t = Thread { [weak self] in self?.acceptLoop(fd) }
        t.name = "geoswitch-ipc-accept"
        t.start()
    }

    public func stop() {
        lock.lock()
        let fd = listenFD
        running = false
        listenFD = -1
        lock.unlock()
        if fd >= 0 { shutdown(fd, Int32(SHUT_RDWR)); close(fd) }
        unlink(path)
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    private func acceptLoop(_ fd: Int32) {
        while isRunning {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                if !isRunning { return }
                usleep(50_000)
                continue
            }
            let uid = SocketIO.peerUID(client)
            guard let uid, allowedUIDs.contains(uid) else {
                onRejected?(uid)
                close(client)
                continue
            }
            slots.wait()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                defer { self?.slots.signal() }
                self?.serve(client, uid: uid)
            }
        }
    }

    private func serve(_ fd: Int32, uid: uid_t) {
        defer { close(fd) }
        SocketIO.setTimeout(fd, seconds: 10)
        while isRunning {
            do {
                guard let req = try SocketIO.readFrame(fd) else { return }
                let resp = handler(req, uid)
                try SocketIO.writeFrame(fd, resp)
            } catch {
                return
            }
        }
    }
}

public struct HelperClient {
    public let path: String
    public let timeoutSeconds: Int

    public init(path: String = GeoSwitchPaths.socketPath, timeoutSeconds: Int = 10) {
        self.path = path
        self.timeoutSeconds = timeoutSeconds
    }

    public func send(_ command: Command) throws -> Response {
        signal(SIGPIPE, SIG_IGN)
        let fd = socket(AF_UNIX, sockStream, 0)
        guard fd >= 0 else { throw IPCError.protocolError("socket() failed") }
        defer { close(fd) }
        SocketIO.setTimeout(fd, seconds: timeoutSeconds)
        var addr = try SocketIO.makeAddr(path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if rc != 0 {
            switch errno {
            case ENOENT, ECONNREFUSED: throw IPCError.notRunning("The helper is not running.")
            case EACCES, EPERM: throw IPCError.permissionDenied
            default: throw IPCError.protocolError("connect failed (errno \(errno))")
            }
        }
        let payload = try Coding.encoder().encode(Request(command: command))
        try SocketIO.writeFrame(fd, payload)
        guard let data = try SocketIO.readFrame(fd) else {
            // The server closes the connection without answering when it rejects our UID.
            throw IPCError.closed
        }
        do { return try Coding.decoder().decode(Response.self, from: data) }
        catch { throw IPCError.protocolError("undecodable response") }
    }

    /// Sends and converts `ok == false` into a thrown error.
    public func call(_ command: Command) throws -> Response {
        let r = try send(command)
        if !r.ok { throw IPCError.remote(r.error ?? "Unknown error") }
        return r
    }
}
