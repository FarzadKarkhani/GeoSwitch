import Foundation
import Darwin
import GeoSwitchCore

/// Resolves domains by talking to public DNS servers directly (UDP, TCP on truncation), bypassing the
/// system resolver so that our own /etc/hosts entries (0.0.0.0) never hide the real addresses.
enum DNSResolver {
    static let servers = ["1.1.1.1", "8.8.8.8", "9.9.9.9"]

    struct Result {
        var addresses: Set<String> = []
        var failedLookups = 0
        var totalLookups = 0
    }

    static func resolve(domains: [String]) -> Result {
        struct Job { let name: String; let type: DNSWire.RecordType; let server: String }
        var jobs: [Job] = []
        for d in domains {
            for host in DomainValidator.hostNames(for: d) {
                for type in [DNSWire.RecordType.a, .aaaa] {
                    for s in servers { jobs.append(Job(name: host, type: type, server: s)) }
                }
            }
        }
        let lock = NSLock()
        var result = Result()
        result.totalLookups = jobs.count
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let j = jobs[i]
            let found = query(name: j.name, type: j.type, server: j.server)
            lock.lock()
            if let found { result.addresses.formUnion(found) } else { result.failedLookups += 1 }
            lock.unlock()
        }
        if result.addresses.isEmpty {
            // Last resort: the system resolver. Entries that resolve to 0.0.0.0/:: are filtered out later.
            for d in domains {
                for host in DomainValidator.hostNames(for: d) { result.addresses.formUnion(systemLookup(host)) }
            }
        }
        return result
    }

    static func systemLookup(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var cur: UnsafeMutablePointer<addrinfo>? = first
        while let ai = cur {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ai.pointee.ai_addr, ai.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(cString: buf))
            }
            cur = ai.pointee.ai_next
        }
        return out
    }

    static func query(name: String, type: DNSWire.RecordType, server: String) -> [String]? {
        guard let (fd, ai) = openSocket(server: server, stream: false) else { return nil }
        defer { close(fd); freeaddrinfo(ai) }
        let id = UInt16.random(in: 1...UInt16.max)
        guard let q = DNSWire.buildQuery(name: name, type: type, id: id) else { return nil }
        guard connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen) == 0 else { return nil }
        let sent = q.withUnsafeBytes { send(fd, $0.baseAddress, q.count, 0) }
        guard sent == q.count else { return nil }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0, let resp = DNSWire.parseResponse(Data(buf[0..<n])), resp.id == id, resp.rcode == 0 else { return nil }
        if resp.truncated { return queryTCP(name: name, type: type, server: server) ?? resp.addresses }
        return resp.addresses
    }

    static func queryTCP(name: String, type: DNSWire.RecordType, server: String) -> [String]? {
        guard let (fd, ai) = openSocket(server: server, stream: true) else { return nil }
        defer { close(fd); freeaddrinfo(ai) }
        let id = UInt16.random(in: 1...UInt16.max)
        guard let q = DNSWire.buildQuery(name: name, type: type, id: id), connectWithTimeout(fd, ai, millis: 3000) else { return nil }
        var framed = Data([UInt8(q.count >> 8), UInt8(q.count & 0xFF)])
        framed.append(q)
        let sent = framed.withUnsafeBytes { send(fd, $0.baseAddress, framed.count, 0) }
        guard sent == framed.count else { return nil }
        guard let head = readN(fd, 2) else { return nil }
        let len = Int(head[0]) << 8 | Int(head[1])
        guard len > 0, len <= 65535, let body = readN(fd, len),
              let resp = DNSWire.parseResponse(Data(body)), resp.id == id, resp.rcode == 0 else { return nil }
        return resp.addresses
    }

    private static func openSocket(server: String, stream: Bool) -> (Int32, UnsafeMutablePointer<addrinfo>)? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
        hints.ai_socktype = stream ? SOCK_STREAM : SOCK_DGRAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(server, "53", &hints, &res) == 0, let ai = res else { return nil }
        let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, 0)
        guard fd >= 0 else { freeaddrinfo(ai); return nil }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        return (fd, ai)
    }

    private static func connectWithTimeout(_ fd: Int32, _ ai: UnsafeMutablePointer<addrinfo>, millis: Int32) -> Bool {
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let rc = connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen)
        var ok = rc == 0
        if rc != 0, errno == EINPROGRESS {
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            if poll(&pfd, 1, millis) > 0 {
                var err: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
                ok = err == 0
            }
        }
        _ = fcntl(fd, F_SETFL, flags)
        return ok
    }

    private static func readN(_ fd: Int32, _ n: Int) -> [UInt8]? {
        var out = [UInt8]()
        var buf = [UInt8](repeating: 0, count: min(n, 4096))
        while out.count < n {
            let r = recv(fd, &buf, min(buf.count, n - out.count), 0)
            if r <= 0 { return nil }
            out.append(contentsOf: buf[0..<r])
        }
        return out
    }
}
