import Foundation
@testable import HassCore
import HassTestSupport
import Testing

// MARK: - Device kinds the app no longer knows

/// The device-specific readings and controls that generic primitives replaced. This file is the one place that still spells them: a document
/// that names one is refused, a house document that still carries their leftover keys keeps loading, and the generic composition that took
/// their place compiles and sends the same calls.
@Suite struct ServerUIRemovedDeviceKindsTests {
    private typealias P = ServerUICompositionPublication
    private typealias E = ServerUICompositionError

    // MARK: Refused by the compiler

    /// An accepted corpus envelope, changed.
    private static func corpus(_ name: String, _ change: (inout [String: Any]) throws -> Void) throws -> Data {
        let bytes = try Data(contentsOf: ServerUIContractCorpusTests.directory.appendingPathComponent("accept/\(name).json"))
        var root = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        try change(&root)
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// The envelope with one more data source, last in the list; the pointer names it.
    private static func adding(_ source: [String: Any], capabilities: [String] = []) throws -> (bytes: Data, pointer: String) {
        var pointer = ""
        let bytes = try corpus("fixture-home-domains") { root in
            var document = try #require(root["document"] as? [String: Any])
            let sources = try #require(document["dataSources"] as? [[String: Any]])
            pointer = "/document/dataSources/\(sources.count)"
            document["dataSources"] = sources + [source]
            root["document"] = document
            root["capabilities"] = (try #require(root["capabilities"] as? [String]) + capabilities).sorted()
        }
        return (bytes, pointer)
    }

    private static func homeStatus(_ inputs: [String: Any]) -> [String: Any] {
        let base: [String: Any] = ["projection": "entity", "format": "room", "awayEntityIds": [String](),
                                   "entityIds": [["type": "literal", "value": "sensor.demo_level"]]]
        return ["id": "reading", "kind": "model", "model": "home-status@1", "inputs": base.merging(inputs) { $1 },
                "labels": ["idle": "Idle", "active": "On", "countSuffix": " On", "loading": "Loading", "unavailable": "Unavailable",
                           "empty": "None", "hidden": "Hidden"]]
    }

    @Test func theAirQualityProjectionIsRefused() throws {
        #expect(throws: Never.self) { try P.decode(Self.adding(Self.homeStatus([:])).bytes) }
        let (bytes, pointer) = try Self.adding(Self.homeStatus(["projection": "air-quality"]))
        #expect(throws: E(.unknownVariant, pointer + "/inputs/projection")) { try P.decode(bytes) }
    }

    @Test func aSecondReadingOnAHomeStatusSourceIsRefused() throws {
        let (bytes, pointer) = try Self.adding(Self.homeStatus(["secondaryEntityId": ["type": "literal", "value": "sensor.demo_second"]]))
        #expect(throws: E(.unknownField, pointer + "/inputs/secondaryEntityId")) { try P.decode(bytes) }
    }

    @Test func aRoomChipKeepsItsColourSourceButNotTheAirOne() throws {
        func chip(_ extra: [String]) throws -> Data {
            try Self.corpus("family-room-chip") { root in
                var document = try #require(root["document"] as? [String: Any])
                var pages = try #require(document["pages"] as? [[String: Any]])
                var nodes = try #require(pages[0]["components"] as? [[String: Any]])
                var children = try #require(nodes[0]["children"] as? [[String: Any]])
                try #require(children[1]["type"] as? String == "room-chip")
                var props = try #require(children[1]["props"] as? [String: Any])
                var sources: [String: Any] = ["colorSourceId": "source-state", "awaySourceIds": [String](), "pluralContacts": false]
                for key in extra { sources[key] = "source-state" }
                props["chipSources"] = sources
                children[1]["props"] = props
                nodes[0]["children"] = children
                pages[0]["components"] = nodes
                document["pages"] = pages
                root["document"] = document
            }
        }
        #expect(throws: Never.self) { try P.decode(chip([])) }
        #expect(throws: E(.unknownField, "/document/pages/0/components/0/children/1/props/chipSources/aqiSourceId")) {
            try P.decode(chip(["aqiSourceId"]))
        }
    }

    @Test func theAirPurifierModelAndItsCapabilityAreRefused() throws {
        let source: [String: Any] = ["id": "purifier", "kind": "model", "model": "air-purifier@1", "inputs": [
            "roomTitle": "Demo Room", "pm25EntityId": "sensor.demo_a", "aqiEntityId": "sensor.demo_b",
            "autoModeEntityId": "select.demo_auto", "fanEntityId": "fan.demo_fan", "modeEntityId": "select.demo_mode"]]
        let (bytes, pointer) = try Self.adding(source)
        #expect(throws: E(.unknownVariant, pointer + "/model")) { try P.decode(bytes) }
        #expect(!P.supportedCapabilities.contains("sh.air-purifier@1"))
        let declared = try Self.adding(source, capabilities: ["sh.air-purifier@1"]).bytes
        let error = try #require(throws: E.self) { try P.decode(declared) }
        #expect(error.code == .unsupportedCapability && error.capability == "sh.air-purifier@1")
    }

    @Test(arguments: ["purifier-mode", "purifier-auto", "purifier-speed"])
    func thePurifierControlsAreRefused(_ control: String) throws {
        let bytes = try Self.corpus("family-bathroom-fan") { root in
            var document = try #require(root["document"] as? [String: Any])
            var pages = try #require(document["pages"] as? [[String: Any]])
            var nodes = try #require(pages[0]["components"] as? [[String: Any]])
            var props = try #require(nodes[0]["props"] as? [String: Any])
            props["control"] = control
            nodes[0]["props"] = props
            pages[0]["components"] = nodes
            document["pages"] = pages
            root["document"] = document
        }
        #expect(throws: E(.unknownVariant, "/document/pages/0/components/0/props/control")) { try P.decode(bytes) }
    }

    // MARK: House document

    private static func house(_ change: (inout [String: Any]) throws -> Void) throws -> Data {
        var root = try #require(JSONSerialization.jsonObject(with: DemoHouse.config.encoded()) as? [String: Any])
        try change(&root)
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// The two lists the app stopped reading, whatever they hold: ignored, so a house document that still carries them loads as if it did not.
    @Test func leftoverListsInAHouseDocumentAreIgnored() throws {
        let bytes = try Self.house { root in
            var rooms = try #require(root["rooms"] as? [String: Any]), devices = try #require(root["roomDevices"] as? [String: Any])
            #expect(rooms["airQualityRooms"] == nil && devices["airPurifiers"] == nil, "the app no longer writes them")
            rooms["airQualityRooms"] = [["title": "Demo Room", "aqiEntityId": "sensor.demo_a", "colorEntityId": "input_text.demo_c",
                                         "pm25EntityId": "sensor.demo_b"]]
            devices["airPurifiers"] = [["roomTitle": "Demo Room", "pm25EntityId": "sensor.demo_b"]]
            root["rooms"] = rooms
            root["roomDevices"] = devices
        }
        #expect(try HouseConfig.decode(bytes) == DemoHouse.config)
    }

    /// The status chip names a sheet and a tone the app no longer has, so it must leave the house document before this app is installed.
    @Test(arguments: [("sheet", "airQuality"), ("tone", "air")])
    func aStatusChipNamingARemovedSheetOrToneRefusesTheHouseDocument(_ key: String, _ value: String) throws {
        let bytes = try Self.house { root in
            var home = try #require(root["home"] as? [String: Any])
            var chips = try #require(home["statusChips"] as? [[String: Any]])
            chips[0][key] = value
            home["statusChips"] = chips
            root["home"] = home
        }
        #expect(throws: (any Error).self) { try HouseConfig.decode(bytes) }
    }

    // MARK: What stays

    @Test func theRoomCardOfKindAirCompilesAndResolvesAsBefore() throws {
        let bytes = try Self.corpus("fixture-home-domains") { root in
            var document = try #require(root["document"] as? [String: Any])
            var pages = try #require(document["pages"] as? [[String: Any]])
            var nodes = try #require(pages[0]["components"] as? [[String: Any]])
            nodes.append(["id": "demo-card", "title": "Demo Fan", "type": "room-card", "layout": ["span": 1],
                          "icon": ["type": "sf-symbol", "name": "fan", "rendering": "canonical", "unavailable": "fallback"],
                          "binding": ["sourceId": "demo-fan", "projection": "room-state@1"],
                          "props": ["kind": "air", "showState": true, "subtitleSourceIds": [String](), "activeStates": [String](),
                                    "disabledStates": [String](), "stateLabels": [String]()]])
            pages[0]["components"] = nodes
            document["pages"] = pages
            document["dataSources"] = try #require(document["dataSources"] as? [[String: Any]])
                + [["id": "demo-fan", "kind": "ha-entity", "entityId": ["type": "literal", "value": "fan.demo_card"]]]
            root["document"] = document
        }
        let publication = try P.decode(bytes)
        guard case .roomCard(let definition)? = publication.document.pages[0].surface.components.last else {
            Issue.record("Expected a room card"); return
        }
        let card = ServerUIRooms.card(definition, entityId: "fan.demo_card")
        #expect(card.kind == .air && card.kind.tone == .air)
        for (state, line) in [("on", "On"), ("off", "Off")] {
            let entity = EntityState(entityId: card.entityId, state: state)
            let display = RoomCardDisplay.resolve(card, entity: entity, subtitle: RoomFormat.cardState(card, entity))
            #expect(display.subtitle == line && !display.isUnavailable)
        }
    }

    // MARK: The generic composition that replaced them

    private struct Reader: ServerUIReading {
        var mode: String
        func read(sourceId: String, path: [String]) -> ServerUIReadResult {
            switch (sourceId, path) {
            case ("demo-mode", ["state"]): .value(.string(mode))
            case ("demo-program", ["state"]): .value(.string("Quiet"))
            case ("guest-fan", ["attributes", "percentage"]): .value(.number(33))
            default: .unavailable
            }
        }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        var viewer: ServerUIViewer? { nil }
        var controlValue: JSONValue? { nil }
    }

    /// Two selects and a fan speed authored with nothing device-specific; the second select shows in one mode and the speed in the other.
    @Test func genericChoicesShowSelectAndSendByAuthoredRules() throws {
        let page = try P.decode(Self.corpus("grammar-bound-choice-visible-when") { _ in }).document.pages[2]
        let controls = page.surface.components.compactMap { if case .boundControl(let value) = $0 { value } else { nil } }
        try #require(controls.map(\.kind) == [.choice, .choice, .choice])
        let manual = Reader(mode: "Manual"), auto = Reader(mode: "Auto"), unknown = Reader(mode: "unavailable")
        func selected(_ control: ServerUICompositionDocument.BoundControl, _ reader: Reader) -> [String] {
            control.options.filter { ServerUISelection($0.selectedWhen).isSelected(reader) }.map(\.id)
        }
        #expect(selected(controls[0], manual) == ["manual"] && selected(controls[0], auto) == ["auto"])
        #expect(selected(controls[1], auto) == ["quiet"])
        #expect(selected(controls[2], manual) == ["low"], "a numeric attribute matches its text")
        func shown(_ reader: Reader) throws -> [Bool] {
            try controls.dropFirst().map { try #require($0.node.visibleWhen).isShown(reader, previous: nil) }
        }
        #expect(try shown(manual) == [false, true])
        #expect(try shown(auto) == [true, false])
        #expect(try shown(unknown) == [false, false])
        let calls = controls.flatMap(\.actions).compactMap { $0.resolve(manual) }
        #expect(calls.map { "\($0.domain).\($0.service)" }
                == Array(repeating: "select.select_option", count: 4) + Array(repeating: "fan.set_percentage", count: 3))
        func option(_ entity: String, _ value: String) -> [String: JSONValue] { ["entity_id": .string(entity), "option": .string(value)] }
        func speed(_ value: Double) -> [String: JSONValue] { ["entity_id": .string("fan.demo_bath_fan"), "percentage": .number(value)] }
        #expect(calls.map(\.data) == [option("select.demo_mode", "Manual"), option("select.demo_mode", "Auto"),
                                      option("select.demo_program", "Default"), option("select.demo_program", "Quiet"),
                                      speed(0), speed(33), speed(100)])
    }
}
