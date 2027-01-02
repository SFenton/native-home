import Foundation
@testable import HassCore
import HassTestSupport
import Testing

@Suite(.demoHouse)
struct TileActionSlotSetTests {
    private func playing() -> [TileActionSpec] {
        ["previous", "play", "next"].map { TileActionSpec(id: $0, verb: $0, symbol: "play", isOn: false, phase: .ready, feedback: .momentary, call: ServiceCall("script", "demo_action")) }
    }

    @Test func lockStatesAreOneSet() {
        let sets = ["locked", "unlocked", "locking", "unlocking", "jammed", "unavailable"].map {
            TileActionSlotSet(StateStyleActions(.lock, entityId: "lock.demo_a").actions(for: EntityState(entityId: "lock.demo_a", state: $0)))
        }
        #expect(Set(sets.map(\.ids)).count == 1 && sets.allSatisfy { $0 == sets[0] })
    }

    @Test func garageDoorKeepsOneSetAcrossRoles() {
        let attributes: [String: JSONValue] = ["supported_features": .number(11)]
        let states = ["closed", "opening", "open", "closing"].map {
            TileActionSlotSet(StateStyleActions(.garageDoor, entityId: "cover.demo_a").actions(for: EntityState(entityId: "cover.demo_a", state: $0, attributes: attributes)))
        }
        #expect(states.allSatisfy { $0 == states[0] } && states[0].ids == ["door"])
    }

    @Test func orderCountAndCustomMatter() {
        let specs = playing()
        #expect(TileActionSlotSet(specs) != TileActionSlotSet(specs.reversed()))
        #expect(TileActionSlotSet(specs) != TileActionSlotSet(Array(specs.dropLast())))
        #expect(TileActionSlotSet(specs, hasCustomControl: true) != TileActionSlotSet(specs))
        var custom = specs
        custom[0].call = nil
        #expect(TileActionSlotSet(custom).hasCustom && !TileActionSlotSet(specs).hasCustom)
        #expect(TileActionSlotSet([]).count == 0)
    }

    @Test func fanAndVacuumSetsAreStable() {
        let on = FanRailActions(config: BathroomFanConfig.all[0], lockState: EntityState(entityId: "x", state: "on")).actions(for: EntityState(entityId: "p", state: "on"))
        let off = FanRailActions(config: BathroomFanConfig.all[0], lockState: nil).actions(for: nil)
        #expect(TileActionSlotSet(on) == TileActionSlotSet(off))
        let vacuums = ["cleaning", "docked", "error", "unavailable"].map { TileActionSlotSet(VacuumActions(entityId: "v").actions(for: EntityState(entityId: "v", state: $0))) }
        #expect(vacuums.allSatisfy { $0 == vacuums[0] })
    }
}
