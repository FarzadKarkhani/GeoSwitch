import XCTest
@testable import GeoSwitchCore

final class IPCTests: XCTestCase {
    private func tempSocket() -> String { "/tmp/gs-test-\(UInt32.random(in: 0...UInt32.max)).sock" }

    private func echoServer(path: String, allowed: Set<uid_t>) throws -> UnixSocketServer {
        let s = UnixSocketServer(path: path, allowedUIDs: allowed) { data, _ in
            let req = try? Coding.decoder().decode(Request.self, from: data)
            let resp: Response
            switch req?.command {
            case .ping?: resp = Response(message: "pong")
            case .setConfig(let c)?: resp = Response(message: "domains=\(c.domains.count)")
            case .some: resp = .failure("unsupported")
            case nil: resp = .failure("bad request")
            }
            return (try? Coding.encoder().encode(resp)) ?? Data()
        }
        try s.start()
        return s
    }

    func testRoundTripAndSocketMode() throws {
        let path = tempSocket()
        let server = try echoServer(path: path, allowed: [geteuid()])
        defer { server.stop() }
        var st = stat()
        XCTAssertEqual(stat(path, &st), 0)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)
        let client = HelperClient(path: path, timeoutSeconds: 3)
        XCTAssertEqual(try client.call(.ping).message, "pong")
        XCTAssertEqual(try client.call(.setConfig(Config(domains: ["a.com", "b.com"]))).message, "domains=2")
        XCTAssertThrowsError(try client.call(.checkNow)) { XCTAssertEqual($0 as? IPCError, .remote("unsupported")) }
    }

    func testForeignUIDIsRejected() throws {
        let path = tempSocket()
        let rejected = expectation(description: "rejected")
        let server = UnixSocketServer(path: path, allowedUIDs: [geteuid() &+ 12345]) { _, _ in Data() }
        server.onRejected = { _ in rejected.fulfill() }
        try server.start()
        defer { server.stop() }
        XCTAssertThrowsError(try HelperClient(path: path, timeoutSeconds: 3).send(.ping)) {
            XCTAssertEqual($0 as? IPCError, .closed)
        }
        wait(for: [rejected], timeout: 3)
    }

    func testNotRunning() {
        XCTAssertThrowsError(try HelperClient(path: "/tmp/definitely-not-here.sock").send(.ping)) {
            guard case .notRunning? = $0 as? IPCError else { return XCTFail("\($0)") }
        }
    }

    func testGarbageAndOversizedFramesDoNotKillServer() throws {
        let path = tempSocket()
        let server = try echoServer(path: path, allowed: [geteuid()])
        defer { server.stop() }
        // Garbage JSON inside a valid frame.
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        var addr = try SocketIO.makeAddr(path)
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(rc, 0)
        try SocketIO.writeFrame(fd, Data("not json".utf8))
        let reply = try XCTUnwrap(try SocketIO.readFrame(fd))
        XCTAssertEqual(try Coding.decoder().decode(Response.self, from: reply).ok, false)
        // Oversized length header -> connection dropped, server survives.
        try SocketIO.writeAll(fd, Data([0xFF, 0xFF, 0xFF, 0xFF]))
        close(fd)
        XCTAssertEqual(try HelperClient(path: path, timeoutSeconds: 3).call(.ping).message, "pong")
    }
}
