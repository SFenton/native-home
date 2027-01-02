import Foundation
import HassCore

/// WHEP uses an origin-bound POST and deletes only a same-origin Location.
final class StreamWHEP: @unchecked Sendable {
    private let endpoint: URL
    private let token: String?
    private let session = HassOriginRequest.session()
    private let lock = NSLock()
    private var resource: URL?
    init(endpoint: URL, token: String?) { self.endpoint = endpoint; self.token = token }
    func exchange(_ offer: String) async throws -> String {
        var request = URLRequest(url: endpoint); request.httpMethod = "POST"; request.httpBody = Data(offer.utf8); request.setValue("application/sdp", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        if let location = http.value(forHTTPHeaderField: "Location") {
            guard let url = URL(string: location, relativeTo: endpoint)?.absoluteURL, HassOriginRequest.sameOrigin(url, endpoint) else { throw URLError(.redirectToNonExistentLocation) }
            lock.withLock { resource = url }
        }
        return String(decoding: data, as: UTF8.self)
    }
    func close() async {
        let url = lock.withLock { resource }; guard let url else { return }
        var request = URLRequest(url: url); request.httpMethod = "DELETE"
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        _ = try? await session.data(for: request)
    }
}
