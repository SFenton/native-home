import Foundation

public struct ServerUIStream: Equatable, Sendable {
    public enum Transport: Equatable, Sendable, Hashable {
        case webrtc(signalling: String, path: String?, url: String?, stream: String?)
        case rtsp(url: String, gatewayPath: String?, gatewayURL: String?)
        case hls(url: String?), mjpeg(path: String?, url: String?)
        public var name: String { switch self { case .webrtc: "webrtc"; case .rtsp: "rtsp"; case .hls: "hls"; case .mjpeg: "mjpeg" } }
        public var mode: StreamMode { switch self { case .webrtc: .webRTC; case .rtsp: .rtsp; case .hls: .hls; case .mjpeg: .mjpeg } }
    }
    public enum Poster: Equatable, Sendable { case entityPicture(String), request(ServerUIHttpReference) }
    public let entityId: String?
    public let transports: [Transport]
    public let aspectRatio: Double
    public let poster: Poster?
    public let snapshotRefreshSeconds: Int?
    public init(entityId: String?, transports: [Transport], aspectRatio: Double, poster: Poster?, snapshotRefreshSeconds: Int?) { self.entityId = entityId; self.transports = transports; self.aspectRatio = aspectRatio; self.poster = poster; self.snapshotRefreshSeconds = snapshotRefreshSeconds }
    public var posterEntity: String? { if case .entityPicture(let value) = poster { return value }; return entityId }
    public static func validHAPath(_ value: String) -> Bool {
        guard value.utf8.count <= 240, value.range(of: #"^/api/[A-Za-z0-9_-]+(?:/[A-Za-z0-9_.-]+)*$"#, options: .regularExpression) != nil,
              !value.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return false }
        return value.range(of: #"^/api/(?:services|events|states|webhook)(?:/|$)"#, options: .regularExpression) == nil
    }
    public static func validURL(_ value: String, rtsp: Bool = false) -> Bool {
        guard value.utf8.count <= 2000, value.unicodeScalars.allSatisfy({ (0x21...0x7e).contains($0.value) && !"?#@\\".unicodeScalars.contains($0) }) else { return false }
        let prefix = rtsp ? #"^(?:rtsp|rtsps)://"# : #"^https://"#
        guard let range = value.range(of: prefix, options: .regularExpression) else { return false }
        let rest = String(value[range.upperBound...])
        guard let match = rest.range(of: #"^([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(?::([0-9]{1,5}))?(?:/[A-Za-z0-9._~!$&'()*+,;=:%/-]*)?$"#, options: .regularExpression), match == rest.startIndex..<rest.endIndex else { return false }
        let authority = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let host: String
        if authority.hasPrefix("[") {
            guard let end = authority.firstIndex(of: "]") else { return false }; host = String(authority[...end]); let tail = authority[authority.index(after: end)...]
            if !tail.isEmpty && (!tail.hasPrefix(":") || !validPort(String(tail.dropFirst()))) { return false }
            return host.contains(":") && host.count > 3
        }
        let parts = authority.split(separator: ":", omittingEmptySubsequences: false); host = String(parts[0])
        if parts.count == 2 && !validPort(String(parts[1])) { return false }
        return parts.count <= 2 && host.count <= 253 && !host.hasSuffix(".") && host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { $0.range(of: #"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$"#, options: .regularExpression) != nil }
    }
    private static func validPort(_ value: String) -> Bool { guard !value.isEmpty, let number = Int(value) else { return false }; return (1...65535).contains(number) }
    public static func phase(pending: Bool, hidden: Bool, entity: String?, live: Bool, offline: Bool, poster: Bool, attempt: Bool, previouslyLive: Bool) -> String {
        if hidden { return "unavailable" }; if pending { return "loading" }; if let entity, EntityState.isUnavailable(entity) { return "unavailable" }
        if live { return "live" }; if offline { return poster ? "snapshot" : "unavailable" }; if attempt { return previouslyLive ? "reconnecting" : "connecting" }; return poster ? "snapshot" : "unavailable"
    }
}

public struct ServerUIStreamKey: Hashable, Sendable {
    public let server: String
    public let entityId: String?
    public let transports: [ServerUIStream.Transport]
    public init(server: String, entityId: String?, transports: [ServerUIStream.Transport]) { self.server = server; self.entityId = entityId; self.transports = transports }
}

public struct ServerUIVideo: Equatable, Sendable {
    public let node: ServerUICompositionDocument.Node
    public let sourceId: String
    public let aspect: String
    public let fit: String
    public let corner: String
    public let placeholderSymbol: String
    public let a11y: ServerUIRemoteImage.Accessibility
    public init(node: ServerUICompositionDocument.Node, sourceId: String, aspect: String, fit: String, corner: String, placeholderSymbol: String, a11y: ServerUIRemoteImage.Accessibility) { self.node = node; self.sourceId = sourceId; self.aspect = aspect; self.fit = fit; self.corner = corner; self.placeholderSymbol = placeholderSymbol; self.a11y = a11y }
}
