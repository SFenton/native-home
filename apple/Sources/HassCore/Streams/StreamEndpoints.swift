import Foundation

// MARK: - Endpoints

/// URLs for camera streams on a Home Assistant server.
public enum StreamEndpoints {
    /// The WebRTC integration's signalling socket, signed with `auth/sign_path` before connecting.
    public static let webRTCSocketPath = "/api/webrtc/ws"

    /// Resolves the tokenized playlist path `camera/stream` returns (`/api/hls/<token>/master_playlist.m3u8`).
    /// - Parameters:
    ///   - path: The returned path.
    ///   - baseURL: The server origin.
    /// - Returns: The absolute playlist URL.
    public static func hlsURL(path: String, baseURL: URL) -> URL? {
        URL(string: path, relativeTo: baseURL)?.absoluteURL
    }

    /// Builds the signalling websocket URL for a go2rtc stream.
    /// - Parameters:
    ///   - signedPath: `auth/sign_path` output for ``webRTCSocketPath`` (`/api/webrtc/ws?authSig=…`).
    ///   - streamId: The go2rtc stream name, e.g. `front_door`.
    ///   - baseURL: The server origin.
    /// - Returns: A `ws`/`wss` URL with the stream appended as `url=`.
    public static func webRTCSocketURL(signedPath: String, streamId: String, baseURL: URL) -> URL? {
        guard let absolute = URL(string: signedPath, relativeTo: baseURL)?.absoluteURL,
              var components = URLComponents(url: absolute, resolvingAgainstBaseURL: false) else { return nil }
        switch components.scheme {
        case "https": components.scheme = "wss"
        case "http": components.scheme = "ws"
        default: return nil
        }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        let stream = streamId.addingPercentEncoding(withAllowedCharacters: allowed) ?? streamId
        let existing = components.percentEncodedQuery.map { $0 + "&" } ?? ""
        components.percentEncodedQuery = existing + "url=" + stream
        return components.url
    }
}

// MARK: - Signalling

/// One message on the WebRTC integration's signalling socket (go2rtc's JSON protocol).
public enum WebRTCSignal: Equatable, Sendable {
    /// Our SDP offer.
    case offer(String)
    /// The server's SDP answer.
    case answer(String)
    /// A trickled ICE candidate line (`candidate:…`), either direction.
    case candidate(String)
    /// The server could not open the stream.
    case error(String)

    /// Encodes the message as the JSON text the socket expects.
    public func encoded() -> String {
        let (type, value): (String, String) = switch self {
        case let .offer(sdp): ("webrtc/offer", sdp)
        case let .answer(sdp): ("webrtc/answer", sdp)
        case let .candidate(line): ("webrtc/candidate", line)
        case let .error(message): ("error", message)
        }
        let data = (try? JSONSerialization.data(withJSONObject: ["type": type, "value": value])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Decodes a message from the socket. Unknown types (e.g. go2rtc's `mse`) return `nil`.
    /// - Parameter text: The JSON text.
    public init?(text: String) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        let value = object["value"] as? String ?? ""
        switch type {
        case "webrtc/offer": self = .offer(value)
        case "webrtc/answer": self = .answer(value)
        case "webrtc/candidate": self = .candidate(value)
        case "error": self = .error(value)
        default: return nil
        }
    }
}

