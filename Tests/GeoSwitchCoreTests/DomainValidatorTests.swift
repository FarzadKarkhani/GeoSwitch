import XCTest
@testable import GeoSwitchCore

final class DomainValidatorTests: XCTestCase {
    func testNormalizesCommonInput() throws {
        XCTAssertEqual(try DomainValidator.validate("Example.COM"), "example.com")
        XCTAssertEqual(try DomainValidator.validate("https://www.Example.com/path?q=1#x"), "example.com")
        XCTAssertEqual(try DomainValidator.validate("  example.com.  "), "example.com")
        XCTAssertEqual(try DomainValidator.validate("example.com:8443"), "example.com")
        XCTAssertEqual(try DomainValidator.validate("user:pw@sub.example.co.uk/x"), "sub.example.co.uk")
        XCTAssertEqual(try DomainValidator.validate("xn--bcher-kva.example"), "xn--bcher-kva.example")
    }

    func testRejectsInjectionAndGarbage() {
        let bad = [
            "", "   ", "example", "example.com\n0.0.0.0 evil.com", "exa mple.com", "example.com;rm -rf /",
            "$(whoami).com", "a_b.example.com", "-bad.example.com", "bad-.example.com", "exa..mple.com",
            "*.example.com", "example.c", "example.123", "bücher.example", "ex#ample.com", "ex\tample.com",
            "1.2.3.4", "::1", "[::1]", "localhost", "printer.local", "router.lan", "example.com\u{0}",
            String(repeating: "a", count: 64) + ".com", String(repeating: "a.", count: 130) + "com",
        ]
        for input in bad {
            XCTAssertThrowsError(try DomainValidator.validate(input), "should reject \(input.debugDescription)")
        }
    }

    func testDetectorDomainsAreProtected() {
        for d in ["ipinfo.io", "www.ipinfo.io", "api.country.is", "country.is", "cloudflare.com", "www.cloudflare.com",
                  "sub.api.country.is", "one.one.one.one", "HTTPS://IPINFO.IO/json"] {
            XCTAssertThrowsError(try DomainValidator.validate(d), "\(d) must be protected")
        }
        XCTAssertNoThrow(try DomainValidator.validate("notipinfo.io"))
        XCTAssertNoThrow(try DomainValidator.validate("example.is"))
    }

    func testHostNames() {
        XCTAssertEqual(DomainValidator.hostNames(for: "example.com"), ["example.com", "www.example.com"])
    }
}
