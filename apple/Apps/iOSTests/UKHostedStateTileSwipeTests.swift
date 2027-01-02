import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

// MARK: - A swiped state tile through the renderer

/// Hosted UX and accessibility checks for a document's `state-tile` with a swipe (`sh.tile-swipe@1`), rendered by the host so the whole path runs:
/// `UKServerUITileSwipeBinding` reads the value, draws the band, speaks it, and sends the one call through the renderer.
///
/// Each test runs at the page widths of the three families: the folded iPhone Duo, the iPhone and the iPad.
@MainActor
final class UKHostedStateTileSwipeTests: XCTestCase {
    private static let widths: [CGFloat] = [364, 393, 834]
    private static let blinds = "cover.demo_blinds"
    private static let gate = "fan.demo_bath_fan"
    private static let lamp = "light.demo_lamp"
    private static let capabilities = ["sh.tile-swipe@1", "sh.state-style@1", "sh.call-service@1", "sh.operands@1"]

    override func tearDown() async throws {
        UKMotion.reduceMotionOverride = nil
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    // MARK: Fixture

    /// A blinds tile: reads `current_position`, 0 to 100 in steps of 1, sends `cover.set_cover_position` with the control's value.
    private static func tile(band: Bool = true, enabledWhen: Bool = false, revert: Double = 0.5) -> String {
        let gate = "{\"type\":\"state\",\"sourceId\":\"gate\",\"path\":[\"state\"],\"in\":[\"on\"]}"
        let rule = enabledWhen ? ",\"enabledWhen\":{\"condition\":\(gate),\"whenUnknown\":\"disabled\"}" : ""
        let bandProp = band ? "" : ",\"band\":false"
        return """
        {"id":"blinds-tile","title":"Blinds","type":"state-tile","layout":{"span":1}\(rule),
         "icon":{"type":"sf-symbol","name":"blinds.horizontal.open","rendering":"canonical","unavailable":"fallback"},
         "binding":{"entityId":"\(blinds)","styleId":"blind"},
         "props":{"swipe":{"axis":"horizontal","range":{"min":0,"max":100,"step":1},"commit":"release",
          "value":{"type":"read","from":{"type":"source","sourceId":"blinds","path":["attributes","current_position"]},"as":"number","missing":"unavailable"},
          "action":{"type":"call-service","domain":"cover","service":"set_cover_position",
           "target":{"entity_id":{"type":"literal","value":"\(blinds)"}},
           "data":{"type":"object","fields":{"position":{"type":"control"}}},
           "optimistic":[{"sourceId":"blinds","value":"open","revertAfterSeconds":\(revert),"failsOnTimeout":false}]},
          "label":"position","format":"{value}%"\(bandProp)}}}
        """
    }

    /// A blinds tile with a large trailing reserve: a top-level `present` action (the tile navigates, so it draws a chevron) and one
    /// authored disc, over the `rest: "grabber"` swipe. The face draws its band and grabber in an inset track — the chevron and the disc
    /// strip reserve room the track does not span — so the swipe map must run across the drawn track, not the tile's full width.
    private static func reservedTile() -> String {
        """
        {"id":"blinds-tile","title":"Blinds","type":"state-tile","layout":{"span":1},
         "icon":{"type":"sf-symbol","name":"blinds.horizontal.open","rendering":"canonical","unavailable":"fallback"},
         "binding":{"entityId":"\(blinds)","styleId":"blind"},
         "action":{"type":"present","modalId":"modal-swatch","arguments":{},"ifPresented":"reject"},
         "props":{
          "discs":[{"id":"stop","icon":{"type":"sf-symbol","name":"stop.fill","rendering":"canonical","unavailable":"fallback"},
                    "label":"Stop","action":{"type":"call-service","domain":"cover","service":"stop_cover","target":{"entity_id":{"type":"literal","value":"\(blinds)"}}}}],
          "swipe":{"axis":"horizontal","range":{"min":0,"max":100,"step":1},"commit":"release","rest":"grabber",
           "value":{"type":"read","from":{"type":"source","sourceId":"blinds","path":["attributes","current_position"]},"as":"number","missing":"unavailable"},
           "action":{"type":"call-service","domain":"cover","service":"set_cover_position",
            "target":{"entity_id":{"type":"literal","value":"\(blinds)"}},
            "data":{"type":"object","fields":{"position":{"type":"control"}}},
            "optimistic":[{"sourceId":"blinds","value":"open","revertAfterSeconds":0.5,"failsOnTimeout":false}]},
           "label":"position","format":"{value}%"}}}
        """
    }

    /// A light tile: brightness 0 to 100 by 1, a *live* commit (the first move flushes `turn_on`, later values queue latest-wins), a zero
    /// action at the bottom (`turn_off`), and a `turn_on` action carrying the value — the operator's `tpl-light-tile` shape over an authored
    /// `light-power` style (a light has no built-in state style). Crossing the off/on boundary mid-drag is what sets the power transition in
    /// motion: the call goes on the wire while the finger is still down, and the house confirms the new state mid-drag.
    private static func lightTile() -> String {
        """
        {"id":"light-tile","title":"Lamp","type":"state-tile","layout":{"span":1},
         "icon":{"type":"sf-symbol","name":"lightbulb","rendering":"canonical","unavailable":"fallback"},
         "binding":{"entityId":"\(Self.lamp)","styleId":"light-power"},
         "props":{"glyphPlacement":"leading",
          "swipe":{"axis":"horizontal","range":{"min":0,"max":100,"step":1},
           "commit":{"mode":"live","intervalMs":500,"minDelta":5},
           "value":{"type":"read","from":{"type":"source","sourceId":"lamp","path":["attributes","brightness"]},"as":"number","missing":"unavailable"},
           "action":{"type":"call-service","domain":"light","service":"turn_on",
            "target":{"entity_id":{"type":"literal","value":"\(Self.lamp)"}},
            "data":{"type":"object","fields":{"brightness_pct":{"type":"control"}}},
            "optimistic":[{"sourceId":"lamp","value":"on","revertAfterSeconds":30,"failsOnTimeout":false}]},
           "zeroAction":{"type":"call-service","domain":"light","service":"turn_off",
            "target":{"entity_id":{"type":"literal","value":"\(Self.lamp)"}},
            "optimistic":[{"sourceId":"lamp","value":"off","revertAfterSeconds":30,"failsOnTimeout":false}]},
           "label":"brightness","format":"{value}%"}}}
        """
    }

    /// The operator's `light-power` style: a power disc in both states, `off` unlit and `on` lit. A light has no built-in state style, so the
    /// tile binds this authored one (`sh.state-style@1`).
    private static func lightStyle() -> String {
        """
        {"id":"light-power","name":"Light Power","domain":"light","actionId":"power",
         "rules":[
          {"states":["on"],"class":"resting","active":true,"text":"On",
           "action":{"verb":"Turn Off","icon":"power","service":"turn_off"}},
          {"states":["off"],"class":"resting","active":false,"text":"Off",
           "action":{"verb":"Turn On","icon":"power","service":"turn_on"}},
          {"states":["unavailable","unknown"],"class":"unknown","active":false,"text":"Unavailable","icon":"lightbulb.slash"}],
         "fallback":{"class":"unknown","active":false,"text":"Unavailable","icon":"lightbulb.slash"}}
        """
    }

    private static func blindStyle() -> String {
        """
        {"id":"blind","name":"Blind","domain":"cover","actionId":"power",
         "rules":[{"states":["open"],"class":"resting","active":true,"text":"Open",
                   "action":{"verb":"Close","icon":"arrow.down","service":"close_cover"}},
                  {"states":["closed"],"class":"resting","active":false,"text":"Closed",
                   "action":{"verb":"Open","icon":"arrow.up","service":"open_cover"}}],
         "fallback":{"class":"unknown","active":false,"text":"Unavailable"}}
        """
    }

    struct Rig {
        let host: UKServerUIRenderer
        let store: EntityStore
        let window: UIWindow
        let caller: HostedCaller
        let tile: UKGlassTileView
        let controller: UKTileSwipeController
    }

    static func positionRigForFamily() async throws -> Rig { try await UKHostedStateTileSwipeTests().rig(width: 393) }

    private func rig(width: CGFloat, band: Bool = true, enabledWhen: Bool = false, gateOn: Bool = true, position: Int = 40, state: String = "open",
                     revert: Double = 0.5, reserved: Bool = false) async throws -> Rig {
        var root = try ServerUIRendererFixture.json()
        func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        let components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        let authored = reserved ? Self.reservedTile() : Self.tile(band: band, enabledWhen: enabledWhen, revert: revert)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components + [json(authored)]))
        let styles = root["document"]?["stateStyles"]?["styles"]?.array ?? []
        root = try ServerUIRendererFixture.changing(root, path: "/document/stateStyles",
            to: .object(["type": .string("state-styles@1"), "styles": .array(styles + [json(Self.blindStyle())])]))
        let sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        let added = [
            "{\"id\":\"blinds\",\"kind\":\"ha-entity\",\"entityId\":{\"type\":\"literal\",\"value\":\"\(Self.blinds)\"}}",
            "{\"id\":\"gate\",\"kind\":\"ha-entity\",\"entityId\":{\"type\":\"literal\",\"value\":\"\(Self.gate)\"}}",
        ]
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources + added.map(json)))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities + Self.capabilities + (enabledWhen ? ["sh.enabled-when@1"] : [])
            + (reserved ? ["sh.tile-parts@1", "sh.tile-swipe-options@2"] : [])
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(Array(Set(capabilities)).sorted().map(JSONValue.string)))
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off"),
                          EntityState(entityId: Self.gate, state: gateOn ? "on" : "off"),
                          EntityState(entityId: Self.blinds, state: state, attributes: ["current_position": .number(Double(position))])])
        let caller = HostedCaller()
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root),
                                          context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop())
        host.stateStylesEnabled = true
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 900)))
        let page = try ServerUIRendererFixture.root(host)
        let landed = await HostedPage.settle { page.nodes["blinds-tile"]?.view is UKGlassTileView }
        XCTAssertTrue(landed, "the tile is drawn (width \(width))")
        let tile = try XCTUnwrap(page.nodes["blinds-tile"]?.view as? UKGlassTileView)
        tile.tracesBand = true
        await HostedPage.pump(passes: 3)
        return Rig(host: host, store: store, window: window, caller: caller, tile: tile, controller: try XCTUnwrap(tile.swipe))
    }

    /// A light rig: `light.demo_lamp` at `position` brightness and `state`, the live-commit light tile above, and the caller's calls delayed
    /// so a boundary call stays on the wire while the test observes what the in-flight drag draws.
    private func lightRig(width: CGFloat, position: Int = 0, state: String = "off", delay: Duration? = nil) async throws -> Rig {
        var root = try ServerUIRendererFixture.json()
        func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        let components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components + [json(Self.lightTile())]))
        let sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        let added = ["{\"id\":\"lamp\",\"kind\":\"ha-entity\",\"entityId\":{\"type\":\"literal\",\"value\":\"\(Self.lamp)\"}}"]
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources + added.map(json)))
        root = try ServerUIRendererFixture.changing(root, path: "/document/stateStyles",
                                                    to: .object(["type": .string("state-styles@1"), "styles": .array([json(Self.lightStyle())])]))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities + Self.capabilities
            + ["sh.continuous-commit@1", "sh.tile-swipe-options@2", "sh.tile-layout-options@2"]
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(Array(Set(capabilities)).sorted().map(JSONValue.string)))
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: Self.lamp, state: state,
                                      attributes: ["brightness": .number(Double(position)), "supported_color_modes": .array([.string("brightness")])])])
        let caller = HostedCaller()
        caller.delay = delay
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root),
                                          context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop())
        host.stateStylesEnabled = true
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 900)))
        let page = try ServerUIRendererFixture.root(host)
        let landed = await HostedPage.settle { page.nodes["light-tile"]?.view is UKGlassTileView }
        XCTAssertTrue(landed, "the light tile is drawn (width \(width))")
        let tile = try XCTUnwrap(page.nodes["light-tile"]?.view as? UKGlassTileView)
        tile.tracesBand = true
        await HostedPage.pump(passes: 3)
        return Rig(host: host, store: store, window: window, caller: caller, tile: tile, controller: try XCTUnwrap(tile.swipe))
    }

    /// Plays a touch as UIKit would: a recogniser the controller refuses at `gestureRecognizerShouldBegin` never reaches `panned`.
    private func drag(_ rig: Rig, _ fractions: [Double], end: UIGestureRecognizer.State = .ended) {
        guard rig.controller.gestureRecognizerShouldBegin(ScriptedSwipePan()) else { return }
        let pan = ScriptedSwipePan()
        let selector = NSSelectorFromString("panned:")
        for (index, fraction) in fractions.enumerated() {
            pan.scriptedState = index == 0 ? .began : .changed
            pan.point = CGPoint(x: rig.tile.bounds.width * fraction, y: 40)
            rig.controller.perform(selector, with: pan)
        }
        pan.scriptedState = end
        rig.controller.perform(selector, with: pan)
    }

    /// Plays a touch at absolute tile x positions — the drawn track's own coordinates, not fractions of the tile's width.
    private func dragX(_ rig: Rig, _ xs: [CGFloat], end: UIGestureRecognizer.State = .ended) {
        guard rig.controller.gestureRecognizerShouldBegin(ScriptedSwipePan()) else { return }
        let pan = ScriptedSwipePan()
        let selector = NSSelectorFromString("panned:")
        for (index, x) in xs.enumerated() {
            pan.scriptedState = index == 0 ? .began : .changed
            pan.point = CGPoint(x: x, y: 40)
            rig.controller.perform(selector, with: pan)
        }
        pan.scriptedState = end
        rig.controller.perform(selector, with: pan)
    }

    /// The band levels the face was given, from `start`, with consecutive repeats collapsed and a missing band as -1: `[0.7, 0.4]` is a band that
    /// stayed at 70 and then went to 40, and a flash would show as `[0.7, 0.4, 0.7]`.
    private func levels(_ tile: UKGlassTileView, from start: Int) -> [Double] {
        var out: [Double] = []
        for level in tile.bandTrace.dropFirst(start) {
            let value = ((level ?? -1) * 1000).rounded() / 1000
            if out.last != value { out.append(value) }
        }
        return out
    }

    private func body(_ tile: UKGlassTileView) -> NSObject? { tile.accessibilityElements?.first as? NSObject }

    private func sent(_ caller: HostedCaller) -> [Double] {
        caller.data.compactMap { ($0["position"] as? Double) ?? ($0["position"] as? Int).map(Double.init) }
    }

    // MARK: UX

    func testASwipeSendsOneCallWithTheControlValueAndTheBandHoldsItThenRevertsToTheLiveValue() async throws {
        for width in Self.widths {
            let r = try await rig(width: width)
            defer { r.window.isHidden = true }
            XCTAssertEqual(try XCTUnwrap(r.tile.model.progress), 0.4, accuracy: 0.001, "the band starts at the live value (width \(width))")
            drag(r, [0.2, 0.5, 0.7], end: .possible)
            let traced = r.tile.bandTrace.count
            drag(r, [0.7])
            let called = await HostedPage.settle { !r.caller.calls.isEmpty }
            XCTAssertTrue(called, "width \(width)")
            XCTAssertEqual(r.caller.calls, ["cover.set_cover_position"], "one call on release")
            XCTAssertEqual(sent(r.caller), [70], "the `control` operand is the snapped value")
            XCTAssertEqual(r.caller.data.first?["entity_id"] as? String, Self.blinds)
            await HostedPage.pump(passes: 3)
            XCTAssertEqual(try XCTUnwrap(r.tile.model.progress), 0.7, accuracy: 0.001, "optimistic: the band stays where the finger left it")
            // Home Assistant never answers: the hold ends at `revertAfterSeconds` and the live value draws again.
            let reverted = await HostedPage.settle { abs((r.tile.model.progress ?? 0) - 0.4) < 0.001 }
            XCTAssertTrue(reverted, "the band reverts to the live 40% (width \(width))")
            XCTAssertEqual(levels(r.tile, from: traced), [0.7, 0.4], "the band is the committed 70 until the hold ends, never the live 40 first (width \(width))")
            XCTAssertEqual(r.caller.calls.count, 1, "reverting sends nothing")
            HostedPage.hideTracked()
        }
    }

    func testALiveAnswerReplacesTheOptimisticValueAtOnce() async throws {
        let r = try await rig(width: 393, revert: 30)
        defer { r.window.isHidden = true }
        drag(r, [0.2, 0.8])
        _ = await HostedPage.settle { !r.caller.calls.isEmpty }
        XCTAssertEqual(try XCTUnwrap(r.tile.model.progress), 0.8, accuracy: 0.001)
        r.store.apply([EntityState(entityId: Self.blinds, state: "open", attributes: ["current_position": .number(65)])])
        let live = await HostedPage.settle { abs((r.tile.model.progress ?? 0) - 0.65) < 0.001 }
        XCTAssertTrue(live, "the entity's own value ends the hold well before the 30 s revert")
    }

    func testAFailedCallRevertsTheBand() async throws {
        let r = try await rig(width: 393, revert: 30)
        defer { r.window.isHidden = true }
        r.caller.fails = true
        drag(r, [0.2, 0.9])
        let reverted = await HostedPage.settle { abs((r.tile.model.progress ?? 0) - 0.4) < 0.001 && !r.caller.calls.isEmpty }
        XCTAssertTrue(reverted, "a failed call draws the live value again, not the one the finger chose")
    }

    func testWithBandOffTheTileDrawsNoBandAndStillSendsTheValue() async throws {
        for width in Self.widths {
            let r = try await rig(width: width, band: false)
            defer { r.window.isHidden = true }
            XCTAssertNil(r.tile.model.progress, "no band at rest (width \(width))")
            drag(r, [0.2, 0.6], end: .possible)
            XCTAssertNil(r.tile.model.progress, "no band under the finger")
            drag(r, [0.2, 0.6])
            let called = await HostedPage.settle { !r.caller.calls.isEmpty }
            XCTAssertTrue(called)
            XCTAssertEqual(sent(r.caller), [60])
            await HostedPage.pump(passes: 3)
            XCTAssertNil(r.tile.model.progress, "no band after the call either")
            HostedPage.hideTracked()
        }
    }

    /// C8, the user's case: the house sends a new state with a new word while a finger is on the tile. The tile draws what it drew (subtitle and
    /// band) and keeps the slot its container gave it (its `bounds` equal the slot, its transform being the lift); the drag stays live and the
    /// new state is drawn on release.
    func testAChangeWithANewWordDuringADragWaitsForTheFingerAndIsDrawnOnRelease() async throws {
        for width in Self.widths {
            let r = try await rig(width: width, revert: 30)
            defer { r.window.isHidden = true }
            r.window.layoutIfNeeded()
            await HostedPage.pump(passes: 5)
            let slot = r.tile.frame
            drag(r, [0.2, 0.5], end: .possible)
            XCTAssertTrue(r.controller.isDragging, "the finger is down (width \(width))")
            let heldSubtitle = r.tile.model.subtitle
            let heldProgress = try XCTUnwrap(r.tile.model.progress)
            r.store.apply([EntityState(entityId: Self.blinds, state: "closing", attributes: ["current_position": .number(20)])])
            await HostedPage.pump(passes: 8)
            XCTAssertTrue(r.controller.isDragging, "the drag stays live (width \(width)): \(r.controller.lastCancelReason ?? "not cancelled")")
            XCTAssertEqual(r.tile.bounds.size.width, slot.width, accuracy: 0.5, "the tile's bounds are its slot under the lift (width \(width))")
            XCTAssertEqual(r.tile.bounds.size.height, slot.height, accuracy: 0.5)
            XCTAssertEqual(r.tile.model.subtitle, heldSubtitle, "the held subtitle is drawn")
            XCTAssertEqual(try XCTUnwrap(r.tile.model.progress), heldProgress, accuracy: 0.001, "the held band is drawn")
            drag(r, [0.5], end: .cancelled)
            let applied = await HostedPage.settle { r.tile.model.subtitle != heldSubtitle && abs((r.tile.model.progress ?? 0) - 0.2) < 0.001 }
            XCTAssertTrue(applied, "the new state is drawn after release (width \(width))")
            XCTAssertEqual(r.caller.calls, [], "a cancelled drag sends nothing")
            HostedPage.hideTracked()
        }
    }

    /// What a release draws (`.agents/patterns/tile-swipe.md`): live 40, a drag to 50, "closing" 20 held under the finger, the lift at 50 and a
    /// hold of 3 s the house never answers.
    /// 1. one call with 50 and the band stays at 50, the held configure never drawn;
    /// 2. the first configure after the lift keeps the band at 50 and speaks "50%";
    /// 3. nothing moves the band until the deadline;
    /// 4. at the deadline the store's live state is drawn: "closing", 20.
    func testAHeldChangeThenTheFingerLiftsDrawsTheCommittedBandUntilTheHoldEndsThenTheStoresState() async throws {
        for width in Self.widths {
            let r = try await rig(width: width, revert: 3)
            defer { r.window.isHidden = true }
            r.window.layoutIfNeeded()
            await HostedPage.pump(passes: 5)
            drag(r, [0.2, 0.5], end: .possible)
            let heldSubtitle = r.tile.model.subtitle
            r.store.apply([EntityState(entityId: Self.blinds, state: "closing", attributes: ["current_position": .number(20)])])
            await HostedPage.pump(passes: 8)
            XCTAssertTrue(r.controller.isDragging, r.controller.lastCancelReason ?? "")
            XCTAssertEqual(r.tile.model.subtitle, heldSubtitle, "row 0: held under the finger (width \(width))")
            let traced = r.tile.bandTrace.count
            let configures = r.tile.configureCount
            drag(r, [0.5], end: .ended)
            XCTAssertFalse(r.controller.isDragging, "row 1: the lift ends the drag in the same turn")
            let called = await HostedPage.settle { !r.caller.calls.isEmpty }
            XCTAssertTrue(called)
            XCTAssertEqual(r.caller.calls, ["cover.set_cover_position"], "row 1: one call")
            XCTAssertEqual(sent(r.caller), [50])
            let configured = await HostedPage.settle { r.tile.configureCount > configures }
            XCTAssertTrue(configured, "row 2: the tile is configured after the lift")
            XCTAssertEqual(try XCTUnwrap(r.tile.model.progress), 0.5, accuracy: 0.001, "row 2: the model carries the committed value")
            let element = try XCTUnwrap(body(r.tile))
            XCTAssertTrue((element.accessibilityValue ?? "").hasPrefix("50%"), "row 2: spoken \(element.accessibilityValue ?? "nil")")
            // Row 3: sample until just before the deadline.
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertEqual(levels(r.tile, from: traced), [0.5], "rows 1 to 3: the band is 50 and never 20 or 40 (width \(width))")
            XCTAssertTrue((element.accessibilityValue ?? "").hasPrefix("50%"), "row 3: still \(element.accessibilityValue ?? "nil")")
            XCTAssertEqual(r.caller.calls.count, 1, "row 3: no second call")
            // Row 4: the deadline draws the store's state.
            let ended = await HostedPage.settle { abs((r.tile.model.progress ?? 0) - 0.2) < 0.001 && r.tile.model.subtitle != heldSubtitle }
            XCTAssertTrue(ended, "row 4: the store's state at the deadline: \(String(describing: r.tile.model.subtitle)), \(String(describing: r.tile.model.progress))")
            XCTAssertEqual(levels(r.tile, from: traced), [0.5, 0.2], "the band went 50 to 20 once")
            XCTAssertEqual(r.caller.calls.count, 1, "row 4: no call, no second send")
            HostedPage.hideTracked()
        }
    }

    /// 4a: a house update that moves the value during the hold ends it at once, well before the deadline.
    func testAHouseUpdateDuringTheHoldEndsItAtOnce() async throws {
        let r = try await rig(width: 393, revert: 30)
        defer { r.window.isHidden = true }
        r.window.layoutIfNeeded()
        await HostedPage.pump(passes: 5)
        drag(r, [0.2, 0.5], end: .possible)
        r.store.apply([EntityState(entityId: Self.blinds, state: "closing", attributes: ["current_position": .number(20)])])
        await HostedPage.pump(passes: 8)
        drag(r, [0.5], end: .ended)
        _ = await HostedPage.settle { abs((r.tile.model.progress ?? 0) - 0.5) < 0.001 }
        r.store.apply([EntityState(entityId: Self.blinds, state: "closing", attributes: ["current_position": .number(35)])])
        let followed = await HostedPage.settle { abs((r.tile.model.progress ?? 0) - 0.35) < 0.001 }
        XCTAssertTrue(followed, "the new live value ends the hold: \(String(describing: r.tile.model.progress))")
        XCTAssertEqual(r.caller.calls.count, 1)
    }

    /// The held update alone does not end the hold (`liveAtCommit` is read at the commit, after that update reached the store).
    func testTheUpdateHeldUnderTheFingerDoesNotEndTheHoldItself() async throws {
        let r = try await rig(width: 393, revert: 3)
        defer { r.window.isHidden = true }
        r.window.layoutIfNeeded()
        await HostedPage.pump(passes: 5)
        drag(r, [0.2, 0.5], end: .possible)
        r.store.apply([EntityState(entityId: Self.blinds, state: "closing", attributes: ["current_position": .number(20)])])
        await HostedPage.pump(passes: 8)
        drag(r, [0.5], end: .ended)
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(try XCTUnwrap(r.tile.model.progress), 0.5, accuracy: 0.001, "a second before the deadline the band is still 50")
    }

    /// Nothing arrives during the hold: at the deadline the tile draws the store's last word, the held state, because the house said nothing since.
    func testWithNoUpdateAtAllTheDeadlineDrawsTheLiveValueNotTheDraggedOne() async throws {
        let r = try await rig(width: 393, revert: 1)
        defer { r.window.isHidden = true }
        r.window.layoutIfNeeded()
        await HostedPage.pump(passes: 5)
        drag(r, [0.2, 0.7])
        let reverted = await HostedPage.settle { abs((r.tile.model.progress ?? 0) - 0.4) < 0.001 && !r.caller.calls.isEmpty }
        XCTAssertTrue(reverted, "the unconfirmed 70 is dropped for the store's 40")
    }

    /// A relayout of the container during a lifted drag keeps the tile's bounds equal to the slot (the container places by bounds and centre, as a
    /// transform requires); after release the tile's frame is the slot again.
    func testARelayoutDuringALiftedDragKeepsTheSlotAndAfterReleaseTheFrameIsTheSlot() async throws {
        for width in Self.widths {
            let r = try await rig(width: width, revert: 30)
            defer { r.window.isHidden = true }
            r.window.layoutIfNeeded()
            await HostedPage.pump(passes: 5)
            let slot = r.tile.frame
            let container = try XCTUnwrap(r.tile.superview)
            drag(r, [0.2, 0.5], end: .possible)
            XCTAssertTrue(r.controller.isDragging)
            XCTAssertFalse(r.tile.transform.isIdentity, "lifted (width \(width))")
            container.setNeedsLayout()
            r.window.layoutIfNeeded()
            container.setNeedsLayout()
            r.window.layoutIfNeeded()
            XCTAssertTrue(r.controller.isDragging, "a relayout is no change of window: \(r.controller.lastCancelReason ?? "")")
            XCTAssertEqual(r.tile.bounds.width, slot.width, accuracy: 0.5, "bounds equal the slot (width \(width))")
            XCTAssertEqual(r.tile.bounds.height, slot.height, accuracy: 0.5)
            XCTAssertEqual(r.tile.center.x, slot.midX, accuracy: 0.5)
            drag(r, [0.5], end: .cancelled)
            let settled = await HostedPage.settle { r.tile.transform.isIdentity }
            XCTAssertTrue(settled, "the lift ends")
            await HostedPage.pump(passes: 3)
            XCTAssertEqual(r.tile.frame.width, slot.width, accuracy: 0.5, "after release the frame is the slot")
            XCTAssertEqual(r.tile.frame.height, slot.height, accuracy: 0.5)
            XCTAssertEqual(r.tile.frame.minX, slot.minX, accuracy: 0.5)
            HostedPage.hideTracked()
        }
    }

    /// An unresolved style degrades the tile to unavailable, disabling both authored discs and swipe controls (matching Studio).
    func testAnUnresolvedStyleDisablesAuthoredDiscsAndSwipeControls() async throws {
        var root = try ServerUIRendererFixture.json()
        func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        let tile = """
        {"id":"missing-style-tile","title":"Blinds","type":"state-tile","layout":{"span":1},
         "icon":{"type":"sf-symbol","name":"blinds.horizontal.open","rendering":"canonical","unavailable":"fallback"},
         "binding":{"entityId":"\(Self.blinds)","styleId":"missing-style"},
         "props":{
          "discs":[{"id":"stop","icon":{"type":"sf-symbol","name":"stop.fill","rendering":"canonical","unavailable":"fallback"},
                    "label":"Stop","action":{"type":"call-service","domain":"cover","service":"stop_cover","target":{"entity_id":{"type":"literal","value":"\(Self.blinds)"}}}}],
          "swipe":{"axis":"horizontal","range":{"min":0,"max":100,"step":1},"commit":"release","rest":"grabber",
           "value":{"type":"read","from":{"type":"source","sourceId":"blinds","path":["attributes","current_position"]},"as":"number","missing":"unavailable"},
           "action":{"type":"call-service","domain":"cover","service":"set_cover_position",
            "target":{"entity_id":{"type":"literal","value":"\(Self.blinds)"}},
            "data":{"type":"object","fields":{"position":{"type":"control"}}}},
           "label":"position","format":"{value}%"}}}
        """
        let components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components + [json(tile)]))
        let sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        let added = ["{\"id\":\"blinds\",\"kind\":\"ha-entity\",\"entityId\":{\"type\":\"literal\",\"value\":\"\(Self.blinds)\"}}"]
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources + added.map(json)))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities + Self.capabilities + ["sh.tile-parts@1", "sh.tile-swipe-options@2"]
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(Array(Set(capabilities)).sorted().map(JSONValue.string)))
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off"),
                          EntityState(entityId: Self.blinds, state: "open", attributes: ["current_position": .number(40)])])
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root),
                                          context: UKContext(store: store, caller: HostedCaller()), backdrop: ServerUIRendererFixture.backdrop())
        host.stateStylesEnabled = true
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 393, height: 900)))
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let landed = await HostedPage.settle { page.nodes["missing-style-tile"]?.view is UKGlassTileView }
        XCTAssertTrue(landed)
        let view = try XCTUnwrap(page.nodes["missing-style-tile"]?.view as? UKGlassTileView)
        XCTAssertTrue(view.model.isUnavailable)
        XCTAssertEqual(view.model.subtitle, "Unavailable")
        XCTAssertNil(view.model.progress)
        XCTAssertFalse(view.model.showsSwipeGrabber)
        XCTAssertNil(view.onAdjust)
        let disc = try XCTUnwrap(view.model.actions.first)
        XCTAssertEqual(disc.phase, .unavailable)
    }

    func testAuthoredDiscsKeepTheLeadingGlyphWithoutAddingAStyleDisc() async throws {
        let rig = try await rig(width: 393, reserved: true)
        defer { rig.window.isHidden = true }
        XCTAssertEqual(rig.tile.model.actions.map(\.id), ["disc:stop"])
        XCTAssertTrue(rig.tile.model.keepsLeadingGlyph)
    }

    /// A real change of the host's width during a drag (a fold, a split) cancels it, and releasing then sends nothing.
    func testARealWidthChangeOfTheHostDuringADragCancelsItAndSendsNothing() async throws {
        for width in Self.widths {
            let r = try await rig(width: width, revert: 30)
            defer { r.window.isHidden = true }
            r.window.layoutIfNeeded()
            await HostedPage.pump(passes: 5)
            let container = try XCTUnwrap(r.tile.superview)
            drag(r, [0.2, 0.5], end: .possible)
            XCTAssertTrue(r.controller.isDragging)
            var narrower = container.bounds
            narrower.size.width -= 40
            container.bounds = narrower
            container.layoutIfNeeded()
            XCTAssertFalse(r.controller.isDragging, "a changed width drops the drag (width \(width))")
            XCTAssertTrue(r.controller.lastCancelReason?.hasPrefix("width") == true, r.controller.lastCancelReason ?? "no reason")
            // The finger lifts: the controller has no drag left, so the release has no value to send.
            let lift = ScriptedSwipePan()
            lift.scriptedState = .ended
            r.controller.perform(NSSelectorFromString("panned:"), with: lift)
            await HostedPage.pump(passes: 5)
            XCTAssertEqual(r.caller.calls, [], "nothing is sent")
            HostedPage.hideTracked()
        }
    }

    /// A value-only change (same word) during a drag: the band holds, then follows.
    func testAValueOnlyChangeDuringADragHoldsTheBandUntilRelease() async throws {
        let r = try await rig(width: 393, revert: 30)
        defer { r.window.isHidden = true }
        r.window.layoutIfNeeded()
        await HostedPage.pump(passes: 5)
        drag(r, [0.2, 0.5], end: .possible)
        r.store.apply([EntityState(entityId: Self.blinds, state: "open", attributes: ["current_position": .number(20)])])
        await HostedPage.pump(passes: 8)
        XCTAssertTrue(r.controller.isDragging, r.controller.lastCancelReason ?? "")
        XCTAssertEqual(try XCTUnwrap(r.tile.model.progress), 0.4, accuracy: 0.001)
        drag(r, [0.5], end: .cancelled)
        let applied = await HostedPage.settle { abs((r.tile.model.progress ?? 0) - 0.2) < 0.001 }
        XCTAssertTrue(applied)
    }

    func testEnabledWhenSaysNoAndTheTileTakesNoDragNoStepAndSendsNothing() async throws {
        for width in Self.widths {
            let r = try await rig(width: width, enabledWhen: true, gateOn: false)
            defer { r.window.isHidden = true }
            XCTAssertFalse(r.controller.gestureRecognizerShouldBegin(ScriptedSwipePan()), "the rule says no: no drag (width \(width))")
            drag(r, [0.2, 0.7])
            body(r.tile)?.accessibilityIncrement()
            await HostedPage.pump(passes: 5)
            XCTAssertEqual(r.caller.calls, [], "nothing is sent")
            r.store.apply([EntityState(entityId: Self.gate, state: "on")])
            let enabled = await HostedPage.settle { r.tile.onAdjust != nil }
            XCTAssertTrue(enabled, "the rule says yes: the tile adjusts again, in place")
            XCTAssertTrue(r.controller.gestureRecognizerShouldBegin(ScriptedSwipePan()))
            HostedPage.hideTracked()
        }
    }

    func testAnUnavailableEntityTakesNoDrag() async throws {
        let r = try await rig(width: 393, state: "unavailable")
        defer { r.window.isHidden = true }
        XCTAssertFalse(r.controller.gestureRecognizerShouldBegin(ScriptedSwipePan()))
        drag(r, [0.2, 0.7])
        await HostedPage.pump(passes: 3)
        XCTAssertEqual(r.caller.calls, [])
    }

    /// A `band: true` swipe on a tile with no `filledWhen` moves the band under the finger but leaves the resting face (`isActive`, `family`, `subtitle`) untouched.
    func testABandSwipeWithoutFilledWhenLeavesRestingFaceAndSubtitleUntouchedDuringDrag() async throws {
        let r = try await rig(width: 393, band: true, position: 0, state: "closed")
        defer { r.window.isHidden = true }
        r.window.layoutIfNeeded()
        await HostedPage.pump(passes: 5)
        let restingActive = r.tile.face.content.isActive
        let restingFamily = r.tile.face.content.family
        let restingSubtitle = r.tile.face.content.subtitle
        XCTAssertFalse(restingActive, "closed blind starts inactive")
        XCTAssertNotEqual(restingFamily, .lights, "non-filledWhen tile does not start with lights fill")
        drag(r, [0.2, 0.7], end: .possible)
        XCTAssertTrue(r.controller.isDragging, r.controller.lastCancelReason ?? "drag should be active")
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0.7, accuracy: 0.001, "the band follows the finger")
        XCTAssertEqual(r.tile.face.content.isActive, restingActive, "isActive stays untouched without filledWhen")
        XCTAssertEqual(r.tile.face.content.family, restingFamily, "family fill stays untouched without filledWhen")
        XCTAssertEqual(r.tile.face.content.subtitle, restingSubtitle, "subtitle stays untouched without filledWhen")
        drag(r, [0.7], end: .cancelled)
        await HostedPage.pump(passes: 3)
    }

    // MARK: The drawn track

    /// The swipe maps across the drawn track, not the tile's full width: on a tile with a large trailing reserve (the chevron of its
    /// navigation action and the authored disc strip), the visual ends of the track are the range's ends — a finger at the track's
    /// right edge is the maximum, at its left edge the minimum, mid-track the middle — and the band's edge is the finger throughout.
    func testTheSwipeMapsAcrossTheDrawnTrackNotTheTilesFullWidth() async throws {
        let r = try await rig(width: 393, reserved: true)
        defer { r.window.isHidden = true }
        let bounds = r.tile.bounds
        let track = r.tile.face.drawnSwipeTrackRect
        let reserve = bounds.width - track.maxX
        XCTAssertGreaterThanOrEqual(reserve, 40, "the tile reserves a large trailing inset (chevron and the disc strip): \(reserve) pt of \(bounds.width)")
        // A finger at the visual right end of the track — where the band's full edge rests — is the range's maximum.
        dragX(r, [track.maxX], end: .possible)
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 1, accuracy: 0.001,
                       "the track's right end is 100 (width \(bounds.width), track \(track))")
        r.controller.cancel()
        // The track's left end is the minimum, and mid-track the middle: the map runs across the track's own span.
        dragX(r, [track.minX], end: .possible)
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0, accuracy: 0.001, "the track's left end is the minimum")
        r.controller.cancel()
        dragX(r, [track.midX], end: .possible)
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0.5, accuracy: 0.001, "mid-track is the range's middle")
        r.controller.cancel()
        // The release sends the snapped value under the finger: the track's right end releases the maximum.
        dragX(r, [track.maxX])
        let called = await HostedPage.settle { !r.caller.calls.isEmpty }
        XCTAssertTrue(called, "the release sends")
        XCTAssertEqual(sent(r.caller), [100], "the track's right end releases the maximum")
    }

    /// Right to left the same map mirrors across the same drawn track: the track's rect is mirrored (the reserve sits on the leading
    /// edge), the band grows from the track's right edge, and the minimum stays on the leading edge — the track's right end.
    func testRightToLeftMapsAcrossTheDrawnTrackWithTheMinimumOnTheLeadingEdge() async throws {
        let r = try await rig(width: 393, reserved: true)
        defer { r.window.isHidden = true }
        // Production RTL is the app's own direction, which every view resolves to directly; a forced direction on the tile alone does
        // not cascade to the face, so both carry it here (the face-view tests force the face the same way).
        r.tile.semanticContentAttribute = .forceRightToLeft
        r.tile.face.semanticContentAttribute = .forceRightToLeft
        let track = r.tile.face.drawnSwipeTrackRect
        let bounds = r.tile.bounds
        XCTAssertGreaterThanOrEqual(track.minX, 40, "the mirrored track keeps the reserve on the leading edge: \(track) of \(bounds.width)")
        // The minimum stays on the leading edge: the track's right end is the minimum, its left end (beside the chevron) the maximum.
        dragX(r, [track.maxX], end: .possible)
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0, accuracy: 0.001, "the track's right end is the minimum in RTL")
        r.controller.cancel()
        dragX(r, [track.minX], end: .possible)
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 1, accuracy: 0.001, "the track's left end is the maximum in RTL")
        r.controller.cancel()
        dragX(r, [track.midX], end: .possible)
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0.5, accuracy: 0.001, "mid-track is the range's middle in RTL")
        r.controller.cancel()
    }

    // MARK: Accessibility

    func testTheSpokenValueIsTheNumberThenTheStateWord() async throws {
        for width in Self.widths {
            let r = try await rig(width: width)
            defer { r.window.isHidden = true }
            let element = try XCTUnwrap(body(r.tile))
            XCTAssertEqual(r.tile.model.spokenValue, "40%, Open", "width \(width)")
            XCTAssertEqual(element.accessibilityValue, "40%, Open")
            XCTAssertTrue(element.accessibilityTraits.contains(.adjustable))
            XCTAssertEqual(element.accessibilityCustomActions?.map(\.name), ["Increase Position", "Decrease Position"])
            HostedPage.hideTracked()
        }
    }

    func testIncrementAndDecrementEachSendOneCallWithTheSteppedValue() async throws {
        for width in Self.widths {
            let r = try await rig(width: width, revert: 30)
            defer { r.window.isHidden = true }
            let element = try XCTUnwrap(body(r.tile))
            element.accessibilityIncrement()
            _ = await HostedPage.settle { r.caller.calls.count == 1 }
            XCTAssertEqual(sent(r.caller), [50], "one detent up (10) through the renderer (width \(width))")
            let action = try XCTUnwrap(element.accessibilityCustomActions?.last)
            _ = action.actionHandler?(action)
            _ = await HostedPage.settle { r.caller.calls.count == 2 }
            XCTAssertEqual(sent(r.caller), [50, 40], "the named action steps from the value the tile shows, not the stale live one")
            HostedPage.hideTracked()
        }
    }

    func testAnUnavailableOrDisabledTileHasNoAdjustableTraitNoHintAndNoActions() async throws {
        let off = try await rig(width: 393, enabledWhen: true, gateOn: false)
        defer { off.window.isHidden = true }
        let unavailable = try await rig(width: 393, state: "unavailable")
        defer { unavailable.window.isHidden = true }
        for r in [off, unavailable] {
            let element = body(r.tile)
            XCTAssertFalse((element?.accessibilityTraits ?? r.tile.accessibilityTraits).contains(.adjustable))
            XCTAssertNil(element?.accessibilityCustomActions)
            XCTAssertFalse((element?.accessibilityHint ?? "").contains("Swipe"))
            XCTAssertNil(r.tile.onAdjust)
            XCTAssertNil(r.tile.model.progress)
            XCTAssertNil(r.tile.face.drawnBandColor)
        }
        XCTAssertTrue(off.tile.model.isDisabled)
        XCTAssertFalse(off.tile.model.isUnavailable)
    }

    /// After a committing release the spoken value is the committed one at the first read and until the deadline.
    func testTheSpokenValueIsTheCommittedOneAfterAHeldReleaseUntilTheHoldEnds() async throws {
        for width in Self.widths {
            let r = try await rig(width: width, revert: 3)
            defer { r.window.isHidden = true }
            r.window.layoutIfNeeded()
            await HostedPage.pump(passes: 5)
            drag(r, [0.2, 0.5], end: .possible)
            r.store.apply([EntityState(entityId: Self.blinds, state: "closing", attributes: ["current_position": .number(20)])])
            await HostedPage.pump(passes: 8)
            drag(r, [0.5], end: .ended)
            let element = try XCTUnwrap(body(r.tile))
            let committed = await HostedPage.settle { (element.accessibilityValue ?? "").hasPrefix("50%") }
            XCTAssertTrue(committed, "the first read after the lift: \(element.accessibilityValue ?? "nil") (width \(width))")
            for _ in 0..<20 {
                XCTAssertFalse((element.accessibilityValue ?? "").hasPrefix("20%"), "the held value is never spoken before the deadline")
                try await Task.sleep(for: .milliseconds(80))
            }
            HostedPage.hideTracked()
        }
    }

    // MARK: The power transition across the boundary (`sh.continuous-commit@1` live + `zeroAction`)

    /// The operator's case: a finger down on a light's band, crossing the off/on boundary. The first move flushes `turn_on`, the call is on
    /// the wire while the finger is still down, and the house confirms mid-drag. The band must keep following the finger's samples through the
    /// whole transition — the forced configure the phase change draws (the in-progress look) must never pause the band at the finger.
    func testTheBandFollowsTheFingerAcrossTheOffToOnBoundaryWhileTheCallIsInFlight() async throws {
        let r = try await lightRig(width: 393, position: 0, state: "off", delay: .milliseconds(400))
        defer { r.window.isHidden = true }
        let track = r.tile.face.drawnSwipeTrackRect
        func x(_ fraction: CGFloat) -> CGFloat { track.minX + track.width * fraction }
        // The finger lands on the bottom (off) and starts up across the boundary.
        dragX(r, [x(0)], end: .possible)
        await HostedPage.pump(passes: 3)
        dragX(r, [x(0.5)], end: .possible)
        let started = await HostedPage.settle { !r.caller.calls.isEmpty }
        XCTAssertTrue(started, "the first move past the bottom flushes turn_on")
        XCTAssertEqual(r.caller.calls, ["light.turn_on"])
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0.5, accuracy: 0.001, "the band is at the finger as the call goes on the wire")
        // The finger keeps moving while the call is in flight: the band keeps following.
        dragX(r, [x(0.7)], end: .possible)
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0.7, accuracy: 0.001, "the band follows the finger while the call is in flight")
        // The call answers and the house confirms, both mid-drag.
        let answered = await HostedPage.settle { !r.caller.completed.isEmpty }
        XCTAssertTrue(answered, "the call answered")
        r.store.apply([EntityState(entityId: Self.lamp, state: "on", attributes: ["brightness": .number(70)])])
        await HostedPage.pump(passes: 5)
        XCTAssertTrue(r.controller.isDragging, "the finger is still down: \(r.controller.lastCancelReason ?? "")")
        // The finger moves on through the transition: the band keeps following, never pausing at the finger.
        dragX(r, [x(0.9)], end: .possible)
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0.9, accuracy: 0.001,
                       "the band follows the finger across the completed transition, not paused until it ends")
        let traced = levels(r.tile, from: 0)
        XCTAssertEqual(traced, [0, 0.5, 0.7, 0.9], "every finger sample drew the band, in order, with no pause and no flash")
        dragX(r, [x(0.9)], end: .ended)
        await HostedPage.pump(passes: 3)
    }

    /// The fail-first for the operator's symptom: the band's *level* already follows the finger across the boundary (the test above), so what
    /// freezes is the band's *look*. At the boundary the optimistic `on` lights the face, so the forced configure the phase change draws takes
    /// the 0.6 s `stateFade` cross-dissolve, which snapshots the whole tile and masks the band's per-sample frame updates until it completes —
    /// the "the track stops following the finger, then resumes" the operator sees. With the finger still down, that forced configure must apply
    /// immediately instead: no cross-fade is drawn mid-swipe, so the band's look never freezes. `MotionAudit` records each state-colour
    /// cross-fade, so "GlassTile" in the audit is the cross-dissolve that would mask the band.
    func testTheForcedConfigureAtTheOffToOnBoundaryDrawsNoCrossFadeThatFreezesTheBandWhileTheFingerIsDown() async throws {
        MotionAudit.reset()
        MotionAudit.enable()
        let r = try await lightRig(width: 393, position: 0, state: "off", delay: .milliseconds(400))
        defer { r.window.isHidden = true }
        XCTAssertFalse(MotionAudit.components.contains("GlassTile"), "baseline: the resting tile draws no state-colour cross-fade")
        let track = r.tile.face.drawnSwipeTrackRect
        func x(_ fraction: CGFloat) -> CGFloat { track.minX + track.width * fraction }
        // The finger lands on the bottom (off) and crosses the boundary up, flushing `turn_on` with the finger still down.
        dragX(r, [x(0)], end: .possible)
        await HostedPage.pump(passes: 3)
        dragX(r, [x(0.5)], end: .possible)
        let started = await HostedPage.settle { !r.caller.calls.isEmpty }
        XCTAssertTrue(started, "the first move past the bottom flushes turn_on")
        XCTAssertEqual(r.caller.calls, ["light.turn_on"])
        await HostedPage.pump(passes: 8)
        // The band is still at the finger as the boundary draws the in-progress look.
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level), 0.5, accuracy: 0.001, "the band is at the finger as the boundary is crossed")
        // The forced configure the boundary draws must not cross-fade the face while the finger is down: the cross-dissolve snapshots the tile
        // and freezes the band's look until it completes, which is the operator's "the track stops following" symptom.
        XCTAssertFalse(MotionAudit.components.contains("GlassTile"),
                       "crossing the boundary mid-swipe must not cross-fade the face: the 0.6 s cross-dissolve masks the band's per-sample updates")
        dragX(r, [x(0.5)], end: .ended)
        await HostedPage.pump(passes: 3)
    }

    /// The on -> off mirror of the fail-first above, and the second half of the operator's symptom. The zero action is the bottom of a
    /// drag, and it fires while the finger is still down when the hold dwells there past the live interval — the same mid-drag power
    /// transition, in the other direction. The optimistic `off` dims the face, so the forced configure the zero action draws takes the
    /// same cross-dissolve path; with the finger down it must apply at once, or the band's look freezes exactly as it does on the way up.
    /// The fix is one direction-agnostic check (`content.isSwiping`), so this proves the symmetry.
    func testTheForcedConfigureAtTheOnToOffBoundaryDrawsNoCrossFadeThatFreezesTheBandWhileTheFingerIsDown() async throws {
        MotionAudit.reset()
        MotionAudit.enable()
        let r = try await lightRig(width: 393, position: 50, state: "on", delay: .milliseconds(400))
        defer { r.window.isHidden = true }
        XCTAssertFalse(MotionAudit.components.contains("GlassTile"), "baseline: the resting tile draws no state-colour cross-fade")
        guard r.controller.gestureRecognizerShouldBegin(ScriptedSwipePan()) else { return XCTFail("the swipe never began") }
        let track = r.tile.face.drawnSwipeTrackRect
        func x(_ fraction: CGFloat) -> CGFloat { track.minX + track.width * fraction }
        let pan = ScriptedSwipePan()
        let selector = NSSelectorFromString("panned:")
        func sample(_ fraction: CGFloat) {
            pan.scriptedState = pan.scriptedState == .possible ? .began : .changed
            pan.point = CGPoint(x: x(fraction), y: 40)
            r.controller.perform(selector, with: pan)
        }
        // The finger lands mid-band (on) and drags down into the zero window, where the hold's dwell fires the zero action.
        sample(0.50)
        await HostedPage.pump(passes: 3)
        try await Task.sleep(for: .milliseconds(200))
        sample(0.02) // inside the zero window: the immediate flush sends turn_on@2 and the dwell clock starts
        await HostedPage.pump(passes: 3)
        try await Task.sleep(for: .milliseconds(700)) // past the live interval (500 ms): the dwell fires the zero action, finger never lifts
        let off = await HostedPage.settle { r.caller.calls.last == "light.turn_off" }
        XCTAssertTrue(off, "the hold at the bottom fires the zero action while the finger is still down: \(r.caller.calls)")
        XCTAssertTrue(r.controller.isDragging, "the finger is still down through the power transition: \(r.controller.lastCancelReason ?? "")")
        // The band is still at the finger, and the forced configure the zero action draws must not cross-fade the face mid-swipe.
        XCTAssertEqual(try XCTUnwrap(r.tile.face.content.level ?? -1), 0.02, accuracy: 0.05,
                       "the band is at the finger as the zero action draws the in-progress look")
        XCTAssertFalse(MotionAudit.components.contains("GlassTile"),
                       "crossing the boundary mid-swipe must not cross-fade the face: the 0.6 s cross-dissolve masks the band's per-sample updates")
        pan.scriptedState = .ended
        r.controller.perform(selector, with: pan)
        await HostedPage.pump(passes: 3)
    }
}
