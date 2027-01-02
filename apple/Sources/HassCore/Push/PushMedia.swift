import Foundation

/// The relay-selected notification media. The app never infers a domain from an entity ID.
public struct PushMedia: Equatable, Sendable {
    public enum Kind: String, Sendable { case stream, image, video, file }
    public var kind: Kind
    public var entityId: String?
    public var url: String?
    public init(kind: Kind, entityId: String? = nil, url: String? = nil) { self.kind = kind; self.entityId = entityId; self.url = url }
    public init?(json: JSONValue) {
        guard case .object = json, let kind = json["kind"]?.string.flatMap(Kind.init(rawValue:)) else { return nil }
        let entity = json["entityId"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        let url = json["url"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        switch kind {
        case .stream: guard let entity else { return nil }; self.init(kind: kind, entityId: entity)
        case .image, .video, .file: guard let url else { return nil }; self.init(kind: kind, url: url)
        }
    }
}
