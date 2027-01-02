#if os(iOS) && DEBUG
import Foundation
import HassCore
import Observation

// MARK: - Canonical fixture service adapters

/// Routes device intents to existing gallery doubles. There is no connection or credential path.
@MainActor
final class UKServerUIPreviewFixtureCaller: HassServiceResponding {
    private let pages: PageGalleryRecorder
    private let bedroom: BedroomGalleryRecorder
    private let away: VacationGalleryHouse
    private let isCurrent: () -> Bool
    /// The `failCalls` flag: every call answers with ``UKServerUIPreviewFault/callFailed`` and changes nothing.
    private let failsCalls: Bool

    init(store: EntityStore, failsCalls: Bool = false, isCurrent: @escaping () -> Bool) {
        self.failsCalls = failsCalls
        self.isCurrent = isCurrent
        pages = PageGalleryRecorder(store: store)
        bedroom = BedroomGalleryRecorder(store: store)
        away = VacationGalleryHouse(store: store)
    }

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        guard isCurrent() else { throw CancellationError() }
        if failsCalls { throw UKServerUIPreviewFault.callFailed }
        if let raw = ProcessInfo.processInfo.environment["FENTON_DEMO_CALL_DELAY_MS"], let milliseconds = Int(raw), milliseconds > 0 {
            try await Task.sleep(for: .milliseconds(milliseconds))
        }
        let target = data["entity_id"] as? String
        let bedTarget = MasterBedroom.beds.contains {
            [$0.alarmSnoozeButtonEntityId, $0.alarmStopButtonEntityId, $0.hotFlashButtonEntityId,
             $0.hotFlashCancelButtonEntityId, $0.targetLevelEntityId].contains(target ?? "")
                || [$0.tonightScript, $0.outsideScheduleScript].contains(service)
        }
        if bedTarget || domain == "mqtt" || (domain == "script" && service == MasterBedroom.hotFlashBrokerScript) {
            try await bedroom.callService(domain, service, data: data)
        } else if domain == "input_datetime" {
            try await away.callService(domain, service, data: data)
        } else {
            try await pages.callService(domain, service, data: data)
        }
    }

    func callServiceWithResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue {
        guard isCurrent() else { throw CancellationError() }
        if failsCalls { throw UKServerUIPreviewFault.callFailed }
        if domain == "wake_light", service == "command" {
            return try await bedroom.callServiceWithResponse(domain, service, data: data)
        }
        if domain == "script", service == MasterBedroom.householdAwayScript {
            return try await away.callServiceWithResponse(domain, service, data: data)
        }
        throw UKServerUIPreviewFixtureRecords.Failure.unsupportedService
    }
}

/// Canonical todo and inventory fixtures share the preview's entity boxes; unknown services fail explicitly.
@MainActor @Observable
final class UKServerUIPreviewFixtureRecords: HassServiceResponding, EverShelfCalling {
    enum Failure: Error, LocalizedError {
        case unsupportedService
        var errorDescription: String? { "This service is not supported by the isolated gallery." }
    }
    let inventory: EverShelfFixtureServer
    var isCurrent = true
    private let store: EntityStore
    private var completionScripts: Set<String> = []
    /// The `failCalls` flag: every call answers with ``UKServerUIPreviewFault/callFailed``.
    private let failsCalls: Bool

    /// - Parameters:
    ///   - empty: The `empty` flag: every list keeps its id and holds no item, and the inventory holds no row.
    ///   - failsCalls: The `failCalls` flag.
    init(store: EntityStore, empty: Bool = false, failsCalls: Bool = false) {
        self.store = store
        self.failsCalls = failsCalls
        inventory = EverShelfFixtureServer.sample()
        if empty { inventory.rows = [] }
    }

    /// The completion scripts the publication's todo collections name; the fixture answers only those.
    func allowCompletionScripts(from document: ServerUICompositionDocument) {
        completionScripts = []
    }

    func requireCurrent() throws {
        guard isCurrent else { throw CancellationError() }
    }

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        try requireCurrent()
        if failsCalls { throw UKServerUIPreviewFault.callFailed }
        if domain == "evershelf" { try await inventory.callService(domain, service, data: data); return }
        throw Failure.unsupportedService
    }

    func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue {
        try await callServiceForResponse(domain, service, data: data, timeout: nil)
    }
    func callServiceWithResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue {
        try await callServiceForResponse(domain, service, data: data)
    }

    func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable], timeout: Duration?) async throws -> JSONValue {
        try requireCurrent()
        if failsCalls { throw UKServerUIPreviewFault.callFailed }
        if domain == "evershelf" { return try await inventory.callServiceForResponse(domain, service, data: data, timeout: timeout) }
        throw Failure.unsupportedService
    }


}
#endif
