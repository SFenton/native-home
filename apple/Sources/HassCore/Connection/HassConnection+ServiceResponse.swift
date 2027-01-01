import Foundation
@preconcurrency import HAKit

public extension JSONValue {
    /// Home Assistant's outer response field; a missing field never falls back to the command context.
    func extractingHAResponse() -> JSONValue { self["response"] ?? .null }

    /// Peels one nested service response, only when it is an object.
    func peelingServiceResponse() -> JSONValue {
        if case .object? = self["service_response"] { return self["service_response"]! }
        return self
    }

    /// Extracts and peels the payload at a transport boundary.
    func extractingServicePayload() -> JSONValue { extractingHAResponse().peelingServiceResponse() }
}

/// Something that can call a Home Assistant service and read the `response` member it returns (`return_response`).
///
/// Inventory services, form flows and the todo pages read this. ``HassServiceResponding`` is the
/// same call returning the whole result; both go through ``HassConnection/callServiceReturningResult(_:_:target:data:timeout:)``.
@MainActor
public protocol EverShelfCalling: HassServiceCalling {
    /// Calls `domain.service` with `return_response: true`.
    /// - Returns: The service's `response` object, or ``JSONValue/null`` when it returned nothing.
    func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue
    /// Calls `domain.service` with `return_response: true`, failing after `timeout` when Home Assistant does not answer.
    func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable], timeout: Duration?) async throws -> JSONValue
}

public typealias HassServicePayloadCalling = EverShelfCalling

public extension EverShelfCalling {
    /// Keeps fixture conformers that ignore deadlines source-compatible; concrete transports implement this
    /// overload and enforce the timeout. The untimed overload has no default; a conformer whose untimed overload
    /// forwards here with `timeout: nil` must implement this one too.
    func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable], timeout: Duration?) async throws -> JSONValue {
        try await callServiceForResponse(domain, service, data: data)
    }
}

extension HassConnection: EverShelfCalling {
    /// Sends `call_service` with `return_response: true` and no deadline.
    public func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue {
        try await callServiceForResponse(domain, service, data: data, timeout: nil)
    }

    /// Sends `call_service` with `return_response: true` over the app's websocket, once (no retry across
    /// reconnects, so a mutation is never applied twice).
    public func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable], timeout: Duration?) async throws -> JSONValue {
        try await callServiceReturningResult(domain, service, data: data, timeout: timeout).extractingServicePayload()
    }
}

/// User-facing text for a failed service call.
public enum ServiceErrorText {
    /// Home Assistant's own message for a rejected call (e.g. `EverShelf: inventory list failed`), else `fallback`.
    public static func message(for error: Error, fallback: String) -> String {
        if error is CommandTimeout {
            return "Home Assistant didn't answer. Check the connection and try again."
        }
        if let error = error as? HAError {
            switch error {
            case let .external(external) where !external.message.isEmpty: return external.message
            case let .internal(debugDescription) where !debugDescription.isEmpty: return debugDescription
            default: return fallback
            }
        }
        if let error = error as? LocalizedError, let description = error.errorDescription, !description.isEmpty {
            return description
        }
        return fallback
    }
}
