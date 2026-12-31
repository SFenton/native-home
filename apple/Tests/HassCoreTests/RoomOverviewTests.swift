@testable import HassCore
import HassTestSupport
import Testing

/// The words of a room's lights (web `AtAGlancePage.tsx` `LightsSheet`).
@Suite(.demoHouse)
struct RoomOverviewTests {
    private func states(_ values: [(String, String)], attributes: [String: [String: JSONValue]] = [:]) -> RoomOverview.Read {
        let map = Dictionary(uniqueKeysWithValues: values.map { ($0.0, EntityState(entityId: $0.0, state: $0.1, attributes: attributes[$0.0] ?? [:])) })
        return { map[$0] }
    }

    private func group(_ room: String) -> RoomGroup { RoomGroups.allLights.first { $0.room == room }! }

    // MARK: Data

    @Test func groupsFollowTheWebLists() {
        #expect(RoomGroups.allLights.count == 17)
        #expect(RoomGroups.allLights.map(\.room).suffix(2) == ["Entryway", "Driveway"])
        #expect(RoomGroups.allLights[3].room == "Bedroom 1 Closet")
    }

    // MARK: Subtitles

    @Test func lightSubtitles() {
        let living = group("Living Room")
        let gym = group("Gym")
        #expect(RoomOverview.lightSubtitle(living, read: states([("light.demo_living_room_light_1", "on"), ("light.demo_living_room_light_3", "on")])) == "2 On")
        #expect(RoomOverview.lightSubtitle(gym, read: states([("light.demo_gym_light_item_1", "on")])) == "On")
        #expect(RoomOverview.lightSubtitle(gym) { _ in nil } == "Off")
        #expect(RoomOverview.lightSubtitle(living, read: states([("light.demo_living_room_item_1", "unavailable")])) == "Unavailable")
        #expect(RoomOverview.isActive(living, read: states([("light.demo_living_room_item_1", "on")])))
        #expect(!RoomOverview.isActive(living) { _ in nil })
    }

}
