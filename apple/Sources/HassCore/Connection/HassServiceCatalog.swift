import Foundation
@preconcurrency import HAKit

/// Reads which services Home Assistant offers, so commands that need an installed script or integration
/// service can be disabled when it is missing (web `hassServiceAvailable`).
@MainActor
public protocol HassServiceCatalog: AnyObject {
    /// Every `domain.service` name.
    func serviceNames() async throws -> Set<String>
    func serviceResponse(_ domain: String, _ service: String) async throws -> String
}

public extension HassServiceCatalog {
    func serviceResponse(_ domain: String, _ service: String) async throws -> String { "unknown" }
}

extension HassConnection: HassServiceCatalog {
    /// Every `domain.service` name (`get_services`).
    public func serviceNames() async throws -> Set<String> {
        guard case let .dictionary(domains) = try await sendCommand("get_services", data: [:]) else {
            throw UnexpectedResponse(command: "get_services")
        }
        return HassServices.names(domains)
    }

    public func serviceResponse(_ domain: String, _ service: String) async throws -> String {
        guard case let .dictionary(domains) = try await sendCommand("get_services", data: [:]) else {
            throw UnexpectedResponse(command: "get_services")
        }
        return HassServices.readsOnly(domain: domain, service: service, services: domains)
    }
}

/// Pure helpers for the service catalog.
public enum HassServices {
    public static let refusedDomains: Set<String> = ["conversation", "homeassistant", "script", "shell_command", "rest_command", "hassio"]
    public static func readsOnly(domain: String, service: String, services: [String: Any]) -> String {
        guard let domainServices = services[domain] as? [String: Any], let entry = domainServices[service] as? [String: Any] else { return "unknown" }
        if refusedDomains.contains(domain) { return "changes" }
        let response = entry["response"] as? [String: Any]
        return response?["optional"] as? Bool == false ? "reads" : "changes"
    }
    /// Flattens a `get_services` result (`{domain: {service: {...}}}`) into `domain.service` names.
    public static func names(_ domains: [String: Any]) -> Set<String> {
        var names: Set<String> = []
        for (domain, services) in domains {
            guard let services = services as? [String: Any] else { continue }
            for service in services.keys { names.insert("\(domain).\(service)") }
        }
        return names
    }
}
