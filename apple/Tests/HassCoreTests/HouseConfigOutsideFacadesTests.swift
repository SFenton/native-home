@testable import HassCore
import HassTestSupport
import Testing

/// The optional schema fields for ids that used to live outside the `*Config` facades: the document's value wins, a missing
/// field answers empty, and the demo house resolves.
@MainActor
struct HouseConfigOutsideFacadesTests {
    private static func source(_ edit: (inout HouseConfig) -> Void) -> HouseConfigSource {
        var house = DemoHouse.config
        edit(&house)
        let source = HouseConfigSource()
        source.set(house)
        return source
    }

    // MARK: - Weather

    @Test func weatherIdsComeFromTheDocument() {
        let source = Self.source { $0.home.airQualityEntityId = "sensor.demo_aqi_x"; $0.home.sunEntityId = "sun.demo_x" }
        HouseConfigSource.$scoped.withValue(source) {
            #expect((HouseConfigSource.active.read { $0.home.airQualityEntityId } ?? nil) == "sensor.demo_aqi_x")
            #expect((HouseConfigSource.active.read { $0.home.sunEntityId } ?? nil) == "sun.demo_x")
        }
    }

    @Test func missingWeatherIdsAnswerEmpty() {
        let source = Self.source { $0.home.airQualityEntityId = nil; $0.home.sunEntityId = nil }
        HouseConfigSource.$scoped.withValue(source) {
            #expect((HouseConfigSource.active.read { $0.home.airQualityEntityId } ?? nil)?.isEmpty ?? true)
            #expect((HouseConfigSource.active.read { $0.home.sunEntityId } ?? nil)?.isEmpty ?? true)
        }
    }

    @Test func theDemoHouseResolvesWeatherIds() {
        HouseConfigSource.$scoped.withValue(DemoHouse.source) {
            #expect((HouseConfigSource.active.read { $0.home.airQualityEntityId } ?? nil) == DemoHouse.config.home.airQualityEntityId)
            #expect((HouseConfigSource.active.read { $0.home.airQualityEntityId } ?? nil)?.contains("demo_") == true)
            #expect((HouseConfigSource.active.read { $0.home.sunEntityId } ?? nil)?.contains("demo_") == true)
        }
    }

    // MARK: - Source-select remote

    @Test func sourceSelectRemoteIdComesFromTheDocument() {
        let source = Self.source { $0.media.sourceSelect.remoteId = $0.media.remotes[0].id }
        HouseConfigSource.$scoped.withValue(source) {
            #expect(MediaRemotes.sourceSelectRemote == DemoHouse.config.media.remotes[0])
        }
    }

    @Test func missingRemoteIdAnswersEmpty() {
        let source = Self.source { $0.media.sourceSelect.remoteId = nil }
        HouseConfigSource.$scoped.withValue(source) {
            #expect(MediaRemotes.sourceSelectRemoteId.isEmpty)
        }
    }

    @Test func theDemoHouseResolvesTheSourceSelectRemote() {
        HouseConfigSource.$scoped.withValue(DemoHouse.source) {
            #expect(MediaRemotes.sourceSelectRemote.id == DemoHouse.config.media.remotes.last?.id)
        }
    }

    // MARK: - Household Away (existing bedroom fields)

    @Test func householdAwayIdsFollowTheDocumentAndAreEmptyWithoutOne() {
        let source = Self.source { $0.bedroom.householdAwayEntityId = "sensor.demo_away_x"; $0.bedroom.householdAwayScript = "demo_away_cmd" }
        HouseConfigSource.$scoped.withValue(source) {
            #expect(HouseholdAway.statusEntityId == "sensor.demo_away_x")
            #expect(HouseholdAway.commandService == "demo_away_cmd")
        }
        HouseConfigSource.$scoped.withValue(HouseConfigSource()) {
            #expect(HouseholdAway.statusEntityId.isEmpty)
            #expect(HouseholdAway.commandService.isEmpty)
        }
        HouseConfigSource.$scoped.withValue(DemoHouse.source) {
            #expect(HouseholdAway.statusEntityId == DemoHouse.config.bedroom.householdAwayEntityId)
        }
    }

    // MARK: - Round trip

    @Test func theDemoHouseCarriesTheNewFieldsAndTheyRoundTrip() throws {
        let demo = DemoHouse.config
        #expect(demo.home.airQualityEntityId != nil && demo.home.sunEntityId != nil)
        #expect(demo.media.sourceSelect.remoteId != nil)
        #expect(try HouseConfig.decode(demo.encoded()) == demo)
    }

    @Test func aDocumentWithoutTheFieldsStillDecodes() throws {
        var house = DemoHouse.config
        house.home.airQualityEntityId = nil
        house.home.sunEntityId = nil
        house.media.sourceSelect.remoteId = nil
        #expect(try HouseConfig.decode(house.encoded()) == house)
    }
}
