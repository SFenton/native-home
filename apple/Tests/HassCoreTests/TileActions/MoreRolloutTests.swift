import Foundation
@testable import HassCore
import HassTestSupport
import Testing

private func entity(_ id: String, _ state: String) -> EntityState { EntityState(entityId: id, state: state) }

// MARK: - Vacation Mode and Solo Trip (items 27, 28)

@Suite(.demoHouse)
struct AwayTileActionsTests {
    @Test func theTilesActAndOpenNothing() {
        #expect(AwayTileActions.classification == .action(1))
        #expect(AwayTileActions.actionId == "power")
    }

    @Test func vacationModeReadsOffOnAndPending() throws {
        let off = try #require(AwayTileActions.vacationMode(isOn: false, isPending: false, isDisabled: false).first)
        #expect(off.verb == "Turn On" && off.isOn == false && off.symbol == "power" && off.phase == .ready && off.feedback == .optimistic)
        let on = try #require(AwayTileActions.vacationMode(isOn: true, isPending: false, isDisabled: false).first)
        #expect(on.verb == "Turn Off" && on.isOn == true)
        let pending = try #require(AwayTileActions.vacationMode(isOn: false, isPending: true, isDisabled: false).first)
        #expect(pending.verb == "Cancel" && pending.isOn == true, "the sheet is open: the disc shows on and a tap withdraws it")
    }

    @Test func aDisabledCardDimsItsDiscInPlace() throws {
        let spec = try #require(AwayTileActions.vacationMode(isOn: true, isPending: false, isDisabled: true).first)
        #expect(spec.phase == .unavailable && spec.id == "power", "the set never changes shape")
        #expect(AwayTileActions.soloTrip(isOn: false, isDisabled: true).first?.phase == .unavailable)
    }

    @Test func soloTripTurnsOnAndOff() throws {
        let off = try #require(AwayTileActions.soloTrip(isOn: false, isDisabled: false).first)
        #expect(off.verb == "Turn On" && off.isOn == false && off.phase == .ready)
        let on = try #require(AwayTileActions.soloTrip(isOn: true, isDisabled: false).first)
        #expect(on.verb == "Turn Off" && on.isOn == true)
    }

    @Test func theControllersOwnTheEffectSoTheSpecsCarryNoCall() {
        for spec in AwayTileActions.vacationMode(isOn: true, isPending: false, isDisabled: false) + AwayTileActions.soloTrip(isOn: true, isDisabled: false) {
            #expect(spec.call == nil && spec.optimistic.isEmpty && spec.tracking.isEmpty && spec.confirmation == nil,
                    "the view adds the question; the controller sends the calls")
        }
    }
}

// MARK: - Sprinklers (item 30)

@Suite(.demoHouse)
struct SprinklerShownValveTests {
    let provider = SprinklerActions(SprinklersConfig.controllers[1])

    private func snapshot(open: String?) -> SprinklerSnapshot {
        SprinklerSnapshot(config: SprinklersConfig.controllers[1]) { id in entity(id, id == open ? "open" : "closed") }
    }

    @Test func theShownValveDecidesTheDiscNotTheRawSnapshot() throws {
        let valve = SprinklersConfig.controllers[1].zones[0].valveEntityId
        // Watering in Home Assistant, but a tapped Stop already shows none: the disc dims at once.
        let stopped = try #require(provider.actions(for: snapshot(open: valve), shownValve: nil).first)
        #expect(stopped.phase == .unavailable && stopped.call == SprinklersConfig.stopWatering(valve: valve))
        // A tapped zone shows its valve before the controller reports it: the disc is ready and stops that valve.
        let started = try #require(provider.actions(for: snapshot(open: nil), shownValve: valve).first)
        #expect(started.phase == .ready && started.call == SprinklersConfig.stopWatering(valve: valve))
    }

    @Test func anUnavailableControllerNeverOffersStop() throws {
        let gone = SprinklerSnapshot(config: SprinklersConfig.controllers[1]) { _ in nil }
        let valve = SprinklersConfig.controllers[1].zones[0].valveEntityId
        #expect(provider.actions(for: gone, shownValve: valve).first?.phase == .unavailable)
    }

    @Test func theSnapshotOverloadStillReadsTheLiveValve() throws {
        let valve = SprinklersConfig.controllers[1].zones[1].valveEntityId
        #expect(provider.actions(for: snapshot(open: valve)).first?.phase == .ready)
        #expect(provider.actions(for: snapshot(open: nil)).first?.phase == .unavailable)
    }
}
