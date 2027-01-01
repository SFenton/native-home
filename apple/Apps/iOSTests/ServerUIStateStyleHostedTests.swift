import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

// MARK: - Authored state styles on the tile

/// A `state-tile` over an authored style (`sh.state-style@1`), rendered by the host from the Studio's shared corpus document.
///
/// The document is `accept/state-style-authored-vacuum.json`: a saved style over a vacuum, with a tile that overrides the cleaning
/// text and the returning icon. The tile's page swaps components with the root page so the test reaches it.
@MainActor
final class ServerUIStateStyleHostedTests: XCTestCase {
    private static let tileID = "demo-tile"
    /// One width per family: iPhone, Duo folded and iPad portrait (each clamped to the scene it runs in).
    private static let widths: [CGFloat] = [393, 466, 834]
    private var scheduler = HandScheduler()

    override func setUp() async throws {
        try await super.setUp()
        scheduler = HandScheduler()
        UKStateTileTransition.schedulerOverride = scheduler
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private static func corpus(_ name: String, styleId: String? = nil) throws -> ServerUICompositionPublication {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf:
            apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/state-style-\(name).json")))
        let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
        let tileComponents = try XCTUnwrap(pages[2]["components"])
        let rootComponents = try XCTUnwrap(pages[0]["components"])
        // Swap the two pages' components, so every id stays unique and the tile sits on the root page.
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: tileComponents)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: rootComponents)
        if let styleId {
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/binding/styleId", to: .string(styleId))
        }
        return try ServerUIRendererFixture.publication(json)
    }

    private func host(_ publication: ServerUICompositionPublication, width: CGFloat, state: String, capability: Bool = true,
                      entityId: String = "vacuum.demo_robot")
        async throws -> (UKServerUIRenderer, UIWindow, UKGlassTileView, EntityStore, HostedCaller) {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: entityId, state: state)])
        let caller = HostedCaller()
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: caller),
                                         backdrop: ServerUIRendererFixture.backdrop())
        host.stateStylesEnabled = capability
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 852)))
        let page = try ServerUIRendererFixture.root(host)
        await HostedPage.settle { page.nodes[Self.tileID]?.view is UKGlassTileView }
        let tile = try XCTUnwrap(page.nodes[Self.tileID]?.view as? UKGlassTileView)
        return (host, window, tile, store, caller)
    }

    func testDiscGlyphAndOpeningArcStayAboveTheFaceWithUndimmedTint() throws {
        let item = TileActionItem(id: "power", verb: "Turn On", symbol: "power", isOn: false, feedback: .tracked)
        var model = UKGlassTileModel(title: "Kitchen Lights", symbol: "lightbulb", family: .lights,
                                     isActive: true, kind: .state)
        model.behavior = .perform(item.id)
        model.actions = [item]
        let tile = UKGlassTileView(model: model)
        tile.frame = CGRect(x: 0, y: 0, width: 320, height: 140)
        tile.layoutIfNeeded()
        let disc = try XCTUnwrap(HostedPage.descendants(of: tile).compactMap { $0 as? UKTileActionDisc }.first)
        let strip = try XCTUnwrap(disc.superview)
        XCTAssertGreaterThan(strip.layer.zPosition, tile.face.layer.zPosition)
        func isWhite(_ color: UIColor) -> Bool {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            return color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) && red == 1 && green == 1 && blue == 1 && alpha == 1
        }
        XCTAssertTrue(isWhite(disc.drawnGlyphColor))
        let glyph = try XCTUnwrap(disc.subviews.compactMap { $0 as? UIImageView }.first)
        XCTAssertEqual(glyph.alpha, 1)
        XCTAssertTrue(glyph.tintColor.map(isWhite) == true)
        var opening = item
        opening.phase = .inFlight
        model.family = nil
        model.isActive = false
        model.actions = [opening]
        tile.configure(model, animated: false)
        tile.layoutIfNeeded()
        let arc = try XCTUnwrap(disc.subviews.compactMap { $0 as? UKArcSpinnerView }.first)
        XCTAssertFalse(arc.isHidden)
        XCTAssertEqual(arc.alpha, 1)
        XCTAssertEqual(glyph.alpha, 0)
        let shapes = arc.layer.sublayers?.first?.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        XCTAssertEqual(shapes.count, 3)
        XCTAssertEqual(shapes.compactMap { $0.strokeColor.map { $0.alpha } }, [0.22, 0.96, 0.72])
        XCTAssertTrue(shapes.allSatisfy { $0.strokeColor.map { isWhite(UIColor(cgColor: $0).withAlphaComponent(1)) } == true })
    }

    func testArtworkUsesAStagedAssetAndFallsBackToTheAuthoredGlyph() async throws {
        let bytes = try Data(contentsOf: ServerUIRendererFixture.corpus("accept/tile-artwork-asset.json"))
        let json = try JSONDecoder().decode(JSONValue.self, from: bytes)
        let publication = try ServerUIRendererFixture.publication(json)
        let image = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }.pngData())
        let url = URL.temporaryDirectory.appendingPathComponent("w06-artwork-\(UUID().uuidString).png")
        try image.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        for loaded in [false, true] {
            let store = EntityStore()
            store.replaceAll([EntityState(entityId: "switch.example", state: "on")])
            let host = try UKServerUIRenderer(publication: publication,
                context: UKContext(store: store, caller: HostedCaller()),
                backdrop: ServerUIRendererFixture.backdrop(), stagedAssetURL: { $0 == "picture" && loaded ? url : nil })
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 393, height: 852)))
            defer { window.isHidden = true }
            let page = try XCTUnwrap(host.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
            await HostedPage.settle { page.nodes["tile"]?.view is UKGlassTileView }
            let tile = try XCTUnwrap(page.nodes["tile"]?.view as? UKGlassTileView)
            XCTAssertEqual(tile.model.artwork?.url, loaded ? url : nil)
            XCTAssertEqual(tile.model.artwork?.isLocal, true)
            HostedPage.layoutTracked()
            let images = tile.subviews.compactMap { $0 as? UIImageView }.filter { !$0.isHidden }
            XCTAssertEqual(images.contains { $0.image != nil }, loaded)
            if !loaded { XCTAssertEqual(tile.face.drawnGlyphAlpha, 1, accuracy: 0.01) }
        }
        await HostedPage.pump(passes: 5)
    }

    func testInlineAlertActionHasItsOwnAccessibleHitTargetAndRunsTheAuthoredAction() async throws {
        let bytes = try Data(contentsOf: ServerUIRendererFixture.corpus("accept/inline-alert-action.json"))
        var json = try JSONDecoder().decode(JSONValue.self, from: bytes)
        guard case .object(var document)? = json["document"] else { return XCTFail("Expected a document") }
        document["localState"] = .array([.object([
            "id": .string("alert-action"), "type": .string("boolean"), "initial": .bool(false)
        ])])
        json = try ServerUIRendererFixture.changing(json, path: "/document", to: .object(document))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/action", to: .object([
            "type": .string("set-local"), "stateId": .string("alert-action"), "value": .object(["type": .string("boolean"), "value": .bool(true)])
        ]))
        let caps = try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string).filter { $0 != "sh.actions.navigation@1" } + ["sh.local-state@1"]
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(caps.sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(json)
        let (host, window, caller) = try ServerUIRendererFixture.host(publication: publication)
        defer { window.isHidden = true }
        let page = try XCTUnwrap(host.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        await HostedPage.settle { page.nodes["alert"]?.view is UKInlineAlertView }
        let alert = try XCTUnwrap(page.nodes["alert"]?.view as? UKInlineAlertView)
        let button = try XCTUnwrap(HostedPage.descendants(of: alert).compactMap { $0 as? UIButton }.first { !$0.isHidden })
        HostedPage.layoutTracked()
        alert.setNeedsLayout()
        alert.layoutIfNeeded()
        XCTAssertEqual(button.accessibilityLabel, "Open")
        XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
        XCTAssertFalse(alert.isAccessibilityElement)
        XCTAssertTrue(button.isAccessibilityElement)
        HostedDriver.use(button)
        XCTAssertEqual(host.localState.values["alert-action"], .boolean(true))
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testInlineAlertCriticalTitleAndBodyUseTheSameLightSheetErrorInk() throws {
        let alert = UKInlineAlertView("Message", severity: .error)
        alert.update("Message", title: "Critical", severity: .error, surface: .sheet)
        let labels = HostedPage.descendants(of: alert).compactMap { $0 as? UILabel }
        let title = try XCTUnwrap(labels.first { $0.text == "Critical" })
        let body = try XCTUnwrap(labels.first { $0.text == "Message" })
        let light = UITraitCollection(userInterfaceStyle: .light)
        XCTAssertEqual(title.textColor.resolvedColor(with: light), body.textColor.resolvedColor(with: light))
        XCTAssertEqual(title.textColor.resolvedColor(with: light), UKDesignInk.error.resolvedColor(with: light))
        alert.update("Message", title: "Critical", severity: .error, surface: .wallpaper)
        XCTAssertEqual(title.textColor, .white)
        XCTAssertEqual(body.textColor, .white)
    }

    func testAnAuthoredStyleRendersOnTheTileAndFollowsTheLiveState() async throws {
        for width in Self.widths {
            let (_, window, tile, store, _) = try await host(Self.corpus("authored-vacuum"), width: width, state: "cleaning")
            defer { window.isHidden = true }
            // The tile's override beats the style's rule for the text; the rule's icon and the colour class stay.
            XCTAssertEqual(tile.model.look?.text, "Vacuuming", "width \(width)")
            XCTAssertEqual(tile.model.look?.icon, "fan")
            XCTAssertEqual(tile.model.look?.stateClass, .resting)
            XCTAssertTrue(tile.model.isActive)
            XCTAssertEqual(tile.model.look?.indicator, .pulse)
            XCTAssertFalse(tile.model.look?.hasAction ?? true, "the vacuum style authors no action: no disc to tap")

            store.apply([EntityState(entityId: "vacuum.demo_robot", state: "returning")])
            var landed = await HostedPage.settle { tile.model.look?.icon == "house" }
            XCTAssertTrue(landed, "width \(width)")
            XCTAssertEqual(tile.model.look?.icon, "house", "an icon override")
            XCTAssertEqual(tile.model.look?.indicator, .arc, "an authored arc stands in the disc's place")
            XCTAssertEqual(tile.model.look?.stateClass, .inProgress, "a colour token never changes the class")
            XCTAssertEqual(tile.model.look?.colour, .init(.inProgress, active: true), "the lit palette token sets the face")

            // The in-progress look is on screen, so the flap guard holds the next one until its release fires. The hand scheduler
            // fires every pending timer on each pass (the arc's effect timer may be there too), so no wall clock decides how long
            // the hold lasts, and the pass that follows the release finds the paused look shown.
            store.apply([EntityState(entityId: "vacuum.demo_robot", state: "paused")])
            landed = await HostedPage.settle {
                self.scheduler.fire()
                return tile.model.look?.stateClass == .warning
            }
            XCTAssertTrue(landed, "the paused look shows once the flap guard releases (width \(width))")
            XCTAssertEqual(tile.model.look?.stateClass, .warning)
            XCTAssertTrue(tile.model.isWarning)
            XCTAssertEqual(tile.model.look?.text, "Paused", "Home Assistant's own state name when the rule gives no words")

            store.apply([EntityState(entityId: "vacuum.demo_robot", state: "unavailable")])
            landed = await HostedPage.settle { tile.model.look?.stateClass == .unknown }
            XCTAssertTrue(landed, "width \(width)")
            XCTAssertEqual(tile.model.look?.indicator, StateTileLook.Indicator.none, "unknown never shows an arc")
            HostedPage.hideTracked()
        }
    }

    func testAScreenThatHidesItsValuesDropsTheAuthoredLineOnlyWhenTheStyleHasAWordForIt() throws {
        for (name, words) in [("fills-hidden-words-only", "Hidden"), ("authored-vacuum", nil)] as [(String, String?)] {
            let publication = try Self.corpus(name)
            let node = try XCTUnwrap(publication.document.pages[0].surface.components.first)
            guard case .stateTile(let tile) = node, case .stateStyle(let style) = tile.binding else { return XCTFail("Expected a styled state tile") }
            func face(hidden: Bool) -> UKServerUIStateTileViews.Face {
                UKServerUIStateTileViews.face(for: tile, binding: style, library: publication.document.stateStyles, capability: true,
                    state: EntityState(entityId: style.entityId, state: "cleaning"), request: .init(isUnknown: hidden), hidden: hidden)
            }
            XCTAssertFalse(face(hidden: false).hidesAuthoredLine)
            XCTAssertEqual(face(hidden: true).hidesAuthoredLine, words != nil, name)
            if let words { XCTAssertEqual(face(hidden: true).model.subtitle, words) }
            XCTAssertFalse(face(hidden: true).model.isActive)
        }
    }

    func testADeviceWithoutTheCapabilityShowsTheUnknownFace() async throws {
        for width in Self.widths {
            let (_, window, tile, _, _) = try await host(Self.corpus("authored-vacuum"), width: width, state: "cleaning", capability: false)
            defer { window.isHidden = true }
            XCTAssertEqual(tile.model.look?.text, "Unavailable")
            XCTAssertEqual(tile.model.look?.stateClass, .unknown)
            XCTAssertEqual(tile.model.look?.icon, "fan")
            HostedPage.hideTracked()
        }
    }

    func testAnUnknownStyleIdRejectsRatherThanFallingBack() throws {
        XCTAssertThrowsError(try Self.corpus("authored-vacuum", styleId: "removed-style")) {
            XCTAssertEqual(($0 as? ServerUICompositionError)?.code, .invalidReference)
        }
    }

    func testAStyleWithAnActionRunsItsServiceOnTheBoundEntity() async throws {
        for width in Self.widths {
            var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/state-style-request-lifecycle.json")))
            let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
            let tileComponents = try XCTUnwrap(pages[2]["components"])
            let rootComponents = try XCTUnwrap(pages[0]["components"])
            // Swap the two pages' components, so every id stays unique and the tile sits on the root page.
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: tileComponents)
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: rootComponents)
            let store = EntityStore()
            store.replaceAll([EntityState(entityId: "media_player.demo_player", state: "off")])
            let caller = HostedCaller()
            let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(json),
                                             context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop())
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 852)))
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            await HostedPage.settle { page.nodes[Self.tileID]?.view is UKGlassTileView }
            let tile = try XCTUnwrap(page.nodes[Self.tileID]?.view as? UKGlassTileView)
            XCTAssertEqual(tile.model.look?.hasAction, true, "width \(width)")
            XCTAssertEqual(tile.model.look?.icon, "play.fill")
            XCTAssertEqual(tile.model.behavior, .perform("player"))
            let action = try XCTUnwrap(tile.model.actions.first)
            XCTAssertEqual(action.verb, "Turn On")
            tile.onPerform?(action.id)
            let sent = await HostedPage.settle { caller.calls == ["media_player.turn_on"] }
            XCTAssertTrue(sent, "the call is the authored service on the bound entity (width \(width))")
            HostedPage.hideTracked()
        }
    }

    func testAStateTileWithANavigationActionStaysTappableWhileUnavailable() async throws {
        for width in Self.widths {
            var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/state-style-request-lifecycle.json")))
            let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: pages[2]["components"]!)
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: pages[0]["components"]!)
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/action", to: .object([
                "type": .string("push"), "pageId": .string("page-lattice"), "arguments": .object([:]),
                "origin": .string("sender"), "duplicate": .string("reuse-nearest")
            ]))
            let capabilities = Set(try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string) + ["sh.tile-parts@1"])
            json = try ServerUIRendererFixture.changing(json, path: "/capabilities",
                                                        to: .array(capabilities.sorted().map(JSONValue.string)))
            let (host, window, tile, _, caller) = try await self.host(ServerUIRendererFixture.publication(json),
                                                                     width: width, state: "unavailable",
                                                                     entityId: "media_player.demo_player")
            defer { window.isHidden = true }
            XCTAssertEqual(tile.model.behavior, .navigate, "width \(width)")
            XCTAssertTrue(tile.model.isUnavailable, "the face retains its unavailable state (width \(width))")
            XCTAssertTrue(tile.isEnabled)
            let body = try XCTUnwrap(tile.accessibilityElements?.compactMap { $0 as? UKTileAccessibilityElement }.first)
            XCTAssertTrue(body.accessibilityTraits.contains(.button))
            XCTAssertFalse(body.accessibilityTraits.contains(.notEnabled))
            XCTAssertTrue(body.accessibilityRespondsToUserInteraction)
            XCTAssertEqual(tile.face.drawnGlyphAlpha, 0.5, accuracy: 0.001, "the reachable unavailable body keeps the grey face")
            XCTAssertNotEqual(tile.face.drawnGlyphColor.resolvedColor(with: tile.traitCollection),
                             UIColor.white.resolvedColor(with: tile.traitCollection))
            XCTAssertTrue(body.accessibilityActivate())
            XCTAssertTrue(HostedPage.until { host.navigation.snapshot.stacks[.tab("tab-alpha")]?.last == "page-lattice" })
            XCTAssertTrue(caller.calls.isEmpty, "navigation never performs the unavailable service disc")
            HostedPage.hideTracked()
        }
    }

    func testAnAuthorDisabledNavigationTileRemainsDisabledForAccessibility() async throws {
        for width in Self.widths {
            var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/state-style-request-lifecycle.json")))
            let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: pages[2]["components"]!)
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: pages[0]["components"]!)
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/action", to: .object([
                "type": .string("push"), "pageId": .string("page-lattice"), "arguments": .object([:]),
                "origin": .string("sender"), "duplicate": .string("reuse-nearest")
            ]))
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/enabledWhen", to: .object([
                "condition": .object([
                    "type": .string("compare"), "op": .string("above"),
                    "left": .object(["type": .string("read"),
                                    "from": .object(["type": .string("source"), "sourceId": .string("navigation-enabled"),
                                                    "path": .array([.string("state")])]),
                                    "as": .string("number"), "missing": .string("unavailable")]),
                    "right": .object(["type": .string("literal"), "value": .number(75)])
                ]),
                "whenUnknown": .string("disabled")
            ]))
            var sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
            sources.append(.object([
                "id": .string("navigation-enabled"), "kind": .string("ha-entity"),
                "entityId": .object(["type": .string("literal"), "value": .string("sensor.demo_navigation_enabled")])
            ]))
            json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources))
            let capabilities = Set(try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string)
                + ["sh.conditions@1", "sh.enabled-when@1", "sh.operands@1", "sh.tile-parts@1"])
            json = try ServerUIRendererFixture.changing(json, path: "/capabilities",
                                                        to: .array(capabilities.sorted().map(JSONValue.string)))
            let (host, window, tile, store, _) = try await self.host(ServerUIRendererFixture.publication(json),
                                                                     width: width, state: "off",
                                                                     entityId: "media_player.demo_player")
            defer { window.isHidden = true }
            XCTAssertEqual(tile.model.behavior, .navigate, "width \(width)")
            XCTAssertFalse(tile.isEnabled, "the authored condition disables the body (width \(width))")
            let body = try XCTUnwrap(tile.accessibilityElements?.compactMap { $0 as? UKTileAccessibilityElement }.first)
            XCTAssertTrue(body.accessibilityTraits.contains(.notEnabled))
            XCTAssertFalse(body.accessibilityRespondsToUserInteraction)
            XCTAssertFalse(body.accessibilityActivate())
            XCTAssertEqual(host.navigation.snapshot.stacks[.tab("tab-alpha")]?.last, "page-orbit")

            store.apply([EntityState(entityId: "sensor.demo_navigation_enabled", state: "80")])
            let enabled = await HostedPage.settle { tile.isEnabled }
            XCTAssertTrue(enabled)
            XCTAssertFalse(body.accessibilityTraits.contains(.notEnabled), "the retained body adopts the next answer")
            XCTAssertTrue(body.accessibilityRespondsToUserInteraction)
            HostedPage.hideTracked()
        }
    }

    // MARK: The colour layer

    private static func look(_ style: StateStyle, _ state: String, colour: StateColour?, request: UKStateTileLooks.Request = .init(),
                              hasDisc: Bool = true) -> (StateTileLook, StateResolution) {
        var resolution = style.resolve(EntityState(entityId: "x.demo", state: state), entityId: "x.demo")
        resolution.colour = colour
        let look = UKStateTileLooks.look(resolution, request: request, icon: "fan", text: resolution.words, isActive: resolution.isActive, hasDisc: hasDisc)
        return (look, resolution)
    }

    private static let robot = StateStyle(id: "robot", name: "Robot", domain: "vacuum", actionId: "robot", rules: [
        StateRule(["docked"], .resting, glyph: "house"), StateRule(["returning"], .inProgress, glyph: "fan"),
        StateRule(["unavailable", "unknown"], .unknown, glyph: "fan")
    ])
    private static let lock = StateStyle(id: "lock", name: "Lock", domain: "lock", actionId: "lock", rules: [
        StateRule(["locked"], .resting), StateRule(["unlocked"], .resting, active: true),
        StateRule(["locking"], .inProgress), StateRule(["open"], .warning, active: true),
        StateRule(["jammed"], .error, active: true), StateRule(["unavailable", "unknown"], .unknown)
    ])
    private static let plainSwitch = StateStyle(id: "switch", name: "Switch", domain: "switch", actionId: "switch", rules: [
        StateRule(["on"], .resting, active: true), StateRule(["off"], .resting), StateRule(["unavailable", "unknown"], .unknown)
    ])

    func testLitOnReturningKeepsInProgressTheArcAndTheSpokenClass() {
        let (look, _) = Self.look(Self.robot, "returning", colour: .lit, hasDisc: false)
        XCTAssertEqual(look.stateClass, .inProgress)
        XCTAssertEqual(look.indicator, .arc)
        XCTAssertEqual(look.colour, .init(.inProgress, active: true), "the face is lit")
        XCTAssertEqual(StateTileLook.spokenValue(text: look.text, stateClass: look.stateClass), "Returning, in progress")
        XCTAssertFalse(look.acceptsTaps)
    }

    func testLitOnALockStateWithARequestInFlightIsInProgress() {
        let (look, _) = Self.look(Self.lock, "locked", colour: .lit, request: .init(isInFlight: true))
        XCTAssertEqual(look.stateClass, .inProgress, "the request decides the class, not the token")
        XCTAssertEqual(look.colour, .init(.inProgress, active: true))
    }

    func testLitOnALockStateWithAFailedRequestIsAnErrorWithTheErrorFace() {
        let (look, resolution) = Self.look(Self.lock, "locked", colour: .lit, request: .init(failed: true))
        XCTAssertEqual(look.stateClass, .error)
        XCTAssertEqual(look.colour, .init(.error, active: resolution.isActive), "the error face, not the token's")
        XCTAssertEqual(look.indicator, .wiggle)
    }

    func testATokenNeverChangesTheSpokenValue() {
        for state in ["locked", "unlocked", "locking", "open", "jammed"] {
            let plain = Self.look(Self.lock, state, colour: nil).0
            for token in StateColour.allCases {
                let tokened = Self.look(Self.lock, state, colour: token).0
                XCTAssertEqual(StateTileLook.spokenValue(text: tokened.text, stateClass: tokened.stateClass),
                               StateTileLook.spokenValue(text: plain.text, stateClass: plain.stateClass), "\(state) \(token)")
                XCTAssertEqual(tokened.stateClass, plain.stateClass)
                XCTAssertEqual(tokened.indicator, plain.indicator)
            }
        }
    }

    func testATokenSetsOnlyTheLitFaceOfARestingState() {
        XCTAssertEqual(Self.look(Self.plainSwitch, "on", colour: .unlit).0.colour, .init(.resting, active: false))
        XCTAssertEqual(Self.look(Self.plainSwitch, "off", colour: .lit).0.colour, .init(.resting, active: true))
    }

    func testAWarningAnErrorAndAnUnknownStateKeepTheirClassFace() {
        XCTAssertEqual(Self.look(Self.lock, "open", colour: .unlit).0.colour, .init(.warning, active: true))
        XCTAssertEqual(Self.look(Self.lock, "jammed", colour: .unlit).0.colour, .init(.error, active: true))
        XCTAssertEqual(Self.look(Self.lock, "open", colour: .unlit).0.stateClass, .warning)
    }

    func testAColourTokenDoesNotOverrideTheUnknownFace() {
        var resolution = Self.robot.resolve(EntityState(entityId: "vacuum.demo_x", state: "docked"), entityId: "vacuum.demo_x")
        resolution.colour = .lit
        let look = UKStateTileLooks.look(resolution, request: .init(isUnknown: true), icon: "fan", text: "Unavailable", isActive: false,
                                         hasDisc: false)
        XCTAssertEqual(look.stateClass, .unknown, "an unreachable entity is the unknown class whatever the style says")
    }
}
