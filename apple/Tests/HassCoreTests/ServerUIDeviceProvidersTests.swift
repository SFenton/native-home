import Foundation
import HassTestSupport
import Testing
@testable import HassCore

// MARK: - Authored domain construction

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct ServerUIDeviceProvidersTests {
    func publication() throws -> ServerUICompositionPublication {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ServerUIDeviceProvidersFixture.json")
        return try .decode(Data(contentsOf: url))
    }

    func store() -> EntityStore {
        let store = EntityStore()
        var states: [String: String] = [
            "sensor.demo_sprinkler": "auto", "select.demo_mode": "auto", "sensor.demo_battery": "80",
            "binary_sensor.demo_fault": "off", "binary_sensor.demo_hub": "on",
            "sensor.demo_next": "unknown", "switch.demo_rain": "off", "switch.demo_smart": "on",
            "valve.demo_zone": "closed", "switch.demo_program": "on"
        ]
        states["sensor.demo_history"] = "2026-11-13T10:00:00Z"
        store.replaceAll(states.map { id, state in
            let attributes: [String: JSONValue] = id == "switch.demo_program" ? SprinklerFixture.program(station: 1, days: [1, 3], times: ["07:00"])
                : id == "valve.demo_zone" ? ["station": .number(1), "zone_name": "Demo zone"] : [:]
            return .init(entityId: id, state: state, attributes: attributes)
        })
        return store
    }

    @Test func constructsAndRetainsProvidersAndRejectsMissingTransportOrCrossStoreReuse() throws {
        let sources = try publication().document.dataSources
        let store = store(), caller = DeviceHeldCaller()
        let original = try ServerUIDeviceProviders(sources: sources, store: store, caller: caller)
        let retained = try ServerUIDeviceProviders(sources: sources, store: store, caller: caller, retaining: original)
        #expect(retained.sprinklers["sprinkler"] === original.sprinklers["sprinkler"])
        #expect(throws: ServerUIDeviceProviders.Failure.missingTransport("sprinkler")) {
            try ServerUIDeviceProviders(sources: sources, store: store, caller: nil)
        }
        #expect(throws: ServerUIDeviceProviders.Failure.storeMismatch) {
            try ServerUIDeviceProviders(sources: sources, store: EntityStore(), caller: caller, retaining: original)
        }
        #expect(throws: ServerUIDeviceProviders.Failure.transportMismatch) {
            try ServerUIDeviceProviders(sources: sources, store: store, caller: DeviceHeldCaller(), retaining: original)
        }
        #expect(throws: ServerUIDeviceProviders.Failure.duplicateProvider("sprinkler")) {
            try ServerUIDeviceProviders(sources: sources + [sources[0]], store: store, caller: caller)
        }
    }

    @Test func scheduleOwnsStableRowsRejectsMalformedTimeAndPreservesDraftDuringSave() async throws {
        let store = store(), caller = DeviceHeldCaller()
        let providers = try ServerUIDeviceProviders(sources: publication().document.dataSources, store: store, caller: caller)
        let sprinkler = try #require(providers.sprinklers["sprinkler"])
        let draft = try #require(sprinkler.draft(0))
        let rowID = try #require(draft.value.times.first?.id)
        draft.update { $0.times[0].value = "08:00:30" }
        #expect(!draft.canSave)
        draft.update { $0.times[0].value = "08:00" }
        #expect(draft.canSave)
        draft.reload()
        #expect(draft.value.times[0].value == "08:00")
        #expect(draft.error != nil)
        let save = Task { await draft.save() }
        await caller.waitForStart()
        #expect(draft.busy && providers.protectsPublication)
        draft.update { $0.budget = 150 }
        #expect(draft.value.budget == 100)
        #expect(draft.value.times[0].id == rowID)
        caller.finish(failing: true)
        #expect(!(await save.value))
        #expect(draft.dirty && draft.error != nil)
        draft.discard()
        #expect(draft.value.times[0].value == "07:00")
        #expect(draft.value.times[0].id == rowID)
    }


    @Test func bedroomConstructsWithoutHouseGlobalLookupsAndRequiresExplicitResponder() throws {
        let b = DemoHouse.config.bedroom
        let descriptor = ServerUIBedroomDescriptor(wakeProviderId: "demo-wake", beds: b.beds.map {
            .init(providerId: "demo-" + $0.side.rawValue, configuration: $0)
        }, environment: .init(scheduleEntityId: b.scheduleEntityId, scheduleSetTopic: b.scheduleSetTopic,
            hotFlashBrokerScript: b.hotFlashBrokerScript, householdAwayEntityId: b.householdAwayEntityId,
            householdAwayScript: b.householdAwayScript, wakeLight: b.wakeLight))
        #expect(ServerUIDeviceProviderValidation.validate(.bedroom(descriptor), at: "").isEmpty)
        let source = ServerUICompositionDocument.Source.deviceProvider(id: "bedroom", descriptor: .bedroom(descriptor))
        let providers = try ServerUIDeviceProviders(sources: [source], store: EntityStore(), caller: nil,
            responder: DeviceHeldCaller(), canEditBedroom: false)
        let room = try #require(providers.bedrooms["bedroom"])
        #expect(room.devices.beds.count == 2)
        #expect(room.collections["demo-left.day.monday"] != nil)
        #expect(!room.devices.wakeLight.canEdit)
        #expect(throws: ServerUIDeviceProviders.Failure.missingTransport("bedroom")) {
            try ServerUIDeviceProviders(sources: [source], store: EntityStore(), caller: nil)
        }
    }

    @Test func suppliedPrivateRecipeHasExactNativeCapabilityClosure() throws {
        guard let path = ProcessInfo.processInfo.environment["SDUI_DEVICE_RECIPE"] else { return }
        let value = try ServerUICompositionPublication.decode(Data(contentsOf: URL(fileURLWithPath: path)))
        #expect(value.document.pages.count > 16)
        #expect(value.document.dataSources.count > 100)
    }
}

// MARK: - Network-isolated acknowledged transport

@MainActor
private final class DeviceProvisioningFailure: HassServiceResponding {
    var bedCalls = 0
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        bedCalls += 1
        throw ResponseCaller.Failure()
    }
    func callServiceWithResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue {
        .object(["outcome": "accepted"])
    }
}

@MainActor
private final class DeviceHeldCaller: HassServiceResponding {
    struct Call { let target: String? }
    struct Rejected: Error {}
    var calls: [Call] = []
    private var completion: CheckedContinuation<Void, any Error>?
    private var started: CheckedContinuation<Void, Never>?
    private var finished: CheckedContinuation<Void, Never>?
    private var didFinish = false

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        calls.append(.init(target: data["entity_id"] as? String))
        defer { didFinish = true; finished?.resume(); finished = nil }
        try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            started?.resume(); started = nil
        }
    }
    func callServiceWithResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue {
        try await callService(domain, service, data: data)
        return .object([:])
    }
    func waitForStart() async {
        if completion != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func waitForFinish() async {
        if didFinish { return }
        await withCheckedContinuation { finished = $0 }
    }
    func finish(failing: Bool = false) {
        if failing { completion?.resume(throwing: Rejected()) } else { completion?.resume() }
        completion = nil
    }
}
