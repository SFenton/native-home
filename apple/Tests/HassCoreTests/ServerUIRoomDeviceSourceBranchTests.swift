import Foundation
import HassTestSupport
import Testing
@testable import HassCore

// MARK: - Room device source: reads and gesture guards

@MainActor @Suite
struct ServerUIRoomDeviceSourceBranchTests {
    private typealias Failure = ServerUIRoomDeviceSource.Failure

    private func fan(_ states: [String: String] = [:]) -> (source: ServerUIRoomDeviceSource, store: EntityStore, caller: RecordingCaller) {
        let fan = DeviceLaneFixture.fan, caller = RecordingCaller()
        let store = makeStore([fan.powerEntityId: "off", fan.lockEntityId: "off", fan.pendingEntityId: "off"].merging(states) { $1 })
        return (ServerUIRoomDeviceSource(descriptor: .fan(fan), store: store, caller: caller, scheduler: ManualScheduler()), store, caller)
    }

    @Test func stateTextAndAvailabilityFollowEachDeviceModel() throws {
        let (fanSource, fanStore, _) = fan()
        #expect(!fanSource.stateText.isEmpty && !fanSource.isUnavailable)
        set(fanStore, DeviceLaneFixture.fan.powerEntityId, "unavailable")
        #expect(fanSource.isUnavailable)

        let grill = try DeviceLaneFixture.grill(), grillStore = makeStore([grill.stateEntityId: "cooking"])
        let grillSource = ServerUIRoomDeviceSource(descriptor: .grill(grill), store: grillStore, caller: RecordingCaller())
        #expect(!grillSource.stateText.isEmpty && !grillSource.isUnavailable)
        set(grillStore, grill.stateEntityId, "unavailable")
        #expect(grillSource.isUnavailable)
    }

    @Test func aKindFromAnotherModelOrAWrongIntentIsRefused() {
        let (source, _, caller) = fan()
        #expect(throws: Failure.invalidIntent) { try source.perform(.grillDetail, intent: .setOn(true)) }
        #expect(throws: Failure.invalidIntent) { try source.perform(.fanPower, intent: .cancelTimer) }
        #expect(caller.calls.isEmpty)
    }

    @Test func anUnavailableFanRefusesEveryCommand() {
        let ids = DeviceLaneFixture.fan
        let (source, _, caller) = fan([ids.powerEntityId: "unavailable", ids.lockEntityId: "unavailable", ids.pendingEntityId: "unavailable"])
        #expect(throws: Failure.unavailable) { try source.perform(.fanPower, intent: .setOn(true)) }
        #expect(throws: Failure.unavailable) { try source.perform(.fanLock, intent: .setOn(true)) }
        #expect(throws: Failure.unavailable) { try source.perform(.fanTimer, intent: .startTimer(10)) }
        #expect(throws: Failure.unavailable) { try source.perform(.fanTimer, intent: .cancelTimer) }
        #expect(caller.calls.isEmpty)
    }
}
