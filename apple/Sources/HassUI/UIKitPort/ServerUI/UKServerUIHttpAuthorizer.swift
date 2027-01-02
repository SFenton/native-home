import CryptoKit
import Foundation
import HassCore
import HassDesign

/// Only broker image paths on the signed-in origin receive a bearer token.
public struct UKServerUIHttpAuthorizer: ImageRequestAuthorizing {
    private let origin: URL
    private let user: String
    private let tokens: TokenManager
    public init(origin: URL, user: String, tokens: TokenManager) {
        self.origin = origin; self.user = user; self.tokens = tokens
    }
    public func cacheScope(for url: URL) -> String? {
        guard HassOriginRequest.sameOrigin(url, origin), let path = url.path.removingPercentEncoding,
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { ["token", "authSig"].contains($0.name) }) != true else { return nil }
        let allowed = (path.hasPrefix("/api/fenton_home/http_proxy/") && ServerUIHttpReference.validID(String(path.dropFirst("/api/fenton_home/http_proxy/".count)))) || ["camera", "image", "media_player"].contains { domain in path.hasPrefix("/api/\(domain)_proxy/") && String(path.dropFirst("/api/\(domain)_proxy/".count)).range(of: "^\(domain)\\.[a-z0-9_]+$", options: .regularExpression) != nil }
        guard allowed else { return nil }
        return SHA256.hash(data: Data((HassOriginRequest.origin(origin)! + "\u{0}" + user).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    public func authorize(_ request: URLRequest, forceRefresh: Bool) async throws -> URLRequest {
        guard request.httpMethod == nil || request.httpMethod == "GET", let url = request.url, cacheScope(for: url) != nil else { return request }
        if forceRefresh { await tokens.invalidate() }
        let token = try await tokens.validAccessToken()
        guard let token = HassOriginRequest.token(token) else { throw HassOriginError.invalidCredential }
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }
}
