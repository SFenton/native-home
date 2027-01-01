import Foundation

/// The same-origin Home Assistant picture route, preferring the live entity attribute.
public enum ServerUIEntityPictureURL {
    public static func make(server: HassServer, entity: String, attribute: String?) -> URL? {
        if let attribute { guard attribute.hasPrefix("/"), !attribute.hasPrefix("//"), let url = URL(string: attribute, relativeTo: server.baseURL)?.absoluteURL, HassOriginRequest.sameOrigin(url, server.baseURL) else { return nil }; return url }
        guard entity.range(of: #"^(camera|image|media_player)\.[a-z0-9_]+$"#, options: .regularExpression) != nil else { return nil }
        let domain = String(entity.prefix { $0 != "." })
        return URL(string: "/api/\(domain)_proxy/\(entity)", relativeTo: server.baseURL)?.absoluteURL
    }
}
