import XCTest
@testable import GeoSwitchCore

final class UpdateCheckTests: XCTestCase {
    func testNewerVersions() {
        XCTAssertTrue(UpdateCheck.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(UpdateCheck.isNewer("v1.1.0", than: "1.0.9"))
        XCTAssertTrue(UpdateCheck.isNewer("2.0.0", than: "1.99.99"))
        XCTAssertTrue(UpdateCheck.isNewer("1.10.0", than: "1.9.0"))   // numbers, not text
        XCTAssertTrue(UpdateCheck.isNewer("1.0.0", than: "1.0.0-rc1")) // final beats its pre-release
    }

    func testNotNewer() {
        XCTAssertFalse(UpdateCheck.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.0.0", than: "1.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("0.9.9", than: "1.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0.0-rc1", than: "1.0.0"))
    }

    func testGarbageIsNeverNewer() {
        for bad in ["", "latest", "1..2", "1.x.0", "-1.0.0", "1.0.0-", "v", "1.2.3.4.5"] {
            XCTAssertFalse(UpdateCheck.isNewer(bad, than: "1.0.0"), bad)
        }
        XCTAssertFalse(UpdateCheck.isNewer("2.0.0", than: "dev"))
    }

    private func json(tag: String = "v1.2.0", url: String = "https://github.com/FarzadKarkhani/GeoSwitch/releases/tag/v1.2.0",
                      draft: Bool = false, pre: Bool = false) -> Data {
        let o: [String: Any] = ["tag_name": tag, "html_url": url, "draft": draft, "prerelease": pre, "name": "x"]
        return try! JSONSerialization.data(withJSONObject: o)
    }

    func testParsesLatestRelease() {
        let u = UpdateCheck.parseLatest(json())
        XCTAssertEqual(u?.version, "1.2.0")
        XCTAssertEqual(u?.url.absoluteString, "https://github.com/FarzadKarkhani/GeoSwitch/releases/tag/v1.2.0")
    }

    func testRejectsDraftsPrereleasesAndOddTags() {
        XCTAssertNil(UpdateCheck.parseLatest(json(draft: true)))
        XCTAssertNil(UpdateCheck.parseLatest(json(pre: true)))
        XCTAssertNil(UpdateCheck.parseLatest(json(tag: "v1.2.0-rc1")))
        XCTAssertNil(UpdateCheck.parseLatest(json(tag: "nightly")))
    }

    func testOnlyOpensThisProjectsGitHubPages() {
        XCTAssertNil(UpdateCheck.parseLatest(json(url: "https://evil.example/FarzadKarkhani/GeoSwitch/releases")))
        XCTAssertNil(UpdateCheck.parseLatest(json(url: "http://github.com/FarzadKarkhani/GeoSwitch/releases/tag/v1.2.0")))
        XCTAssertNil(UpdateCheck.parseLatest(json(url: "https://github.com/someone-else/GeoSwitch/releases/tag/v1.2.0")))
        XCTAssertNil(UpdateCheck.parseLatest(json(url: "https://github.com.evil.example/FarzadKarkhani/GeoSwitch/x")))
        XCTAssertNil(UpdateCheck.parseLatest(Data("not json".utf8)))
        XCTAssertNil(UpdateCheck.parseLatest(Data("{}".utf8)))
    }
}
