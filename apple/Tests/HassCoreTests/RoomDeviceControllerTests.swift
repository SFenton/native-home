import Foundation
@testable import HassCore
import HassTestSupport
import Testing

/// The grill sheet: what each tile sends and shows (web `GrillModalContent.tsx`).
@MainActor
@Suite(.demoHouse)
struct GrillControllerTests {
    let grill = GrillConfig.bearGrills

    func controller(state: String = "cooking", keepWarm: String = "off")
        -> (GrillController, EntityStore, RecordingCaller, ManualScheduler)
    {
        let store = makeStore([
            grill.stateEntityId: state,
            grill.details[0].entityId: "165",
            grill.details[1].entityId: "72",
            grill.details[2].entityId: keepWarm,
            grill.details[3].entityId: "on",
        ], attributes: [grill.details[0].entityId: ["unit_of_measurement": .string("°F")],
                        grill.details[1].entityId: ["unit_of_measurement": .string("%")]])
        let caller = RecordingCaller()
        let scheduler = ManualScheduler()
        return (GrillController(config: grill, store: store, caller: caller, scheduler: scheduler), store, caller, scheduler)
    }

    @Test func cardsShowValuesWithUnits() {
        let (controller, _, _, _) = controller()
        #expect(controller.stateText == "Cooking")
        #expect(!controller.isOff)
        #expect(controller.display(grill.details[0]) == .init(value: "165 °F", isActive: false, isUnavailable: false, isActionable: false))
        #expect(controller.display(grill.details[1]).value == "72%")
        #expect(controller.display(grill.details[3]) == .init(value: "On", isActive: true, isUnavailable: false, isActionable: true))
    }

    @Test func switchesFlipWithExplicitServices() async {
        let (controller, _, caller, _) = controller()
        controller.toggle(grill.details[2])
        #expect(controller.display(grill.details[2]).isActive)
        controller.toggle(grill.details[3])
        controller.toggle(grill.details[0])
        await controller.commands.waitForCalls()
        #expect(caller.calls == [
            .init(domain: "switch", service: "turn_on", data: ["entity_id": "switch.demo_enabled_1"]),
            .init(domain: "switch", service: "turn_off", data: ["entity_id": "switch.demo_enabled_2"]),
        ])
    }

    @Test func offOrMissingGrillShowsUnavailable() {
        let (off, _, _, _) = controller(state: "off")
        #expect(off.isOff)
        #expect(off.stateText == "Off")
        let (missing, _, _, _) = controller(state: "unavailable", keepWarm: "unavailable")
        #expect(missing.stateText == "Unavailable")
        #expect(missing.display(grill.details[2]) == .init(value: "Unavailable", isActive: false, isUnavailable: true, isActionable: false))
        let empty = GrillController(store: EntityStore(), caller: RecordingCaller(), scheduler: ManualScheduler())
        #expect(empty.stateText == "Unavailable")
        #expect(empty.display(grill.details[0]).value == "Unavailable")
    }

    @Test func sharedStateHelpers() {
        #expect(StateText.titleCase("heat_cool") == "Heat Cool")
        #expect(DeviceState.binaryFlag(nil) == "unavailable")
        #expect(DeviceState.binaryFlag("unknown") == "unavailable")
        #expect(DeviceState.binaryFlag("idle") == "off")
        #expect(DeviceState.compact(nil) == "Unavailable")
        #expect(DeviceState.compact(EntityState(entityId: "binary_sensor.demo_door", state: "on")) == "Active")
        #expect(DeviceState.compact(EntityState(entityId: "binary_sensor.demo_door", state: "off")) == "Clear")
        #expect(DeviceState.compact(EntityState(entityId: "switch.demo_x", state: "on")) == "On")
        #expect(DeviceState.number(EntityState(entityId: "sensor.demo_x", state: "nan")) == nil)
    }
}
