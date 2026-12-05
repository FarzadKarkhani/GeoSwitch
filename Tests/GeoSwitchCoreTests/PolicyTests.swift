import XCTest
@testable import GeoSwitchCore

final class PolicyTests: XCTestCase {
    private func obs(_ d: DetectorID, _ cc: String?, ip: String = "203.0.113.5") -> Observation {
        cc == nil ? Observation(detector: d, error: "timeout") : Observation(detector: d, ip: ip, country: cc)
    }
    private func cfg(_ mode: BlockMode, _ countries: [String], failClosed: Bool = true, domains: [String] = ["example.com"], enabled: Bool = true) -> Config {
        Config(protectionEnabled: enabled, mode: mode, countries: countries, domains: domains, failClosed: failClosed)
    }

    func testBlockInMode() {
        let c = cfg(.blockIn, ["RU", "CN"])
        XCTAssertTrue(Policy.evaluate(config: c, observations: [obs(.cloudflareV4, "RU")]).forbidden)
        XCTAssertFalse(Policy.evaluate(config: c, observations: [obs(.cloudflareV4, "US")]).forbidden)
    }

    func testAllowOnlyMode() {
        let c = cfg(.allowOnly, ["DE"])
        XCTAssertFalse(Policy.evaluate(config: c, observations: [obs(.cloudflareV4, "DE")]).forbidden)
        XCTAssertTrue(Policy.evaluate(config: c, observations: [obs(.cloudflareV4, "US")]).forbidden)
    }

    func testAnyForbiddenResultBlocks() {
        let c = cfg(.blockIn, ["RU"])
        let v = Policy.evaluate(config: c, observations: [
            obs(.cloudflareV4, "US"), obs(.countryIs, "US"), obs(.ipinfo, "RU"),
        ])
        XCTAssertTrue(v.forbidden)
        XCTAssertTrue(v.disagreement)
        XCTAssertTrue(v.reason.contains("RU"))
    }

    func testIPv6LeakBlocks() {
        let c = cfg(.allowOnly, ["US"])
        let v = Policy.evaluate(config: c, observations: [
            obs(.cloudflareV4, "US", ip: "198.51.100.7"), obs(.cloudflareV6, "RU", ip: "2001:db8::1"),
        ])
        XCTAssertTrue(v.forbidden)
    }

    func testFailClosedAndOpen() {
        let failures = [obs(.cloudflareV4, nil), obs(.countryIs, nil)]
        let closed = Policy.evaluate(config: cfg(.blockIn, ["RU"], failClosed: true), observations: failures)
        XCTAssertTrue(closed.forbidden); XCTAssertTrue(closed.unknownLocation)
        let open = Policy.evaluate(config: cfg(.blockIn, ["RU"], failClosed: false), observations: failures)
        XCTAssertFalse(open.forbidden); XCTAssertTrue(open.unknownLocation)
    }

    func testPartialFailureDoesNotTriggerFailClosed() {
        let v = Policy.evaluate(config: cfg(.blockIn, ["RU"]), observations: [obs(.cloudflareV4, "US"), obs(.ipinfo, nil)])
        XCTAssertFalse(v.forbidden)
    }

    func testProtectionOffOrNoDomainsNeverBlocks() {
        XCTAssertFalse(Policy.evaluate(config: cfg(.blockIn, ["US"], enabled: false), observations: [obs(.cloudflareV4, "US")]).forbidden)
        XCTAssertFalse(Policy.evaluate(config: cfg(.allowOnly, [], enabled: false), observations: []).forbidden)
        XCTAssertFalse(Policy.evaluate(config: cfg(.blockIn, ["US"], domains: []), observations: [obs(.cloudflareV4, "US")]).forbidden)
    }

    func testEmptyAllowListBlocksEverywhere() {
        XCTAssertTrue(Policy.evaluate(config: cfg(.allowOnly, []), observations: [obs(.cloudflareV4, "US")]).forbidden)
    }

    func testPrimaryPrefersCloudflareV4() {
        let v = Policy.evaluate(config: cfg(.blockIn, []), observations: [obs(.ipinfo, "US", ip: "1.1.1.9"), obs(.cloudflareV4, "US", ip: "1.1.1.8")])
        XCTAssertEqual(v.primary?.detector, .cloudflareV4)
    }

    func testChangeDetection() {
        let a = Snapshot(ipv4: "1.2.3.4", ipv6: nil, country: "US")
        XCTAssertEqual(ChangeDetector.diff(old: nil, new: a), [])
        XCTAssertEqual(ChangeDetector.diff(old: a, new: Snapshot(ipv4: "1.2.3.5", country: "US")), [.ipv4(from: "1.2.3.4", to: "1.2.3.5")])
        XCTAssertEqual(ChangeDetector.diff(old: a, new: Snapshot(ipv4: "1.2.3.5", country: "DE")),
                       [.ipv4(from: "1.2.3.4", to: "1.2.3.5"), .country(from: "US", to: "DE")])
        // A failed detector (nil fields) is not a change.
        XCTAssertEqual(ChangeDetector.diff(old: a, new: Snapshot()), [])
        XCTAssertEqual(ChangeDetector.merge(old: a, new: Snapshot(ipv6: "2001:db8::1")), Snapshot(ipv4: "1.2.3.4", ipv6: "2001:db8::1", country: "US"))
    }

    func testSnapshotFromObservations() {
        let o = [obs(.cloudflareV4, "US", ip: "198.51.100.1"), obs(.cloudflareV6, "US", ip: "2001:db8::2")]
        let v = Policy.evaluate(config: cfg(.blockIn, []), observations: o)
        XCTAssertEqual(Snapshot.from(observations: o, primary: v.primary), Snapshot(ipv4: "198.51.100.1", ipv6: "2001:db8::2", country: "US"))
    }
}
