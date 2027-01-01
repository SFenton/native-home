import Foundation

/// A literal broker request. Origins, methods and credentials never enter a composition.
public struct ServerUIHttpReference: Equatable, Sendable {
    public let requestId: String
    public let params: [String: ServerUIOperand]
    public init(requestId: String, params: [String: ServerUIOperand] = [:]) {
        self.requestId = requestId
        self.params = params
    }
    public static func validID(_ value: String) -> Bool {
        value.range(of: "^[a-z][a-z0-9_-]{0,63}$", options: .regularExpression) == value.startIndex..<value.endIndex
    }
}

/// The runtime request sent to the broker.
public struct ServerUIHttpRequest: Equatable, Sendable {
    public enum Purpose: String, Sendable { case read, action }
    public let requestId: String
    public var params: [String: JSONValue]
    public var body: JSONValue?
    public var purpose: Purpose
    public init(requestId: String, params: [String: JSONValue] = [:], body: JSONValue? = nil, purpose: Purpose = .action) {
        self.requestId = requestId
        self.params = params
        self.body = body
        self.purpose = purpose
    }
    var command: [String: any Sendable] {
        var result: [String: any Sendable] = ["requestId": requestId, "params": params.mapValues(\.foundationValue), "purpose": purpose.rawValue]
        if let body { result["body"] = body.foundationValue }
        return result
    }
}

/// Runtime boundary for flows, actions and forms; DemoHouse supplies an offline implementation.
public protocol ServerUIHttpPerforming: Sendable {
    func run(_ request: ServerUIHttpRequest) async throws -> ServerUIHttpResponse
    func upload(_ request: ServerUIHttpRequest, data: Data, contentType: String, filename: String?) async throws -> ServerUIHttpResponse
}
