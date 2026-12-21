import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedContinuousFollowTests: XCTestCase {
    private final class Lane {
        var value: Double?
        var holding = false
        var available = true
        var dragging = false
        var inputs: [ContinuousFollowSession.Input] = []
        var previews: [Double?] = []
        init(_ value: Double?) { self.value = value }
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private func lane(_ box: Lane, follow: ServerUIFollowPolicy? = nil) -> UKContinuousLane {
        .init(range: .init(min: 0, max: 100, step: 1), follow: follow,
              displayed: { box.value }, isHolding: { box.holding }, participates: { box.available && box.value != nil },
              isDragging: { box.dragging }, feed: { input, _ in
                  box.inputs.append(input)
                  switch input {
                  case .move(let value), .release(let value), .step(_, let value): box.value = value
                  default: break
                  }
              }, setFollowPreview: { box.previews.append($0) })
    }

    private func policy(_ mode: ServerUIFollowMode = .scale, _ display: ServerUIFollowDisplay = .mean,
                        _ targets: [String] = ["a", "b", "c"]) -> ServerUIFollowPolicy {
        .init(mode: mode, display: display, targets: targets)
    }

    private func fixture(_ mode: ServerUIFollowMode = .scale, _ display: ServerUIFollowDisplay = .mean,
                         liveCalls: Bool = false) throws -> (UKServerUIRenderer, UKServerUIPage, UIWindow, HostedCaller) {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/continuous-follow-valid-scale-mean.json")))
        let page = try XCTUnwrap(json["document"]?["pages"]?.array?[2])
        var components = try XCTUnwrap(page["components"]?.array)
        let sliderNode: JSONValue = .object([
            "id": .string("slider"), "title": .string("Slider"), "type": .string("bound-control"),
            "layout": .object(["span": .number(1)]),
            "props": .object([
                "kind": .string("slider"),
                "range": .object(["min": .number(0), "max": .number(100), "step": .number(1)]),
                "value": .object(["type": .string("literal"), "value": .number(50)]),
                "unavailableText": .string("Unavailable")
            ]),
            "action": .object([
                "type": .string("call-service"), "domain": .string("switch"), "service": .string("turn_on"),
                "data": .object(["type": .string("object"), "fields": .object(["value": .object(["type": .string("control")])])])
            ])
        ])
        components.append(sliderNode)
        let rootNodes = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"])
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: rootNodes)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/props/swipe/follow/targets", to: .array([.string("child"), .string("slider")]))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/props/swipe/follow/mode", to: .string(mode.rawValue))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/props/swipe/follow/display", to: .string(display.rawValue))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/props/swipe/action/domain", to: .string("cover"))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/props/swipe/action/service", to: .string("set_cover_position"))
        if liveCalls {
            let liveCommit: JSONValue = .object(["mode": .string("live"), "intervalMs": .number(300), "minDelta": .number(5)])
            for (index, target) in ["parent", "a"].enumerated() {
                let path = "/document/pages/0/components/\(index)/props/swipe"
                json = try ServerUIRendererFixture.changing(json, path: path + "/commit", to: liveCommit)
                json = try ServerUIRendererFixture.changing(json, path: path + "/action", to: .object([
                    "type": .string("call-service"), "domain": .string("light"), "service": .string("turn_on"),
                    "target": .object(["entity_id": .object(["type": .string("literal"), "value": .string("light.demo_follow_\(target)")])]),
                    "data": .object(["type": .string("object"), "fields": .object(["brightness_pct": .object(["type": .string("control")])])])
                ]))
            }
            let slider = "/document/pages/0/components/2"
            json = try ServerUIRendererFixture.changing(json, path: slider + "/props/commit", to: liveCommit)
            json = try ServerUIRendererFixture.changing(json, path: slider + "/action", to: .object([
                "type": .string("call-service"), "domain": .string("light"), "service": .string("turn_on"),
                "target": .object(["entity_id": .object(["type": .string("literal"), "value": .string("light.demo_follow_b")])]),
                "data": .object(["type": .string("object"), "fields": .object(["brightness_pct": .object(["type": .string("control")])])])
            ]))
        }
        var capabilities = (json["capabilities"]?.array ?? []).compactMap(\.string)
        for cap in ["sh.bound-control@1", "sh.continuous-commit@1"] where !capabilities.contains(cap) {
            capabilities.append(cap)
        }
        capabilities.sort()
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(capabilities.map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(json)
        let store = EntityStore()
        store.replaceAll([
            EntityState(entityId: "switch.demo_parent", state: "on"),
            EntityState(entityId: "switch.demo_child", state: "on")
        ])
        let caller = HostedCaller()
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: caller),
                                          backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 393, height: 852)))
        HostedPage.wait(0.2)
        return (host, try ServerUIRendererFixture.root(host), window, caller)
    }

    @discardableResult
    private func pan(_ controller: UKTileSwipeController, _ tile: UIView, _ fractions: [Double], end: UIGestureRecognizer.State = .ended) -> ScriptedSwipePan {
        let pan = ScriptedSwipePan()
        for (index, fraction) in fractions.enumerated() {
            pan.scriptedState = index == 0 ? .began : .changed
            pan.point = CGPoint(x: tile.bounds.width * fraction, y: 40)
            controller.perform(NSSelectorFromString("panned:"), with: pan)
        }
        pan.scriptedState = end
        controller.perform(NSSelectorFromString("panned:"), with: pan)
        return pan
    }

    func testScaleSnapNoneAndAggregates() {
        let links = UKServerUIContinuousLinks()
        let parent = Lane(50), a = Lane(25), b = Lane(50), c = Lane(75)
        links.register(id: "parent", participant: lane(parent, follow: policy()))
        links.register(id: "a", participant: lane(a)); links.register(id: "b", participant: lane(b)); links.register(id: "c", participant: lane(c))
        XCTAssertEqual(links.aggregate(for: "parent", own: 99), 50)
        XCTAssertTrue(links.begin(parentId: "parent", startValue: 50, now: 0))
        links.move(parentId: "parent", value: 75, now: 1)
        XCTAssertEqual(a.previews.last ?? nil, 63); XCTAssertEqual(b.previews.last ?? nil, 75); XCTAssertEqual(c.previews.last ?? nil, 88)
        XCTAssertEqual(links.aggregate(for: "parent", own: 99), 75)
        links.release(parentId: "parent", value: 75, now: 2)
        XCTAssertEqual(a.previews.last ?? nil, nil)
        links.register(id: "parent", participant: lane(parent, follow: policy(.snap, .max)))
        XCTAssertEqual(links.aggregate(for: "parent", own: 99), 88)
        XCTAssertTrue(links.begin(parentId: "parent", startValue: 75, now: 3))
        links.move(parentId: "parent", value: 50, now: 4)
        XCTAssertEqual(a.value, 50); XCTAssertEqual(b.value, 50); XCTAssertEqual(c.value, 50)
        links.cancel(parentId: "parent", now: 5)
        links.register(id: "parent", participant: lane(parent, follow: policy(.none, .own)))
        XCTAssertFalse(links.begin(parentId: "parent", startValue: 50, now: 6))
        XCTAssertEqual(links.aggregate(for: "parent", own: 41), 41)
        links.release(parentId: "parent", value: 50, now: 7)
    }

    func testMidDragDetachCancelTokenAndSingleActiveDrag() {
        let links = UKServerUIContinuousLinks(), parent = Lane(50), child = Lane(25)
        let token = links.register(id: "child", participant: lane(child))
        links.register(id: "parent", participant: lane(parent, follow: policy(.scale, .mean, ["child"])))
        XCTAssertTrue(links.begin(parentId: "parent", startValue: 50, now: 0))
        XCTAssertFalse(links.begin(parentId: "child", startValue: 25, now: 1))
        child.available = false
        links.move(parentId: "parent", value: 75, now: 2)
        XCTAssertEqual(child.inputs.last, .cancel)
        XCTAssertEqual(child.previews.last ?? nil, nil)
        links.release(parentId: "parent", value: 75, now: 3)
        links.register(id: "child", participant: lane(child))
        links.unregister(id: "child", token: token)
        child.available = true
        XCTAssertTrue(links.begin(parentId: "parent", startValue: 50, now: 4))
        links.cancel(parentId: "parent", now: 5)
        XCTAssertEqual(child.inputs.last, .cancel)

        // Parent unregistration mid-drag cancels active child lanes and clears previews.
        let parentToken = links.register(id: "parent", participant: lane(parent, follow: policy(.scale, .mean, ["child"])))
        child.inputs.removeAll(); child.previews.removeAll()
        XCTAssertTrue(links.begin(parentId: "parent", startValue: 50, now: 6))
        links.unregister(id: "parent", token: parentToken)
        XCTAssertEqual(child.inputs, [.begin(25), .cancel])
        XCTAssertEqual(child.previews.last ?? 99, nil)

        // Step bursts prune children disabled between steps.
        let stepA = Lane(25), stepB = Lane(75)
        links.register(id: "stepParent", participant: lane(parent, follow: policy(.scale, .mean, ["stepA", "stepB"])))
        links.register(id: "stepA", participant: lane(stepA))
        links.register(id: "stepB", participant: lane(stepB))
        XCTAssertTrue(links.step(parentId: "stepParent", value: 60, now: 10))
        stepA.available = false
        XCTAssertTrue(links.step(parentId: "stepParent", value: 75, now: 11))
        XCTAssertEqual(stepA.inputs, [.step(from: 25, value: 40), .cancel])
        XCTAssertEqual(stepB.inputs.count, 2)
    }

    func testParentHoldTracksChildHoldAndObservationRevision() {
        let links = UKServerUIContinuousLinks(), parent = Lane(50), child = Lane(25)
        links.register(id: "parent", participant: lane(parent, follow: policy(.none, .mean, ["child"])))
        links.register(id: "child", participant: lane(child))
        child.holding = true; links.noteChildChanged(id: "child")
        XCTAssertFalse(links.hasActiveHold(for: "parent"), "mode: none must never report an active follow hold")

        child.holding = false
        links.register(id: "parent", participant: lane(parent, follow: policy(.scale, .mean, ["child"])))
        var revisions = 0
        let observation = UKObservation(track: { _ = links.hasActiveHold(for: "parent") }, apply: { revisions += 1 })
        XCTAssertFalse(links.hasActiveHold(for: "parent"))
        child.holding = true; links.noteChildChanged(id: "child")
        XCTAssertTrue(links.hasActiveHold(for: "parent"))
        child.available = false; links.noteChildChanged(id: "child")
        XCTAssertFalse(links.hasActiveHold(for: "parent"))
        child.available = true; child.holding = false; links.noteChildChanged(id: "child")
        XCTAssertFalse(links.hasActiveHold(for: "parent"))
        withExtendedLifetime(observation) {}
    }

    func testUnavailableTileAndVisibilityChangesRefreshParticipation() throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/continuous-follow-valid-scale-mean.json")))
        let page = try XCTUnwrap(json["document"]?["pages"]?.array?[2])
        var components = try XCTUnwrap(page["components"]?.array)
        let sliderNode: JSONValue = .object([
            "id": .string("slider"), "title": .string("Slider"), "type": .string("bound-control"),
            "layout": .object(["span": .number(1)]),
            "props": .object([
                "kind": .string("slider"),
                "range": .object(["min": .number(0), "max": .number(100), "step": .number(1)]),
                "value": .object(["type": .string("literal"), "value": .number(80)]),
                "unavailableText": .string("Unavailable")
            ]),
            "action": .object([
                "type": .string("call-service"), "domain": .string("switch"), "service": .string("turn_on"),
                "data": .object(["type": .string("object"), "fields": .object(["value": .object(["type": .string("control")])])])
            ])
        ])
        components.append(sliderNode)
        let rootNodes = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"])
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: rootNodes)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/1/visibleWhen", to: .object([
            "type": .string("state"), "sourceId": .string("src_vis"), "path": .array([.string("state")]), "in": .array([.string("on")])
        ]))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/props/swipe/follow/targets", to: .array([.string("child"), .string("slider")]))
        var sources = json["document"]?["dataSources"]?.array ?? []
        sources.append(.object(["id": .string("src_vis"), "kind": .string("ha-entity"), "entityId": .object(["type": .string("literal"), "value": .string("input_boolean.demo_vis")])]))
        json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources))
        var capabilities = (json["capabilities"]?.array ?? []).compactMap(\.string)
        for cap in ["sh.bound-control@1", "sh.continuous-commit@1", "sh.visible-when@1"] where !capabilities.contains(cap) {
            capabilities.append(cap)
        }
        capabilities.sort()
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(capabilities.map(JSONValue.string)))

        let publication = try ServerUIRendererFixture.publication(json)
        let store = EntityStore()
        store.replaceAll([
            EntityState(entityId: "switch.demo_parent", state: "on"),
            EntityState(entityId: "switch.demo_child", state: "on"),
            EntityState(entityId: "input_boolean.demo_vis", state: "on")
        ])
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: HostedCaller()),
                                          backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 393, height: 852)))
        defer { window.isHidden = true }
        HostedPage.wait(0.2)
        let rootPage = try ServerUIRendererFixture.root(host)
        let parent = try XCTUnwrap(rootPage.nodes["parent"]?.view as? UKGlassTileView)
        // child=50, slider=80 -> mean=65%
        XCTAssertEqual(parent.face.content.subtitle, "65%")

        // Marking child unavailable excludes it from participation even though swipe.value is literal 50 -> aggregate becomes slider 80%.
        store.replaceAll([
            EntityState(entityId: "switch.demo_parent", state: "on"),
            EntityState(entityId: "switch.demo_child", state: "unavailable"),
            EntityState(entityId: "input_boolean.demo_vis", state: "on")
        ])
        HostedPage.wait(0.15)
        XCTAssertEqual(parent.face.content.subtitle, "80%")

        // Restoring child brings mean back to 65%; hiding via visibleWhen immediately refreshes aggregate to 80%.
        store.replaceAll([
            EntityState(entityId: "switch.demo_parent", state: "on"),
            EntityState(entityId: "switch.demo_child", state: "on"),
            EntityState(entityId: "input_boolean.demo_vis", state: "on")
        ])
        HostedPage.wait(0.15)
        XCTAssertEqual(parent.face.content.subtitle, "65%")

        store.replaceAll([
            EntityState(entityId: "switch.demo_parent", state: "on"),
            EntityState(entityId: "switch.demo_child", state: "on"),
            EntityState(entityId: "input_boolean.demo_vis", state: "off")
        ])
        HostedPage.wait(0.15)
        XCTAssertEqual(parent.face.content.subtitle, "80%")

        // Re-showing child via visibleWhen immediately refreshes aggregate back to 65%.
        store.replaceAll([
            EntityState(entityId: "switch.demo_parent", state: "on"),
            EntityState(entityId: "switch.demo_child", state: "on"),
            EntityState(entityId: "input_boolean.demo_vis", state: "on")
        ])
        HostedPage.wait(0.15)
        XCTAssertEqual(parent.face.content.subtitle, "65%")
    }

    func testStepFollowedByDragCancelsStaleStepTimer() {
        let links = UKServerUIContinuousLinks(), parent = Lane(50), child = Lane(25)
        links.register(id: "parent", participant: lane(parent, follow: policy(.scale, .mean, ["child"])))
        links.register(id: "child", participant: lane(child))
        XCTAssertTrue(links.step(parentId: "parent", value: 60, now: 10))
        XCTAssertTrue(links.begin(parentId: "parent", startValue: 60, now: 50))
        // Wait past STEP_QUIET_MS (400 ms) so an uncancelled step timer would have deleted the drag session.
        HostedPage.wait(0.55)
        links.move(parentId: "parent", value: 80, now: 600)
        links.release(parentId: "parent", value: 80, now: 650)
        XCTAssertEqual(child.inputs.count, 4)
        if case .release = child.inputs.last {} else { XCTFail("Expected child to receive release after drag surviving step timer") }
    }

    func testStepOnOtherControlIsBlockedWhileDragIsActive() throws {
        let (_, page, window, caller) = try fixture()
        defer { window.isHidden = true }
        let child = try XCTUnwrap(page.nodes["child"]?.view as? UKGlassTileView)
        let slider = try XCTUnwrap((page.nodes["slider"]?.view as? UKServerUILocalControl)?.drawnControl as? UKValueSliderRow)
        // Start a drag on parent; VoiceOver/keyboard steps on child tile or slider must dispatch nothing while parent is dragging.
        XCTAssertTrue(page.continuousLinks.begin(parentId: "parent", startValue: 50, now: 10))
        child.onAdjust?(true)
        slider.onStep?(90)
        HostedPage.wait(0.1)
        XCTAssertTrue(caller.calls.isEmpty, "Steps on non-dragging controls must be blocked while another drag is active")
        page.continuousLinks.cancel(parentId: "parent", now: 100)
    }

    func testOffGridChildLiveValueAggregatesWithoutPrematureStepSnapping() throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/continuous-follow-valid-scale-mean.json")))
        let page = try XCTUnwrap(json["document"]?["pages"]?.array?[2])
        let components = try XCTUnwrap(page["components"]?.array)
        let rootNodes = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"])
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: rootNodes)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/1/props/swipe/range/step", to: .number(5))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/1/props/swipe/value", to: .object(["type": .string("literal"), "value": .number(23)]))
        let publication = try ServerUIRendererFixture.publication(json)
        let store = EntityStore()
        store.replaceAll([
            EntityState(entityId: "switch.demo_parent", state: "on"),
            EntityState(entityId: "switch.demo_child", state: "on")
        ])
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: HostedCaller()),
                                          backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 393, height: 852)))
        defer { window.isHidden = true }
        HostedPage.wait(0.2)
        let rootPage = try ServerUIRendererFixture.root(host)
        let parent = try XCTUnwrap(rootPage.nodes["parent"]?.view as? UKGlassTileView)
        XCTAssertEqual(parent.face.content.subtitle, "23%")
    }

    func testTileAndSliderInteropAndNoFlicker() throws {
        let (_, page, window, caller) = try fixture()
        defer { window.isHidden = true }
        let parent = try XCTUnwrap(page.nodes["parent"]?.view as? UKGlassTileView)
        let child = try XCTUnwrap(page.nodes["child"]?.view as? UKGlassTileView)
        let slider = try XCTUnwrap(page.nodes["slider"]?.view as? UKServerUILocalControl)
        let controller = try XCTUnwrap(parent.swipe)
        let gesture = pan(controller, parent, [0.5, 0.75], end: .possible)
        XCTAssertEqual(child.face.content.subtitle, "75%")
        XCTAssertEqual((slider.drawnControl as? UKValueSliderRow)?.value, 75)
        gesture.scriptedState = .ended
        controller.perform(NSSelectorFromString("panned:"), with: gesture)
        XCTAssertEqual(child.face.content.subtitle, "75%")
        XCTAssertFalse(caller.calls.contains("cover.set_cover_position"), "parent never sends its own action while driving")
    }

    func testLiveDragSendsEachGenericChildAndHoldsTheParentUntilChildrenClear() async throws {
        let (_, page, window, caller) = try fixture(liveCalls: true)
        defer { window.isHidden = true }
        let parent = try XCTUnwrap(page.nodes["parent"]?.view as? UKGlassTileView)
        let child = try XCTUnwrap(page.nodes["child"]?.view as? UKGlassTileView)
        let slider = try XCTUnwrap(page.nodes["slider"]?.view as? UKServerUILocalControl)
        let controller = try XCTUnwrap(parent.swipe)
        let gesture = pan(controller, parent, [0.5, 0.75], end: .possible)
        let live = await FeatureHost.settleAsync(until: { caller.calls.count == 2 })
        XCTAssertTrue(live)
        XCTAssertEqual(caller.calls, ["light.turn_on", "light.turn_on"])
        let targets = caller.data.compactMap { $0["entity_id"] as? String }
        XCTAssertEqual(Set(targets), Set(["light.demo_follow_a", "light.demo_follow_b"]))
        XCTAssertTrue(caller.data.allSatisfy { ($0["brightness_pct"] as? Double) == 75 || ($0["brightness_pct"] as? Int) == 75 })
        XCTAssertEqual(parent.face.content.subtitle, "75%")
        XCTAssertEqual(child.face.content.subtitle, "75%")
        XCTAssertEqual((slider.drawnControl as? UKValueSliderRow)?.value, 75)
        gesture.scriptedState = .ended
        controller.perform(NSSelectorFromString("panned:"), with: gesture)
        HostedPage.wait(0.1)
        XCTAssertEqual(parent.face.content.subtitle, "75%")
        XCTAssertEqual(child.face.content.subtitle, "75%")
        XCTAssertEqual(caller.calls.count, 2)
        XCTAssertTrue(page.continuousLinks.hasActiveHold(for: "parent"))
        let own = parent.face.content.subtitle
        XCTAssertEqual(own, "75%")
        let cleared = await FeatureHost.settleAsync(until: { !page.continuousLinks.hasActiveHold(for: "parent") }, timeout: 6)
        XCTAssertTrue(cleared)
    }
}
