import Foundation
@testable import HassCore
import HassTestSupport
import Testing

private func entity(_ id: String, _ state: String, _ attributes: [String: JSONValue] = [:]) -> EntityState {
    EntityState(entityId: id, state: state, attributes: attributes)
}

/// The feedback contract every rollout provider obeys (the same one `TileActionProvidersTests` states for the first six).
private func assertContract(_ specs: [TileActionSpec], sourceLocation: SourceLocation = #_sourceLocation) {
    for spec in specs {
        #expect(spec.call?.service != "toggle", "\(spec.id) must use an explicit service", sourceLocation: sourceLocation)
        if spec.feedback == .momentary {
            #expect(spec.phase != .inFlight, "momentary \(spec.id) never shows a spinner", sourceLocation: sourceLocation)
            #expect(spec.optimistic.isEmpty && spec.tracking.isEmpty, "momentary \(spec.id) shows nothing", sourceLocation: sourceLocation)
        }
        if spec.feedback == .tracked { #expect(spec.optimistic.isEmpty, "tracked \(spec.id) never swaps optimistically", sourceLocation: sourceLocation) }
        if spec.feedback != .tracked { #expect(spec.tracking.isEmpty, "only tracked \(spec.id) holds a tracking value", sourceLocation: sourceLocation) }
    }
}

// MARK: - Spec

@Suite(.demoHouse)
struct TileActionSpecExtrasTests {
    @Test func aSpecDefaultsToNoConfirmationSelectionLabelOrTracking() {
        let spec = TileActionSpec(id: "a", verb: "Go", symbol: "bolt", feedback: .momentary)
        #expect(spec.confirmation == nil && spec.selection == nil && spec.label == nil && spec.tracking.isEmpty && spec.route == nil)
    }

    @Test func aConfirmationCanBeAddedWithoutChangingTheRest() {
        let ask = TileActionSpec.Confirmation(title: "Sure?", confirmVerb: "Yes")
        let spec = TileActionSpec(id: "a", verb: "Go", symbol: "bolt", feedback: .momentary).with(confirmation: ask)
        #expect(spec.confirmation == ask && spec.id == "a")
        #expect(ask.style == .alert && !ask.isDestructive && ask.message == nil)
    }

    @Test func selectionReadsChosenAndPosition() {
        #expect(TileActionSpec.Selection.single(isSelected: true).isSelected)
        #expect(!TileActionSpec.Selection.single(isSelected: false).isSelected)
        #expect(TileActionSpec.Selection.ordered(position: 2).isSelected && TileActionSpec.Selection.ordered(position: 2).position == 2)
        #expect(!TileActionSpec.Selection.ordered(position: nil).isSelected)
        #expect(TileActionSpec.Selection.single(isSelected: true).position == nil)
    }

    @Test func aCustomActionMakesTheSlotSetCustom() {
        let custom = TileActionSpec(id: "x", verb: "Go", symbol: "bolt", feedback: .momentary)
        let runnable = TileActionSpec(id: "x", verb: "Go", symbol: "bolt", feedback: .momentary, call: ServiceCall("a", "b"))
        #expect(TileActionSlotSet([custom]).hasCustom && !TileActionSlotSet([runnable]).hasCustom)
    }
}

// MARK: - Command

@Suite(.demoHouse)
struct CommandActionsTests {
    @Test func powerRecoveryIsOneMomentaryBoltDisc() throws {
        let live = EntityState(entityId: HouseholdSettingsConfig.Admin.powerRecoveryAutomation, state: "on")
        let specs = CommandActions.powerRecovery.actions(for: live)
        assertContract(specs)
        let spec = try #require(specs.first)
        #expect(specs.count == 1 && spec.id == "power_recovery" && spec.symbol == "bolt.fill" && spec.feedback == .momentary)
        #expect(spec.phase == .ready, "the automation is there: runnable")
        #expect(CommandActions.powerRecovery.actions(for: nil)[0].phase == .unavailable, "no automation: dimmed")
        #expect(spec.isOn == nil, "momentary-styled, not a toggle")
        #expect(spec.call == ServiceCall("automation", "trigger", target: "automation.demo_living_room_power_1"))
        #expect(spec.label == "Run power recovery" && spec.confirmation == nil)
    }

    @Test func anAvailabilityEntityDimsTheDiscInPlace() throws {
        let provider = CommandActions(verb: "Run", symbol: "bolt.fill", call: ServiceCall("script", "go"), availabilityEntityId: "script.demo_go")
        #expect(provider.actions(for: entity("script.demo_go", "off")).first?.phase == .ready)
        for state in [nil, entity("script.demo_go", "unavailable"), entity("script.demo_go", "unknown")] {
            let spec = try #require(provider.actions(for: state).first)
            #expect(spec.phase == .unavailable && spec.id == "command" && spec.call != nil, "dims in place, keeps its id")
        }
    }

    @Test func aCommandCanBeConfirmed() throws {
        let ask = TileActionSpec.Confirmation(title: "Run?", confirmVerb: "Run")
        let provider = CommandActions(verb: "Run", symbol: "bolt", call: ServiceCall("script", "go"), confirmation: ask)
        #expect(provider.actions(for: nil).first?.confirmation == ask)
    }

    @Test func stateTextCoversTheFailedFace() {
        #expect(CommandActions.powerRecovery.stateTextCandidates.contains("Didn't Respond"))
    }
}

// MARK: - Bed side power

@Suite(.demoHouse)
struct BedSidePowerActionsTests {
    let provider = BedSidePowerActions(MasterBedroom.bed(.left))

    private func spec(_ state: String?, readOnly: Bool = false) throws -> TileActionSpec {
        var provider = provider
        provider.isReadOnly = readOnly
        let specs = provider.actions(for: state.map { entity(provider.entityId, $0) })
        assertContract(specs)
        return try #require(specs.first)
    }

    @Test func onOffersATurnOffThatAsksFirst() throws {
        for state in ["heat", "cool", "heat_cool", "on"] {
            let s = try spec(state)
            #expect(s.verb == "Turn Off" && s.isOn == true && s.phase == .ready && s.id == "power", "\(state)")
            #expect(s.route == .bedSidePower(on: false))
            let ask = try #require(s.confirmation)
            #expect(ask.title == "Turn off Alex's Bed?" && ask.confirmVerb == "Turn Off" && ask.isDestructive && ask.style == .dialog)
        }
    }

    @Test func offOffersATurnOnWithNoQuestion() throws {
        let s = try spec("off")
        #expect(s.verb == "Turn On" && s.isOn == false && s.phase == .ready && s.confirmation == nil)
        #expect(s.route == .bedSidePower(on: true))
    }

    @Test func theTravelersSideAndAnUnavailableSideDimInPlace() throws {
        #expect(try spec("heat", readOnly: true).phase == .unavailable)
        for state in [nil, "unavailable", "unknown"] as [String?] {
            let s = try spec(state)
            #expect(s.phase == .unavailable && s.confirmation == nil && s.isOn == false)
        }
    }

    @Test func theBedControllerOwnsTheEffect() throws {
        #expect(try spec("off").call == nil, "setPower(on:) picks the broker script or the whole-bed command")
        #expect(provider.entityId == MasterBedroom.bed(.left).climateEntityId)
        #expect(BedSidePowerActions(MasterBedroom.bed(.right)).turnOffConfirmation.title == "Turn off Sam's Bed?")
        #expect(provider.stateTextCandidates.contains("Away · Read Only"))
    }
}

// MARK: - Hot flash

@Suite(.demoHouse)
struct HotFlashActionsTests {
    let provider = HotFlashActions(MasterBedroom.bed(.left))
    private var config: BedSideConfig { MasterBedroom.bed(.left) }

    private func spec(_ state: String?, readOnly: Bool = false) throws -> TileActionSpec {
        var provider = provider
        provider.isReadOnly = readOnly
        let specs = provider.actions(for: state.map { entity(config.hotFlashActiveEntityId, $0) })
        assertContract(specs)
        #expect(specs.count == 1 && specs[0].id == "hot_flash", "one id, so the snowflake becomes the stop")
        return specs[0]
    }

    @Test func inactiveOffersTheSnowflake() throws {
        let s = try spec("off")
        #expect(s.symbol == "snowflake" && s.label == "Start Hot Flash Mode" && s.phase == .ready && s.isOn == nil)
        #expect(s.call == ServiceCall("input_button", "press", target: config.hotFlashButtonEntityId))
        #expect(s.optimistic == [OptimisticIntent(config.hotFlashActiveEntityId, value: "on")])
    }

    @Test func activeOffersStopThatCancels() throws {
        let s = try spec("on")
        #expect(s.symbol == "stop.fill" && s.label == "Cancel Hot Flash Mode" && s.phase == .ready)
        #expect(s.call == ServiceCall("input_button", "press", target: config.hotFlashCancelButtonEntityId))
        #expect(s.optimistic == [OptimisticIntent(config.hotFlashActiveEntityId, value: "off")])
        #expect(s.confirmation == nil, "cancelling is cheap to redo")
    }

    @Test func unavailableAndReadOnlyDimInPlace() throws {
        for state in [nil, "unavailable", "unknown"] as [String?] { #expect(try spec(state).phase == .unavailable) }
        let travelers = try spec("on", readOnly: true)
        #expect(travelers.phase == .unavailable && travelers.symbol == "snowflake", "read-only never reads active")
    }

    @Test func stateTextHasTheCountdownAndTheFallback() {
        #expect(provider.stateTextCandidates.contains("Hot Flash Mode • Cooling") && provider.stateTextCandidates.contains("Inactive"))
        #expect(provider.isActive("on") && !provider.isActive("off"))
    }
}

// MARK: - Sprinklers

@Suite(.demoHouse)
struct SprinklerActionsTests {
    let provider = SprinklerActions(SprinklersConfig.controllers[1])
    private var valve: String { SprinklersConfig.controllers[1].zones[0].valveEntityId }

    @Test func aWateringValveOffersStopWatering() throws {
        for state in ["open", "opening"] {
            let specs = provider.actions(for: entity(valve, state))
            assertContract(specs)
            let s = try #require(specs.first)
            #expect(specs.count == 1 && s.id == "stop" && s.symbol == "stop.fill" && s.label == "Stop Watering")
            #expect(s.phase == .ready && s.feedback == .momentary && s.isOn == nil)
            #expect(s.call == SprinklersConfig.stopWatering(valve: valve))
        }
    }

    @Test func idleDimsInPlaceAndKeepsItsCall() throws {
        for state in [nil, entity(valve, "closed"), entity(valve, "unavailable")] {
            let s = try #require(provider.actions(for: state).first)
            #expect(s.phase == .unavailable && s.id == "stop" && s.call == SprinklersConfig.stopWatering(valve: valve), "the set never changes shape")
        }
    }

    @Test func theSnapshotPicksTheActiveValve() throws {
        let config = SprinklersConfig.controllers[1]
        let second = config.zones[1].valveEntityId
        let watering = SprinklerSnapshot(config: config) { id in entity(id, id == second ? "open" : "closed") }
        #expect(watering.watering && watering.activeValveEntityId == second)
        let s = try #require(provider.actions(for: watering).first)
        #expect(s.phase == .ready && s.call == SprinklersConfig.stopWatering(valve: second))

        let resting = SprinklerSnapshot(config: config) { id in entity(id, "closed") }
        let idle = try #require(provider.actions(for: resting).first)
        #expect(!resting.watering && idle.phase == .unavailable && idle.call == SprinklersConfig.stopWatering(valve: valve))

        let gone = SprinklerSnapshot(config: config) { _ in nil }
        #expect(gone.status == .unavailable && provider.actions(for: gone).first?.phase == .unavailable)
    }

    @Test func stateText() {
        #expect(provider.stateTextCandidates.contains("Watering") && SprinklerActions.isWatering("open") && !SprinklerActions.isWatering("closed"))
    }
}

// MARK: - Registration

@Suite(.demoHouse)
struct RolloutRegistrationTests {
    @Test func everyNewKindHasARestingCountThatMatchesItsProvider() {
        #expect(TileActionKind.momentaryCommand.restingActionCount == CommandActions.powerRecovery.actions(for: nil).count)
        #expect(TileActionKind.bedSidePower.restingActionCount == BedSidePowerActions(MasterBedroom.bed(.left)).actions(for: nil).count)
        #expect(TileActionKind.hotFlash.restingActionCount == HotFlashActions(MasterBedroom.bed(.left)).actions(for: nil).count)
        #expect(TileActionKind.sprinkler.restingActionCount == SprinklerActions(SprinklersConfig.controllers[1]).actions(for: nil).count)
        #expect(TileActionKind.allCases.count == 10)
    }

}
