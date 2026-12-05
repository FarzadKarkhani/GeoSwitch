import Foundation
import GeoSwitchCore

/// Maps the fixed set of typed commands onto engine operations. Nothing else is reachable over the socket.
final class CommandHandler {
    private let engine: Engine
    init(engine: Engine) { self.engine = engine }

    func handle(_ data: Data) -> Data {
        let response: Response
        do {
            let request = try Coding.decoder().decode(Request.self, from: data)
            guard request.version == GeoSwitchPaths.protocolVersion else {
                return encode(.failure("Protocol version mismatch (helper \(GeoSwitchPaths.protocolVersion), client \(request.version)). Reinstall the helper from the app."))
            }
            switch request.command {
            case .ping:
                response = Response(message: "pong geoswitch-helper \(Engine.version)")
            case .getStatus:
                response = Response(status: engine.status())
            case .getEvents(let since):
                response = Response(events: engine.events(since: since))
            case .checkNow:
                engine.requestCheck(.manual)
                response = Response(status: engine.status(), message: "check requested")
            case .setConfig(let config):
                do {
                    try engine.setConfig(config)
                    response = Response(status: engine.status(), message: "settings saved")
                } catch {
                    response = .failure(error.localizedDescription)
                }
            case .pause(let seconds):
                do {
                    try engine.pause(seconds: seconds)
                    response = Response(status: engine.status(), message: seconds == 0 ? "pause ended" : "paused for \(seconds) s")
                } catch {
                    response = .failure(error.localizedDescription)
                }
            case .unblockAll:
                engine.unblockAll()
                response = Response(status: engine.status(), message: "all blocks removed")
            }
        } catch {
            response = .failure("Invalid request")
        }
        return encode(response)
    }

    private func encode(_ r: Response) -> Data {
        (try? Coding.encoder().encode(r)) ?? Data("{\"ok\":false,\"error\":\"encode failed\"}".utf8)
    }
}
