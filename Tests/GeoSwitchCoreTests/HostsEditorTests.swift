import XCTest
@testable import GeoSwitchCore

final class HostsEditorTests: XCTestCase {
    let original = """
    ##
    # Host Database
    ##
    127.0.0.1\tlocalhost
    255.255.255.255\tbroadcasthost
    ::1             localhost
    10.0.0.5 nas.home.arpa # my nas

    """

    func testBlockContents() {
        let b = HostsEditor.block(for: ["example.com"])
        XCTAssertEqual(b, """
        # BEGIN GeoSwitch (managed block, do not edit)
        0.0.0.0 example.com
        :: example.com
        0.0.0.0 www.example.com
        :: www.example.com
        # END GeoSwitch

        """)
    }

    func testApplyAndRemoveRoundTrips() {
        let applied = HostsEditor.applying(domains: ["example.com", "a.org"], to: original)
        XCTAssertTrue(applied.hasPrefix(original))
        XCTAssertTrue(HostsEditor.containsBlock(applied))
        XCTAssertEqual(HostsEditor.removingBlock(from: applied), original)
        XCTAssertEqual(HostsEditor.applying(domains: [], to: applied), original)
    }

    func testApplyIsIdempotent() {
        let once = HostsEditor.applying(domains: ["example.com"], to: original)
        let twice = HostsEditor.applying(domains: ["example.com"], to: once)
        XCTAssertEqual(once, twice)
        XCTAssertTrue(HostsEditor.isUpToDate(content: once, domains: ["example.com"]))
        XCTAssertFalse(HostsEditor.isUpToDate(content: original, domains: ["example.com"]))
        XCTAssertTrue(HostsEditor.isUpToDate(content: original, domains: []))
    }

    func testChangingDomainsReplacesBlock() {
        let a = HostsEditor.applying(domains: ["old.com"], to: original)
        let b = HostsEditor.applying(domains: ["new.com"], to: a)
        XCTAssertFalse(b.contains("old.com"))
        XCTAssertTrue(b.contains("0.0.0.0 new.com"))
        XCTAssertEqual(b.components(separatedBy: "BEGIN GeoSwitch").count, 2)
    }

    func testPreservesForeignLinesAfterBlock() {
        let content = original + HostsEditor.block(for: ["example.com"]) + "192.168.1.9 later.example\n"
        XCTAssertEqual(HostsEditor.removingBlock(from: content), original + "192.168.1.9 later.example\n")
    }

    func testUnterminatedBlockOnlyRemovesGeneratedLines() {
        let broken = original + HostsEditor.begin + "\n0.0.0.0 example.com\n:: example.com\n10.9.9.9 keepme.example\n"
        let cleaned = HostsEditor.removingBlock(from: broken)
        XCTAssertEqual(cleaned, original + "10.9.9.9 keepme.example\n")
    }

    func testMissingTrailingNewline() {
        let applied = HostsEditor.applying(domains: ["example.com"], to: "127.0.0.1 localhost")
        XCTAssertTrue(applied.hasPrefix("127.0.0.1 localhost\n# BEGIN"))
        XCTAssertEqual(HostsEditor.removingBlock(from: applied), "127.0.0.1 localhost\n")
    }

    func testEmptyFile() {
        XCTAssertEqual(HostsEditor.removingBlock(from: HostsEditor.applying(domains: ["example.com"], to: "")), "")
    }
}
