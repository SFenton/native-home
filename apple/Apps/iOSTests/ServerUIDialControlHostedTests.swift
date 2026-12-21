import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

/// Drives the hosted dial's gesture handler without synthesizing system touches.
final class HostedDialDrag: UILongPressGestureRecognizer {
    var scriptedState: State = .possible
    var point = CGPoint.zero
    override var state: State {
        get { scriptedState }
        set {}
    }
    override func location(in view: UIView?) -> CGPoint { point }
}

final class HostedDialTap: UITapGestureRecognizer {
    var point = CGPoint.zero
    override func location(in view: UIView?) -> CGPoint { point }
}

/// Synthetic hosted checks for the authored one- or two-stopper dial on iPhone, Duo and iPad widths.
@MainActor
final class ServerUIDialControlHostedTests: XCTestCase {
    private static let widths: [CGFloat] = [390, 744, 1024]

    private struct Fixture {
        var host: UKServerUIRenderer
        var window: UIWindow
        var page: UKServerUIPage
        var caller: HostedCaller
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private func corpus(_ file: String, unavailableTarget: Bool = false) throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/\(file).json")
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        if unavailableTarget {
            json = try ServerUIRendererFixture.changing(
                json,
                path: "/document/pages/2/components/0/action/target/entity_id",
                to: .object([
                    "type": .string("read"),
                    "from": .object([
                        "type": .string("source"),
                        "sourceId": .string("guest-fan"),
                        "path": .array([.string("state")]),
                    ]),
                    "as": .string("entity-id"),
                    "missing": .string("unavailable"),
                ]))
        }
        return json
    }

    private func hostedCorpus(_ file: String, unavailableTarget: Bool = false) throws -> JSONValue {
        var json = try corpus(file, unavailableTarget: unavailableTarget)
        let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
        let components = try XCTUnwrap(pages[2]["components"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: XCTUnwrap(pages[0]["components"]))
        return json
    }

    private func publication(_ file: String, hosted: Bool, revision: Int = 2,
                             rangeCommitEntityIds: [String]? = nil) throws -> ServerUICompositionPublication {
        var json: JSONValue
        if hosted {
            json = try hostedCorpus(file)
        } else {
            json = try corpus(file)
        }
        json = try ServerUIRendererFixture.changing(json, path: "/revision", to: .number(Double(revision)))
        if let rangeCommitEntityIds {
            json = try ServerUIRendererFixture.changing(
                json,
                path: "/document/dataSources/5/inputs/rangeCommitEntityIds",
                to: .array(rangeCommitEntityIds.map(JSONValue.string)))
        }
        return try ServerUICompositionPublication.decode(JSONEncoder().encode(json))
    }

    private func show(_ file: String, width: CGFloat, caller: HostedCaller = HostedCaller(), states: [EntityState] = [],
                      unavailableTarget: Bool = false) throws -> Fixture {
        let json = try hostedCorpus(file, unavailableTarget: unavailableTarget)
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(json))
        let store = EntityStore()
        store.replaceAll(states)
        let renderer = try UKServerUIRenderer(
            publication: publication, context: UKContext(store: store, caller: caller),
            backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(renderer, size: HostedPage.inScene(CGSize(width: width, height: 1180)))
        HostedPage.wait(0.2)
        return Fixture(
            host: renderer, window: window, page: try ServerUIRendererFixture.root(renderer), caller: caller)
    }

    private func dial(_ fixture: Fixture) throws -> UKServerUIDialControl {
        try XCTUnwrap(fixture.page.nodes["c"]?.view as? UKServerUIDialControl)
    }

    private func dialDefinition(_ publication: ServerUICompositionPublication, surfaceID: String) throws -> ServerUIDialControl {
        let surface = try XCTUnwrap(publication.document.surfaces.first { $0.id == surfaceID })
        return try XCTUnwrap(surface.components.compactMap {
            if case .dialControl(let control) = $0 { return control }
            return nil
        }.first)
    }

    func testAnEditingDialCannotMoveToAnotherSurfaceUntilTheDragIsCancelled() throws {
        let fixture = try show("dialctl-typed-temperature", width: 390, states: typedClimateStates())
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)
        let sameSurface = try publication(
            "dialctl-typed-temperature", hosted: true, revision: 2)
        let replacement = try publication(
            "dialctl-typed-temperature", hosted: false, revision: 3)
        XCTAssertEqual(
            try dialDefinition(fixture.host.publication, surfaceID: "page-orbit"),
            try dialDefinition(replacement, surfaceID: "page-echo"),
            "the dial bytes and props are unchanged by the cross-surface move")
        XCTAssertEqual(fixture.host.publication.document.dataSources, replacement.document.dataSources)

        let low = try XCTUnwrap(view.dial.handleViews["low"])
        let high = try XCTUnwrap(view.dial.handleViews["high"])
        let drag = HostedDialDrag()
        drag.point = high.center
        drag.scriptedState = .began
        low.perform(NSSelectorFromString("dragged:"), with: drag)
        XCTAssertTrue(view.dial.isEditing)

        try fixture.host.apply(publication: sameSurface, backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertEqual(fixture.host.publication.revision, 2)
        XCTAssertTrue(try dial(fixture) === view)
        XCTAssertTrue(view.dial.handleViews["low"] === low)
        XCTAssertTrue(view.dial.isEditing, "an unchanged attachment keeps the mounted edit")

        XCTAssertThrowsError(try fixture.host.validateUpdate(replacement)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }

        XCTAssertEqual(fixture.host.publication.revision, 2)
        XCTAssertTrue(fixture.caller.calls.isEmpty)

        drag.scriptedState = .cancelled
        low.perform(NSSelectorFromString("dragged:"), with: drag)
        XCTAssertFalse(view.dial.isEditing)
        XCTAssertNoThrow(try fixture.host.validateUpdate(replacement))
        try fixture.host.apply(
            publication: replacement,
            backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertEqual(fixture.host.publication.revision, 3)
        XCTAssertNil(fixture.page.nodes["c"], "the idle move detaches the old surface's keyed view")
        XCTAssertTrue(fixture.caller.calls.isEmpty)
    }

    func testAContinuousDialPreservesItsDragPreviewAcrossLiveChanges() {
        var editor = DialControlEditor()
        var source = DialControlMath.Input(range: .init(min: 0, max: 100, step: 1), stoppers: [.init(id: "value", value: 40)])
        _ = editor.drag(source, id: "value", raw: 70)
        source.stoppers[0].value = 50
        editor.reconcile(source)
        XCTAssertEqual(editor.displayed(source).stoppers.first?.value, 70)
    }

    func testPendingTypedSendKeepsItsCommandUntilAReplacementIsAcceptable() async throws {
        let fixture = try show("dialctl-typed-temperature", width: 390, states: typedClimateStates())
        defer { fixture.window.isHidden = true }
        let climate = try XCTUnwrap(fixture.host.bindings.climates["temperature-source"])
        let replacement = try publication(
            "dialctl-typed-temperature",
            hosted: true,
            revision: 2,
            rangeCommitEntityIds: ["climate.demo_room_a", "climate.demo_room_b"])

        try XCTUnwrap(dial(fixture).dial.handleViews["low"]).accessibilityIncrement()
        XCTAssertEqual(climate.commandCount, 1, "the adapter owns the intent before asynchronous dispatch")
        XCTAssertThrowsError(try fixture.host.validateUpdate(replacement)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        XCTAssertEqual(fixture.host.publication.revision, 1)
        XCTAssertTrue(fixture.caller.calls.isEmpty)

        let settled = await FeatureHost.settleAsync(until: {
            fixture.caller.calls.count == 1 && !climate.hasPendingIntent
        })
        XCTAssertTrue(settled)
        XCTAssertEqual(fixture.caller.calls, ["climate.set_temperature"])
        XCTAssertEqual(fixture.caller.data.first?["entity_id"] as? [String],
                       ["climate.demo_room_b", "climate.demo_room_a"])
        XCTAssertEqual(fixture.caller.data.first?["target_temp_low"] as? Double, 68.5)
        XCTAssertEqual(fixture.caller.data.first?["target_temp_high"] as? Int, 75)

        try fixture.host.apply(
            publication: replacement,
            backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertEqual(fixture.host.publication.revision, 2)
        XCTAssertEqual(fixture.caller.calls.count, 1, "accepting the replacement cannot replay or retarget the settled command")
    }

    func testOneActionCarriesEveryEffectiveStopperAtAllWidths() throws {
        for width in Self.widths {
            let fixture = try show("dialctl-range-one-call", width: width)
            defer { fixture.window.isHidden = true }
            let view = try dial(fixture)
            try XCTUnwrap(view.dial.handleViews["low"]).accessibilityIncrement()
            HostedPage.until { fixture.caller.data.count == 1 }
            let data = try XCTUnwrap(fixture.caller.data.first)
            XCTAssertEqual(data["target_temp_low"] as? Double, 68.5, "width \(width)")
            XCTAssertEqual(data["target_temp_high"] as? Int, 75, "width \(width)")
            XCTAssertEqual(data["entity_id"] as? String, "climate.demo_hall")
            XCTAssertEqual(view.dial.displayed?.stoppers[0].value, 68.5)
            XCTAssertTrue(view.dial.handleViews.values.allSatisfy { $0.accessibilityTraits.contains(.adjustable) })
            XCTAssertEqual(view.dial.readoutView.accessibilityIdentifier, "c.readout")
        }
    }

    private func thermostat(_ name: String, low: Double, high: Double) -> EntityState {
        .init(entityId: "climate.demo_\(name)", state: "heat_cool", attributes: [
            "target_temp_low": .number(low), "target_temp_high": .number(high),
            "current_temperature": .number(72), "temperature_unit": .string("°F"),
            "supported_features": .number(2),
        ])
    }

    private func typedClimateStates() -> [EntityState] {
        [
            thermostat("home", low: 68, high: 75),
            thermostat("room_a", low: 68, high: 75),
            thermostat("room_b", low: 68, high: 75),
            .init(entityId: "climate.demo_eco", state: "heat", attributes: [
                "temperature": .number(62), "current_temperature": .number(70),
                "temperature_unit": .string("°F"), "supported_features": .number(1),
            ]),
            .init(entityId: "sensor.demo_effective_mode", state: "Home"),
        ]
    }

    func testContextualCaptionFollowsThePresentedTupleAtBothTextSizes() async throws {
        let separator = Locale.current.decimalSeparator ?? "."
        for width in Self.widths {
            for category: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge] {
                var states = typedClimateStates()
                var attributes = states[0].attributes
                attributes["hvac_action"] = .string("idle")
                states[0] = .init(entityId: "climate.demo_home", state: "heat_cool", attributes: attributes)
                let fixture = try show("dialctl-caption-context", width: width, states: states)
                defer { fixture.window.isHidden = true }
                fixture.window.traitOverrides.preferredContentSizeCategory = category
                await FeatureHost.settleAsync()
                let dial = try self.dial(fixture).dial
                dial.layoutIfNeeded()
                let readout = dial.readoutView
                XCTAssertEqual(readout.traitCollection.preferredContentSizeCategory, category)
                XCTAssertEqual(readout.accessibilityLabel, "Hall thermostat, Idle, currently 72°F")

                func expectCaption(_ value: String, at size: UIContentSizeCategory = category) throws {
                    let expected = value.replacingOccurrences(of: ".", with: separator)
                    let visible = ServerUIChartFixture.all(UKDialCaptionView.self, in: dial).filter { !$0.isHidden }
                    XCTAssertEqual(visible.count, 1)
                    let caption = try XCTUnwrap(visible.first)
                    XCTAssertEqual(caption.isDescendant(of: readout), !size.isAccessibilityCategory)
                    XCTAssertTrue(caption.accessibilityElementsHidden)
                    XCTAssertEqual(caption.arrangedSubviews.compactMap { ($0 as? UILabel)?.text }, [expected])
                    XCTAssertNotNil(caption.arrangedSubviews.compactMap { ($0 as? UIImageView)?.image }.first)
                    XCTAssertEqual(readout.accessibilityValue, "set to \(expected)")
                }

                try expectCaption("68.0 · 75.0")
                let otherSize: UIContentSizeCategory = category.isAccessibilityCategory ? .large : .accessibilityExtraExtraExtraLarge
                fixture.window.traitOverrides.preferredContentSizeCategory = otherSize
                await FeatureHost.settleAsync()
                dial.layoutIfNeeded()
                try expectCaption("68.0 · 75.0", at: otherSize)
                fixture.window.traitOverrides.preferredContentSizeCategory = category
                await FeatureHost.settleAsync()
                dial.layoutIfNeeded()
                try expectCaption("68.0 · 75.0")
                let low = try XCTUnwrap(dial.handleViews["low"])
                let high = try XCTUnwrap(dial.handleViews["high"])
                let drag = HostedDialDrag()
                drag.point = high.center
                drag.scriptedState = .began
                low.perform(NSSelectorFromString("dragged:"), with: drag)
                try expectCaption("75.0 · 75.0")
                XCTAssertTrue(fixture.caller.calls.isEmpty)

                fixture.caller.fails = true
                drag.scriptedState = .ended
                low.perform(NSSelectorFromString("dragged:"), with: drag)
                try expectCaption("75.0 · 75.0")
                let climate = try XCTUnwrap(fixture.host.bindings.climates["temperature-source"])
                let refused = await FeatureHost.settleAsync(until: { climate.failureCount == 1 })
                XCTAssertTrue(refused)
                try expectCaption("68.0 · 75.0")

                attributes["target_temp_low"] = .number(69.5)
                attributes["target_temp_high"] = .number(76)
                fixture.host.pageContext.store.apply([.init(entityId: "climate.demo_home", state: "heat_cool", attributes: attributes)])
                let echoed = await FeatureHost.settleAsync(until: { dial.displayed?.stoppers.first?.value == 69.5 })
                XCTAssertTrue(echoed)
                try expectCaption("69.5 · 76.0")

                fixture.host.pageContext.store.apply([.init(entityId: "sensor.demo_effective_mode", state: "Away")])
                let away = await FeatureHost.settleAsync(until: { dial.displayed?.stoppers.first?.value == 62 })
                XCTAssertTrue(away)
                dial.layoutIfNeeded()
                XCTAssertEqual(readout.accessibilityLabel, "Hall thermostat, Idle, currently 70°F")
                try expectCaption("62.0°F")
                XCTAssertEqual(dial.faceView.accessibilityElements?.compactMap { ($0 as? UIView)?.accessibilityIdentifier },
                               ["c.readout", "c.handle.low"])
                XCTAssertTrue(try XCTUnwrap(dial.handleViews["low"]).accessibilityTraits.contains(.adjustable))
                XCTAssertEqual(fixture.caller.calls, ["climate.set_temperature"])
            }
        }
    }

    func testTypedClimateSendsOneOrderedPairAndRevertsOnlyOnFailure() async throws {
        let fixture = try show("dialctl-typed-temperature", width: 390, states: typedClimateStates())
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)
        let low = try XCTUnwrap(view.dial.handleViews["low"])
        let high = try XCTUnwrap(view.dial.handleViews["high"])
        XCTAssertEqual(view.dial.faceView.accessibilityElements?.compactMap { ($0 as? UIView)?.accessibilityIdentifier },
                       ["c.readout", "c.handle.low", "c.handle.high"])
        XCTAssertTrue(low.accessibilityTraits.contains(.adjustable))
        XCTAssertTrue(high.accessibilityTraits.contains(.adjustable))
        XCTAssertEqual(low.accessibilityLabel, "Heat to")
        XCTAssertEqual(high.accessibilityLabel, "Cool to")

        low.accessibilityIncrement()
        let climate = try XCTUnwrap(fixture.host.bindings.climates["temperature-source"])
        let first = await FeatureHost.settleAsync(until: { fixture.caller.calls.count == 1 && !climate.hasPendingIntent })
        XCTAssertTrue(first)
        XCTAssertEqual(fixture.caller.calls, ["climate.set_temperature"])
        XCTAssertEqual(fixture.caller.data.first?["entity_id"] as? [String], ["climate.demo_room_b", "climate.demo_room_a"])
        XCTAssertEqual(fixture.caller.data.first?["target_temp_low"] as? Double, 68.5)
        XCTAssertEqual(fixture.caller.data.first?["target_temp_high"] as? Int, 75)
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68.5, 75])

        fixture.caller.fails = true
        high.accessibilityIncrement()
        let refused = await FeatureHost.settleAsync(until: { climate.failureCount == 1 })
        XCTAssertTrue(refused)
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68, 75])
        XCTAssertEqual(fixture.caller.calls.count, 2)
    }

    func testTypedClimateAwayChangeDuringDragDoesNotSendOrRetarget() async throws {
        let fixture = try show("dialctl-typed-temperature", width: 390, states: typedClimateStates())
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)
        let low = try XCTUnwrap(view.dial.handleViews["low"])
        let high = try XCTUnwrap(view.dial.handleViews["high"])
        let drag = HostedDialDrag()
        drag.point = high.center
        drag.scriptedState = .began
        low.perform(NSSelectorFromString("dragged:"), with: drag)
        XCTAssertTrue(view.dial.isEditing)
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [75, 75])

        fixture.host.pageContext.store.apply([
            .init(entityId: "sensor.demo_effective_mode", state: "unknown"),
            .init(entityId: "binary_sensor.demo_away", state: "on"),
        ])
        await FeatureHost.settleAsync()
        XCTAssertTrue(view.dial.isEditing)
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [75, 75])
        drag.scriptedState = .ended
        low.perform(NSSelectorFromString("dragged:"), with: drag)
        let refreshed = await FeatureHost.settleAsync(until: { view.dial.displayed?.stoppers.map(\.value) == [62, nil] })
        XCTAssertTrue(refreshed)
        XCTAssertTrue(fixture.caller.calls.isEmpty)
        XCTAssertNil(view.dial.handleViews["high"])

        try XCTUnwrap(view.dial.handleViews["low"]).accessibilityIncrement()
        let sent = await FeatureHost.settleAsync(until: { fixture.caller.calls.count == 1 })
        XCTAssertTrue(sent)
        XCTAssertEqual(fixture.caller.data.first?["entity_id"] as? String, "climate.demo_eco")
        XCTAssertEqual(fixture.caller.data.first?["temperature"] as? Double, 62.5)
        XCTAssertNil(fixture.caller.data.first?["target_temp_low"])
        XCTAssertNil(fixture.caller.data.first?["target_temp_high"])
    }

    func testEachStopperUsesItsOwnBareControlValue() throws {
        let caller = HostedCaller()
        caller.fails = true
        let fixture = try show("dialctl-per-stopper-calls", width: 390, caller: caller)
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)
        try XCTUnwrap(view.dial.handleViews["low"]).accessibilityIncrement()
        HostedPage.until {
            fixture.caller.data.count == 1
                && view.dial.displayed?.stoppers[0].value == 68
        }
        let lowData = try XCTUnwrap(fixture.caller.data.first)
        XCTAssertEqual(lowData["target_temp_low"] as? Double, 68.5)
        XCTAssertNil(lowData["target_temp_high"])

        caller.fails = false
        try XCTUnwrap(view.dial.handleViews["high"]).accessibilityIncrement()
        HostedPage.until { fixture.caller.data.count == 2 }
        let highData = try XCTUnwrap(fixture.caller.data.last)
        XCTAssertEqual(highData["target_temp_high"] as? Double, 75.5)
        XCTAssertNil(highData["target_temp_low"])
        XCTAssertEqual(view.dial.displayed?.stoppers[0].value, 68)
        XCTAssertEqual(view.dial.displayed?.stoppers[1].value, 75.5,
                       "a successful sibling is not rolled back by the earlier failure")
    }

    func testNodeActionRollsBackTheCommittedTupleAndCanRetry() throws {
        let caller = HostedCaller()
        let fixture = try show("dialctl-range-one-call", width: 390, caller: caller)
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)

        try XCTUnwrap(view.dial.handleViews["low"]).accessibilityIncrement()
        HostedPage.until { caller.calls.count == 1 && !fixture.host.callRunner.isBusy(node: "c") }
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68.5, 75],
                       "a successful acknowledgement is not a source echo")

        caller.fails = true
        try XCTUnwrap(view.dial.handleViews["high"]).accessibilityIncrement()
        HostedPage.until {
            caller.calls.count == 2
                && !fixture.host.callRunner.isBusy(node: "c")
                && ServerUIChartFixture.all(UIView.self, in: view)
                    .contains { $0.accessibilityIdentifier == "c.failure" && !$0.isHidden }
        }
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68, 75],
                       "the matching failure rolls back the whole submitted node tuple")

        caller.fails = false
        try XCTUnwrap(view.dial.handleViews["low"]).accessibilityIncrement()
        HostedPage.until { caller.calls.count == 3 }
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68.5, 75])
    }

    func testALocalActionRejectionRollsBackWithoutCallingTheRunnerAndCanRetry() throws {
        let caller = HostedCaller()
        let fixture = try show("dialctl-range-one-call", width: 390, caller: caller,
                              unavailableTarget: true)
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)
        let handle = try XCTUnwrap(view.dial.handleViews["low"])
        var errors: [UKServerUIRendererError] = []
        fixture.host.onError = { errors.append($0) }

        handle.accessibilityIncrement()
        XCTAssertTrue(HostedPage.until { errors.count == 1 })
        XCTAssertEqual(errors, [.init(code: .unavailableSource, pointer: "/document/dataSources")])
        XCTAssertTrue(caller.calls.isEmpty)
        XCTAssertFalse(fixture.host.callRunner.isBusy(node: "c"))
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68, 75])
        XCTAssertFalse(ServerUIChartFixture.all(UIView.self, in: view).contains {
            $0.accessibilityIdentifier == "c.failure" && !$0.isHidden
        }, "local action resolution is reported once through the renderer, not as a service failure")

        fixture.host.pageContext.store.apply([
            EntityState(entityId: "fan.demo_bath_fan", state: "climate.demo_hall"),
        ])
        handle.accessibilityIncrement()
        XCTAssertTrue(HostedPage.until { caller.calls.count == 1 })
        XCTAssertEqual(caller.data.first?["entity_id"] as? String, "climate.demo_hall")
        XCTAssertEqual(caller.data.first?["target_temp_low"] as? Double, 68.5)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68.5, 75])
    }

    func testCancelledDragKeepsTheSubmittedPreviewWithoutSendingAnotherCall() throws {
        let fixture = try show("dialctl-range-one-call", width: 390)
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)

        try XCTUnwrap(view.dial.handleViews["low"]).accessibilityIncrement()
        XCTAssertTrue(HostedPage.until { fixture.caller.calls.count == 1 && !fixture.host.callRunner.isBusy(node: "c") })
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68.5, 75])

        let low = try XCTUnwrap(view.dial.handleViews["low"])
        let high = try XCTUnwrap(view.dial.handleViews["high"])
        let drag = HostedDialDrag()
        drag.point = high.center
        drag.scriptedState = .began
        low.perform(NSSelectorFromString("dragged:"), with: drag)
        XCTAssertTrue(view.dial.isEditing)
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [75, 75])

        drag.scriptedState = .cancelled
        low.perform(NSSelectorFromString("dragged:"), with: drag)
        XCTAssertFalse(view.dial.isEditing)
        XCTAssertEqual(view.dial.displayed?.stoppers.map(\.value), [68.5, 75])
        XCTAssertFalse(fixture.host.callRunner.isBusy(node: "c"))
        XCTAssertEqual(fixture.caller.calls.count, 1)
    }

    func testARejectedCommitRollsBackAndCanBeSentAgain() throws {
        let caller = HostedCaller()
        caller.fails = true
        let fixture = try show("dialctl-one-stopper", width: 390, caller: caller)
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)
        let handle = try XCTUnwrap(view.dial.handleViews["target"])
        handle.accessibilityIncrement()
        HostedPage.until {
            caller.calls.count == 1
                && ServerUIChartFixture.all(UIView.self, in: view)
                    .contains { $0.accessibilityIdentifier == "c.failure" && !$0.isHidden }
        }
        XCTAssertEqual(view.dial.displayed?.stoppers[0].value, 70, "the refused edit returns to the source read")
        XCTAssertTrue(ServerUIChartFixture.all(UIView.self, in: view).contains {
            $0.accessibilityIdentifier == "c.failure" && !$0.isHidden
        })

        try XCTUnwrap(view.dial.handleViews["target"]).accessibilityIncrement()
        HostedPage.until {
            caller.calls.count == 2
                && view.dial.displayed?.stoppers[0].value == 70
        }
        XCTAssertEqual(view.dial.displayed?.stoppers[0].value, 70, "the second refusal rolls back its own edit")

        caller.fails = false
        try XCTUnwrap(view.dial.handleViews["target"]).accessibilityIncrement()
        HostedPage.until { caller.calls.count == 3 }
        XCTAssertEqual(view.dial.displayed?.stoppers[0].value, 70.5)
    }

    func testAuthoredDirectionAndAccessibilityUseTheSameHandle() throws {
        let fixture = try show("dialctl-sizes-and-mirrors", width: 390)
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)
        let handle = try XCTUnwrap(view.dial.handleViews["low"])
        XCTAssertEqual(handle.accessibilityLabel, "Heat to")
        XCTAssertTrue(handle.accessibilityValue?.contains("68") == true)
        let ltr = handle.center.x
        let draws = view.dial.faceDrawCount
        view.dial.semanticContentAttribute = .forceRightToLeft
        view.dial.setNeedsLayout()
        fixture.page.view.layoutIfNeeded()
        XCTAssertEqual(view.dial.effectiveUserInterfaceLayoutDirection, .rightToLeft)
        XCTAssertGreaterThan(handle.center.x, ltr, "mirrors flips an authored dial only in right-to-left layout")
        XCTAssertTrue(HostedPage.until { view.dial.faceDrawCount > draws })
        XCTAssertTrue(view.dial.handleViews["low"] === handle)
        XCTAssertEqual(handle.accessibilityLabel, "Heat to")
        XCTAssertTrue(view.dial.hitTest(
            view.dial.faceView.convert(handle.center, to: view.dial), with: nil) === handle)

        view.dial.semanticContentAttribute = .unspecified
        view.dial.setNeedsLayout()
        fixture.page.view.layoutIfNeeded()
        XCTAssertEqual(handle.center.x, ltr)

        let inheritedDraws = view.dial.faceDrawCount
        fixture.window.traitOverrides.layoutDirection = .rightToLeft
        XCTAssertTrue(HostedPage.until {
            view.dial.effectiveUserInterfaceLayoutDirection == .rightToLeft
                && handle.center.x > ltr
        })
        XCTAssertTrue(HostedPage.until { view.dial.faceDrawCount > inheritedDraws })

        let fixedFixture = try show("dialctl-range-one-call", width: 390)
        defer { fixedFixture.window.isHidden = true }
        let fixed = try dial(fixedFixture)
        let fixedHandle = try XCTUnwrap(fixed.dial.handleViews["low"])
        let fixedLTR = fixedHandle.center.x
        fixed.dial.semanticContentAttribute = .forceRightToLeft
        fixed.dial.setNeedsLayout()
        fixedFixture.page.view.layoutIfNeeded()
        XCTAssertEqual(fixed.dial.effectiveUserInterfaceLayoutDirection, .rightToLeft)
        XCTAssertEqual(fixedHandle.center.x, fixedLTR, "mirrors false keeps the instrument in place")
    }

    func testRingTapCommitsImmediatelyWithoutBurstDebounce() throws {
        let fixture = try show("dialctl-one-stopper", width: 390)
        defer { fixture.window.isHidden = true }
        let view = try dial(fixture)
        fixture.page.view.layoutIfNeeded()
        let face = view.dial.faceView
        let tap = HostedDialTap()
        tap.point = CGPoint(x: face.bounds.maxX - 16, y: face.bounds.midY)
        face.perform(NSSelectorFromString("tapped:"), with: tap)
        XCTAssertTrue(HostedPage.until(0.15) { fixture.caller.calls.count == 1 },
                      "tapping the ring commits immediately rather than waiting for the 450ms burst debounce")
    }
}
