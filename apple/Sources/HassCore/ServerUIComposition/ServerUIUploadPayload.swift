import CryptoKit
import Foundation

/// A memory-only upload. No raw data belongs in draft, snapshots or logs.
public struct ServerUIUploadPayload: Equatable, Sendable {
    public let id: String
    public let identity: String
    public let data: Data
    public let contentType: String
    public let filename: String
    public init(id: String, identity: String, data: Data, contentType: String, filename: String) {
        self.id = id; self.identity = identity; self.data = data; self.contentType = contentType; self.filename = filename
    }
    public static func make(id: String, data: Data, contentType: String, filename: String) async -> Self {
        let identity = await Task.detached(priority: .userInitiated) { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }.value
        return Self(id: id, identity: identity, data: data, contentType: contentType, filename: filename)
    }
}
