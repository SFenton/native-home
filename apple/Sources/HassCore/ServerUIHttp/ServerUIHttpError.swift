import Foundation
@preconcurrency import HAKit

/// Sanitized broker and transport errors. No endpoint or credential is exposed.
public enum ServerUIHttpError: Error, Equatable, Sendable {
    case invalidRequest, invalidResponse, credentialUnavailable, invalidCredential, redirectRejected, timedOut, network
    case broker(String)
    public init(error: any Error) {
        if let value = error as? Self { self = value }
        else if error is CancellationError { self = .network }
        else if error is CommandTimeout { self = .timedOut }
        else if let error = error as? HAError, case .external(let external) = error {
            let allowed = ["not_found", "forbidden", "invalid_request", "invalid_format", "invalid_params", "invalid_body", "write_not_allowed",
                           "confirm_write_required", "upstream_status", "upstream_unreachable", "timeout", "unsupported_content",
                           "rate_limited", "busy", "payload_too_large", "use_http_proxy", "invalid_response"]
            self = allowed.contains(external.code) ? .broker(external.code) : .network
        }
        else if let value = error as? HassOriginError {
            switch value {
            case .invalidCredential: self = .invalidCredential
            case .credentialUnavailable: self = .credentialUnavailable
            case .redirectRejected: self = .redirectRejected
            case .timedOut: self = .timedOut
            default: self = .network
            }
        } else { self = .network }
    }
}
