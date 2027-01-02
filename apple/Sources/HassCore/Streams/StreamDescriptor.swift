import Foundation

/// A stream lease identity. Posters and sound are deliberately not part of it.
public struct StreamDescriptor: Hashable, Sendable {
    public let id: String
    public let entityId: String
    public let rtcStreamId: String
    public let aspectRatio: Double
    public let transports: [ServerUIStream.Transport]
    public let authored: Bool
    public init(id: String, entityId: String = "", rtcStreamId: String = "", aspectRatio: Double = 16.0/9, transports: [ServerUIStream.Transport] = [], authored: Bool = false) {
        self.id = id; self.entityId = entityId; self.rtcStreamId = rtcStreamId; self.aspectRatio = aspectRatio; self.transports = transports; self.authored = authored
    }
    public init(sourceId: String, server: String, configuration: ServerUIStream) {
        let key = configuration.transports.isEmpty ? nil : ServerUIStreamKey(server: server, entityId: configuration.entityId, transports: configuration.transports)
        let rtc = configuration.transports.compactMap { if case .webrtc(_, _, _, let name) = $0 { name } else { nil } }.first ?? ""
        self.init(id: key.map { "\($0.server)|\($0.entityId ?? "")|\(String(describing: $0.transports))" } ?? sourceId, entityId: configuration.entityId ?? "", rtcStreamId: rtc, aspectRatio: configuration.aspectRatio, transports: configuration.transports, authored: true)
    }
}
