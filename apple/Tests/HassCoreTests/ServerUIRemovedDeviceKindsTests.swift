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

    /// The home fixture with one more room card, last on its first page; the pointer names it.
    private static func withRoomCard(kind: String, entityId: String) throws -> (bytes: Data, pointer: String) {
        var pointer = ""
        let bytes = try corpus("fixture-home-domains") { root in
            var document = try #require(root["document"] as? [String: Any])
            var pages = try #require(document["pages"] as? [[String: Any]])
            var nodes = try #require(pages[0]["components"] as? [[String: Any]])
            pointer = "/document/pages/0/components/\(nodes.count)"
            nodes.append(["id": "demo-card", "title": "Demo Card", "type": "room-card", "layout": ["span": 1],
                          "icon": ["type": "sf-symbol", "name": "fan", "rendering": "canonical", "unavailable": "fallback"],
                          "binding": ["sourceId": "demo-card-source", "projection": "room-state@1"],
                          "props": ["kind": kind, "showState": true, "subtitleSourceIds": [String](), "activeStates": [String](),
                                    "disabledStates": [String](), "stateLabels": [String]()]])
            pages[0]["components"] = nodes
            document["pages"] = pages
            document["dataSources"] = try #require(document["dataSources"] as? [[String: Any]])
                + [["id": "demo-card-source", "kind": "ha-entity", "entityId": ["type": "literal", "value": entityId]]]
            root["document"] = document
        }
        return (bytes, pointer)
    }

    private static func homeStatus(_ inputs: [String: Any]) -> [String: Any] {
        let base: [String: Any] = ["projection": "entity", "format": "room", "entityIds": [["type": "literal", "value": "sensor.demo_level"]]]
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

    /// `family-room-chip` with its one room chip's props changed.
    private static func roomChip(_ change: (inout [String: Any]) -> Void) throws -> Data {
        try corpus("family-room-chip") { root in
            var document = try #require(root["document"] as? [String: Any])
            var pages = try #require(document["pages"] as? [[String: Any]])
            var nodes = try #require(pages[0]["components"] as? [[String: Any]])
            var children = try #require(nodes[0]["children"] as? [[String: Any]])
            try #require(children[1]["type"] as? String == "room-chip")
            var props = try #require(children[1]["props"] as? [String: Any])
            change(&props)
            children[1]["props"] = props
            nodes[0]["children"] = children
            pages[0]["components"] = nodes
            document["pages"] = pages
            root["document"] = document
        }
    }

    private static let chipProps = "/document/pages/0/components/0/children/1/props"

    /// The chip's own alarm, away and reading sources: a chip follows its state, and Home Assistant says what that state is.
    @Test func aRoomChipHasNoSourcesOfItsOwn() throws {
        #expect(throws: Never.self) { try P.decode(Self.roomChip { _ in }) }
        #expect(throws: E(.unknownField, Self.chipProps + "/chipSources")) {
            try P.decode(Self.roomChip { $0["chipSources"] = ["awaySourceIds": [String](), "pluralContacts": false] })
        }
    }

    /// Doors and windows are ordinary tiles and chips: no projection, card kind or quiet line of their own.
    @Test func theContactProjectionAndItsInputsAreRefused() throws {
        let (projection, pointer) = try Self.adding(Self.homeStatus(["projection": "contacts"]))
        #expect(throws: E(.unknownVariant, pointer + "/inputs/projection")) { try P.decode(projection) }
        let door: [String: Any] = ["type": "literal", "value": "binary_sensor.demo_door"]
        for (key, value) in [("awayEntityIds", [door] as Any), ("alarmEntityId", ["type": "literal", "value": "alarm_control_panel.demo_panel"]),
                             ("members", [["entityId": door, "title": "Door", "contactCount": 1, "contactKind": "door"]])] {
            let (bytes, at) = try Self.adding(Self.homeStatus([key: value]))
            #expect(throws: E(.unknownField, at + "/inputs/\(key)")) { try P.decode(bytes) }
        }
    }

    @Test func theContactKindIsRefusedOnChipsAndCards() throws {
        #expect(throws: E(.unknownVariant, Self.chipProps + "/kind")) { try P.decode(Self.roomChip { $0["kind"] = "contact" }) }
        let (card, pointer) = try Self.withRoomCard(kind: "contact", entityId: "binary_sensor.demo_door")
        #expect(throws: E(.unknownVariant, pointer + "/props/kind")) { try P.decode(card) }
    }

    @Test func anOverviewTileHasNoQuietContactLine() throws {
        let bytes = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ServerUIHomeFixture.json"))
        #expect(throws: Never.self) { try P.decode(bytes) }
        let marked = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: #""props": {"sourceId": "fixture-status", "states": []"#,
                                                                                 with: #""props": {"hidesContactSubtitle": true, "sourceId": "fixture-status", "states": []"#)
        let error = try #require(throws: E.self) { try P.decode(Data(marked.utf8)) }
        #expect(error.code == .unknownField && error.pointer.hasSuffix("/hidesContactSubtitle"))
    }

    @Test func theClimateProjectionAndItsColourEntityAreRefused() throws {
        let (projection, pointer) = try Self.adding(Self.homeStatus(["projection": "climate"]))
        #expect(throws: E(.unknownVariant, pointer + "/inputs/projection")) { try P.decode(projection) }
        let (colour, colourPointer) = try Self.adding(Self.homeStatus(["colorEntityId": ["type": "literal", "value": "input_text.demo_colour"]]))
        #expect(throws: E(.unknownField, colourPointer + "/inputs/colorEntityId")) { try P.decode(colour) }
    }

    /// `climate` named a temperature sensor; the vent is a cover with a kind of its own, and stays.
    @Test func theClimateKindIsRefusedOnChipsAndCardsWhileTheVentStays() throws {
        #expect(throws: E(.unknownVariant, Self.chipProps + "/kind")) { try P.decode(Self.roomChip { $0["kind"] = "climate" }) }
        #expect(throws: Never.self) { try P.decode(Self.roomChip { $0["kind"] = "vent" }) }
        let (card, pointer) = try Self.withRoomCard(kind: "climate", entityId: "sensor.demo_card")
        #expect(throws: E(.unknownVariant, pointer + "/props/kind")) { try P.decode(card) }
        #expect(throws: Never.self) { try P.decode(Self.withRoomCard(kind: "vent", entityId: "cover.demo_card").bytes) }
    }

    @Test func theClimateActionToneIsRefused() throws {
        #expect(throws: E(.unknownField, Self.chipProps + "/climateActionTone")) {
            try P.decode(Self.roomChip { $0["climateActionTone"] = true })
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
        let bytes = try Self.fanControl { $0["control"] = control }
        #expect(throws: E(.unknownVariant, "/document/pages/0/components/0/props/control")) { try P.decode(bytes) }
    }

    // MARK: The humidifier kinds

    @Test func theHumidifierModelItsCardAndItsCapabilitiesAreRefused() throws {
        let source: [String: Any] = ["id": "old", "kind": "model", "model": "humidifier@1", "inputs": ["powerEntityId": "switch.demo_old"]]
        let (bytes, pointer) = try Self.adding(source)
        #expect(throws: E(.unknownVariant, pointer + "/model")) { try P.decode(bytes) }
        #expect(!P.supportedCapabilities.contains { $0.contains("humidifier") })
        let declared = try Self.adding(source, capabilities: ["sh.humidifier@1"]).bytes
        let error = try #require(throws: E.self) { try P.decode(declared) }
        #expect(error.code == .unsupportedCapability && error.capability == "sh.humidifier@1")
        #expect(throws: E(.unknownVariant, Self.chipProps + "/kind")) { try P.decode(Self.roomChip { $0["kind"] = "humidifier" }) }
        let (card, at) = try Self.withRoomCard(kind: "humidifier", entityId: "switch.demo_old")
        #expect(throws: E(.unknownVariant, at + "/props/kind")) { try P.decode(card) }
    }

    /// The first fan control of `family-bathroom-fan`, its props changed.
    private static func fanControl(_ change: (inout [String: Any]) -> Void) throws -> Data {
        try corpus("family-bathroom-fan") { root in
            var document = try #require(root["document"] as? [String: Any])
            var pages = try #require(document["pages"] as? [[String: Any]])
            var nodes = try #require(pages[0]["components"] as? [[String: Any]])
            var props = try #require(nodes[0]["props"] as? [String: Any])
            change(&props)
            nodes[0]["props"] = props
            pages[0]["components"] = nodes
            document["pages"] = pages
            root["document"] = document
        }
    }

    @Test(arguments: ["humidifier-power", "humidifier-mist", "humidifier-mode", "humidifier-target", "humidifier-warm", "humidifier-timer",
                      "humidifier-info", "humidifier-scheduling", "humidifier-fault-notice"])
    func theHumidifierControlsAreRefused(_ control: String) throws {
        #expect(throws: E(.unknownVariant, "/document/pages/0/components/0/props/control")) { try P.decode(Self.fanControl { $0["control"] = control }) }
    }

    /// The words and options only a humidifier read are no longer part of a room device control.
    @Test func theHumidifierFieldsOfARoomDeviceControlAreRefused() throws {
        let props = "/document/pages/0/components/0/props"
        for key in ["presentation", "faultFeedback", "info"] {
            #expect(throws: E(.unknownField, "\(props)/\(key)")) { try P.decode(Self.fanControl { $0[key] = "shared" }) }
        }
        for key in ["sleep", "tankFault", "waterFault", "invalidTarget", "highTarget"] {
            #expect(throws: E(.unknownField, "\(props)/labels/\(key)")) {
                try P.decode(Self.fanControl { $0["labels"] = (($0["labels"] as? [String: Any]) ?? [:]).merging([key: "Old"]) { $1 } })
            }
        }
    }

    // MARK: The security system kinds

    /// The home fixture with `node` as the last component of its first page; the pointer names it.
    private static func withNode(_ node: [String: Any]) throws -> (bytes: Data, pointer: String) {
        var pointer = ""
        let bytes = try corpus("fixture-home-domains") { root in
            var document = try #require(root["document"] as? [String: Any])
            var pages = try #require(document["pages"] as? [[String: Any]])
            var nodes = try #require(pages[0]["components"] as? [[String: Any]])
            pointer = "/document/pages/0/components/\(nodes.count)"
            nodes.append(node.merging(["id": "old", "title": "Old", "layout": ["span": 1]]) { $1 })
            pages[0]["components"] = nodes
            document["pages"] = pages
            root["document"] = document
        }
        return (bytes, pointer)
    }

    private static var shield: [String: Any] { ["type": "sf-symbol", "name": "shield", "rendering": "canonical", "unavailable": "fallback"] }
    private static var look: [String: Any] { ["icon": shield, "fill": ["type": "solid-rgb", "red": 1, "green": 2, "blue": 3], "text": "Off"] }

    @Test(arguments: ["alarm-panel", "door-tile"])
    func theSecurityNodesAreRefused(_ type: String) throws {
        let (bytes, pointer) = try Self.withNode(["type": type, "props": ["sourceId": "x", "states": [String](), "fallback": Self.look]])
        #expect(throws: E(.unknownVariant, pointer + "/type")) { try P.decode(bytes) }
    }

    @Test(arguments: [("alarm-mode@1", "sh.alarm-mode@1"), ("security-door@1", "sh.security-door@1")])
    func theSecurityModelsAndTheirCapabilitiesAreRefused(_ model: String, _ capability: String) throws {
        let source: [String: Any] = ["id": "old", "kind": "model", "model": model, "inputs": ["entityId": ["type": "literal", "value": "lock.demo_old"]]]
        let (bytes, pointer) = try Self.adding(source)
        #expect(throws: E(.unknownVariant, pointer + "/model")) { try P.decode(bytes) }
        let declared = try Self.adding(source, capabilities: [capability]).bytes
        let error = try #require(throws: E.self) { try P.decode(declared) }
        #expect(error.code == .unsupportedCapability && error.capability == capability)
        #expect(!P.supportedCapabilities.contains("sh.alarm-panel@1"))
    }

    @Test func theAlarmFieldsOfOtherPartsAreRefused() throws {
        let (status, statusPointer) = try Self.adding(Self.homeStatus(["alarmEntityId": ["type": "literal", "value": "sensor.demo_second"]]))
        #expect(throws: E(.unknownField, statusPointer + "/inputs/alarmEntityId")) { try P.decode(status) }
        let (tile, tilePointer) = try Self.withNode(["type": "navigation-tile", "icon": Self.shield, "props": [
            "family": "neutral", "selected": "none", "subtitle": ["type": "literal", "value": ""], "alarm": ["sourceId": "x", "states": [String](), "fallback": Self.look]],
            "action": ["type": "push", "pageId": "page-home", "arguments": [String: Any](), "origin": "sender", "duplicate": "reuse-nearest"]])
        #expect(throws: E(.unknownField, tilePointer + "/props/alarm")) { try P.decode(tile) }
    }

    // MARK: House document

    private static func house(_ change: (inout [String: Any]) throws -> Void) throws -> Data {
        var root = try #require(JSONSerialization.jsonObject(with: DemoHouse.config.encoded()) as? [String: Any])
        try change(&root)
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// The lists and keys the app stopped reading, whatever they hold: ignored, so a house document that still carries them loads as if it did not.
    @Test func leftoverListsInAHouseDocumentAreIgnored() throws {
        let bytes = try Self.house { root in
            var rooms = try #require(root["rooms"] as? [String: Any]), devices = try #require(root["roomDevices"] as? [String: Any])
            var home = try #require(root["home"] as? [String: Any]), climate = try #require(root["climate"] as? [String: Any])
            var security = try #require(root["security"] as? [String: Any])
            #expect(home["statusChips"] == nil && climate["contactSensors"] == nil && security["contactSensorsEntityId"] == nil)
            home["statusChips"] = [["title": "Doors", "icon": "mdi:door", "entityId": "binary_sensor.demo_doors", "tone": "contact", "sheet": "contacts"]]
            climate["contactSensors"] = [["title": "Door", "entityId": "binary_sensor.demo_door"]]
            security["contactSensorsEntityId"] = "binary_sensor.demo_doors"
            root["home"] = home
            root["climate"] = climate
            root["security"] = security
            #expect(["airQualityRooms", "climateGroups", "contactGroups"].allSatisfy { rooms[$0] == nil } && devices["airPurifiers"] == nil, "the app no longer writes them")
            rooms["climateGroups"] = [["title": "Demo Room", "entityId": "input_text.demo_range", "colorEntityId": "input_text.demo_c",
                                       "items": [["title": "Demo Sensor", "entityId": "sensor.demo_t", "climateActionTone": true]]]]
            rooms["contactGroups"] = [["room": "Demo Room", "items": [["title": "Door", "entityId": "binary_sensor.demo_door", "contactCount": 1]]]]
            rooms["airQualityRooms"] = [["title": "Demo Room", "aqiEntityId": "sensor.demo_a", "colorEntityId": "input_text.demo_c",
                                         "pm25EntityId": "sensor.demo_b"]]
            devices["airPurifiers"] = [["roomTitle": "Demo Room", "pm25EntityId": "sensor.demo_b"]]
            var pages = try #require(rooms["pages"] as? [[String: Any]]), sections = try #require(pages[0]["sections"] as? [[String: Any]])
            var cards = try #require(sections[0]["cards"] as? [[String: Any]])
            #expect(cards[0]["climateActionTone"] == nil)
            cards[0]["climateActionTone"] = true
            sections[0]["cards"] = cards
            pages[0]["sections"] = sections
            rooms["pages"] = pages
            root["rooms"] = rooms
            root["roomDevices"] = devices
        }
        #expect(try HouseConfig.decode(bytes) == DemoHouse.config)
    }

    /// The alarm and door keys the Security screen once read. The Studio's layout names both now.
    @Test func leftoverSecurityKeysInAHouseDocumentAreIgnored() throws {
        let bytes = try Self.house { root in
            var section = try #require(root["security"] as? [String: Any])
            #expect(["alarmEntityId", "garageDoors"].allSatisfy { section[$0] == nil }, "the app no longer writes them")
            section["alarmEntityId"] = "alarm_control_panel.demo_old"
            section["garageDoors"] = [["title": "Demo Door", "entityId": "cover.demo_old"]]
            root["security"] = section
        }
        #expect(try HouseConfig.decode(bytes) == DemoHouse.config)
    }

    /// A room card of a removed kind refuses the house document too, so those cards go before this app is installed.
    @Test(arguments: ["climate", "contact"])
    func aRoomCardOfARemovedKindRefusesTheHouseDocument(_ kind: String) throws {
        let bytes = try Self.house { root in
            var rooms = try #require(root["rooms"] as? [String: Any])
            var pages = try #require(rooms["pages"] as? [[String: Any]]), sections = try #require(pages[0]["sections"] as? [[String: Any]])
            var cards = try #require(sections[0]["cards"] as? [[String: Any]])
            cards[0]["kind"] = kind
            sections[0]["cards"] = cards
            pages[0]["sections"] = sections
            rooms["pages"] = pages
            root["rooms"] = rooms
        }
        #expect(throws: (any Error).self) { try HouseConfig.decode(bytes) }
    }

    // MARK: What stays

    @Test func theRoomCardOfKindAirCompilesAndResolvesAsBefore() throws {
        let bytes = try Self.withRoomCard(kind: "air", entityId: "fan.demo_card").bytes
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

    private static func all(_ components: [ServerUICompositionDocument.Component]) -> [ServerUICompositionDocument.Component] {
        components.flatMap { [$0] + all($0.childComponents) }
    }

    /// What the generic reading and the bound colour read: one sensor with its unit, and one text entity that holds a colour.
    private struct Reading: ServerUIReading {
        var state: String
        func read(sourceId: String, path: [String]) -> ServerUIReadResult {
            let known = state != "unknown" && state != "unavailable"
            return switch (sourceId, path) {
            case ("temp", ["state"]) where known, ("hc-status-climate-color", ["state"]) where known: .value(.string(state))
            case ("temp", ["attributes", "unit_of_measurement"]): .value(.string("°F"))
            default: .unavailable
            }
        }
        func readRaw(sourceId: String) -> ServerUIReadResult { .value(.string(state)) }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        var viewer: ServerUIViewer? { nil }
        var controlValue: JSONValue? { nil }
    }

    /// A state tile's subtitle cuts the reading to one place, keeps the sensor's own unit and says why there is no number.
    @Test(arguments: [("71.89", "71.8°F"), ("68.12", "68.1°F"), ("70", "70.0°F"), ("-3.78", "-3.7°F"),
                      ("unknown", "Unknown"), ("unavailable", "Unavailable")])
    func aStateTileDrawsATruncatedReadingWithItsUnit(_ state: String, _ line: String) throws {
        let pages = try P.decode(Self.corpus("grammar-state-tile-reading-with-unit") { _ in }).document.pages
        let tile = try #require(pages.flatMap { Self.all($0.surface.components) }.compactMap { component in
            if case .stateTile(let tile) = component, tile.node.id == "reading" { tile } else { nil }
        }.first)
        let subtitle = try #require(tile.parts.subtitle)
        #expect(ServerUIStringResolver.resolve(subtitle, read: { _ in .unavailable }, in: Reading(state: state)) == .value(.string(line)))
    }

    /// The climate chip is an `entity` status with a bound colour; the colour is clamped, and text that is no colour gives the fallback.
    @Test func aStatusChipTakesItsFillFromABoundColour() throws {
        let home = try P.decode(Self.corpus("fixture-home-domains") { _ in }).document.pages[0]
        let chip = try #require(Self.all(home.surface.components).compactMap { component in
            if case .statusChip(let chip) = component, chip.node.id == "hc-chip-2" { chip } else { nil }
        }.first)
        let clamped = ServerUIColorText.clamped(try #require(ServerUIColorText.parse("rgb(0, 200, 120)")), role: .fill)
        #expect(chip.fallback.resolve(in: Reading(state: "rgb(0, 200, 120)")).fill
                == .solidRGB(red: clamped.red, green: clamped.green, blue: clamped.blue))
        #expect(chip.fallback.resolve(in: Reading(state: "unavailable")).fill == chip.fallback.fill)
        #expect(chip.fallback.resolve(in: Reading(state: "71.4")).fill == chip.fallback.fill)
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
