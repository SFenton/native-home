import Foundation
import HassTestSupport
import Testing
@testable import HassCore

// MARK: - Synthetic domain contracts

enum DeviceLaneFixture {
    static var fan: BathroomFanConfig {
        .init(id: "synthetic-fan", roomTitle: "Synthetic Room", autoUnlockEntityId: "input_boolean.demo_auto",
              deadlineEntityId: "input_datetime.demo_deadline", lockEntityId: "input_boolean.demo_lock",
              pendingEntityId: "input_boolean.demo_pending", powerEntityId: "switch.demo_fan",
              scriptService: "synthetic_fan_command", timerEntityId: "timer.demo_fan")
    }
    static var labels: JSONValue {
        .object(["loading": "Reading", "unavailable": "Not available", "failed": "No response", "on": "Enabled", "off": "Disabled",
                 "action": "Output", "cancel": "Clear", "footnote": "Synthetic help"].mapValues(JSONValue.string))
    }
    static func grill(_ details: String = #"[{"title":"Probe","entityId":"sensor.demo_probe","icon":"thermometer"}]"#) throws -> GrillConfig {
        try JSONDecoder().decode(GrillConfig.self, from: Data("""
            {"title":"Synthetic Grill","roomTitle":"Synthetic Room","stateEntityId":"sensor.demo_grill","details":\(details)}
            """.utf8))
    }
    static func inputs(_ model: String) throws -> JSONValue {
        let bytes = try model == "grill@1" ? JSONEncoder().encode(grill()) : JSONEncoder().encode(fan)
        return try JSONDecoder().decode(JSONValue.self, from: bytes)
    }
    static func timerOption(_ value: String = "10") -> JSONValue {
        .object(["value": .string(value), "label": .string("\(value) minutes"), "actionLabel": .string("Stop after \(value) minutes")])
    }
    static func atom(_ control: String, source: String = "source-device", options: [JSONValue] = [], extras: [String: JSONValue] = [:]) -> JSONValue {
        let props: [String: JSONValue] = ["control": .string(control), "family": .string("water"), "labels": labels, "options": .array(options)]
        return .object([
            "id": .string("synthetic-control"), "title": .string("Authored control"), "type": .string("room-device-control"),
            "layout": .object(["span": .number(1)]), "icon": .object(["type": .string("sf-symbol"), "name": .string("drop"),
                "rendering": .string("canonical"), "unavailable": .string("reject")]),
            "binding": .object(["sourceId": .string(source)]), "props": .object(props.merging(extras) { _, next in next })
        ])
    }
    static func publication(atom: JSONValue, model: String = "bathroom-fan@1", inputs: JSONValue? = nil) throws -> JSONValue {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ServerUICompositionFixture.json")
        guard case .object(var root) = try JSONDecoder().decode(JSONValue.self, from: ServerUIContractCorpusTests.data( url)),
              case .object(var document) = root["document"], case .array(var pages) = document["pages"],
              case .object(var page) = pages[0], case .array(var components) = page["components"],
              case .array(var sources) = document["dataSources"] else { throw FixtureFailure() }
        var atom = atom
        if case .object(var component) = atom, case .object(var props) = component["props"],
           props["control"] == .string("fan-room"), let modalId = document["modals"]?.array?.first?["id"] {
            props["modalId"] = modalId
            component["props"] = .object(props)
            atom = .object(component)
        }
        components.append(atom)
        page["components"] = .array(components); pages[0] = .object(page); document["pages"] = .array(pages)
        try sources.append(.object(["id": .string("source-device"), "kind": .string("model"), "model": .string(model),
                                "inputs": inputs ?? Self.inputs(model)]))
        document["dataSources"] = .array(sources); root["document"] = .object(document)
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities + ["sh.\(model)"]
        root["capabilities"] = .array(capabilities.sorted().map(JSONValue.string))
        return .object(root)
    }
    struct FixtureFailure: Error {}
}

@Suite struct ServerUIRoomDeviceContractTests {
    private static let props = "/document/pages/0/components/1/props"

    private func decode(_ atom: JSONValue, model: String = "bathroom-fan@1", inputs: JSONValue? = nil) throws -> ServerUIRoomDeviceControl {
        let root = try DeviceLaneFixture.publication(atom: atom, model: model, inputs: inputs)
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
        #expect(publication.capabilities == (ServerUICompositionPublication.firstSliceCapabilities + ["sh.\(model)"]).sorted())
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last else {
            throw DeviceLaneFixture.FixtureFailure()
        }
        return control
    }

    @Test(arguments: ServerUIRoomDeviceControl.Kind.allCases)
    func everyOwnedAtomHasAClosedModelAndCapabilityContract(_ kind: ServerUIRoomDeviceControl.Kind) throws {
        var extras: [String: JSONValue] = [:]
        if kind == .fanTimer { extras["initialMinutes"] = .number(10) }
        if kind == .grillDetail { extras["detailEntityId"] = .string("sensor.demo_probe") }
        if kind == .fanRoom {
            let icon = JSONValue.object(["type": .string("sf-symbol"), "name": .string("power"), "rendering": .string("canonical"), "unavailable": .string("reject")])
            extras["fanRail"] = .object(["order": .array([.string("lock"), .string("power")]),
                                        "powerIcon": icon, "lockedIcon": icon, "unlockedIcon": icon, "powerOn": .string("Start"),
                                        "powerOff": .string("Stop"), "lock": .string("Hold"), "unlock": .string("Release"), "locked": .string("Held")])
        }
        let options = kind == .fanTimer ? [DeviceLaneFixture.timerOption()] : []
        let control = try decode(DeviceLaneFixture.atom(kind.rawValue, options: options, extras: extras), model: kind.model)
        #expect(control.control == kind && control.sourceId == "source-device")
        #expect(control.options.map(\.value) == (kind == .fanTimer ? ["10"] : []))
        #expect(control.labels.failed == "No response")
    }

    @Test func authoredOptionOrderAndLabelsSurviveCompilation() throws {
        let control = try decode(DeviceLaneFixture.atom("fan-timer", options: [DeviceLaneFixture.timerOption("30"), DeviceLaneFixture.timerOption("5")],
                                                        extras: ["initialMinutes": .number(30)]))
        #expect(control.options.map(\.label) == ["30 minutes", "5 minutes"])
    }

    @Test func rejectsWrongDomainMissingExplicitTargetAndWrongSourceModel() throws {
        let atom = DeviceLaneFixture.atom("fan-power"), at = "/document/dataSources/2/inputs/powerEntityId"
        guard case .object(var inputs) = try DeviceLaneFixture.inputs("bathroom-fan@1") else { throw DeviceLaneFixture.FixtureFailure() }
        inputs["powerEntityId"] = .string("select.demo_fan")
        #expect(throws: ServerUICompositionError(.invalidCombination, at)) { try decode(atom, inputs: .object(inputs)) }
        inputs["powerEntityId"] = nil
        #expect(throws: ServerUICompositionError(.missingRequired, at)) { try decode(atom, inputs: .object(inputs)) }
        #expect(throws: ServerUICompositionError(.bindingType, "/document/pages/0/components/1/binding/sourceId")) { try decode(atom, model: "grill@1") }
    }

    @Test func rejectsDuplicateAndForeignChoices() throws {
        let option = DeviceLaneFixture.timerOption(), extras: [String: JSONValue] = ["initialMinutes": .number(10)]
        #expect(throws: ServerUICompositionError(.invalidCombination, Self.props + "/options/1/value")) {
            try decode(DeviceLaneFixture.atom("fan-timer", options: [option, option], extras: extras))
        }
        #expect(throws: ServerUICompositionError(.invalidCombination, Self.props + "/options")) {
            try decode(DeviceLaneFixture.atom("fan-power", options: [option]))
        }
    }
}

// MARK: - Command lifetimes

@MainActor
private final class DeviceHeldCaller: HassServiceCalling {
    private var continuation: CheckedContinuation<Void, Error>?
    private var started: CheckedContinuation<Void, Never>?
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        try await withCheckedThrowingContinuation {
            continuation = $0; started?.resume(); started = nil
        }
    }
    func waitForStart() async {
        if continuation != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func finish() { continuation?.resume(); continuation = nil }
}

@MainActor @Suite
struct ServerUIRoomDeviceSourceTests {
    @Test func timerUsesTheFanScriptAndMandatoryAutoUnlock() async throws {
        let fan = DeviceLaneFixture.fan, caller = RecordingCaller(), scheduler = ManualScheduler()
        let store = makeStore([fan.powerEntityId: "off", fan.lockEntityId: "on", fan.pendingEntityId: "off", fan.autoUnlockEntityId: "off"])
        let source = ServerUIRoomDeviceSource(descriptor: .fan(fan), store: store, caller: caller, scheduler: scheduler)
        try source.perform(.fanTimer, intent: .startTimer(10))
        guard case .fan(let model) = source.controller else { Issue.record("Wrong controller"); return }
        #expect(model.powerOn && model.timerPending)
        await source.commands.waitForCalls()
        #expect(caller.calls == [.init(domain: "script", service: fan.scriptService,
                                      data: ["command": "timer_start", "minutes": "10", "auto_unlock": "true"])])
        scheduler.fireAll()
        #expect(!model.powerOn && !model.timerPending)
        #expect(throws: ServerUIRoomDeviceSource.Failure.invalidIntent) { try source.perform(.fanTimer, intent: .startTimer(11)) }
    }

    @Test func transportRemainsPinnedAfterOptimisticExpiry() async throws {
        let fan = DeviceLaneFixture.fan, caller = DeviceHeldCaller(), scheduler = ManualScheduler()
        let source = ServerUIRoomDeviceSource(descriptor: .fan(fan),
            store: makeStore([fan.powerEntityId: "off", fan.lockEntityId: "off", fan.pendingEntityId: "off"]), caller: caller, scheduler: scheduler)
        try source.perform(.fanPower, intent: .setOn(true))
        await caller.waitForStart()
        scheduler.fireAll()
        #expect(source.commands.overlay.pending.isEmpty)
        #expect(source.hasPendingIntent)
        #expect(throws: ServerUIRoomDeviceSource.Failure.busy) { try source.perform(.fanPower, intent: .setOn(true)) }
        caller.finish()
        await source.commands.waitForCalls()
        #expect(!source.hasPendingIntent)
    }

    /// A retained attempt reports its own outcome, and a later one replaces it.
    @Test func anAttemptOwnsItsRefusalUntilTheNextOne() async throws {
        let fan = DeviceLaneFixture.fan, caller = RecordingCaller()
        let source = ServerUIRoomDeviceSource(descriptor: .fan(fan),
            store: makeStore([fan.powerEntityId: "off", fan.lockEntityId: "off", fan.pendingEntityId: "off"]), caller: caller, scheduler: ManualScheduler())
        caller.failNext = true
        let refused = try #require(try source.perform(.fanPower, intent: .setOn(true)))
        await source.commands.waitForCalls()
        guard case .fan(let model) = source.controller else { Issue.record("Wrong controller"); return }
        #expect(!model.powerOn && refused.isFailed)
        let next = try #require(try source.perform(.fanPower, intent: .setOn(true)))
        await source.commands.waitForCalls()
        #expect(!refused.isFailed && !next.isFailed)
    }

    @Test func theGrillKeepsItsNativeCommandsAndReadOnlySensors() async throws {
        let caller = RecordingCaller(), scheduler = ManualScheduler()
        let grill = try DeviceLaneFixture.grill(#"[{"title":"Probe","entityId":"sensor.demo_probe","icon":"thermometer"},{"title":"Warm","entityId":"switch.demo_warm","icon":"flame"}]"#)
        let source = ServerUIRoomDeviceSource(descriptor: .grill(grill), store: makeStore([
            grill.stateEntityId: "cooking", "sensor.demo_probe": "165", "switch.demo_warm": "off"
        ]), caller: caller, scheduler: scheduler)
        #expect(throws: ServerUIRoomDeviceSource.Failure.invalidIntent) {
            try source.perform(.grillDetail, intent: .setOn(true), detailEntityId: "sensor.demo_probe")
        }
        try source.perform(.grillDetail, intent: .setOn(true), detailEntityId: "switch.demo_warm")
        await source.commands.waitForCalls()
        #expect(caller.calls.last == .init(domain: "switch", service: "turn_on", data: ["entity_id": "switch.demo_warm"]))
    }
}
