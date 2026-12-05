import Foundation
import GeoSwitchCore

/// Fetches one detector without ever reusing a connection: a brand-new ephemeral URLSession per request,
/// no cache, no cookies, `Connection: close`, torn down afterwards.
enum Detector {
    static func fetch(_ spec: DetectorSpec) -> Observation {
        let now = Date()
        guard let url = URL(string: spec.url) else { return Observation(detector: spec.id, error: "Bad URL", at: now) }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 9
        cfg.httpShouldUsePipelining = false
        cfg.httpMaximumConnectionsPerHost = 1
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.waitsForConnectivity = false
        cfg.httpAdditionalHeaders = ["Connection": "close", "User-Agent": "GeoSwitch/1.0", "Accept": "*/*"]
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 6)
        request.setValue("close", forHTTPHeaderField: "Connection")

        let box = ResultBox()
        let sem = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, error in
            box.set(data: data, response: response as? HTTPURLResponse, error: error)
            sem.signal()
        }.resume()
        if sem.wait(timeout: .now() + 11) == .timedOut {
            return Observation(detector: spec.id, error: "Timed out", at: now)
        }
        let (data, response, error) = box.get()
        if let error { return Observation(detector: spec.id, error: short(error), at: now) }
        guard let response, response.statusCode == 200, let data else {
            return Observation(detector: spec.id, error: "HTTP \(response?.statusCode ?? 0)", at: now)
        }
        guard data.count <= 64 * 1024 else { return Observation(detector: spec.id, error: "Response too large", at: now) }

        switch spec.id {
        case .cloudflareV4, .cloudflareV6:
            let body = String(data: data, encoding: .utf8) ?? ""
            return DetectorParser.parseCloudflareTrace(body, detector: spec.id, expectV6: spec.id == .cloudflareV6, at: now)
        case .countryIs, .ipinfo:
            return DetectorParser.parseJSON(data, detector: spec.id, at: now)
        }
    }

    private static func short(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut: return "Timed out"
            case NSURLErrorNotConnectedToInternet: return "No internet connection"
            case NSURLErrorCannotConnectToHost: return "Cannot connect"
            case NSURLErrorNetworkConnectionLost: return "Connection lost"
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted: return "TLS failure"
            default: break
            }
        }
        return ns.localizedDescription
    }

    private final class ResultBox {
        private let lock = NSLock()
        private var data: Data?
        private var response: HTTPURLResponse?
        private var error: Error?
        func set(data: Data?, response: HTTPURLResponse?, error: Error?) {
            lock.lock(); defer { lock.unlock() }
            self.data = data; self.response = response; self.error = error
        }
        func get() -> (Data?, HTTPURLResponse?, Error?) {
            lock.lock(); defer { lock.unlock() }
            return (data, response, error)
        }
    }
}
