import CryptoKit
import HassCore
import HassDemoHouse
import UIKit
import XCTest
@testable import HassUI

// MARK: - Preview stand-ins

/// The preview route must accept every document the live route accepts, drawing the surfaces' own unavailable states.
///
/// Placeholder ids only. The same assertions run at the iPhone, Duo and iPad widths.
@MainActor
final class ServerUIPreviewPlaceholderTests: XCTestCase {
    static let checkItem = "input_boolean.preview_placeholder_check"
    private var directory: URL!

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appendingPathComponent("ServerUIPreviewPlaceholderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try FileManager.default.removeItem(at: directory)
    }

    // MARK: Fixture

    /// The Home fixture (weather source and panel) with a camera source and tile, an away provider and one vacation check.
    static func json(checkItem: String = checkItem) throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let tests = apple.appendingPathComponent("Tests/HassCoreTests")
        var root = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: tests.appendingPathComponent("ServerUIHomeFixture.json")))

        root = try ServerUIRendererFixture.changing(root, path: "/document/assets", to: .array([]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/theme/background",
            to: .object(["type": "solid", "token": "shell-base@1"]))
        root = try ServerUIRendererFixture.changing(root, path: "/assetManifestSha256",
            to: .string(SHA256.hash(data: Data("[]".utf8)).map { String(format: "%02x", $0) }.joined()))
        let away: JSONValue = .object(["id": "fixture-away", "kind": "model", "model": "settings-provider@1",
            "inputs": .object(["providerId": "away", "domain": "away"])])
        let sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources",
            to: .array(sources + [away]))
        let tile: JSONValue = .object(["id": "demo-camera-tile", "title": "Camera", "type": "text", "layout": .object(["span": .number(1)]), "props": .object(["value": .object(["type": "literal", "value": "Camera"]), "style": "body", "unavailableText": "Camera"])])
        let modals = try XCTUnwrap(root["document"]?["modals"]?.array)
        guard case .object(var viewerModal)? = modals.first else { throw NSError(domain: "PlaceholderFixture", code: 2) }
        viewerModal["id"] = "fixture-camera-viewer"
        viewerModal["components"] = .array([])
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals", to: .array(modals + [.object(viewerModal)]))
        let symbol: JSONValue = .object(["type": "sf-symbol", "name": "checkmark.circle", "rendering": "canonical", "unavailable": "reject"])
        let check: JSONValue = .object(["id": "fixture-vacation-check", "title": "Placeholder task", "type": "settings-control",
            "layout": .object(["span": .number(1)]), "icon": symbol,
            "props": .object(["sourceId": "fixture-away", "kind": "vacation-check", "item": .string(checkItem), "subtitle": ""])])
        let components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components + [tile, check]))
        let capabilities = try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string)
            .filter { $0 != "sh.assets.publisher@1" }
            + ["sh.settings-controls@1"]
        return try ServerUIRendererFixture.changing(root, path: "/capabilities",
            to: .array(Set(capabilities).sorted().map(JSONValue.string)))
    }

    static func publication(checkItem: String = checkItem) throws -> ServerUICompositionPublication {
        try ServerUICompositionPublication.decode(JSONEncoder().encode(json(checkItem: checkItem)))
    }

    // MARK: Logic

    func testHouseConfigGainsTheDocumentsChecklistItemsWithoutMutatingTheDemoHouse() throws {
        let document = try Self.publication().document
        let before = DemoHouse.config.vacation.checklist
        let derived = UKServerUIPreviewPlaceholders.houseConfig(for: document, awayProviderId: "away")
        XCTAssertFalse(before.contains { $0.entityId == Self.checkItem })
        XCTAssertEqual(DemoHouse.config.vacation.checklist, before)
        XCTAssertEqual(Array(derived.vacation.checklist.prefix(before.count)), before)
        XCTAssertEqual(derived.vacation.checklist.last, .init(title: "Placeholder task", entityId: Self.checkItem))
        XCTAssertEqual(derived.vacation.checklist.count, before.count + 1)
        var rest = derived
        rest.vacation.checklist = before
        XCTAssertEqual(rest, DemoHouse.config, "Only the checklist differs.")
        XCTAssertEqual(UKServerUIPreviewPlaceholders.houseConfig(for: document, awayProviderId: "unrelated"), DemoHouse.config)
        XCTAssertEqual(UKServerUIPreviewPlaceholders.houseConfig(for: document, awayProviderId: "away", base: derived), derived,
                       "Items already present are not added twice.")
    }



    // MARK: Hosted UX and accessibility


}
