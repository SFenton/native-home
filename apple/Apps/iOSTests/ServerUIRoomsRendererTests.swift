import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

// MARK: - Recording-only room composition fixture

@MainActor
extension ServerUIRendererFixture {
    static func roomsJSON() throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let rooms = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIRoomsFixture.json")))
        var root = try json()
        let sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        let components = try XCTUnwrap(root["document"]?["pages"]?.array?[0]["components"]?.array)
        root = try changing(root, path: "/document/dataSources", to: .array(sources + (try XCTUnwrap(rooms["sources"]?.array))))
        root = try changing(root, path: "/document/pages/0/components", to: .array(components + (try XCTUnwrap(rooms["components"]?.array))))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities + [
            "sh.room-navigation@1", "sh.room-card@1", "sh.room-chip@1", "sh.room-section@1",
            "sh.room-visibility@1", "sh.room-power-icon@1",
        ]
        return try changing(root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
    }

    static func withoutRoomPowerIconCapability(_ json: JSONValue) throws -> JSONValue {
        let capabilities = try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string)
        return try changing(json, path: "/capabilities", to: .array(
            capabilities.filter { $0 != "sh.room-power-icon@1" }.sorted().map(JSONValue.string)
        ))
    }

    static func roomHost(size: CGSize = CGSize(width: 390, height: 844), json: JSONValue? = nil,
                         caller: HostedCaller = HostedCaller(), exactSize: Bool = false) throws -> (UKServerUIRenderer, UIWindow, HostedCaller) {
        let store = EntityStore()
        store.replaceAll([
            EntityState(entityId: "switch.demo_room", state: "off"),
            EntityState(entityId: "input_boolean.demo_visible", state: "on"),
            EntityState(entityId: "counter.demo_a", state: "1"),
            EntityState(entityId: "counter.demo_b", state: "5"),
        ])
        let host = try UKServerUIRenderer(publication: publication(json ?? roomsJSON()),
                                          context: UKContext(store: store, caller: caller), backdrop: backdrop())
        let window = HostedPage.show(host, size: exactSize ? size : HostedPage.inScene(size))
        HostedPage.wait(0.1)
        return (host, window, caller)
    }

    static func projectedRoomGrid(_ json: JSONValue, at path: String) throws -> JSONValue {
        var result = try changing(json, path: path + "/type", to: "tile-grid")
        result = try changing(result, path: path + "/binding/projection", to: "navigation-items@1")
        result = try changing(result, path: path + "/children", to: .array([]))
        result = try changing(result, path: path + "/props", to: .object([
            "minimum": "tile-dynamic-type@1", "maxColumns": .number(4), "spacing": .object(["type": "token", "name": "m"]),
            "equalRowHeights": .bool(true), "shortRow": "share", "fold": "container",
        ]))
        let capabilities = try XCTUnwrap(result["capabilities"]?.array).compactMap(\.string)
        return try changing(result, path: "/capabilities", to: .array(
            (capabilities + ["sh.grid-dynamic-type@1", "sh.grid-navigation-items@1"]).sorted().map(JSONValue.string)
        ))
    }
}

// MARK: - All-family-compatible hosted journeys

@MainActor
private final class RoomPowerHeldCaller: HassServiceCalling {
    var pending: CheckedContinuation<Void, Error>?
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        try await withCheckedThrowingContinuation { pending = $0 }
    }
}

@MainActor
final class ServerUIRoomsRendererTests: XCTestCase {
    private static let iconMappings = [
        (kind: "occupancy", authored: "mdi:motion-sensor", drawn: "figure.walk.motion"),
        (kind: "contact", authored: "mdi:window-closed", drawn: "window.vertical.closed"),
        (kind: "air", authored: "mdi:air-purifier", drawn: "air.purifier"),
        (kind: "grill", authored: "mdi:grill", drawn: "flame"),
        (kind: "power", authored: "mdi:heat-wave", drawn: "heat.waves"),
    ]

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private func roomIconPublication() throws -> JSONValue {
        var json = try ServerUIRendererFixture.roomsJSON()
        let children = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array)
        guard case .object(var template) = children[0], case .object(var props) = template["props"] else {
            throw XCTSkip("The room-card fixture is missing.")
        }
        var cards: [JSONValue] = []
        for (index, mapping) in Self.iconMappings.enumerated() {
            var card = template
            props["kind"] = .string(mapping.kind)
            card["id"] = .string("room-card-icon-\(index)")
            card["title"] = .string(mapping.kind.capitalized)
            card["icon"] = .object([
                "type": .string("sf-symbol"), "name": .string(mapping.authored),
                "rendering": .string("canonical"), "unavailable": .string("reject"),
            ])
            card["props"] = .object(props)
            cards.append(.object(card))
        }
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/1/children",
                                                    to: .array(cards + [children[1]]))
        return json
    }

    func testRoomChipRailMeasuresAtAllFamilyWidthsAndSurvivesPublication() throws {
        var value = try ServerUIRendererFixture.roomsJSON()
        let children = try XCTUnwrap(value["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array)
        let rail: JSONValue = .object(["id": "room-rail", "title": "Overview", "type": "status-rail",
            "layout": .object(["span": .number(1)]), "props": .object([:]), "children": .array([children[1]])])
        value = try ServerUIRendererFixture.changing(value, path: "/document/pages/0/components/1/children", to: .array([children[0], rail]))
        let capabilities = try XCTUnwrap(value["capabilities"]?.array) + [.string("sh.status-rail@1")]
        value = try ServerUIRendererFixture.changing(value, path: "/capabilities",
            to: .array(capabilities.sorted { ($0.string ?? "") < ($1.string ?? "") }))
        for width: CGFloat in [355, 390, 768, 1024] {
            let (host, window, _) = try ServerUIRendererFixture.roomHost(size: CGSize(width: width, height: 900), json: value)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.layoutTracked()
            let rail = try XCTUnwrap(page.nodes["room-rail"]?.view as? UKChipRailView)
            let chip = try XCTUnwrap(page.nodes["room-chip-demo"]?.view)
            XCTAssertGreaterThan(rail.gridHeight(forWidth: width - 32), 0)
            XCTAssertTrue(HostedPage.descendants(of: rail).contains { $0 === chip })
            let next = try ServerUIRendererFixture.changing(value, path: "/revision", to: .number(2))
            try host.apply(publication: ServerUIRendererFixture.publication(next), backdrop: ServerUIRendererFixture.backdrop())
            XCTAssertTrue(page.nodes["room-chip-demo"]?.view === chip)
        }
    }

    /// Bound room pages keep the historical MDI-to-SF mapping instead of drawing a device-gap symbol.
    func testAuthoredRoomIconsDrawTheirHistoricalGlyphsOnEveryFamily() throws {
        let json = try roomIconPublication()
        let families: [(String, CGFloat)] = [("phone", 390), ("Duo folded", 466), ("Duo unfolded", 951), ("iPad", 1024)]
        for (label, width) in families {
            let (host, window, _) = try ServerUIRendererFixture.roomHost(
                size: CGSize(width: width, height: 1180), json: json, exactSize: true)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            for (index, mapping) in Self.iconMappings.enumerated() {
                let tile = try XCTUnwrap(page.nodes["room-card-icon-\(index)"]?.view as? UKGlassTileView)
                XCTAssertEqual(tile.model.symbol, mapping.drawn, "\(label): \(mapping.kind)")
                XCTAssertNotNil(UIImage(systemName: tile.model.symbol), "\(label): \(mapping.kind)")
            }
        }
    }

    /// The restored glyphs do not alter the room tiles' accessible name or target at AX5 on any family.
    func testAuthoredRoomIconsRemainAccessibleAtAX5OnEveryFamily() throws {
        let json = try roomIconPublication()
        let families: [(String, CGFloat)] = [("phone", 390), ("Duo folded", 466), ("Duo unfolded", 951), ("iPad", 1024)]
        for (label, width) in families {
            let (host, window, _) = try ServerUIRendererFixture.roomHost(
                size: CGSize(width: width, height: 1180), json: json, exactSize: true)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.layoutTracked()
            for (index, mapping) in Self.iconMappings.enumerated() {
                let tile = try XCTUnwrap(page.nodes["room-card-icon-\(index)"]?.view as? UKGlassTileView)
                let body = try XCTUnwrap(tile.accessibilityElements?.first as? UIAccessibilityElement)
                XCTAssertFalse(body.accessibilityLabel?.isEmpty ?? true, "\(label): \(mapping.kind)")
                XCTAssertGreaterThanOrEqual(tile.bounds.width, HassTokens.minTarget, "\(label): \(mapping.kind)")
                XCTAssertGreaterThanOrEqual(tile.bounds.height, HassTokens.minTarget, "\(label): \(mapping.kind)")
                XCTAssertTrue(body.accessibilityTraits.contains(.button), "\(label): \(mapping.kind)")
                XCTAssertGreaterThanOrEqual(body.accessibilityFrameInContainerSpace.height, HassTokens.minTarget,
                                            "\(label): \(mapping.kind)")
            }
        }
    }

    // MARK: Status rail follows the fold

    /// The measured partly folded band: centred in the 951 pt inner display, 455.3 to 495.7 pt.
    private let foldBand = HostedWindow.hingeBand(sceneWidth: 951, height: 682)

    /// A Studio page with one status rail, hosted in the unfolded Duo's inner display.
    private func railHost(category: UIContentSizeCategory?) throws -> (UKServerUIRenderer, UIWindow, UKChipRailView) {
        var value = try ServerUIRendererFixture.roomsJSON()
        let children = try XCTUnwrap(value["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array)
        let rail: JSONValue = .object(["id": "room-rail", "title": "Overview", "type": "status-rail",
            "layout": .object(["span": .number(1)]), "props": .object([:]), "children": .array([children[1]])])
        value = try ServerUIRendererFixture.changing(value, path: "/document/pages/0/components/1/children", to: .array([children[0], rail]))
        let capabilities = try XCTUnwrap(value["capabilities"]?.array) + [.string("sh.status-rail@1")]
        value = try ServerUIRendererFixture.changing(value, path: "/capabilities",
            to: .array(capabilities.sorted { ($0.string ?? "") < ($1.string ?? "") }))
        let (host, window, _) = try ServerUIRendererFixture.roomHost(size: CGSize(width: 951, height: 682), json: value)
        let page = try ServerUIRendererFixture.root(host)
        if let category { page.traitOverrides.preferredContentSizeCategory = category }
        HostedPage.layoutTracked()
        return (host, window, try XCTUnwrap(page.nodes["room-rail"]?.view as? UKChipRailView))
    }

    private func settleFold(_ rail: UIView) {
        HostedPage.wait(0.3)
        rail.window?.layoutIfNeeded()
        rail.layoutIfNeeded()
    }

    /// A live posture change reaches the rail with no re-render, and a scrolling rail keeps crossing the band both ways.
    func testScrollRailFollowsALiveFoldAndStillCrossesTheBand() throws {
        let (_, window, rail) = try railHost(category: nil)
        defer { window.isHidden = true }
        XCTAssertEqual(rail.mode, .scroll)
        XCTAssertNil(rail.hinge, "flat: no band")
        UKHinge.hasFold = true
        UKHinge.frame = foldBand
        settleFold(rail)
        XCTAssertEqual(rail.hinge, foldBand, "partly folded: the rail took the band without a render")
        let scroller = try XCTUnwrap(HostedPage.descendants(of: rail).first { $0.accessibilityIdentifier == "chipRail.scroll" })
        XCTAssertEqual(scroller.frame.width, rail.bounds.width, accuracy: 0.5, "a scrolling rail crosses the band, no 24 pt gap")
        XCTAssertEqual(rail.appliedTrailingInset(railFrame: rail.convert(rail.bounds, to: nil)), 0)
        UKHinge.frame = nil
        settleFold(rail)
        XCTAssertNil(rail.hinge, "flat again: the band is gone")
        XCTAssertEqual(scroller.frame.width, rail.bounds.width, accuracy: 0.5)
    }

    /// The wrap counterpart: an accessibility-size rail follows the fold too, and while partly folded its chips end
    /// ``ChipRailMetrics/hingeGap`` before the band; flat, it draws exactly the frames it drew before the fold.
    func testWrappedRailFollowsALiveFoldAndKeepsClearOfTheBand() throws {
        let (_, window, rail) = try railHost(category: .accessibilityExtraExtraExtraLarge)
        defer { window.isHidden = true }
        XCTAssertEqual(rail.mode, .wrap)
        func chipFrames() -> [CGRect] {
            HostedPage.descendants(of: rail).filter { $0 is UKRoomChipView || $0 is UKStatusChipView }.map { $0.convert($0.bounds, to: nil) }
        }
        let flat = chipFrames()
        XCTAssertFalse(flat.isEmpty)
        XCTAssertEqual(rail.appliedTrailingInset(railFrame: rail.convert(rail.bounds, to: nil)), 0, "no band, no inset")
        UKHinge.hasFold = true
        UKHinge.frame = foldBand
        settleFold(rail)
        XCTAssertEqual(rail.hinge, foldBand)
        let folded = chipFrames()
        XCTAssertFalse(folded.isEmpty)
        for frame in folded {
            XCTAssertLessThanOrEqual(frame.maxX, foldBand.minX - ChipRailMetrics.hingeGap + 0.5, "chip \(frame) ends before the band's gap")
        }
        UKHinge.frame = nil
        settleFold(rail)
        XCTAssertNil(rail.hinge)
        XCTAssertEqual(chipFrames(), flat, "flat again: the same frames as before the fold")
    }

    /// Lying flat the hinge band is nil, so a wrapped rail draws the frames it always did.
    func testWrappedRailIsUnchangedWhenLyingFlat() throws {
        let (_, window, rail) = try railHost(category: .accessibilityExtraExtraExtraLarge)
        defer { window.isHidden = true }
        let before = HostedPage.descendants(of: rail).map { $0.convert($0.bounds, to: nil) }
        UKHinge.hasFold = true
        UKHinge.frame = nil
        settleFold(rail)
        XCTAssertEqual(HostedPage.descendants(of: rail).map { $0.convert($0.bounds, to: nil) }, before)
    }

    func testLiveVisibilityAndRankingKeepRetainedRoomTiles() throws {
        let (host, window, _) = try ServerUIRendererFixture.roomHost()
        defer { window.isHidden = true }
        let root = try ServerUIRendererFixture.root(host)
        let grid = try XCTUnwrap(root.nodes["room-grid-demo"]?.view as? UKServerUIRoomNavigationGrid)
        let card = try XCTUnwrap(root.nodes["room-card-demo"]?.view as? UKGlassTileView)
        let original = grid.items.map(\.view)
        XCTAssertEqual(original.map(\.accessibilityIdentifier), ["room-grid-demo.room-b", "room-grid-demo.room-a"])
        let projected = try ServerUIRendererFixture.projectedRoomGrid(ServerUIRendererFixture.roomsJSON(), at: "/document/pages/0/components/2")
        let next = try ServerUIRendererFixture.changing(projected, path: "/revision", to: .number(2))
        try host.apply(publication: ServerUIRendererFixture.publication(next), backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(root.nodes["room-grid-demo"]?.view === grid)
        XCTAssertEqual(grid.items.map(\.view), original)
        host.pageContext.store.apply([EntityState(entityId: "counter.demo_a", state: "100")])
        HostedPage.wait(0.1)
        XCTAssertEqual(grid.items.map(\.view), original, "Live counter changes must not reorder a visible grid.")
        host.pageContext.store.apply([EntityState(entityId: "input_boolean.demo_visible", state: "off")])
        XCTAssertTrue(HostedPage.until { grid.items.count == 1 })
        XCTAssertNil(card.superview)
        host.pageContext.store.apply([EntityState(entityId: "input_boolean.demo_visible", state: "on"),
                                     EntityState(entityId: "switch.demo_room", state: "on")])
        XCTAssertTrue(HostedPage.until { grid.items.count == 2 && card.model.subtitle == "Running" })
        XCTAssertEqual(grid.items.map(\.view), original)
        XCTAssertTrue(root.nodes["room-card-demo"]?.view === card)
        XCTAssertNotNil(card.superview)
    }

    func testNavigationItemsGridKeepsFramesAndAccessibilityAtAllFamilyWidths() throws {
        let legacy = try ServerUIRendererFixture.roomsJSON()
        let projected = try ServerUIRendererFixture.projectedRoomGrid(legacy, at: "/document/pages/0/components/2")
        let next = try ServerUIRendererFixture.changing(projected, path: "/revision", to: .number(2))
        for width: CGFloat in [390, 466, 951, 1024] {
            let (host, window, _) = try ServerUIRendererFixture.roomHost(size: CGSize(width: width, height: 900), exactSize: true)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.layoutTracked()
            let grid = try XCTUnwrap(page.nodes["room-grid-demo"]?.view as? UKServerUIRoomNavigationGrid)
            let tiles = grid.items.map(\.view)
            let frames = tiles.map(\.frame)
            let labels = tiles.map(\.accessibilityLabel), hints = tiles.map(\.accessibilityHint)
            XCTAssertEqual(window.bounds.width, width)
            XCTAssertEqual(tiles.count, 2)
            for tile in tiles {
                XCTAssertGreaterThanOrEqual(tile.bounds.width, 44)
                XCTAssertGreaterThanOrEqual(tile.bounds.height, 44)
                XCTAssertTrue(tile.accessibilityTraits.contains(.button))
                XCTAssertFalse(tile.accessibilityHint?.isEmpty ?? true)
            }
            try host.apply(publication: ServerUIRendererFixture.publication(next), backdrop: ServerUIRendererFixture.backdrop())
            HostedPage.layoutTracked()
            XCTAssertEqual(grid.items.map(\.view), tiles)
            XCTAssertEqual(grid.items.map { $0.view.frame }, frames)
            XCTAssertEqual(grid.items.map { $0.view.accessibilityLabel }, labels)
            XCTAssertEqual(grid.items.map { $0.view.accessibilityHint }, hints)
        }
    }

    func testBodyOpensDetailsWithoutSendingTheSeparatePowerDiscIntent() throws {
        let (host, window, caller) = try ServerUIRendererFixture.roomHost()
        defer { window.isHidden = true }
        let root = try ServerUIRendererFixture.root(host)
        let card = try XCTUnwrap(root.nodes["room-card-demo"]?.view as? UKGlassTileView)
        let disc = try XCTUnwrap(card.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        XCTAssertEqual(disc.accessibilityIdentifier, "room-card-demo.action.power")
        XCTAssertEqual(card.model.behavior, .navigate)
        XCTAssertTrue(card.accessibilityActivate())
        XCTAssertTrue(HostedPage.until { host.navigation.snapshot.stacks[.tab("tab-alpha")]?.last == "page-echo" })
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testPowerDiscUsesAuthoredIconAndFallsBackToTheCardIconAcrossFamilies() throws {
        var withoutIcon = try ServerUIRendererFixture.roomsJSON()
        guard case .object(var props) = try XCTUnwrap(
            withoutIcon["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array?[0]["props"]
        ), case .object(var power) = props["power"] else {
            XCTFail("room power fixture is not an object")
            return
        }
        power["icon"] = nil
        props["power"] = .object(power)
        withoutIcon = try ServerUIRendererFixture.changing(
            withoutIcon, path: "/document/pages/0/components/1/children/0/props", to: .object(props)
        )
        withoutIcon = try ServerUIRendererFixture.withoutRoomPowerIconCapability(withoutIcon)

        for width: CGFloat in [390, 466, 834] {
            for (json, expected) in [
                (try ServerUIRendererFixture.roomsJSON(), "bolt.fill"),
                (withoutIcon, "powerplug"),
            ] {
                let (host, window, _) = try ServerUIRendererFixture.roomHost(
                    size: CGSize(width: width, height: 900), json: json
                )
                let card = try XCTUnwrap(ServerUIRendererFixture.root(host).nodes["room-card-demo"]?.view as? UKGlassTileView)
                let disc = try XCTUnwrap(card.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
                XCTAssertEqual(disc.item.symbol, expected, "width \(width)")
                window.isHidden = true
            }
        }
    }

    func testUnavailableRoomCardKeepsNavigationAvailableWithoutExposingItsPowerAction() throws {
        for width: CGFloat in [390, 540, 720, 1024] {
            let (host, window, caller) = try ServerUIRendererFixture.roomHost(size: CGSize(width: width, height: 900))
            defer { window.isHidden = true }
            host.pageContext.store.apply([EntityState(entityId: "switch.demo_room", state: "unavailable")])
            HostedPage.wait(0.1)
            let card = try XCTUnwrap(ServerUIRendererFixture.root(host).nodes["room-card-demo"]?.view as? UKGlassTileView)
            XCTAssertTrue(card.model.isUnavailable, "the face still says unavailable (width \(width))")
            XCTAssertEqual(card.model.behavior, .navigate)
            XCTAssertTrue(card.isEnabled, "the detail destination is independent of the source (width \(width))")
            XCTAssertFalse(card.accessibilityTraits.contains(.notEnabled), "width \(width)")
            let disc = try XCTUnwrap(card.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
            XCTAssertFalse(disc.isEnabled, "the source-gated command stays unavailable")
            XCTAssertTrue(disc.accessibilityTraits.contains(.notEnabled))
            XCTAssertTrue(card.accessibilityActivate())
            XCTAssertTrue(HostedPage.until { host.navigation.snapshot.stacks[.tab("tab-alpha")]?.last == "page-echo" })
            XCTAssertTrue(caller.calls.isEmpty)
            HostedPage.hideTracked()
        }
    }

    func testAuthorDisabledRoomCardAndChipStayDisabledForVoiceOver() throws {
        var json = try ServerUIRendererFixture.roomsJSON()
        let chipPath = "/document/pages/0/components/1/children/1/props"
        guard case .object(var chipProps) = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array?[1]["props"]) else {
            throw XCTSkip("room chip props are not an object")
        }
        chipProps["disabledStates"] = .array([.string("locked")])
        chipProps["action"] = .object([
            "type": .string("push"), "pageId": .string("page-echo"), "arguments": .object([:]),
            "origin": .string("sender"), "duplicate": .string("reuse-nearest")
        ])
        json = try ServerUIRendererFixture.changing(json, path: chipPath, to: .object(chipProps))

        for width: CGFloat in [390, 540, 720, 1024] {
            let (host, window, _) = try ServerUIRendererFixture.roomHost(size: CGSize(width: width, height: 900), json: json)
            defer { window.isHidden = true }
            host.pageContext.store.apply([EntityState(entityId: "switch.demo_room", state: "locked")])
            HostedPage.wait(0.1)
            let page = try ServerUIRendererFixture.root(host)
            let card = try XCTUnwrap(page.nodes["room-card-demo"]?.view as? UKGlassTileView)
            let body = try XCTUnwrap(card.accessibilityElements?.compactMap { $0 as? UKTileAccessibilityElement }.first)
            XCTAssertFalse(card.isEnabled, "author-disabled card body (width \(width))")
            XCTAssertTrue(card.model.isUnavailable, "author-disabled card face (width \(width))")
            XCTAssertEqual(card.face.drawnGlyphAlpha, 0.5, accuracy: 0.001, "dimmed author-disabled glyph (width \(width))")
            XCTAssertTrue(body.accessibilityTraits.contains(.notEnabled))
            XCTAssertFalse(body.accessibilityRespondsToUserInteraction)
            XCTAssertFalse(body.accessibilityActivate())

            let chip = try XCTUnwrap(page.nodes["room-chip-demo"]?.view as? UKRoomChipView)
            XCTAssertFalse(chip.accessibilityTraits.contains(.button),
                           "an author-disabled chip is not an Opens details button (width \(width))")
            XCTAssertNil(chip.accessibilityHint)
            HostedPage.hideTracked()
        }
    }

    func testUnavailableRoomChipKeepsNavigationAvailableAcrossFamilies() throws {
        var json = try ServerUIRendererFixture.roomsJSON()
        guard case .object(var chipProps) = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array?[1]["props"]) else {
            throw XCTSkip("room chip props are not an object")
        }
        chipProps["action"] = .object([
            "type": .string("push"), "pageId": .string("page-echo"), "arguments": .object([:]),
            "origin": .string("sender"), "duplicate": .string("reuse-nearest")
        ])
        json = try ServerUIRendererFixture.changing(json,
            path: "/document/pages/0/components/1/children/1/props", to: .object(chipProps))

        for width: CGFloat in [390, 540, 720, 1024] {
            let (host, window, _) = try ServerUIRendererFixture.roomHost(size: CGSize(width: width, height: 900), json: json)
            defer { window.isHidden = true }
            host.pageContext.store.apply([EntityState(entityId: "switch.demo_room", state: "unavailable")])
            HostedPage.wait(0.1)
            let chip = try XCTUnwrap(ServerUIRendererFixture.root(host).nodes["room-chip-demo"]?.view as? UKRoomChipView)
            XCTAssertTrue(chip.accessibilityTraits.contains(.button), "width \(width)")
            XCTAssertTrue(chip.accessibilityActivate())
            XCTAssertTrue(HostedPage.until { host.navigation.snapshot.stacks[.tab("tab-alpha")]?.last == "page-echo" })
            HostedPage.hideTracked()
        }
    }

    /// A contact `room-card` draws the authored subtitle source or `showState` line, and VoiceOver reads it with the state.
    func testContactCardDrawsAndSpeaksWhatTheCompositionAuthors() throws {
        func card(showState: Bool, sources: [String]) throws -> UKGlassTileView {
            let json = try ServerUIRendererFixture.roomsJSON()
            guard case .object(var props) = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array?[0]["props"]) else {
                throw XCTSkip("room-card props are not an object")
            }
            props["kind"] = .string("contact")
            props["showState"] = .bool(showState)
            props["subtitleSourceIds"] = .array(sources.map(JSONValue.string))
            props["action"] = nil
            props["power"] = nil
            props["stateLabels"] = .array([])
            var edited = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/1/children/0/props", to: .object(props))
            edited = try ServerUIRendererFixture.withoutRoomPowerIconCapability(edited)
            let (host, window, _) = try ServerUIRendererFixture.roomHost(json: edited)
            addTeardownBlock { window.isHidden = true }
            host.pageContext.store.apply([EntityState(entityId: "switch.demo_room", state: "on")])
            HostedPage.wait(0.1)
            return try XCTUnwrap(ServerUIRendererFixture.root(host).nodes["room-card-demo"]?.view as? UKGlassTileView)
        }
        let plain = try card(showState: false, sources: [])
        XCTAssertEqual(plain.model.subtitle ?? "", "")
        XCTAssertEqual(plain.model.spokenValue, "Open")
        let shown = try card(showState: true, sources: [])
        XCTAssertFalse((shown.model.subtitle ?? "").isEmpty)
        XCTAssertTrue(try XCTUnwrap(shown.model.spokenValue).hasPrefix("Open"))
        let sourced = try card(showState: false, sources: ["source-room-visible"])
        let drawn = try XCTUnwrap(sourced.model.subtitle)
        XCTAssertFalse(drawn.isEmpty)
        XCTAssertEqual(sourced.model.spokenValue, drawn == "Open" ? "Open" : "Open, \(drawn)")
    }

    func testClimateCardTruncatesOnlyItsOwnSubtitleWhileChipKeepsSourcePrecision() async throws {
        var json = try ServerUIRendererFixture.roomsJSON()
        var sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
        for id in ["source-direct", "source-external"] {
            sources.append(.object(["id": .string(id), "kind": "ha-entity",
                "entityId": .object(["type": "literal", "value": "sensor.fixture_temperature"])]))
        }
        json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources))
        var children = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array)
        for i in children.indices {
            guard case .object(var node) = children[i], case .object(var props) = node["props"] else { return XCTFail("Expected room node") }
            node["binding"] = .object(["sourceId": "source-direct", "projection": "room-state@1"])
            props["kind"] = "climate"
            props["action"] = nil
            props["power"] = nil
            props["subtitleSourceIds"] = node["type"] == "room-card" ? .array(["source-direct", "source-external"]) : .array(["source-direct"])
            node["props"] = .object(props)
            children[i] = .object(node)
        }
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/1/children", to: .array(children))
        json = try ServerUIRendererFixture.withoutRoomPowerIconCapability(json)
        let (host, window, caller) = try ServerUIRendererFixture.roomHost(json: json)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let card = try XCTUnwrap(page.nodes["room-card-demo"]?.view as? UKGlassTileView)
        let chip = try XCTUnwrap(page.nodes["room-chip-demo"]?.view as? UKRoomChipView)
        for (raw, direct) in [("71.89", "71.8°F"), ("68.12", "68.1°F")] {
            host.pageContext.store.apply([EntityState(entityId: "sensor.fixture_temperature", state: raw,
                                                       attributes: ["unit_of_measurement": "°F"])])
            let line = "\(direct) • \(raw)°F"
            let updated = await HostedPage.settle {
                card.model.subtitle == line && card.accessibilityValue == line && chip.accessibilityLabel?.hasSuffix(", \(raw)°F") == true
            }
            XCTAssertTrue(updated)
        }
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testConfiguredOccupancyCardSpeaksItsStateIncludingUnknown() async throws {
        var json = try ServerUIRendererFixture.roomsJSON()
        let path = "/document/pages/0/components/1/children/0/props"
        let children = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array)
        guard case .object(var props) = try XCTUnwrap(children.first?["props"]) else { return XCTFail("Expected card props") }
        props["kind"] = "occupancy"
        props["power"] = nil
        props["action"] = nil
        props["stateLabels"] = .array([.object(["state": "on", "label": "In use"])])
        json = try ServerUIRendererFixture.changing(json, path: path, to: .object(props))
        json = try ServerUIRendererFixture.withoutRoomPowerIconCapability(json)
        let (host, window, caller) = try ServerUIRendererFixture.roomHost(json: json)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let tile = try XCTUnwrap(page.nodes["room-card-demo"]?.view as? UKGlassTileView)
        for (raw, word) in [("unknown", "Unknown"), ("unavailable", "Unavailable"), ("on", "In use"), ("off", "Clear")] {
            host.pageContext.store.apply([EntityState(entityId: "switch.demo_room", state: raw)])
            let expected = ScreenshotPrivacy.isRedacting ? "Hidden" : word
            let updated = await HostedPage.settle {
                tile.model.subtitle == expected && tile.accessibilityValue == expected
                    && tile.model.isUnavailable == EntityState.isUnavailable(raw)
            }
            XCTAssertTrue(updated)
            XCTAssertTrue(tile.isAccessibilityElement)
            XCTAssertTrue(page.nodes["room-card-demo"]?.view === tile)
        }
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testOccupancyValuePreservesAuthoredSilenceAndRedactsTheSpokenReading() {
        func model(_ subtitle: String?, unavailable: Bool = true) -> UKGlassTileModel {
            UKGlassTileModel(title: "Reading", subtitle: subtitle, symbol: "circle", family: .occupancy,
                            isActive: true, isUnavailable: unavailable, kind: .state, identifier: "reading")
        }
        var unknown = model("Unknown")
        XCTAssertEqual(unknown.accessibilityValue(valuesPending: false), "Unavailable")
        for line in ["Unknown", "Waiting for reading"] {
            unknown.subtitle = line
            UKServerUIRooms.applyOccupancyPresentation(to: &unknown, state: "unknown", redacting: false)
            XCTAssertEqual(unknown.accessibilityValue(valuesPending: false), line)
            XCTAssertTrue(unknown.isUnavailable)
        }
        var quiet = model(nil)
        UKServerUIRooms.applyOccupancyPresentation(to: &quiet, state: "unknown", redacting: false)
        XCTAssertNil(quiet.subtitle)
        XCTAssertNil(quiet.spokenValue)

        for raw in ["on", "unknown", "unavailable"] {
            var masked = model("Private reading", unavailable: raw != "on")
            masked.fillRGB = 0x123456
            masked.fillDarkRGB = 0x654321
            UKServerUIRooms.applyOccupancyPresentation(to: &masked, state: raw, redacting: true)
            XCTAssertEqual(masked.subtitle, "Hidden")
            XCTAssertEqual(masked.accessibilityValue(valuesPending: false), "Hidden")
            XCTAssertFalse(masked.isActive)
            XCTAssertNil(masked.fillRGB)
            XCTAssertNil(masked.fillDarkRGB)
        }
    }

    /// A raw Wake room card still uses the entity state and cannot open when the entity is unavailable.
    func testRawWakeRoomCardKeepsItsSubtitleAndUnavailableGuard() throws {
        var json = try ServerUIRendererFixture.roomsJSON()
        let path = "/document/pages/0/components/1/children/0"
        let children = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array)
        let node = try XCTUnwrap(children.first)
        guard case .object(var card) = node, case .object(var props) = card["props"] else {
            return XCTFail("Expected the raw room card fixture.")
        }
        props["kind"] = "wake-light"
        props["power"] = nil
        props["stateLabels"] = .array([])
        card["props"] = .object(props)
        card["binding"] = .object(["sourceId": "source-raw-wake", "projection": "room-state@1"])
        json = try ServerUIRendererFixture.changing(json, path: path, to: .object(card))
        let sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
        let source: JSONValue = .object(["id": "source-raw-wake", "kind": "ha-entity",
                                         "entityId": .object(["type": "literal", "value": "sensor.demo_wake"])])
        json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources + [source]))
        json = try ServerUIRendererFixture.withoutRoomPowerIconCapability(json)
        let (host, window, caller) = try ServerUIRendererFixture.roomHost(json: json)
        defer { window.isHidden = true }
        let root = try ServerUIRendererFixture.root(host)
        let tile = try XCTUnwrap(root.nodes["room-card-demo"]?.view as? UKGlassTileView)
        let store = host.pageContext.store

        store.apply([EntityState(entityId: "sensor.demo_wake", state: "unavailable")])
        XCTAssertTrue(HostedPage.until { tile.model.subtitle == "Unavailable" })
        XCTAssertTrue(tile.model.isUnavailable)
        XCTAssertTrue(tile.isEnabled, "An unavailable face does not disable its authored navigation body.")
        XCTAssertFalse(tile.accessibilityTraits.contains(.notEnabled))
        XCTAssertEqual(host.navigation.snapshot.stacks[.tab("tab-alpha")]?.count, 1)

        store.apply([EntityState(entityId: "sensor.demo_wake", state: "scheduled")])
        XCTAssertTrue(HostedPage.until { tile.model.subtitle == "Scheduled" && !tile.model.isUnavailable })
        XCTAssertTrue(tile.accessibilityActivate())
        XCTAssertTrue(HostedPage.until { host.navigation.snapshot.stacks[.tab("tab-alpha")]?.last == "page-echo" })
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testMovingARetainedChipToAnEarlierSectionCannotBeDetachedByItsOldOwner() throws {
        let (host, window, _) = try ServerUIRendererFixture.roomHost()
        defer { window.isHidden = true }
        let root = try ServerUIRendererFixture.root(host)
        let chip = try XCTUnwrap(root.nodes["room-chip-demo"]?.view)
        var json = try ServerUIRendererFixture.roomsJSON()
        var components = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array)
        let children = try XCTUnwrap(components[1]["children"]?.array)
        components[1] = try ServerUIRendererFixture.changing(components[1], path: "/children", to: .array([children[0]]))
        var destination = try ServerUIRendererFixture.changing(components[1], path: "/id", to: .string("earlier-section"))
        destination = try ServerUIRendererFixture.changing(destination, path: "/children", to: .array([children[1]]))
        components.insert(destination, at: 1)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components))
        try host.apply(publication: ServerUIRendererFixture.publication(json), backdrop: ServerUIRendererFixture.backdrop())
        let section = try XCTUnwrap(root.nodes["earlier-section"]?.view)
        XCTAssertTrue(root.nodes["room-chip-demo"]?.view === chip)
        XCTAssertTrue(HostedPage.descendants(of: section).contains { $0 === chip })
    }

    func testHumidifierSheetCardKeepsItsBodyIconAndUsesItsAuthoredPowerIcon() throws {
        var fixture = try ServerUIRendererFixture.roomsJSON()
        let card = "/document/pages/0/components/1/children/0"
        let modalID = try XCTUnwrap(fixture["document"]?["modals"]?.array?.first?["id"])
        fixture = try ServerUIRendererFixture.changing(fixture, path: card + "/props/kind", to: "humidifier")
        fixture = try ServerUIRendererFixture.changing(fixture, path: card + "/binding/sourceId", to: "source-room-visible")
        fixture = try ServerUIRendererFixture.changing(fixture, path: card + "/icon/name", to: "drop.fill")
        fixture = try ServerUIRendererFixture.changing(fixture, path: card + "/props/power/icon/name", to: "power")
        fixture = try ServerUIRendererFixture.changing(fixture, path: card + "/props/action", to: .object([
            "type": "present", "modalId": modalID, "arguments": .object([:]), "ifPresented": "reject",
        ]))
        let (host, window, caller) = try ServerUIRendererFixture.roomHost(json: fixture)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let tile = try XCTUnwrap(page.nodes["room-card-demo"]?.view as? UKGlassTileView)
        XCTAssertEqual(tile.model.behavior, .navigate)
        XCTAssertEqual(tile.model.symbol, "drop.fill")
        XCTAssertEqual(tile.model.actions.map(\.symbol), ["power"])
        XCTAssertEqual(tile.model.actions.first?.isOn, false)
        XCTAssertEqual(tile.model.actions.first?.phase, .ready)
        host.pageContext.store.apply([EntityState(entityId: "switch.demo_room", state: "unavailable")])
        XCTAssertTrue(HostedPage.until { tile.model.actions.first?.phase == .unavailable })
        XCTAssertEqual(tile.model.actions.map(\.symbol), ["power"])
        XCTAssertFalse(tile.model.isUnavailable)
        XCTAssertNil(host.modal)
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testPowerDiscSendsOnlyExplicitPowerWithoutOpeningTheBody() throws {
        let (host, window, caller) = try ServerUIRendererFixture.roomHost()
        defer { window.isHidden = true }
        let card = try XCTUnwrap(ServerUIRendererFixture.root(host).nodes["room-card-demo"]?.view as? UKGlassTileView)
        let disc = try XCTUnwrap(card.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        disc.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until { caller.calls == ["switch.turn_on"] })
        XCTAssertEqual(caller.data.first?["entity_id"] as? String, "switch.demo_room")
        XCTAssertEqual(host.navigation.snapshot.stacks[.tab("tab-alpha")], ["page-orbit"])
    }

    func testGenericRoomFaceUsesSeparateAccessibleTargetsAtFamilyWidths() throws {
        var json = try ServerUIRendererFixture.roomsJSON()
        let path = "/document/pages/0/components/1/children/0"
        let children = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[1]["children"]?.array)
        guard case .object(var card) = children[0] else { return XCTFail("Expected the room card fixture.") }
        card["type"] = "state-tile"
        card["props"] = .object(["roomFace": try XCTUnwrap(card["props"])])
        json = try ServerUIRendererFixture.changing(json, path: path, to: .object(card))
        let caps = try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string)
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(
            (caps.filter { $0 != "sh.room-card@1" } + ["sh.room-tile-face@1"]).sorted().map(JSONValue.string)
        ))
        for width: CGFloat in [390, 466, 951, 1024] {
            let (host, window, caller) = try ServerUIRendererFixture.roomHost(size: CGSize(width: width, height: 900), json: json)
            defer { window.isHidden = true }
            let root = try ServerUIRendererFixture.root(host)
            root.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.layoutTracked()
            let tile = try XCTUnwrap(root.nodes["room-card-demo"]?.view as? UKGlassTileView)
            let disc = try XCTUnwrap(tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
            XCTAssertEqual(disc.accessibilityIdentifier, "room-card-demo.action.power")
            XCTAssertGreaterThanOrEqual(disc.bounds.width, HassTokens.minTarget)
            XCTAssertGreaterThanOrEqual(disc.bounds.height, HassTokens.minTarget)

            host.pageContext.store.apply([EntityState(entityId: "switch.demo_room", state: "unavailable")])
            XCTAssertTrue(HostedPage.until { tile.model.isUnavailable })
            XCTAssertTrue(tile.isEnabled, "Unavailable display data leaves the authored body reachable.")
            XCTAssertFalse(tile.accessibilityTraits.contains(.notEnabled))
            XCTAssertFalse(disc.isEnabled, "The separate command stays unavailable.")
            XCTAssertTrue(caller.calls.isEmpty)
            host.pageContext.store.apply([EntityState(entityId: "switch.demo_room", state: "off")])
            XCTAssertTrue(HostedPage.until { !tile.model.isUnavailable })
            disc.sendActions(for: .touchUpInside)
            XCTAssertTrue(HostedPage.until { caller.calls == ["switch.turn_on"] })
            XCTAssertEqual(caller.data.first?["entity_id"] as? String, "switch.demo_room")
            XCTAssertEqual(host.navigation.snapshot.stacks[.tab("tab-alpha")], ["page-orbit"])
            XCTAssertTrue(root.nodes["room-card-demo"]?.view === tile)
            XCTAssertTrue(tile.accessibilityActivate())
            XCTAssertTrue(HostedPage.until { host.navigation.snapshot.stacks[.tab("tab-alpha")]?.last == "page-echo" })
            XCTAssertEqual(caller.calls, ["switch.turn_on"])
        }
    }

    func testLiveAcknowledgmentCannotEndTheActualPowerCallOrHideItsControl() throws {
        let store = EntityStore(), caller = RoomPowerHeldCaller()
        store.replaceAll([EntityState(entityId: "switch.demo_room", state: "off"),
                          EntityState(entityId: "input_boolean.demo_visible", state: "on")])
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(ServerUIRendererFixture.roomsJSON()),
                                          context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host)
        defer {
            caller.pending?.resume()
            caller.pending = nil
            window.isHidden = true
        }
        let card = try XCTUnwrap(ServerUIRendererFixture.root(host).nodes["room-card-demo"]?.view as? UKGlassTileView)
        let disc = try XCTUnwrap(card.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        disc.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until { caller.pending != nil })
        let renamed = try ServerUIRendererFixture.changing(ServerUIRendererFixture.roomsJSON(),
            path: "/document/pages/0/title", to: .string("Updated room title"))
        XCTAssertNoThrow(try host.validateUpdate(ServerUIRendererFixture.publication(renamed)))
        let hidden = try ServerUIRendererFixture.changing(renamed,
            path: "/document/pages/0/components/1/props/visibility",
            to: .object(["sourceId": .string("source-room-visible"), "states": .array([.string("off")])]))
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication(hidden))) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        store.apply([EntityState(entityId: "switch.demo_room", state: "on"),
                     EntityState(entityId: "input_boolean.demo_visible", state: "off")])
        let power = try XCTUnwrap(host.bindings.powers["source-room-power"])
        XCTAssertTrue(power.hasPendingIntent)
        XCTAssertEqual(power.projection(entityID: "switch.demo_room", symbol: "powerplug").spec.phase, .inFlight)
        XCTAssertThrowsError(try host.bindings.validateReplacement([]))
        HostedPage.wait(0.1)
        XCTAssertNotNil(card.superview)
        caller.pending?.resume()
        caller.pending = nil
        XCTAssertTrue(HostedPage.until { !power.hasPendingIntent && card.superview == nil })
        XCTAssertNoThrow(try host.validateUpdate(ServerUIRendererFixture.publication(hidden)))
    }

    func testRoomChoiceDismissesBeforePushAndRecordsOneConfiguredVisit() async throws {
        var json = try ServerUIRendererFixture.roomsJSON()
        let grid = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?.last)
        let modalGrid = try ServerUIRendererFixture.changing(grid, path: "/id", to: .string("modal-room-grid"))
        var components = try XCTUnwrap(json["document"]?["modals"]?.array?[0]["components"]?.array)
        components.append(modalGrid)
        json = try ServerUIRendererFixture.changing(json, path: "/document/modals/0/components", to: .array(components))
        json = try ServerUIRendererFixture.projectedRoomGrid(json, at: "/document/modals/0/components/\(components.count - 1)")
        json = try ServerUIRendererFixture.changing(json, path: "/document/modals/0/presentation/close/visibility", to: .string("all-depths"))
        let (host, window, caller) = try ServerUIRendererFixture.roomHost(json: json)
        defer { window.isHidden = true }
        let root = try ServerUIRendererFixture.root(host)
        guard case .button(let button) = host.publication.document.navigation.chrome.groups[1].items[0] else { return XCTFail("Fixture modal action") }
        try host.perform(button.action, from: root)
        let presented = await FeatureHost.settleAsync(until: {
            host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil
        })
        XCTAssertTrue(presented)
        let modal = try XCTUnwrap(host.modal), page = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
        let local = try XCTUnwrap(page.definition.components.compactMap { component -> ServerUICompositionDocument.Action? in
            if case .navigationTile(let tile) = component, case .push = tile.action { return tile.action }
            return nil
        }.first)
        try host.perform(local, from: page)
        let pushedReady = await FeatureHost.settleAsync(until: { modal.transitionCoordinator == nil && modal.topViewController !== page })
        XCTAssertTrue(pushedReady)
        let pushed = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
        XCTAssertNotNil(ServerUIRendererFixture.barItems(pushed).first { $0.accessibilityIdentifier == "server-ui.sheet.close" })
        XCTAssertTrue(pushed.accessibilityPerformEscape())
        let popped = await FeatureHost.settleAsync(until: { modal.transitionCoordinator == nil && modal.topViewController === page })
        XCTAssertTrue(popped)
        let navigationGrid = try XCTUnwrap(page.nodes["modal-room-grid"]?.view as? UKServerUIRoomNavigationGrid)
        let room = try XCTUnwrap(navigationGrid.items.map(\.view).compactMap { $0 as? UKGlassTileView }
            .first { $0.accessibilityIdentifier == "modal-room-grid.room-a" })
        XCTAssertTrue(room.accessibilityActivate())
        XCTAssertTrue(room.accessibilityActivate())
        let dismissed = await FeatureHost.settleAsync(until: {
            host.modal == nil && host.stacks[.tab("tab-alpha")]?.transitionCoordinator == nil
        })
        XCTAssertTrue(dismissed)
        await host.bindings.roomVisits?.waitForCalls()
        XCTAssertEqual(caller.calls, ["script.turn_on"])
        XCTAssertEqual(caller.data.first?["entity_id"] as? String, "script.demo_visit")
        XCTAssertEqual(JSONValue(any: caller.data.first?["variables"]), .object(["room": .string("demo-a")]))
        XCTAssertEqual(host.navigation.snapshot.stacks[.tab("tab-alpha")], ["page-orbit", "page-echo"])
    }

    /// Parent runs this same hosted case on iPhone, Duo and iPad; no family-specific exclusion.
    func testRoomPrimitivesKeepAccessibleBodyDiscChipAndHeadingAtAX5() throws {
        let (host, window, _) = try ServerUIRendererFixture.roomHost()
        defer { window.isHidden = true }
        host.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge),
                                        forChild: host.tabController)
        host.view.layoutIfNeeded()
        let root = try ServerUIRendererFixture.root(host)
        let card = try XCTUnwrap(root.nodes["room-card-demo"]?.view as? UKGlassTileView)
        let chip = try XCTUnwrap(root.nodes["room-chip-demo"]?.view as? UKRoomChipView)
        XCTAssertTrue(card.accessibilityElements?.contains { $0 is UKTileActionDisc } == true)
        XCTAssertTrue(chip.isAccessibilityElement)
        XCTAssertFalse(chip.accessibilityLabel?.isEmpty ?? true)
        let headers = HostedPage.descendants(of: root.view).filter { $0.accessibilityTraits.contains(.header) }
        XCTAssertTrue(headers.contains { ($0 as? UILabel)?.text == "Demo devices" })
        XCTAssertGreaterThan(card.gridHeight(forWidth: 320), 44)
    }
}
