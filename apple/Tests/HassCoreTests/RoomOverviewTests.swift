@testable import HassCore
import HassTestSupport
import Testing

/// Home's room overview sheets (web `AtAGlancePage.tsx` `LightsSheet`, `ContactSheet`).
@Suite(.demoHouse)
struct RoomOverviewTests {
    private func states(_ values: [(String, String)], attributes: [String: [String: JSONValue]] = [:]) -> RoomOverview.Read {
        let map = Dictionary(uniqueKeysWithValues: values.map { ($0.0, EntityState(entityId: $0.0, state: $0.1, attributes: attributes[$0.0] ?? [:])) })
        return { map[$0] }
    }

    private func group(_ kind: RoomOverviewKind, _ room: String) -> RoomGroup {
        (kind == .lights ? RoomGroups.allLights : RoomGroups.allContacts).first { $0.room == room }!
    }

    // MARK: Data

    @Test func groupsFollowTheWebLists() {
        #expect(RoomGroups.allLights.count == 17)
        #expect(RoomGroups.allLights.map(\.room).suffix(2) == ["Entryway", "Driveway"])
        #expect(RoomGroups.allLights[3].room == "Bedroom 1 Closet")
        #expect(RoomGroups.allContacts.count == 11)
        // The closet light sits in two groups but counts once.
        #expect(RoomOverview.lightEntityIds.filter { $0 == "light.demo_bedroom_1_light_2" }.count == 1)
        #expect(RoomOverview.contactEntityIds.count == 12)
    }

    @Test func aDeadSensorIsSpokenAsUnavailableNotAsClosed() {
        let office = group(.contacts, "Office")
        let ids = office.items.map(\.entityId)
        let allOffline = states(ids.map { ($0, "unavailable") })
        #expect(RoomOverview.unavailableCount(office, read: allOffline) == ids.count)
        // Every sensor dead: the card shows and speaks one word, and stays navigable (the page names each sensor).
        #expect(RoomOverview.allUnavailable(office, read: allOffline))
        #expect(RoomOverview.cardSubtitle(.contacts, office, read: allOffline) == "Unavailable", "a dead contact sensor is not Closed")
        // Some dead: the state of the rest, and how many are not answering.
        let pair = RoomGroup("Demo", [RoomGroupItem("Window A", "binary_sensor.demo_a"), RoomGroupItem("Window B", "binary_sensor.demo_b")])
        let partial = states([("binary_sensor.demo_a", "unavailable"), ("binary_sensor.demo_b", "off")])
        #expect(!RoomOverview.allUnavailable(pair, read: partial))
        let online = states(ids.map { ($0, "off") })
        #expect(RoomOverview.unavailableCount(office, read: online) == 0)
        #expect(RoomOverview.unavailableCount(office, read: { _ in nil }) == 0, "a state not yet loaded is not called unavailable")
        #expect(!RoomOverview.allUnavailable(office, read: { _ in nil }))
    }

    // MARK: Subtitles

    @Test func lightSubtitles() {
        let living = group(.lights, "Living Room")
        let gym = group(.lights, "Gym")
        #expect(RoomOverview.lightSubtitle(living, read: states([("light.demo_living_room_light_1", "on"), ("light.demo_living_room_light_3", "on")])) == "2 On")
        #expect(RoomOverview.lightSubtitle(gym, read: states([("light.demo_gym_light_item_1", "on")])) == "On")
        #expect(RoomOverview.lightSubtitle(gym) { _ in nil } == "Off")
        #expect(RoomOverview.lightSubtitle(living, read: states([("light.demo_living_room_item_1", "unavailable")])) == "Unavailable")
        #expect(RoomOverview.isActive(.lights, living, read: states([("light.demo_living_room_item_1", "on")])))
        #expect(!RoomOverview.isActive(.lights, living) { _ in nil })
        #expect(RoomOverview.cardSubtitle(.lights, gym, read: states([("light.demo_gym_light_item_1", "on")])) == "On")
    }

    @Test func contactSubtitles() {
        let office = group(.contacts, "Office")
        let read = states([("binary_sensor.demo_office_contact_1", "on")])
        #expect(RoomOverview.cardSubtitle(.contacts, office, read: read) == "1 Window Open")
        #expect(RoomOverview.cardSubtitle(.contacts, office) { _ in nil } == "All Windows Closed")
        #expect(RoomOverview.isActive(.contacts, office, read: read))
        #expect(RoomOverview.contactCountSummary(0) == "All Closed")
        #expect(RoomOverview.openContactCount(read: read) == 1)
    }
}
