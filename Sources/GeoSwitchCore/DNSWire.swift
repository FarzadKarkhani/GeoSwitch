import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Minimal DNS wire-format encoder/decoder (RFC 1035). The helper sends these straight to public
/// resolvers so that /etc/hosts entries (0.0.0.0) never poison the addresses it wants to block.
public enum DNSWire {
    public enum RecordType: UInt16 { case a = 1, aaaa = 28 }

    public struct Response: Equatable {
        public var id: UInt16
        public var rcode: UInt8
        public var truncated: Bool
        public var addresses: [String]
    }

    public static func buildQuery(name: String, type: RecordType, id: UInt16) -> Data? {
        var d = Data()
        d.append(UInt8(id >> 8)); d.append(UInt8(id & 0xFF))
        d.append(contentsOf: [0x01, 0x00]) // RD
        d.append(contentsOf: [0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]) // QDCOUNT=1
        for label in name.split(separator: ".", omittingEmptySubsequences: false) {
            let bytes = Array(label.utf8)
            guard !bytes.isEmpty, bytes.count <= 63 else { return nil }
            d.append(UInt8(bytes.count)); d.append(contentsOf: bytes)
        }
        d.append(0)
        d.append(UInt8(type.rawValue >> 8)); d.append(UInt8(type.rawValue & 0xFF))
        d.append(contentsOf: [0x00, 0x01]) // IN
        return d
    }

    /// Parses a response. Every read is bounds-checked; malformed input returns nil.
    public static func parseResponse(_ data: Data) -> Response? {
        let b = [UInt8](data)
        guard b.count >= 12 else { return nil }
        func u16(_ o: Int) -> Int? { o + 2 <= b.count ? Int(b[o]) << 8 | Int(b[o + 1]) : nil }
        let id = UInt16(b[0]) << 8 | UInt16(b[1])
        let flags = b[2]
        guard flags & 0x80 != 0 else { return nil } // QR must be set
        let truncated = flags & 0x02 != 0
        let rcode = b[3] & 0x0F
        guard let qd = u16(4), let an = u16(6) else { return nil }
        var off = 12
        for _ in 0..<qd {
            guard let n = skipName(b, off) else { return nil }
            off = n + 4
            if off > b.count { return nil }
        }
        var addrs: [String] = []
        for _ in 0..<an {
            guard let n = skipName(b, off) else { return nil }
            off = n
            guard let type = u16(off), let rdlen = u16(off + 8) else { return nil }
            off += 10
            guard off + rdlen <= b.count else { return nil }
            if type == 1, rdlen == 4 {
                addrs.append(b[off..<off + 4].map { String($0) }.joined(separator: "."))
            } else if type == 28, rdlen == 16 {
                var a = in6_addr()
                withUnsafeMutableBytes(of: &a) { raw in
                    for i in 0..<16 { raw[i] = b[off + i] }
                }
                var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if inet_ntop(AF_INET6, &a, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                    addrs.append(String(cString: buf))
                }
            }
            off += rdlen
        }
        return Response(id: id, rcode: rcode, truncated: truncated, addresses: addrs)
    }

    /// Returns the offset just after a (possibly compressed) name, or nil if malformed.
    static func skipName(_ b: [UInt8], _ start: Int) -> Int? {
        var off = start
        var steps = 0
        while true {
            guard off < b.count, steps < 128 else { return nil }
            steps += 1
            let len = Int(b[off])
            if len == 0 { return off + 1 }
            if len & 0xC0 == 0xC0 { return off + 2 <= b.count ? off + 2 : nil } // pointer ends the name
            if len & 0xC0 != 0 { return nil }
            off += 1 + len
        }
    }
}
