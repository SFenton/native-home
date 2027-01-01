import Foundation

/// The broker's binary GET route. `p` is unpadded canonical JSON, never a signed URL.
public enum ServerUIHttpImageURL {
    public static func path(_ requestId: String) -> String { "/api/fenton_home/http_proxy/\(requestId)" }
    public static func make(server: HassServer, requestId: String, params: [String: JSONValue] = [:]) -> URL? {
        guard ServerUIHttpReference.validID(requestId) else { return nil }
        var components = URLComponents(url: server.url(path(requestId)), resolvingAgainstBaseURL: false)
        if !params.isEmpty {
            let encoded = Data(ServerUICompositionJSON.canonical(.object(params)).utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            components?.queryItems = [URLQueryItem(name: "p", value: encoded)]
        }
        return components?.url
    }
}
