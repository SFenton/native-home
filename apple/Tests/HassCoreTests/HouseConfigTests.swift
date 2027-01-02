import Foundation
@testable import HassCore
import HassTestSupport
import Testing

/// `HouseConfig` is the house's data as one document: the demo house survives a round trip, unknown keys are ignored, a
/// newer schema is refused, and the required roles are checked at decode.
@Suite(.demoHouse)
struct HouseConfigTests {
    typealias Config = HouseConfig

    // MARK: - Round trips

    /// Encodes `value`, decodes it back and expects the same value, so a section loses nothing in transit.
    private func roundTrips<T: Codable & Equatable>(_ value: T, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let data = try JSONEncoder().encode(value)
        #expect(try JSONDecoder().decode(T.self, from: data) == value, sourceLocation: sourceLocation)
    }

    @Test func wholeDocumentRoundTrips() throws {
        let demo = DemoHouse.config
        #expect(demo.schema == Config.supportedSchema)
        #expect(try Config.decode(demo.encoded()) == demo)
    }

    @Test func everySectionRoundTrips() throws {
        let demo = DemoHouse.config
        try roundTrips(demo.home)
        try roundTrips(demo.security)
        try roundTrips(demo.climate)
        try roundTrips(demo.food)
        try roundTrips(demo.chores)
        try roundTrips(demo.household)
        try roundTrips(demo.roomDevices)
        try roundTrips(demo.sprinklers)
        try roundTrips(demo.vacation)
        try roundTrips(demo.bedroom)
        try roundTrips(demo.rooms)
    }

    // MARK: - The sections are what the facades read

    @Test func sectionsAreWhatTheFacadesRead() {
        let demo = DemoHouse.config
        #expect(demo.home.cameras == HouseConfigSource.active.read { $0.home.cameras })
        #expect(demo.climate.rooms == ClimateConfig.rooms)
        #expect(demo.food.spaces == FoodConfig.spaces)
        #expect(demo.food.allFoodTint.green == FoodConfig.allFoodTint.green)
        #expect(demo.chores.pages == ChoresConfig.pages)
        #expect(demo.household.presenceRooms == HouseholdSettingsConfig.Admin.presenceRooms)
        #expect(demo.roomDevices.bathroomFans == BathroomFanConfig.all)
        #expect(demo.sprinklers.controllers == SprinklersConfig.controllers)
        #expect(demo.vacation.checklist == Vacation.checklist)
        #expect(demo.bedroom.beds == MasterBedroom.beds)
        #expect(demo.rooms.shared == HouseConfigSource.active.read { $0.rooms.shared })
        #expect(!demo.rooms.shared.dishwasherProgramEntityId.isEmpty)
        #expect(!demo.rooms.shared.wakeLightPage.sheet.isEmpty)
    }

    @Test func demoSectionsAreNotEmpty() {
        let demo = DemoHouse.config
        #expect(!demo.home.cameras.isEmpty)
        #expect(!demo.climate.rooms.isEmpty)
        #expect(!demo.chores.people.isEmpty && !demo.chores.quickLinks.isEmpty)
        #expect(!demo.rooms.shared.wakeLightPage.sheet.isEmpty)
    }

    @Test func peopleAndQuickLinksCarryTheTupleValues() throws {
        let chores = DemoHouse.config.chores
        #expect(chores.people.map(\.key) == ChoresConfig.Resident.allCases.map(\.key))
        let groceries = try #require(chores.quickLinks.first { $0.countsGroceries })
        #expect(groceries.pageId == ChoresConfig.groceries.id)
        #expect(groceries.id == groceries.pageId)
        #expect(chores.people.map(\.id) == chores.people.map(\.key))
    }



    // MARK: - Decoding rules

    /// The demo document as a JSON object, to edit before decoding.
    private func demoObject() throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: DemoHouse.config.encoded())
        return try #require(object as? [String: Any])
    }

    @Test func testDecodeIgnoresLegacyVacuumsSectionUntilW23() throws {
        var object = try demoObject(); object["vacuums"] = ["legacy": true]
        #expect(try Config.decode(JSONSerialization.data(withJSONObject: object)) == DemoHouse.config)
    }

    @Test func unknownKeysAreIgnored() throws {
        var object = try demoObject()
        object["futureTopLevel"] = ["anything": 1]
        object["media"] = ["leftover": true]
        var home = try #require(object["home"] as? [String: Any])
        home["futureField"] = "ignored"
        object["home"] = home
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(try Config.decode(data) == DemoHouse.config)
    }

    @Test func extraCustomLightsKeyStillDecodes() throws {
        var object = try demoObject()
        object["customLights"] = ["legacy": true]
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(try Config.decode(data) == DemoHouse.config)
    }

    @Test func newerSchemaIsRefused() throws {
        var object = try demoObject()
        object["schema"] = Config.supportedSchema + 1
        // Sections may have changed shape in a newer schema; the version is judged first.
        object["home"] = ["different": true]
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: Config.DecodeError.unsupportedSchema(found: Config.supportedSchema + 1, supported: Config.supportedSchema)) {
            try Config.decode(data)
        }
    }

    @Test func schemaBelowTheMinimumIsRefused() throws {
        for schema in [1, 0, -1] {
            var object = try demoObject()
            object["schema"] = schema
            let data = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: Config.DecodeError.self) { try Config.decode(data) }
        }
    }

    @Test func malformedDocumentsAreTyped() {
        #expect(throws: Config.DecodeError.self) { try Config.decode(Data("not json".utf8)) }
        #expect(throws: Config.DecodeError.self) { try Config.decode(Data(#"{"schema": 1}"#.utf8)) }
        #expect(throws: Config.DecodeError.self) { try Config.decode(Data(#"{"home": {}}"#.utf8)) }
    }

    /// The server hashes the encoded bytes, so equal documents must encode to equal bytes, in this process and the
    /// next: dictionaries are keyed objects, never arrays in hash order.
    @Test func encodingIsByteIdenticalAcrossEncodesAndCopies() throws {
        let first = try DemoHouse.config.encoded()
        #expect(first == (try DemoHouse.config.encoded()))
        let decoded = try Config.decode(first)
        #expect(first == (try decoded.encoded()), "A decoded copy re-encodes to the same bytes")
    }

    @Test func enumKeyedDictionariesEncodeAsObjects() throws {
        let rooms = try #require(try demoObject()["bedroom"] as? [String: Any])
        let beds = try #require(rooms["beds"] as? [[String: Any]])
        let levels = try #require(beds.first?["stageLevelEntityIds"] as? [String: String])
        #expect(Set(levels.keys) == Set(SchedulePhase.allCases.map(\.rawValue)))
    }

    @Test func compactEncodingStaysUnderTheServerLimit() throws {
        let size = try DemoHouse.config.encoded().count
        #expect(size < Config.serverByteLimit,
                "The encoded house is \(size) bytes; the server refuses more than \(Config.serverByteLimit) (HOUSE_CONFIG_MAX_BYTES, ha-fenton-home#13)")
        #expect(!(String(decoding: try DemoHouse.config.encoded(), as: UTF8.self)).contains("\n"), "Compact, not pretty-printed")
    }

    // MARK: - Durations and tagged enums

    @Test func durationsEncodeAsSeconds() throws {
        let intent = OptimisticIntent("media_player.demo_x", "on", revertAfter: .seconds(180), failsOnTimeout: true)
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(intent)) as? [String: Any])
        #expect(object["revertAfterSeconds"] as? Double == 180)
        #expect(object["revertAfter"] == nil)
        try roundTrips(intent)


    }

    @Test func everyDurationInTheDocumentIsANumberOfSeconds() throws {
        let text = String(decoding: try DemoHouse.config.encoded(), as: UTF8.self)
        #expect(!text.contains("\"revertAfter\""))
        #expect(!text.contains("\"activeHold\""))
        #expect(!text.contains("\"_0\""), "Enum payloads use named keys")
    }

    // MARK: - Source-select constants and generic names

    @Test func sharedRoomValuesReferenceInsteadOfRepeating() {
        let demo = DemoHouse.config
        let fanPowers = Set(demo.roomDevices.bathroomFans.map(\.powerEntityId))
        #expect(Set(demo.rooms.shared.bathroomFanSheets.keys) == fanPowers)
    }

    // MARK: - Envelope

    @Test func envelopeReassemblesTheServerReply() throws {
        var object = try demoObject()
        object["schema"] = nil
        let reply: [String: Any] = ["schema": Config.supportedSchema, "hash": "abc123", "config": object]
        let envelope = try HouseConfigEnvelope.decode(JSONSerialization.data(withJSONObject: reply))
        #expect(envelope.config == DemoHouse.config)
        #expect(envelope.hash == "abc123")
    }

    @Test func envelopeReadsNotConfigured() throws {
        let envelope = try HouseConfigEnvelope.decode(Data(#"{"configured": false}"#.utf8))
        #expect(envelope.config == nil)
        #expect(envelope.hash == nil)
        #expect(envelope == HouseConfigEnvelope(config: nil, hash: nil))
    }

    @Test func envelopeRefusesNewerSchemaAndMalformedReplies() throws {
        let newer = #"{"schema": 3, "hash": "h", "config": {"anything": 1}}"#
        #expect(throws: Config.DecodeError.unsupportedSchema(found: 3, supported: Config.supportedSchema)) {
            try HouseConfigEnvelope.decode(Data(newer.utf8))
        }
        #expect(throws: Config.DecodeError.self) { try HouseConfigEnvelope.decode(Data("nope".utf8)) }
        #expect(throws: Config.DecodeError.self) { try HouseConfigEnvelope.decode(Data(#"{"hash": "h"}"#.utf8)) }
        #expect(throws: Config.DecodeError.self) { try HouseConfigEnvelope.decode(Data(#"{"schema": 1, "config": {}}"#.utf8)) }
    }
}
