@testable import HassCore
import Observation
import UIKit
import XCTest
@testable import HassUI

// MARK: - Configured Home primitives

/// Synthetic, network-free journeys and AX semantics, executable unchanged on iPhone, Duo and iPad.
@MainActor
final class ServerUIHomeHostedTests: XCTestCase {
    private func json() throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIHomeFixture.json")))
    }

    private func publication(_ value: JSONValue? = nil) throws -> ServerUICompositionPublication {
        try ServerUICompositionPublication.decode(JSONEncoder().encode(value ?? json()))
    }

    private func makeHost(caller: any HassServiceCalling, value: JSONValue? = nil, includeDaily: Bool = false) throws -> (UKServerUIRenderer, UIWindow, UKServerUIPage) {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "light.demo_study", state: "off")])
        let host = try UKServerUIRenderer(publication: publication(value), context: UKContext(store: store, caller: caller),
                                          backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        let root = try XCTUnwrap(host.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        HostedPage.layoutTracked()
        return (host, window, root)
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }













    func testPublicationReplacesAReusedIDWithItsNewControlFamilyAndRetainsUnchangedChildren() throws {
        let (host, window, root) = try makeHost(caller: HostedCaller())
        defer { window.isHidden = true }
        let oldRail = try XCTUnwrap(root.nodes["fixture-rail"]?.view as? UKChipRailView)
        let chip = try XCTUnwrap(root.nodes["fixture-chip"]?.view)
        let weather = try XCTUnwrap(root.nodes["fixture-summary"]?.view)
        var candidate = try json()
        var components = try XCTUnwrap(candidate["document"]?["pages"]?.array?.first?["components"]?.array)
        let movedRail = try ServerUIRendererFixture.changing(components[0], path: "/id", to: .string("moved-rail"))
        components[0] = .object([
            "id": .string("fixture-rail"), "title": .string("Replacement row"), "type": .string("row"),
            "layout": .object(["span": .number(1)]),
            "props": .object([
                "primary": .object(["type": .string("literal"), "value": .string("Replacement content")]),
                "secondary": .object(["type": .string("literal"), "value": .string("")]),
                "value": .object(["type": .string("literal"), "value": .string("Ready")]),
                "accessory": .string("none"), "loadingText": .string("Loading"),
                "unavailableText": .string("Unavailable"),
            ]),
        ])
        components.append(movedRail)
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/document/pages/0/components", to: .array(components))
        let capabilities = (host.publication.capabilities + ["sh.rows@1"]).sorted().map(JSONValue.string)
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/capabilities", to: .array(capabilities))
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/revision", to: .number(2))
        try host.apply(publication: publication(candidate), backdrop: ServerUIRendererFixture.backdrop())
        HostedPage.layoutTracked()

        let row = try XCTUnwrap(root.nodes["fixture-rail"]?.view as? UKServerUIRow)
        XCTAssertTrue(HostedPage.labels(in: row).contains("Replacement content"))
        XCTAssertNil(oldRail.window)
        XCTAssertTrue(root.nodes["fixture-chip"]?.view === chip)
        XCTAssertTrue(root.nodes["fixture-summary"]?.view === weather)

        candidate = try ServerUIRendererFixture.changing(candidate,
            path: "/document/pages/0/components/0/props/primary/value", to: .string("Updated content"))
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/revision", to: .number(3))
        try host.apply(publication: publication(candidate), backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(root.nodes["fixture-rail"]?.view === row)
        XCTAssertTrue(HostedPage.labels(in: row).contains("Updated content"))
    }







}

// MARK: - Hosted providers

@MainActor
private final class HomeHostedHeldCaller: HassServiceCalling {
    private var completion: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private(set) var target: String?

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        target = data["entity_id"] as? String
        await withCheckedContinuation {
            completion = $0
            started?.resume()
            started = nil
        }
    }

    func waitForStart() async {
        if completion != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func finish() { completion?.resume(); completion = nil }
}
