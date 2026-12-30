import Foundation
@testable import HassCore
import HassTestSupport
import Testing

/// The optional schema-2 field that carries an id the app used to derive from a name: a climate room's
/// `occupiedOnlyEntityId`. A document that names it wins; without it the switch is not configured.
struct HouseConfigDerivedIdFieldsTests {
    // MARK: - Climate rooms

    @Test func aRoomReadsItsOccupiedOnlySwitchFromTheDocument() {
        HouseConfigSource.$scoped.withValue(DemoHouse.source) {
            let rooms = ClimateConfig.rooms
            #expect(!rooms.isEmpty)
            for room in rooms {
                #expect(room.occupiedOnlyEntityId == "switch.demo_\(room.key)_occupied_only")
            }
        }
    }

    @Test func aRoomWithoutTheFieldIsNotConfiguredAndNeverGuessed() throws {
        let room = try JSONDecoder().decode(ClimateConfig.Room.self, from: Data(#"{"title": "Demo Room", "ventEntityIds": []}"#.utf8))
        #expect(room.occupiedOnlyOverride == nil)
        #expect(room.occupiedOnlyEntityId.isEmpty)
    }

    @Test func aRoomRoundTripsTheFieldAndOmitsAMissingOne() throws {
        let named = ClimateConfig.Room("Demo Room", occupiedOnlyEntityId: "switch.demo_named")
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(named)) as? [String: Any])
        #expect(object["occupiedOnlyEntityId"] as? String == "switch.demo_named")
        #expect(try JSONDecoder().decode(ClimateConfig.Room.self, from: JSONEncoder().encode(named)) == named)

        let bare = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(ClimateConfig.Room("Demo Room"))) as? [String: Any])
        #expect(bare["occupiedOnlyEntityId"] == nil)
    }

    @Test func theDemoDocumentRoundTrips() throws {
        let data = try DemoHouse.config.encoded()
        #expect(try HouseConfig.decode(data) == DemoHouse.config)
    }
}
