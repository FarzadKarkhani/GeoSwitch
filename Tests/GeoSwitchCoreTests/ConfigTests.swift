import XCTest
@testable import GeoSwitchCore

final class ConfigTests: XCTestCase {
    func testNormalizesAndSorts() throws {
        let c = Config(mode: .allowOnly, countries: ["us", " de", "US"], domains: ["B.com", "https://www.a.com/x", "b.com"])
        let v = try c.validated()
        XCTAssertEqual(v.countries, ["DE", "US"])
        XCTAssertEqual(v.domains, ["a.com", "b.com"])
    }

    func testRejectsBadValues() {
        XCTAssertThrowsError(try Config(countries: ["XX"]).validated())
        XCTAssertThrowsError(try Config(countries: ["USA"]).validated())
        XCTAssertThrowsError(try Config(countries: ["T1"]).validated())
        XCTAssertThrowsError(try Config(domains: ["bad domain"]).validated())
        XCTAssertThrowsError(try Config(domains: ["ipinfo.io"]).validated())
        XCTAssertThrowsError(try Config(intervalSeconds: 4).validated())
        XCTAssertThrowsError(try Config(intervalSeconds: 301).validated())
        XCTAssertNoThrow(try Config(intervalSeconds: 5).validated())
        XCTAssertNoThrow(try Config(intervalSeconds: 300).validated())
        XCTAssertThrowsError(try Config(domains: (0..<201).map { "d\($0).example.com" }).validated())
    }

    func testDefaultsMatchSpec() {
        let c = Config()
        XCTAssertEqual(c.intervalSeconds, 10)
        XCTAssertTrue(c.protectionEnabled); XCTAssertTrue(c.firewallLayer); XCTAssertTrue(c.failClosed)
    }

    func testDecodingToleratesMissingKeys() throws {
        let c = try JSONDecoder().decode(Config.self, from: Data("{\"countries\":[\"RU\"]}".utf8))
        XCTAssertEqual(c.countries, ["RU"]); XCTAssertEqual(c.intervalSeconds, 10)
    }

    func testCountryCatalog() {
        XCTAssertEqual(CountryCatalog.codes.count, 249)
        XCTAssertEqual(Set(CountryCatalog.codes).count, 249)
        XCTAssertEqual(CountryCatalog.flag(for: "US"), "🇺🇸")
        XCTAssertEqual(CountryCatalog.flag(for: nil), "🌐")
        XCTAssertEqual(CountryCatalog.flag(for: "1A"), "🌐")
    }
}
