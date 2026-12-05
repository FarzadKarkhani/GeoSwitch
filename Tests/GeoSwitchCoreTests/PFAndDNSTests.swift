import XCTest
@testable import GeoSwitchCore

final class PFAndDNSTests: XCTestCase {
    func testRulesOnlyContainValidatedAddresses() {
        let r = PFRuleBuilder.rules(ipv4: ["93.184.216.34", "93.184.216.34", "127.0.0.1", "10.0.0.1", "evil; pass all", "0.0.0.0"],
                                    ipv6: ["2606:2800:220:1:248:1893:25c8:1946", "::1", "fe80::1", "nope"])
        XCTAssertEqual(r, """
        # Managed by GeoSwitch. Do not edit; this anchor is rewritten automatically.
        table <geoswitch_v4> persist { 93.184.216.34 }
        block return out quick inet from any to <geoswitch_v4>
        table <geoswitch_v6> persist { 2606:2800:220:1:248:1893:25c8:1946 }
        block return out quick inet6 from any to <geoswitch_v6>

        """)
        XCTAssertFalse(r.contains("evil"))
    }

    func testEmptyRulesetHasNoBlockRules() {
        XCTAssertFalse(PFRuleBuilder.rules(ipv4: [], ipv6: []).contains("block"))
    }

    func testFilterDropsProtectedAndUnblockable() {
        let f = PFRuleBuilder.filter(["1.1.1.1", "8.8.8.8", "0.0.0.0", "::", "192.168.1.5", "93.184.216.34", "2606:4700:4700::1111", "2001:db8::7"],
                                     protected: DetectorCatalog.protectedAddresses)
        XCTAssertEqual(f.v4, ["93.184.216.34"])
        XCTAssertEqual(f.v6, ["2001:db8::7"])
    }

    func testParseToken() {
        XCTAssertEqual(PFRuleBuilder.parseToken("pf enabled\nToken : 12345678901234\n"), "12345678901234")
        XCTAssertEqual(PFRuleBuilder.parseToken("No ALTQ support in kernel\nToken : 42"), "42")
        XCTAssertNil(PFRuleBuilder.parseToken("Token : abc"))
        XCTAssertNil(PFRuleBuilder.parseToken("pf already enabled"))
    }

    func testIPUtil() {
        XCTAssertEqual(IPUtil.canonicalIPv4("1.2.3.4"), "1.2.3.4")
        XCTAssertNil(IPUtil.canonicalIPv4("1.2.3.256"))
        XCTAssertNil(IPUtil.canonicalIPv4("1.2.3"))
        XCTAssertNil(IPUtil.canonicalIPv4("1.2.3.4 "))
        XCTAssertEqual(IPUtil.canonicalIPv6("2001:0db8:0000:0000:0000:0000:0000:0001"), "2001:db8::1")
        XCTAssertNil(IPUtil.canonicalIPv6("2001:db8::g"))
        XCTAssertFalse(IPUtil.isBlockable("100.64.1.1"))
        XCTAssertTrue(IPUtil.isBlockable("104.16.132.229"))
    }

    func testDNSQueryEncoding() throws {
        let q = try XCTUnwrap(DNSWire.buildQuery(name: "www.example.com", type: .a, id: 0xABCD))
        XCTAssertEqual([UInt8](q.prefix(12)), [0xAB, 0xCD, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual([UInt8](q.suffix(4)), [0, 1, 0, 1])
        XCTAssertNil(DNSWire.buildQuery(name: "a..b", type: .a, id: 1))
    }

    private func label(_ s: String) -> [UInt8] { [UInt8(s.utf8.count)] + Array(s.utf8) }

    /// Response with a CNAME (compressed) followed by an A record and an AAAA record.
    func testDNSResponseParsing() throws {
        var bytes: [UInt8] = [0x12, 0x34, 0x81, 0x80, 0, 1, 0, 3, 0, 0, 0, 0]
        bytes += label("www")
        bytes += label("example")
        bytes += label("com")
        bytes += [0, 0, 1, 0, 1]
        // CNAME www.example.com -> cdn.<pointer to "example.com" at offset 16>
        bytes += [0xC0, 0x0C, 0, 5, 0, 1, 0, 0, 0, 60, 0, 6]
        bytes += label("cdn")
        bytes += [0xC0, 0x10]
        bytes += [0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 93, 184, 216, 34]
        bytes += [0xC0, 0x0C, 0, 28, 0, 1, 0, 0, 0, 60, 0, 16]
        bytes += [0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
        let r = try XCTUnwrap(DNSWire.parseResponse(Data(bytes)))
        XCTAssertEqual(r.id, 0x1234)
        XCTAssertEqual(r.rcode, 0)
        XCTAssertFalse(r.truncated)
        XCTAssertEqual(r.addresses, ["93.184.216.34", "2001:db8::1"])
    }

    func testDNSParserNeverCrashesOnTruncatedOrRandomInput() {
        var d = Data([0x12, 0x34, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0, 3, 0x77, 0x77, 0x77, 0, 0, 1, 0, 1, 0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 0, 1, 0, 4, 1, 2, 3, 4])
        for cut in 0..<d.count { _ = DNSWire.parseResponse(d.prefix(cut)) }
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            d = Data((0..<Int.random(in: 0..<80, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) })
            _ = DNSWire.parseResponse(d)
        }
        // Pointer loop must terminate.
        let loop = Data([0, 1, 0x80, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0xC0, 0x0C, 0, 1, 0, 1])
        // Compression pointers are never followed, so this terminates and yields no addresses.
        XCTAssertEqual(DNSWire.parseResponse(loop)?.addresses ?? [], [])
    }

    func testDNSParserRejectsQueries() {
        XCTAssertNil(DNSWire.parseResponse(Data([0, 1, 0x01, 0, 0, 0, 0, 0, 0, 0, 0, 0])))
    }
}
