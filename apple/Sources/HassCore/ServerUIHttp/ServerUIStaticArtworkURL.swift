import Foundation

/// The unauthenticated, same-origin Home Assistant static artwork route.
public enum ServerUIStaticArtworkURL {
    public static func valid(_ path: String) -> Bool {
        guard path.utf8.count <= 512, path.range(of: #"^/local/[A-Za-z0-9_./ -]+$"#, options: .regularExpression) == path.startIndex..<path.endIndex,
              !path.contains("\n"), !path.contains("\r") else { return false }
        return path.dropFirst("/local/".count).split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    public static func make(server: HassServer, path: String) -> URL? {
        guard valid(path) else { return nil }
        let encoded = path.split(separator: "/", omittingEmptySubsequences: false).map { part in
            String(part).addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-")) ?? ""
        }.joined(separator: "/")
        guard let url = URL(string: encoded, relativeTo: server.baseURL)?.absoluteURL, HassOriginRequest.sameOrigin(url, server.baseURL) else { return nil }
        return url
    }
}
