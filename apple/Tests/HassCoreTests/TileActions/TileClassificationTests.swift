import Foundation
@testable import HassCore
import HassTestSupport
import Testing

@Suite(.demoHouse)
struct TileClassificationTests {
    @Test func classifyMatrix() {
        #expect(TileClassification.classify(hasDestination: false, actions: 0) == .state)
        #expect(TileClassification.classify(hasDestination: false, actions: 1) == .action(1))
        #expect(TileClassification.classify(hasDestination: false, actions: 3) == .action(3))
        #expect(TileClassification.classify(hasDestination: true, actions: 0) == .navigation(actionCount: 0))
        #expect(TileClassification.classify(hasDestination: true, actions: 2) == .navigation(actionCount: 2))
        #expect(TileClassification.classify(hasDestination: true, actions: -1) == .navigation(actionCount: 0))
    }

    @Test func specsOverloadCountsSpecs() {
        let specs = StateStyleActions(.lock, entityId: "lock.demo_a").actions(for: nil)
        #expect(TileClassification.classify(hasDestination: false, actions: specs) == .action(1))
        #expect(TileClassification.classify(hasDestination: true, actions: specs) == .navigation(actionCount: 1))
    }

    @Test func buttonsAndInertAreExclusive() {
        for value in [TileClassification.state, .action(1), .navigation(actionCount: 0), .navigation(actionCount: 2)] {
            #expect(value.isButton != value.isInert)
        }
        #expect(TileClassification.action(2).actionCount == 2 && TileClassification.navigation(actionCount: 3).actionCount == 3)
        #expect(TileClassification.state.actionCount == 0)
    }

    @Test func restingCountsMatchTheProviders() {
        #expect(TileActionKind.lock.restingActionCount == StateStyleActions(.lock, entityId: "l").actions(for: nil).count)
        #expect(TileActionKind.garageDoor.restingActionCount == StateStyleActions(.garageDoor, entityId: "c").actions(for: nil).count)
        #expect(TileActionKind.power.restingActionCount == PowerToggleActions.entity("switch.demo_a").actions(for: nil).count)
        #expect(TileActionKind.bathroomFan.restingActionCount == FanRailActions(config: BathroomFanConfig.all[0], lockState: nil).actions(for: nil).count)
        #expect(TileActionKind.vacuum.restingActionCount == VacuumActions(entityId: "v").actions(for: nil).count)
        let off = EntityState(entityId: MediaRemotes.config(id: "living-room-streamer")!.mediaEntityId, state: "off")
        #expect(TileActionKind.mediaRemote.restingActionCount == MediaTransportActions(config: MediaRemotes.config(id: "living-room-streamer")!).actions(for: off).count)
        #expect(TileActionKind.none.restingActionCount == 0)
    }
}
