import Foundation

/// The broker's decoded answer; upstream 401/403 are never relayed as HA authentication failures.
public struct ServerUIHttpResponse: Equatable, Sendable {
    public let status: Int
    public let contentType: String?
    public let headers: [String: String]
    public let body: JSONValue
    public init(status: Int, contentType: String? = nil, headers: [String: String] = [:], body: JSONValue = .null) {
        self.status = status
        self.contentType = contentType
        self.headers = headers
        self.body = body
    }
    public init(json: JSONValue) throws {
        guard let status = json["status"]?.number, status.isFinite, (100...599).contains(Int(status)) else { throw ServerUIHttpError.invalidResponse }
        self.status = Int(status)
        contentType = json["contentType"]?.string
        if case .object(let values)? = json["headers"] { headers = values.compactMapValues(\.string) } else { headers = [:] }
        body = json["body"] ?? .null
    }
}
