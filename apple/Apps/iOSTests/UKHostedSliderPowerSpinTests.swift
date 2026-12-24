import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

// MARK: - The slider's power disc: the arc follows a pending power transition, not call activity

/// Hosted checks for the spec `slider-power-spin`: the state-styled power disc on a light tile with a brightness swipe (the
/// operator's `light-power` + `tpl-light-tile` shape) shows its in-flight phase **exactly while a power-state transition is
/// pending on the tile's entity** — never for a brightness-only commit.
///
/// The fixture mirrors the published operator document: a `state-tile` bound to a `light-power` style (power disc in both
/// states), a brightness swipe with the operator's live commit, a `zeroAction` `light.turn_off`, and optimistic declarations
/// on both swipe calls (`on` on the action, `off` on the zero action) — the intent the config step authors.
///
/// `HostedCaller.delay` keeps each call on the wire for a fixed window, so a test can observe what an in-flight call draws
/// (the old busy-keyed disc spun for that whole window; the pending-keyed disc does not).
@MainActor
final class UKHostedSliderPowerSpinTests: XCTestCase {
    private static let light = "light.demo_slider"
    private static let source = "src-slider"
    private static let tileID = "slider-tile"
    /// The operator's live-commit settings, from the published `tpl-light-tile`.
    private static let capabilities = ["sh.tile-swipe@1", "sh.state-style@1", "sh.call-service@1", "sh.operands@1",
                                       "sh.continuous-commit@1", "sh.tile-layout-options@2", "sh.tile-swipe-options@2"]

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    // MARK: Fixture

    /// The operator's `light-power` style (verbatim in shape from the published studio document), with the optional `request`
    /// block the config step adds: `pendingStates` names the state a power service shows while it is on its way.
    private static func styleJSON(request: Bool) -> String {
        let requestBlock = request ? ",\"request\":{\"lockoutSeconds\":0,\"ackTimeoutSeconds\":10,\"settleTimeoutSeconds\":45,\"errorHoldSeconds\":4,\"onTimeout\":\"error\",\"pendingStates\":{\"turn_on\":\"on\",\"turn_off\":\"off\"}}" : ""
        return """
        {"id":"light-power","name":"Light Power","domain":"light","actionId":"power",
         "rules":[
          {"states":["on"],"class":"resting","active":true,"text":"On",
           "action":{"verb":"Turn Off","icon":"power","service":"turn_off"}},
          {"states":["off"],"class":"resting","active":false,"text":"Off",
           "action":{"verb":"Turn On","icon":"power","service":"turn_on"}},
          {"states":["unavailable","unknown"],"class":"unknown","active":false,"text":"Unavailable","icon":"lightbulb.slash"}],
         "fallback":{"class":"unknown","active":false,"text":"Unavailable","icon":"lightbulb.slash"}\(requestBlock)}
        """
    }

    /// The operator-shaped light tile: leading power disc from the style, brightness swipe 0 to 255 with the operator's live
    /// commit, `turn_on` + `brightness_pct` + `transition 0.6` on the action, `turn_off` on the zero action, and the optimistic
    /// declarations on both (the same entity the calls target).
    private static func tileJSON() -> String {
        """
        {"id":"\(Self.tileID)","title":"Study Lights","type":"state-tile","layout":{"span":1},
         "icon":{"type":"sf-symbol","name":"lightbulb","rendering":"canonical","unavailable":"fallback"},
         "binding":{"entityId":"\(Self.light)","styleId":"light-power"},
         "props":{"glyphPlacement":"leading",
          "swipe":{"axis":"horizontal","range":{"min":0,"max":100,"step":1},
           "commit":{"mode":"live","intervalMs":500,"minDelta":5},
           "value":{"type":"read","from":{"type":"source","sourceId":"\(Self.source)","path":["attributes","brightness"]},"as":"number","missing":"unavailable"},
           "action":{"type":"call-service","domain":"light","service":"turn_on",
            "target":{"entity_id":{"type":"literal","value":"\(Self.light)"}},
            "data":{"type":"object","fields":{"brightness_pct":{"type":"control"},"transition":{"type":"literal","value":0.6}}},
            "optimistic":[{"sourceId":"\(Self.source)","value":"on","revertAfterSeconds":4,"failsOnTimeout":false}]},
           "zeroAction":{"type":"call-service","domain":"light","service":"turn_off",
            "target":{"entity_id":{"type":"literal","value":"\(Self.light)"}},
            "optimistic":[{"sourceId":"\(Self.source)","value":"off","revertAfterSeconds":4,"failsOnTimeout":false}]},
           "label":"brightness","format":"{value}%"}}}
        """
    }

    @MainActor
    private struct Rig {
        let host: UKServerUIRenderer
        let store: EntityStore
        let window: UIWindow
        let caller: HostedCaller
        let tile: UKGlassTileView
        let controller: UKTileSwipeController
        /// The tile's one action disc (the power disc in the fixture).
        var disc: TileActionItem? { tile.model.actions.first }
    }

    /// The tile on the fixture page. `state` and `brightness` (0-100, the tile's range) are the live house facts; `callDelay` keeps the
    /// caller's answers in flight for a fixed window; `request` adds the style's `request` block.
    private func rig(state: String = "on", brightness: Double = 50, callDelay: Duration? = nil, request: Bool = false) async throws -> Rig {
        var root = try ServerUIRendererFixture.json()
        func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        let components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components",
                                                    to: .array(components + [json(Self.tileJSON())]))
        let sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources",
                                                    to: .array(sources + [json("{\"id\":\"\(Self.source)\",\"kind\":\"ha-entity\",\"entityId\":{\"type\":\"literal\",\"value\":\"\(Self.light)\"}}")]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/stateStyles",
                                                    to: .object(["type": .string("state-styles@1"), "styles": .array([json(Self.styleJSON(request: request))])]))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities + Self.capabilities
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(Array(Set(capabilities)).sorted().map(JSONValue.string)))
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off"),
                          EntityState(entityId: Self.light, state: state, attributes: ["brightness": .number(brightness), "supported_color_modes": .array([.string("brightness")])])])
        let caller = HostedCaller()
        caller.delay = callDelay
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root),
                                          context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop())
        host.stateStylesEnabled = true
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 393, height: 900)))
        let page = try ServerUIRendererFixture.root(host)
        let landed = await HostedPage.settle { page.nodes[Self.tileID]?.view is UKGlassTileView }
        XCTAssertTrue(landed, "the tile is drawn")
        let tile = try XCTUnwrap(page.nodes[Self.tileID]?.view as? UKGlassTileView)
        await HostedPage.pump(passes: 3)
        return Rig(host: host, store: store, window: window, caller: caller, tile: tile, controller: try XCTUnwrap(tile.swipe))
    }

    /// Plays a touch as UIKit would (the swipe tests' script: a recogniser refused at `gestureRecognizerShouldBegin` never reaches `panned`).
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

    /// Plays a touch the way UIKit delivers a real one: a sample per run-loop turn, the finger down between them. An observation
    /// scheduled mid-drag runs while the finger is still down (the tile's drag holds its model), which a single-turn ``drag``
    /// never reproduces — the difference between a commit that declares a power state mid-drag and one that lands on release.
    private func dragAcrossTurns(_ rig: Rig, _ fractions: [Double]) async {
        guard rig.controller.gestureRecognizerShouldBegin(ScriptedSwipePan()) else { return }
        let pan = ScriptedSwipePan()
        let selector = NSSelectorFromString("panned:")
        for (index, fraction) in fractions.enumerated() {
            pan.scriptedState = index == 0 ? .began : .changed
            pan.point = CGPoint(x: rig.tile.bounds.width * fraction, y: 40)
            rig.controller.perform(selector, with: pan)
            await HostedPage.pump(passes: 3)
        }
        pan.scriptedState = .ended
        rig.controller.perform(selector, with: pan)
    }

    // MARK: C — a stay-on drag never spins the disc

    /// The spec's discriminator (scenario C): the light is on and the finger moves the brightness without ever reaching zero, so
    /// the live `turn_on` commits declare `on` — the live state. The no-op rule leaves nothing pending, so the disc must not
    /// spin while the call is on the wire (the old busy-keyed disc did).
    func testASwipeCommitThatChangesNoPowerStateNeverSpinsTheDisc() async throws {
        let r = try await rig(state: "on", brightness: 128, callDelay: .seconds(2))
        defer { r.window.isHidden = true }
        XCTAssertEqual(try XCTUnwrap(r.disc?.phase), .ready, "resting")
        // 50% -> 55%: one live `light.turn_on` commit, still on the wire for the caller's 2 s window.
        drag(r, [0.50, 0.55])
        let called = await HostedPage.settle { r.caller.calls == ["light.turn_on"] }
        XCTAssertTrue(called, "the live commit sent the brightness call")
        await HostedPage.pump(passes: 3)
        XCTAssertEqual(r.disc?.phase, .ready, "an in-flight brightness commit with no pending power state does not spin the disc")
        // And it never spins before or after, while the answer is in flight.
        for _ in 0..<25 {
            XCTAssertEqual(r.disc?.phase, .ready, "no spin anywhere in the call's window")
            try await Task.sleep(for: .milliseconds(80))
        }
        HostedPage.hideTracked()
    }

    // MARK: A — a drag to zero spins the disc until the house confirms

    /// Scenario A: the light is on; the finger drags to zero. The release commits the `zeroAction` `light.turn_off`, whose
    /// declaration shows `off` — a pending power transition — so the disc spins until Home Assistant's own `off` confirms it,
    /// and the face ends power-ON ("Turn On").
    func testADragToZeroSpinsTheDiscUntilTheHouseConfirms() async throws {
        let r = try await rig(state: "on", brightness: 128, callDelay: .seconds(2))
        defer { r.window.isHidden = true }
        // 50% -> 0: the live commit sends `turn_on` first (a no-op declaration), the release sends the `zeroAction`.
        drag(r, [0.50, 0.20, 0.00])
        let both = await HostedPage.settle { r.caller.calls == ["light.turn_on", "light.turn_off"] }
        XCTAssertTrue(both, "the release at zero sends the zero action after the live commit: \(r.caller.calls)")
        // Both answers are back but the house has not confirmed: the pending `off` keeps the disc spinning.
        let answered = await HostedPage.settle { r.caller.completed == ["light.turn_on", "light.turn_off"] }
        XCTAssertTrue(answered, "both calls answered")
        await HostedPage.pump(passes: 3)
        XCTAssertEqual(r.disc?.phase, .inFlight, "the pending power transition holds the arc after the calls answered")
        // Home Assistant confirms the `off`: the pending clears and the face ends power-ON.
        r.store.apply([EntityState(entityId: Self.light, state: "off", attributes: ["brightness": .number(0), "supported_color_modes": .array([.string("brightness")])])])
        let settled = await HostedPage.settle { r.disc?.phase == .ready }
        XCTAssertTrue(settled, "the confirmation ends the spin")
        XCTAssertEqual(r.disc?.verb, "Turn On", "the face ends power-ON")
        HostedPage.hideTracked()
    }

    // MARK: A′ — a drag up from zero (off→on) spins the disc while the house confirms

    /// Scenario A's mirror, and the operator's real complaint: the light is off; the finger drags up from zero across turns (as
    /// UIKit delivers a real touch). The first live commit sends `turn_on` **mid-drag**, declaring `on` — a pending power
    /// transition. The disc must carry the arc from that first commit, through the release, until the house confirms: the drag
    /// holds its model (C8) and the release drops the held `configure`, but the arc is the pending's, not the frame's — and the
    /// house's own `on` confirmation (which clears the pending) lands before the service call answers, so a rebuild that waited
    /// for the next change would never draw the arc. The face ends power-OFF ("Turn Off").
    func testADragUpFromZeroSpinsTheDiscWhileTheHouseConfirms() async throws {
        let r = try await rig(state: "off", brightness: 0, callDelay: .seconds(2))
        defer { r.window.isHidden = true }
        XCTAssertEqual(try XCTUnwrap(r.disc?.verb), "Turn On", "resting, off")
        // 0% -> 50%: the drag commits `light.turn_on` on the way up (the release queues the final brightness commit behind it).
        await dragAcrossTurns(r, [0.00, 0.30, 0.50])
        let sent = await HostedPage.settle { r.caller.calls == ["light.turn_on"] }
        XCTAssertTrue(sent, "the drag from zero sent the turn_on action: \(r.caller.calls)")
        // The call is on the wire and the house has not confirmed: the disc must already carry the arc — the pending drew it
        // when it was declared, mid-drag, not at the next rebuild the release would drop.
        XCTAssertEqual(r.disc?.phase, .inFlight, "the pending power transition spins the disc from the first commit, before the house confirms")
        // The house confirms the `on` while the calls are still on the wire (the real house's race): the pending clears on the
        // confirmation, the spin ends, and the face ends power-OFF ("Turn Off").
        r.store.apply([EntityState(entityId: Self.light, state: "on", attributes: ["brightness": .number(128), "supported_color_modes": .array([.string("brightness")])])])
        let settled = await HostedPage.settle { r.disc?.phase == .ready }
        XCTAssertTrue(settled, "the confirmation ends the spin")
        XCTAssertEqual(r.disc?.verb, "Turn Off", "the face ends power-OFF")
        HostedPage.hideTracked()
    }

    // MARK: Tap — the style's `request.pendingStates`

    /// The tap contract: the style declares `pendingStates`, so a tap on the power disc shows the opposite power state as soon
    /// as the call is on its way and spins the disc until the house confirms it.
    func testATapWithPendingStatesSpinsTheDiscUntilTheHouseConfirms() async throws {
        let r = try await rig(state: "off", brightness: 0, callDelay: .seconds(2), request: true)
        defer { r.window.isHidden = true }
        XCTAssertEqual(try XCTUnwrap(r.disc?.verb), "Turn On", "resting, off")
        r.tile.onPerform?(try XCTUnwrap(r.disc?.id))
        let sent = await HostedPage.settle { r.caller.calls == ["light.turn_on"] }
        XCTAssertTrue(sent, "the tap runs the state's service")
        await HostedPage.pump(passes: 3)
        XCTAssertEqual(r.disc?.phase, .inFlight, "the declared pending state spins the disc")
        // The house confirms the `on`: the spin ends and the face ends power-OFF.
        r.store.apply([EntityState(entityId: Self.light, state: "on", attributes: ["brightness": .number(50), "supported_color_modes": .array([.string("brightness")])])])
        let settled = await HostedPage.settle { r.disc?.phase == .ready }
        XCTAssertTrue(settled, "the confirmation ends the spin")
        XCTAssertEqual(r.disc?.verb, "Turn Off", "the face ends power-OFF")
        HostedPage.hideTracked()
    }

    // MARK: D — the pending keying itself

    /// `isPending` is the disc's key: entity-scoped and matched to the node and its sub-sites. A pending on another entity at
    /// the tile's site, or on the tile's entity at another node, does not count.
    func testAPendingOnAnotherEntityOrNodeDoesNotSpinTheDisc() async throws {
        let r = try await rig(state: "off", brightness: 0, callDelay: .seconds(2), request: true)
        defer { r.window.isHidden = true }
        let runner = r.host.callRunner
        func value(_ state: String) -> ServerUICallService.Optimistic {
            ServerUICallService.Optimistic(sourceId: Self.source, value: state, revertAfterSeconds: 4, failsOnTimeout: false)
        }
        let call = ServerUICallService(domain: "light", service: "turn_on",
                                       target: ["entity_id": .literal(.string(Self.light))])
        let resolved = try XCTUnwrap(call.resolve(r.host.reader()))
        // A pending on another entity at the tile's own site: the tile's disc stays quiet.
        _ = runner.run(site: Self.tileID, call: call, resolved: resolved, entities: [(entityID: "light.demo_other", value: value("on"))])
        let first = await HostedPage.settle { r.caller.completed == ["light.turn_on"] }
        XCTAssertTrue(first, "the other-entity call answered")
        XCTAssertEqual(runner.isPending(entityID: Self.light, node: Self.tileID), false,
                       "a pending on another entity at the tile's site does not spin its disc")
        // A pending on the tile's own entity counts at the site and at the site's sub-slot, never at another node.
        _ = runner.run(site: Self.tileID + "#slot", call: call, resolved: resolved, entities: [(entityID: Self.light, value: value("on"))])
        let second = await HostedPage.settle { r.caller.completed == ["light.turn_on", "light.turn_on"] }
        XCTAssertTrue(second, "the sub-site call answered")
        XCTAssertTrue(runner.isPending(entityID: Self.light, node: Self.tileID), "a pending on the tile's entity counts at the site")
        XCTAssertTrue(runner.isPending(entityID: Self.light, node: Self.tileID + "#slot"), "…and at the sub-site itself")
        XCTAssertFalse(runner.isPending(entityID: Self.light, node: "another-tile"), "never at another node")
        // The house confirms the `on`: both pendings clear.
        r.store.apply([EntityState(entityId: Self.light, state: "on", attributes: ["brightness": .number(50), "supported_color_modes": .array([.string("brightness")])])])
        let cleared = await HostedPage.settle { runner.isPending(entityID: Self.light, node: Self.tileID) == false }
        XCTAssertTrue(cleared, "the confirmation clears the pending")
        HostedPage.hideTracked()
    }
}
