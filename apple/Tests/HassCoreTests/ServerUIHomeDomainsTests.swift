import Foundation
import Testing
@testable import HassCore

// MARK: - Complete domain composition conformance

struct ServerUIHomeDomainsTests {
    static func fixture() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("ServerUIHomeDomainsFixture.json"))
    }

    @Test func completeSyntheticDomainRecipesCompileWithoutControllerRouting() throws {
        let publication = try ServerUICompositionPublication.decode(Self.fixture())
        #expect(publication.document.pages.contains { $0.surface.id == "page-home" })
        #expect(publication.document.pages.contains { $0.surface.id == "hc-predictive-detail" })
        #expect(publication.document.modals.contains { $0.surface.id == "hc-climate-sheet" })
        #expect(publication.capabilities.contains("sh.camera-viewer@1"))
        #expect(publication.capabilities.contains("sh.room-visibility@1"))
        #expect(publication.capabilities.contains("sh.climate-link@1"))
        #expect(publication.capabilities.contains("sh.climate-room-tile@1"))
    }

    @Test func roomCardsRefuseTheDeletedPowerField() throws {
        var root = try #require(JSONSerialization.jsonObject(with: Self.fixture()) as? [String: Any])
        var document = try #require(root["document"] as? [String: Any])
        var pages = try #require(document["pages"] as? [[String: Any]])
        var components = try #require(pages[4]["components"] as? [[String: Any]])
        var section = try #require(components[2]["children"] as? [[String: Any]])
        var grid = try #require(section[0]["children"] as? [[String: Any]])
        var tile = grid[0]
        var props = try #require(tile["props"] as? [String: Any])
        props["power"] = ["sourceId": "missing"]
        tile["props"] = props
        grid[0] = tile
        section[0]["children"] = grid
        components[2]["children"] = section
        pages[4]["components"] = components
        document["pages"] = pages
        root["document"] = document
        #expect(throws: ServerUICompositionError(.unknownField, "/document/pages/4/components/2/children/0/children/0/props/power")) {
            try ServerUICompositionPublication.decode(JSONSerialization.data(withJSONObject: root))
        }
    }

    @Test func overviewRetainsNavigationAndRefusesIndependentPower() throws {
        typealias Publication = ServerUICompositionPublication
        let bytes = try Data(contentsOf: ServerUIContractCorpusTests.directory
            .appendingPathComponent("accept/tile-ink-default-room-overview-tile.json"))
        let generic = try Publication.decode(bytes)
        let original = try JSONDecoder().decode(JSONValue.self, from: bytes)
        guard case .object(var envelope) = original, case .object(var doc) = envelope["document"],
              case .array(var pages) = doc["pages"], case .object(var page) = pages[2],
              case .object(var tile) = page["components"]?.array?.first, case .object(var props) = tile["props"] else { throw CocoaError(.fileReadCorruptFile) }

        func read(_ node: [String: JSONValue]) throws -> Publication {
            page["components"] = .array([.object(node)])
            pages[2] = .object(page)
            doc["pages"] = .array(pages)
            envelope["document"] = .object(doc)
            return try Publication.decode(JSONEncoder().encode(JSONValue.object(envelope)))
        }
        tile["action"] = .object(["type": "push", "pageId": "page-lattice", "arguments": .object([:]), "origin": "sender", "duplicate": "reuse-nearest"])
        guard case .roomOverviewTile(let overview) = try read(tile).document.pages[2].surface.components[0] else {
            Issue.record("Expected a room overview tile"); return
        }
        #expect(overview.chip.node.id == "room")
        props["powerSourceId"] = "unrelated"
        tile["props"] = .object(props)
        #expect(throws: ServerUICompositionError(.unknownField, "/document/pages/2/components/0/props/powerSourceId")) {
            try read(tile)
        }
        #expect(generic.capabilities.contains("sh.room-overview-tile@1"))
    }

    @MainActor @Test func occupiedOnlyRecipeDoesNotRequireSelectedRoomTracking() throws {
        let publication = try ServerUICompositionPublication.decode(Self.fixture())
        let config = try #require(publication.document.dataSources.compactMap { source -> ServerUIClimateSource? in
            if case .climate(let id, let config) = source, id.hasPrefix("hc-track-occupied-") { return config }
            return nil
        }.first)
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: config.entityId, state: "off")])
        let adapter = ServerUIClimateAdapter(configuration: config, store: store, caller: RecordingCaller())
        #expect(adapter.isEnabled, "Occupied Only is independent of selected-room tracking.")
    }

    @Test func expandedSourceInventoryStillHasAnExactBound() throws {
        var root = try #require(JSONSerialization.jsonObject(with: Self.fixture()) as? [String: Any])
        var document = try #require(root["document"] as? [String: Any])
        var sources = try #require(document["dataSources"] as? [[String: Any]])
        while sources.count < 1_000 {
            sources.append(["id": "extra-source-\(sources.count)", "kind": "ha-entity",
                            "entityId": ["type": "literal", "value": "sensor.demo_extra_\(sources.count)"]])
        }
        document["dataSources"] = sources
        root["document"] = document
        _ = try ServerUICompositionPublication.decode(JSONSerialization.data(withJSONObject: root))
        sources.append(["id": "one-too-many", "kind": "ha-entity",
                        "entityId": ["type": "literal", "value": "sensor.demo_overflow"]])
        document["dataSources"] = sources
        root["document"] = document
        #expect(throws: ServerUICompositionError(.limitExceeded, "/document/dataSources")) {
            try ServerUICompositionPublication.decode(JSONSerialization.data(withJSONObject: root))
        }
    }

    @Test func visibilityRequiresAReadableModel() throws {
        var root = try #require(JSONSerialization.jsonObject(with: Self.fixture()) as? [String: Any])
        var document = try #require(root["document"] as? [String: Any])
        var sources = try #require(document["dataSources"] as? [[String: Any]])
        let index = try #require(sources.firstIndex { $0["id"] as? String == "hc-guests-status" })
        sources[index] = ["id": "hc-guests-status", "kind": "model", "model": "home-weather@1",
                          "inputs": ["weatherEntityId": ["type": "literal", "value": "weather.demo_guest"],
                                     "sunEntityId": ["type": "literal", "value": "sun.demo_guest"],
                                     "airQualityEntityId": ["type": "literal", "value": "sensor.demo_guest"],
                                     "units": "source@1"]]
        document["dataSources"] = sources
        root["document"] = document
        let error = try #require(throws: ServerUICompositionError.self) {
            try ServerUICompositionPublication.decode(JSONSerialization.data(withJSONObject: root))
        }
        #expect(error.code == .bindingType)
    }

    @Test func privateProductionRecipeCompilesWhenExplicitlySupplied() throws {
        guard let path = ProcessInfo.processInfo.environment["SDUI_HOME_PUBLICATION"] else { return }
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: URL(fileURLWithPath: path)))
        #expect(publication.document.dataSources.count > 100)
        #expect(publication.document.pages.contains { $0.surface.id == "page-climate" })
    }

    @Test func singleMemberFormattingRejectsAmbiguousMultipleTargets() throws {
        var root = try #require(JSONSerialization.jsonObject(with: Self.fixture()) as? [String: Any])
        var document = try #require(root["document"] as? [String: Any])
        var sources = try #require(document["dataSources"] as? [[String: Any]])
        let index = try #require(sources.firstIndex { ($0["inputs"] as? [String: Any])?["format"] as? String == "item" })
        var inputs = try #require(sources[index]["inputs"] as? [String: Any])
        var ids = try #require(inputs["entityIds"] as? [[String: String]])
        ids.append(["type": "literal", "value": "sensor.demo_unexpected_second_member"])
        inputs["entityIds"] = ids
        sources[index]["inputs"] = inputs
        document["dataSources"] = sources
        root["document"] = document
        #expect(throws: ServerUICompositionError(.invalidCombination, "/document/dataSources/\(index)/inputs/entityIds")) {
            try ServerUICompositionPublication.decode(JSONSerialization.data(withJSONObject: root))
        }
    }
}
