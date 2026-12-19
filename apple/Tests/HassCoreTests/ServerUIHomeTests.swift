import Foundation
import Testing
import HassTestSupport
@testable import HassCore

// MARK: - Home wire conformance and projections

struct ServerUIHomeTests {
    typealias D = ServerUICompositionDocument

    static func fixture() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ServerUIHomeFixture.json"))
    }

    private func configuration(_ projection: D.HomeStatus.Projection, ids: [String] = ["light.demo_a", "light.demo_b"],
                               format: D.HomeStatus.Format = .summary, rangeID: String? = nil) -> D.HomeStatus {
        .init(projection: projection, format: format, entityIds: ids, rangeEntityId: rangeID, secondaryEntityId: nil,
              alarmEntityId: "alarm_control_panel.demo_panel", awayEntityIds: ["input_boolean.demo_away"],
              labels: .init(idle: "Idle", active: "Detected", countSuffix: " Active", loading: "Reading",
                            unavailable: "Unavailable", empty: "No members", hidden: "Hidden"))
    }

    @Test func wireCompilesWithExactClosureAndTypedAdapters() throws {
        let publication = try ServerUICompositionPublication.decode(Self.fixture())
        guard case .statusRail(let rail) = publication.document.pages[0].surface.components[0],
              case .statusChip(let chip) = rail.children[0],
              case .homeWeather(_, let weather) = publication.document.dataSources[1],
              case .weatherPanel(let hourly) = publication.document.modals[1].surface.components[0] else {
            Issue.record("Expected configured primitives"); return
        }
        #expect(chip.sourceId == "fixture-status")
        #expect(chip.states.first?.appearance.glyph == .solidRGB(red: 255, green: 255, blue: 255))
        #expect(weather.weatherEntityId == "weather.demo_forecast")
        #expect(hourly.modes == [.wind, .condition, .precipitation])
        #expect(hourly.compactHours == 5)
        #expect(publication.capabilities.contains("sh.home-status@1"))
        var root = try #require(JSONSerialization.jsonObject(with: Self.fixture()) as? [String: Any])
        root["capabilities"] = publication.capabilities.filter { $0 != "sh.home-status@1" }
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
            try ServerUICompositionPublication.decode(JSONSerialization.data(withJSONObject: root))
        }
    }

    @Test func homeWireRejectsIncompatibleBindingsAmbiguousModesAndUnknownFields() throws {
        typealias E = ServerUICompositionError
        let fixture = try JSONDecoder().decode(JSONValue.self, from: Self.fixture())
        func replacing(_ value: JSONValue, path: ArraySlice<String>, with replacement: JSONValue) throws -> JSONValue {
            guard let head = path.first else { return replacement }
            switch value {
            case .object(var object):
                object[head] = try replacing(object[head] ?? .null, path: path.dropFirst(), with: replacement)
                return .object(object)
            case .array(var array):
                let index = try #require(Int(head))
                array[index] = try replacing(array[index], path: path.dropFirst(), with: replacement)
                return .array(array)
            default: throw E(.invalidValue, "")
            }
        }
        for (path, replacement, code) in [
            ("/document/pages/0/components/1/props/sourceId", JSONValue.string("fixture-status"), E.Code.bindingType),
            ("/document/dataSources/1/inputs/weatherEntityId/value", .string("switch.demo_other"), .invalidCombination),
            ("/document/dataSources/2/inputs/entityId/value", .string("script.demo_other"), .invalidCombination),
            ("/document/pages/0/components/1/props/initialMode", .string("other"), .unknownVariant),
            ("/document/pages/0/components/1/props/modes", .array([.string("condition"), .string("condition")]), .invalidCombination),
            ("/document/modals/0/components/0/children/0/props/fallback/glyph", .object([
                "type": .string("solid-rgb"), "red": .number(255), "green": .number(255), "blue": .number(255)
            ]), .capabilityManifestMismatch),
            ("/document/modals/1/components/2/props/highlights", .array([.string("wind"), .string("wind")]), .invalidCombination),
            ("/document/pages/0/components/0/props/pageId", .string("home"), .unknownField)
        ] {
            let candidate = try replacing(fixture, path: path.split(separator: "/").map(String.init)[...], with: replacement)
            #expect(throws: E(code, code == .capabilityManifestMismatch ? "/capabilities" : path)) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(candidate))
            }
        }
    }

    @Test func explicitPhysicalContactMetadataAndHelperColoursUseCanonicalFormatting() {
        var contact = configuration(.contacts, ids: ["binary_sensor.demo_window_named_sensor"], format: .room)
        contact.members = [.init(entityId: contact.entityIds[0], title: "Window-labelled door", contactCount: 2, contactKind: .door)]
        let result = ServerUIHomeStatus.project(contact) { EntityState(entityId: $0, state: "off") }
        #expect(result.text == "All Doors Closed")
        #expect(result.spoken == result.text)

        for projection in [D.HomeStatus.Projection.climate, .airQuality] {
            var config = configuration(projection, ids: ["sensor.demo_measurement"])
            config.colorEntityId = "input_text.demo_colour"
            let read: (String) -> EntityState? = {
                EntityState(entityId: $0, state: $0 == "input_text.demo_colour" ? "rgba(25, 84, 130, 0.6)" : "70°F - 74°F")
            }
            #expect(ServerUIHomeStatus.project(config, read: read).color?.rgb == 0x195482)
            #expect(ServerUIHomeStatus.project(config, redacted: true, read: read).color == nil)
            #expect(ServerUIHomeStatus.project(config, pending: true, read: read).color == nil)
        }
    }

    @Test func detailItemProjectionsReuseCanonicalContactOccupancyAndVentCopy() {
        let contact = configuration(.contacts, ids: ["binary_sensor.demo_window"], format: .item)
        let closed = ServerUIHomeStatus.project(contact) { EntityState(entityId: $0, state: "off") }
        #expect(closed.text == "Closed" && closed.spoken == "Closed")
        let occupied = ServerUIHomeStatus.project(configuration(.occupancy, ids: ["binary_sensor.demo_presence"], format: .item)) {
            EntityState(entityId: $0, state: "on")
        }
        #expect(occupied.text == "Detected" && occupied.active)
        let vent = ServerUIHomeStatus.project(configuration(.climate, ids: ["cover.demo_vent"], format: .item)) {
            EntityState(entityId: $0, state: "open", attributes: ["current_position": .number(65)])
        }
        #expect(vent.text == "Open · 65%" && vent.active && vent.color == nil)
    }

    @Test(arguments: [D.HomeStatus.Format.room, .detail])
    func climateGroupsPreferTheHelperThenUnitlessTemperatures(_ format: D.HomeStatus.Format) {
        let low = "sensor.demo_low", high = "sensor.demo_high", vent = "cover.demo_vent", helper = "input_text.demo_range"
        let climate = configuration(.climate, ids: [low, high, vent], format: format, rangeID: helper)
        let readings = [
            low: EntityState(entityId: low, state: "69.87"),
            high: EntityState(entityId: high, state: "74.56"),
            vent: EntityState(entityId: vent, state: "100")
        ]
        let range = ServerUIHomeStatus.project(climate) {
            $0 == helper ? EntityState(entityId: helper, state: "65.18°F - 70.94°F") : readings[$0]
        }
        #expect(range.text == "65.1°F - 70.9°F")
        let fallback = ServerUIHomeStatus.project(climate) {
            $0 == helper ? EntityState(entityId: helper, state: "unknown") : readings[$0]
        }
        #expect(fallback.text == "69.8 - 74.5" && fallback.spoken == fallback.text && !fallback.unavailable)
        let nonnumeric = ServerUIHomeStatus.project(climate) {
            readings[$0].map { EntityState(entityId: $0.entityId, state: $0.domain == "cover" ? $0.state : "NaN") }
        }
        #expect(nonnumeric.text == "3 sensors" && !nonnumeric.unavailable)
    }

    @Test func climateGroupsKeepMemberCountWhenEveryReadingIsLost() {
        let sensor = "sensor.demo_temp", vent = "cover.demo_vent"
        let ids = [sensor, vent]
        let read: (String) -> EntityState? = { $0 == sensor ? EntityState(entityId: sensor, state: "unknown") : nil }
        let room = configuration(.climate, ids: ids, format: .room)
        let tile = ServerUIHomeStatus.project(room, read: read)
        #expect(tile.text == "2 sensors" && tile.spoken == "2 sensors, 2 sensors unavailable")
        #expect(!tile.unavailable && !tile.active && tile.unavailableCount == 2)
        #expect(ServerUIHomeStatus.project(room, pending: true, read: read).text == "Reading")
        #expect(ServerUIHomeStatus.project(room, redacted: true, read: read).text == "Hidden")
        let detail = ServerUIHomeStatus.project(configuration(.climate, ids: ids, format: .detail), read: read)
        #expect(detail.text == "2 sensors" && !detail.unavailable)
        for format in [D.HomeStatus.Format.summary, .item] {
            let unavailable = ServerUIHomeStatus.project(configuration(.climate, ids: [sensor], format: format), read: read)
            #expect(unavailable.unavailable && unavailable.text == "Unavailable")
        }
    }

    @Test(arguments: [
        ("unknown", "9.5", "Unknown • 9.5 µg/m³", false),
        ("47.0", "unknown", "47 • Unknown", false),
        ("unavailable", "9.5", "Unavailable • 9.5 µg/m³", false),
        ("unknown", "unavailable", "Offline", true)
    ])
    func airQualityRoomDistinguishesUnknownReadingsWhileEitherMetricIsLive(
        _ aqi: String, _ pm25: String, _ expected: String, _ unavailable: Bool
    ) {
        let primary = "sensor.demo_aqi", secondary = "sensor.demo_pm25"
        let room = D.HomeStatus(projection: .airQuality, format: .room, entityIds: [primary], rangeEntityId: nil,
                                secondaryEntityId: secondary, alarmEntityId: nil, awayEntityIds: [],
                                labels: configuration(.airQuality).labels)
        let value = ServerUIHomeStatus.project(room, words: .init(unavailable: "Offline")) { id in
            switch id {
            case primary: EntityState(entityId: id, state: aqi)
            case secondary: EntityState(entityId: id, state: pm25, attributes: ["unit_of_measurement": .string("µg/m³")])
            default: nil
            }
        }
        #expect(value.text == expected && value.spoken == expected)
        #expect(value.unavailable == unavailable)
    }

    @Test func missingAndPartialSensorsNeverClaimAnAllClearHouse() {
        let c = configuration(.lights)
        #expect(ServerUIHomeStatus.project(c) { _ in nil }.unavailable)
        let partial = ServerUIHomeStatus.project(c) { id in id == "light.demo_a" ? EntityState(entityId: id, state: "off") : nil }
        #expect(partial.unavailable)
        let active = ServerUIHomeStatus.project(c) { id in id == "light.demo_a" ? EntityState(entityId: id, state: "on") : nil }
        #expect(active.text == "1 Active")
        #expect(active.spoken == "1 Active, 1 Unavailable")
        #expect(ServerUIHomeStatus.project(configuration(.lights, ids: [])) { _ in nil }.state == "empty")
        #expect(ServerUIHomeStatus.project(c, pending: true) { _ in nil }.text == "Reading")
        #expect(ServerUIHomeStatus.project(c, pending: true, redacted: true) { _ in nil }.text == "Hidden")
    }

    @Test func partialContactRoomNamesTheUnavailableSensorsOnlyInItsAccessibilityValue() {
        let open = "binary_sensor.demo_window_1"
        let offline = "binary_sensor.demo_window_2"
        let closed = "binary_sensor.demo_window_3"
        let room = configuration(.contacts, ids: [open, offline, closed], format: .room)
        func read(_ id: String) -> EntityState? {
            EntityState(entityId: id, state: id == open ? "on" : id == offline ? "unavailable" : "off")
        }
        let partial = ServerUIHomeStatus.project(room, read: read)
        #expect(partial.text == "1 Window Open")
        #expect(partial.spoken == "1 Window Open, 1 sensor unavailable")
        #expect(ServerUIHomeStatus.project(room) { $0 == closed ? nil : read($0) }.spoken
                == "1 Window Open, 2 sensors unavailable")
        #expect(ServerUIHomeStatus.project(room, words: .init(unavailable: "Offline"), read: read).spoken
                == "1 Window Open, 1 Offline")
        let noClear = ServerUIHomeStatus.project(room) { $0 == offline ? read($0) : EntityState(entityId: $0, state: "off") }
        #expect(noClear.unavailable && noClear.text == "Unavailable" && noClear.spoken == "Unavailable")
    }

    @Test(arguments: [
        ("disarmed", "off", "open-home"), ("disarmed", "on", "open-away"),
        ("armed_home", "on", "open-armed"), ("triggered", "off", "open-armed")
    ])
    func contactsUseInjectedContextAndArmedPrecedence(_ alarm: String, _ away: String, _ expected: String) {
        let value = ServerUIHomeStatus.project(configuration(.contacts, ids: ["binary_sensor.demo_door"])) { id in
            EntityState(entityId: id, state: id.hasPrefix("alarm_") ? alarm : id.hasPrefix("input_boolean.") ? away : "on")
        }
        #expect(value.state == expected)
        #expect(value.active)
    }

    @Test func roomFormattingAndClimateUseOnlyTheirExplicitMembership() {
        let room = configuration(.lights, ids: ["light.demo_a"], format: .room)
        #expect(ServerUIHomeStatus.project(room) { EntityState(entityId: $0, state: "on") }.text == "On")
        let climate = configuration(.climate, ids: ["sensor.demo_a", "sensor.demo_b"], format: .room)
        let value = ServerUIHomeStatus.project(climate) {
            EntityState(entityId: $0, state: $0 == "sensor.demo_a" ? "70.27" : "75.96",
                        attributes: ["unit_of_measurement": .string("°F")])
        }
        #expect(value.text == "70.2°F - 75.9°F")
        #expect(!value.active)
        #expect(ServerUIHomeStatus.project(configuration(.climate, ids: ["input_text.demo_range"])) {
            EntityState(entityId: $0, state: "70°F - 76°F")
        }.text == "70°F - 76°F")
        #expect(ServerUIHomeStatus.project(configuration(.airQuality, ids: ["input_text.demo_aqi"])) {
            EntityState(entityId: $0, state: "12 - 20")
        }.text == "AQI 12 - 20 · PM2.5 Unavailable")
        #expect(RoomOverview.airQualityChipSummary(aqi: nil, pm25: EntityState(entityId: "sensor.demo_pm25", state: "3.1"))
                == "AQI Unavailable · PM2.5 3.1")
    }
}

// MARK: - Actual command lifetime

@MainActor
struct ServerUIHomeLightTests {
    @Test func roomDiscSharesMemberOptimismAndKeepsItsRealLifetime() async throws {
        let caller = HomeHeldCaller(), scheduler = ManualScheduler()
        let live: [String: EntityState] = [
            "light.demo_group": EntityState(entityId: "light.demo_group", state: "off"),
            "light.demo_one": EntityState(entityId: "light.demo_one", state: "on"),
            "light.demo_two": EntityState(entityId: "light.demo_two", state: "off")
        ]
        let actions = OptimisticActions(rules: Dictionary(uniqueKeysWithValues: live.keys.map { ($0, .liveChange) }),
            caller: caller, scheduler: scheduler) { live[$0]?.state }
        let group = ServerUIHomeLightSource(entityId: "light.demo_group", memberEntityIds: ["light.demo_one", "light.demo_two"],
            caller: caller, actions: actions, readMember: { live[$0] }) { live["light.demo_group"] }
        let member = ServerUIHomeLightSource(entityId: "light.demo_one", caller: caller, actions: actions) { live["light.demo_one"] }
        let spec = group.roomPower(title: "Demo Room")
        #expect(spec.isOn == true, "A member can be on before the aggregate catches up.")
        let task = try group.performRoomPower(title: "Demo Room", expected: spec)
        #expect(member.shown?.state == "off")
        #expect(group.roomPower(title: "Demo Room").isOn == false)
        #expect(throws: ServerUIHomeLightSource.Failure.unavailable) {
            try group.performRoomPower(title: "Demo Room", expected: spec)
        }
        await caller.waitUntilStarted()
        #expect(caller.service == "turn_off" && caller.target == "light.demo_group")
        scheduler.fireAll()
        #expect(group.hasPendingIntent && group.inFlight == 1)
        caller.finish(failing: true)
        await task.value
        #expect(group.isFailed && member.shown?.state == "on")
        #expect(!group.hasPendingIntent)
    }

    @Test func actualServicePinsTheSourceAfterItsOptimismExpires() async throws {
        let caller = HomeHeldCaller()
        let scheduler = ManualScheduler()
        let model = ServerUIHomeLightSource(entityId: "light.demo_a", caller: caller, scheduler: scheduler) {
            EntityState(entityId: "light.demo_a", state: "off")
        }
        let task = try model.perform(LightControl.power("light.demo_a", on: true))
        await caller.waitUntilStarted()
        scheduler.fireAll()
        #expect(model.actions.isPending("light.demo_a") == false)
        #expect(model.inFlight == 1)
        #expect(model.hasPendingIntent)
        caller.finish()
        await task.value
        #expect(model.inFlight == 0)
        #expect(!model.hasPendingIntent)
        #expect(caller.service == "turn_on")
        #expect(caller.target == "light.demo_a")
    }

    @Test func lightRevalidatesTargetsServicesAndDimmingAndShowsFailure() async throws {
        let caller = RecordingCaller()
        let model = ServerUIHomeLightSource(entityId: "switch.demo_a", caller: caller) {
            EntityState(entityId: "switch.demo_a", state: "off")
        }
        #expect(throws: ServerUIHomeLightSource.Failure.invalidCommand) { try model.perform(LightControl.power("switch.demo_other", on: true)) }
        #expect(throws: ServerUIHomeLightSource.Failure.invalidCommand) { try model.perform(LightControl.brightness("switch.demo_a", percent: 30)) }
        #expect(caller.calls.isEmpty)
        caller.failNext = true
        await (try model.perform(LightControl.power("switch.demo_a", on: true))).value
        #expect(model.isFailed)
        #expect(model.shown?.state == "off")
    }

    @Test func aRejectionAfterOptimismExpiresStillShowsNativeFailure() async throws {
        let caller = HomeHeldCaller()
        let scheduler = ManualScheduler()
        let model = ServerUIHomeLightSource(entityId: "light.demo_a", caller: caller, scheduler: scheduler) {
            EntityState(entityId: "light.demo_a", state: "off")
        }
        let task = try model.perform(LightControl.power("light.demo_a", on: true))
        await caller.waitUntilStarted()
        scheduler.fireAll()
        caller.finish(failing: true)
        await task.value
        #expect(model.isFailed)
        #expect(model.shown?.state == "off")
        #expect(!model.hasPendingIntent)
    }
}

@MainActor
private final class HomeHeldCaller: HassServiceCalling {
    var continuation: CheckedContinuation<Void, Error>?
    var service: String?
    var target: String?
    private var started: CheckedContinuation<Void, Never>?
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        self.service = service
        target = data["entity_id"] as? String
        try await withCheckedThrowingContinuation {
            continuation = $0
            started?.resume()
            started = nil
        }
    }
    func waitUntilStarted() async {
        if continuation != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    struct Failure: Error {}
    func finish(failing: Bool = false) {
        if failing { continuation?.resume(throwing: Failure()) } else { continuation?.resume() }
        continuation = nil
    }
}
