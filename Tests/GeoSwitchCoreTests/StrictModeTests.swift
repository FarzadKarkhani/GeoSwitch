import XCTest
@testable import GeoSwitchCore

final class StrictModeTests: XCTestCase {
    func testScopeDefaultsAndRoundTrips() throws {
        XCTAssertEqual(Config().blockScope, .domains)
        // A config saved by an older version has no blockScope.
        let old = Data(#"{"protectionEnabled":true,"mode":"blockIn","countries":[],"domains":[],"firewallLayer":true,"failClosed":true,"intervalSeconds":10}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: old).blockScope, .domains)
        var c = Config(); c.blockScope = .everything
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: try JSONEncoder().encode(c)).blockScope, .everything)
    }

    func testHasTargets() {
        XCTAssertFalse(Config().hasTargets)
        XCTAssertTrue(Config(domains: ["example.com"]).hasTargets)
        XCTAssertTrue(Config(blockScope: .everything).hasTargets)   // no domain list needed to cut everything
    }

    func testEverythingBlocksWithoutDomains() {
        let cfg = Config(mode: .allowOnly, countries: ["KP"], blockScope: .everything)
        let obs = [Observation(detector: .cloudflareV4, ip: "203.0.113.5", country: "DE")]
        XCTAssertTrue(Policy.evaluate(config: cfg, observations: obs).forbidden)
        XCTAssertFalse(Policy.evaluate(config: Config(mode: .allowOnly, countries: ["KP"]), observations: obs).forbidden)
    }

    func testStrictRulesShape() {
        let r = PFRuleBuilder.strictRules(allowV4: ["1.1.1.1", "8.8.8.8", "1.1.1.1", "not-an-ip", "999.1.1.1"],
                                          allowV6: ["2606:4700:4700::1111"])
        let lines = r.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.last, "block return out quick all")           // the block comes last, everything else is a quick pass
        XCTAssertTrue(lines.contains("table <geoswitch_allow_v4> persist { 1.1.1.1, 8.8.8.8 }"))
        XCTAssertTrue(lines.contains("pass out quick on lo0 all no state"))
        XCTAssertTrue(lines.contains("pass in quick on lo0 all no state"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("pass out quick inet from any to { 10.0.0.0/8") })
        XCTAssertTrue(lines.contains("pass out quick inet from any to <geoswitch_allow_v4>"))
        XCTAssertTrue(lines.contains("pass out quick inet6 from any to <geoswitch_allow_v6>"))
        XCTAssertFalse(r.contains("not-an-ip"))
        XCTAssertFalse(r.contains("999"))
        // Every pass line must come before the block (pf stops at the first quick match).
        let blockIndex = lines.firstIndex(of: "block return out quick all")!
        for (i, l) in lines.enumerated() where l.hasPrefix("pass") { XCTAssertLessThan(i, blockIndex) }
    }

    func testStrictRulesWithNoAllowedAddresses() {
        let r = PFRuleBuilder.strictRules(allowV4: [], allowV6: [])
        XCTAssertFalse(r.contains("table"))   // pf rejects an empty table list
        XCTAssertTrue(r.contains("block return out quick all"))
    }

    func testVPNDetection() {
        typealias I = TunnelDetector.Interface
        // macOS's own utun interfaces carry IPv6 only: not a VPN.
        XCTAssertFalse(TunnelDetector.vpnActive([I(name: "en0", isUp: true, hasIPv4: true), I(name: "utun0", isUp: true, hasIPv4: false),
                                                 I(name: "utun1", isUp: true, hasIPv4: false)]))
        XCTAssertTrue(TunnelDetector.vpnActive([I(name: "en0", isUp: true, hasIPv4: true), I(name: "utun4", isUp: true, hasIPv4: true)]))
        XCTAssertTrue(TunnelDetector.vpnActive([I(name: "ipsec0", isUp: true, hasIPv4: true)]))
        XCTAssertFalse(TunnelDetector.vpnActive([I(name: "utun4", isUp: false, hasIPv4: true)]))
        XCTAssertFalse(TunnelDetector.vpnActive([I(name: "bridge0", isUp: true, hasIPv4: true), I(name: "lo0", isUp: true, hasIPv4: true)]))
        XCTAssertFalse(TunnelDetector.vpnActive([]))
    }

    func testPauseCommandRoundTrips() throws {
        let data = try Coding.encoder().encode(Request(command: .pause(seconds: 60)))
        XCTAssertEqual(try Coding.decoder().decode(Request.self, from: data).command, .pause(seconds: 60))
        XCTAssertEqual(GeoSwitchPaths.protocolVersion, 2)
    }
}
