import Foundation

/// Origin-bound authenticated transport. Its cache and credential stores are deliberately ephemeral.
public enum HassOriginError: Error, Equatable, Sendable {
    case invalidOrigin, credentialUnavailable, invalidCredential, redirectRejected, timedOut, network, tooLarge, unexpectedResponse
}

public enum HassOriginRequest {
    public struct Response: Sendable {
        public let status: Int
        public let headers: [String: String]
        public let data: Data
        public init(status: Int, headers: [String: String] = [:], data: Data = Data()) {
            self.status = status; self.headers = headers; self.data = data
        }
    }
    public static func origin(_ url: URL) -> String? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = c.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = c.host?.lowercased(), !host.isEmpty, c.user == nil, c.password == nil else { return nil }
        let port = c.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host):\(port)"
    }
    public static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let a = origin(lhs), let b = origin(rhs) else { return false }
        return a == b
    }
    public static func token(_ value: String) -> String? {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~+/")
        let unpadded = value.dropLast(value.reversed().prefix(while: { $0 == "=" }).count)
        guard !unpadded.isEmpty, unpadded.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return value
    }
    public static func session(timeout: TimeInterval = 15) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false; config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = timeout; config.timeoutIntervalForResource = timeout
        return URLSession(configuration: config, delegate: Refuser(), delegateQueue: nil)
    }
    public static func send(_ request: URLRequest, origin: URL, token: @Sendable () async throws -> String,
                            session: URLSession, limit: Int) async throws -> Response {
        guard let url = request.url, sameOrigin(url, origin) else { throw HassOriginError.invalidOrigin }
        let value: String
        do { value = try await token() }
        catch { if error is CancellationError || Task.isCancelled { throw CancellationError() }; throw HassOriginError.credentialUnavailable }
        try Task.checkCancellation()
        guard let token = Self.token(value) else { throw HassOriginError.invalidCredential }
        var request = request
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do { (bytes, response) = try await session.bytes(for: request) }
        catch let error as URLError where error.code == .timedOut { throw HassOriginError.timedOut }
        catch { if Task.isCancelled { throw CancellationError() }; throw HassOriginError.network }
        guard let http = response as? HTTPURLResponse else { throw HassOriginError.unexpectedResponse }
        if (300..<400).contains(http.statusCode) { throw HassOriginError.redirectRejected }
        if http.expectedContentLength > Int64(limit) { throw HassOriginError.tooLarge }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < limit else { throw HassOriginError.tooLarge }
                data.append(byte)
            }
        } catch let error as HassOriginError { throw error }
        catch let error as URLError where error.code == .timedOut { throw HassOriginError.timedOut }
        catch { if Task.isCancelled { throw CancellationError() }; throw HassOriginError.network }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value }
        }
        return Response(status: http.statusCode, headers: headers, data: data)
    }
    private final class Refuser: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
    }
}
