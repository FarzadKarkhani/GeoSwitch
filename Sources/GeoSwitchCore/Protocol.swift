import Foundation

/// The complete set of things a client may ask the helper to do. There is deliberately no
/// "run this command" or "write this file": every case is typed and validated by the helper.
public enum Command: Codable, Equatable, Sendable {
    case ping
    case getStatus
    case getEvents(since: Int)
    case checkNow
    case setConfig(Config)
    /// Turns protection off and removes every block (hosts section, pf rules, pf token).
    case unblockAll
    /// Lifts the block for a while (1...300 s) so a VPN or proxy can reconnect or change country; 0 ends a pause early.
    /// Protection stays on: the helper re-checks when the time is up and blocks again if the country is still forbidden.
    case pause(seconds: Int)
}

public struct Request: Codable, Equatable, Sendable {
    public var version: Int
    public var command: Command
    public init(command: Command, version: Int = GeoSwitchPaths.protocolVersion) {
        self.version = version
        self.command = command
    }
}

public struct Response: Codable, Equatable, Sendable {
    public var ok: Bool
    public var error: String?
    public var status: HelperStatus?
    public var events: [LogEvent]?
    public var message: String?

    public init(ok: Bool = true, error: String? = nil, status: HelperStatus? = nil, events: [LogEvent]? = nil, message: String? = nil) {
        self.ok = ok; self.error = error; self.status = status; self.events = events; self.message = message
    }

    public static func failure(_ message: String) -> Response { Response(ok: false, error: message) }
}

public enum Coding {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
