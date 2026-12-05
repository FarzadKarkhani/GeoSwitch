import XCTest
@testable import GeoSwitchCore

final class DetectorParserTests: XCTestCase {
    let trace = "fl=1290f143\nh=1.1.1.1\nip=203.0.113.9\nts=1\nvisit_scheme=https\nloc=NL\ntls=TLSv1.3\n"

    func testCloudflareTrace() {
        let o = DetectorParser.parseCloudflareTrace(trace, detector: .cloudflareV4, expectV6: false)
        XCTAssertTrue(o.isSuccess); XCTAssertEqual(o.ip, "203.0.113.9"); XCTAssertEqual(o.country, "NL")
    }

    func testCloudflareUnknownCountryIsNotASuccess() {
        for loc in ["XX", "T1"] {
            let o = DetectorParser.parseCloudflareTrace("ip=203.0.113.9\nloc=\(loc)\n", detector: .cloudflareV4, expectV6: false)
            XCTAssertFalse(o.isSuccess, loc)
        }
    }

    func testFamilyMismatchIsRejected() {
        let o = DetectorParser.parseCloudflareTrace("ip=203.0.113.9\nloc=NL\n", detector: .cloudflareV6, expectV6: true)
        XCTAssertFalse(o.isSuccess)
        let v6 = DetectorParser.parseCloudflareTrace("ip=2001:DB8::5\nloc=NL\n", detector: .cloudflareV6, expectV6: true)
        XCTAssertTrue(v6.isSuccess); XCTAssertEqual(v6.ip, "2001:db8::5")
    }

    func testJSON() {
        let a = DetectorParser.parseJSON(Data(#"{"ip":"198.51.100.4","country":"us"}"#.utf8), detector: .countryIs)
        XCTAssertEqual(a.country, "US"); XCTAssertTrue(a.isSuccess)
        let b = DetectorParser.parseJSON(Data(#"{"ip":"198.51.100.4","city":"X","country":"DE","loc":"1,2"}"#.utf8), detector: .ipinfo)
        XCTAssertEqual(b.country, "DE")
        XCTAssertFalse(DetectorParser.parseJSON(Data("<html>".utf8), detector: .ipinfo).isSuccess)
        XCTAssertFalse(DetectorParser.parseJSON(Data(#"{"ip":"nope","country":"US"}"#.utf8), detector: .ipinfo).isSuccess)
        XCTAssertFalse(DetectorParser.parseJSON(Data(#"{"error":{"title":"Rate limit exceeded"}}"#.utf8), detector: .ipinfo).isSuccess)
        XCTAssertFalse(DetectorParser.parseJSON(Data(#"{"ip":"198.51.100.4","country":"ZZ"}"#.utf8), detector: .ipinfo).isSuccess)
    }

    func testDetectorsUseLiteralsForCloudflareAndAreHTTPS() {
        for d in DetectorCatalog.all { XCTAssertTrue(d.url.hasPrefix("https://")) }
        XCTAssertTrue(DetectorCatalog.spec(.cloudflareV4).url.contains("1.1.1.1"))
        XCTAssertTrue(DetectorCatalog.spec(.cloudflareV6).url.contains("[2606:4700:4700::1111]"))
    }

    func testShellQuoting() {
        XCTAssertEqual(ShellQuote.quote("/Applications/Geo Switch.app"), "'/Applications/Geo Switch.app'")
        XCTAssertEqual(ShellQuote.quote("it's"), "'it'\\''s'")
        XCTAssertEqual(ShellQuote.appleScriptEscape("a\"b\\c"), "a\\\"b\\\\c")
        XCTAssertEqual(ShellQuote.appleScriptAdminCommand("/bin/echo hi"), "do shell script \"/bin/echo hi\" with administrator privileges")
    }

    func testProxyDetection() {
        XCTAssertNil(ProxyDetector.warning(from: nil))
        XCTAssertNil(ProxyDetector.warning(from: ["HTTPEnable": 0, "SOCKSEnable": 0]))
        let w = ProxyDetector.warning(from: ["HTTPEnable": 1, "SOCKSEnable": NSNumber(value: 1), "ProxyAutoConfigEnable": 0])
        XCTAssertNotNil(w); XCTAssertTrue(w!.contains("HTTP")); XCTAssertTrue(w!.contains("SOCKS"))
    }
}
