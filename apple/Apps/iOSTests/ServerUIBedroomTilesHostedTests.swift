@testable import HassCore
import HassDemoHouse
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
private final class BedPowerHeldCaller: HassServiceResponding {
    var calls: [String] = []
    var data: [[String: any Sendable]] = []
    private var continuation: CheckedContinuation<Void, Never>?

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        calls.append("\(domain).\(service)")
        self.data.append(data)
        await withCheckedContinuation { continuation = $0 }
    }

    func callServiceWithResponse(_ domain: String, _ service: String,
                                 data: [String: any Sendable]) async throws -> JSONValue {
        throw CancellationError()
    }

    func complete() {
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
private final class BedPowerRefusingCaller: HassServiceCalling {
    private var refuse = true

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        if refuse {
            refuse = false
            throw URLError(.cannotConnectToHost)
        }
    }
}

@MainActor
private final class BedPowerManualScheduler: RevertScheduler {
    private final class Item: ScheduledWork {
        let work: @MainActor () -> Void
        var cancelled = false

        init(work: @escaping @MainActor () -> Void) { self.work = work }
        func cancel() { cancelled = true }
    }

    private var items: [Item] = []

    func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        let item = Item(work: work)
        items.append(item)
        return item
    }

    func fireAll() {
        let live = items.filter { !$0.cancelled }
        live.forEach { item in item.cancelled = true; item.work() }
    }
}

// MARK: - Bedroom tiles through the real control

/// Hosted checks for `pl-bedtile`: the bed and wake tiles an authored page places, drawn by the real ``UKServerUIBedroomControl`` inside
/// the server-driven page's two-column tile grid, at the width of each family (iPhone 390, folded Duo 466, unfolded Duo 868, iPad 744).
///
/// These fail when the canonical tile loses the ``UKMeasuredView`` host that gives it a height in the control's stack: the tile is
/// then 0 pt tall.
@MainActor
final class ServerUIBedroomTilesHostedTests: DemoHouseTestCase {
    private static let sizes = [CGSize(width: 390, height: 844), CGSize(width: 466, height: 678),
                                CGSize(width: 868, height: 678), CGSize(width: 744, height: 1133)]
    private static let ids = ["tile-left", "tile-right", "tile-wake"]

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    func testReadingRowsUseTheirAuthoredUnavailableTextForInvalidValues() throws {
        var root = try ServerUIRendererFixture.json()
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        sources.append(.object([
            "id": "reading-bed-source", "kind": "model", "model": "bedroom-provider@1",
            "inputs": .object(["providerId": "synthetic-left", "kind": "bed-side"]),
        ]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        let readings: [(id: String, parameter: String, label: String, unavailable: String)] = [
            ("reading-temperature", "current-temperature", "Bed temperature", "Temperature unavailable for this row"),
            ("reading-rpm", "pump-rpm", "Pump speed", "Pump speed unavailable for this row"),
        ]
        let controls = readings.map { reading in
            JSONValue.object([
                "id": .string(reading.id), "type": "bedroom-control", "title": .string(reading.label),
                "layout": .object(["span": .number(1)]),
                "props": .object([
                    "control": "bed-reading", "sourceId": "reading-bed-source", "label": .string(reading.label),
                    "parameter": .string(reading.parameter), "unavailableText": .string(reading.unavailable),
                ]),
            ])
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components/0/children", to: .array(controls))
        let capabilities = try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string)
            + ["sh.bed-reading@1", "sh.bedroom-sources@1"]
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities",
                                                     to: .array(Set(capabilities).sorted().map(JSONValue.string)))

        let bed = MasterBedroom.bed(.left)
        var states = BedroomFixtures.states(.default)
        let climate = try XCTUnwrap(states.first { $0.entityId == bed.climateEntityId })
        states.removeAll { $0.entityId == bed.climateEntityId || $0.entityId == bed.pumpRpmEntityId }
        var climateAttributes = climate.attributes
        climateAttributes["current_temperature"] = .number(1e300)
        states.append(EntityState(entityId: bed.climateEntityId, state: climate.state, attributes: climateAttributes))
        states.append(EntityState(entityId: bed.pumpRpmEntityId, state: "nan",
                                  attributes: ["unit_of_measurement": "rpm"]))

        let store = EntityStore()
        store.replaceAll(states, freshness: .live)
        let caller = LoggingResponder(BedroomGalleryRecorder(store: store))
        let devices = BedroomDevices(store: store, caller: caller)
        let host = try UKServerUIRenderer(
            publication: try ServerUIRendererFixture.publication(root),
            context: UKContext(store: store, caller: caller),
            backdrop: ServerUIRendererFixture.backdrop(),
            bedroomProviders: ["synthetic-left": .bed(devices.bed(.left))])
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        for reading in readings {
            let atom = try XCTUnwrap(page.nodes[reading.id]?.view)
            let row = try XCTUnwrap(([atom] + HostedPage.descendants(of: atom)).compactMap {
                $0 as? UKBedroomRow
            }.first)
            XCTAssertEqual(row.rowContent.title, reading.label)
            XCTAssertEqual(row.rowContent.subtitle, reading.unavailable)
        }
    }

    // MARK: Fixture

    /// The synthetic page with three bedroom tiles (two beds, the wake light) in its tile grid, two columns wide.
    private func publication(bedTarget: Bool = false, projectedTarget: Bool = false,
                             dynamicScope: Bool = false,
                             targetSource: String = "src-left") throws -> ServerUICompositionPublication {
        var root = try ServerUIRendererFixture.json()
        let pageID = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["id"]?.string)
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        for (id, provider, kind) in [("src-left", "synthetic-left", "bed-side"), ("src-right", "synthetic-right", "bed-side"),
                                     ("src-wake", "synthetic-wake", "wake-light")] {
            sources.append(.object(["id": .string(id), "kind": "model", "model": "bedroom-provider@1",
                                    "inputs": .object(["providerId": .string(provider), "kind": .string(kind)])]))
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        func tile(_ id: String, source: String, control: String) -> JSONValue {
            .object(["id": .string(id), "type": "bedroom-control", "title": .string(id), "layout": .object(["span": .number(1)]),
                     "props": .object(["control": .string(control), "sourceId": .string(source), "label": .string(id),
                                       "unavailableText": "Unavailable",
                                       "action": .object(["type": "push", "pageId": .string(pageID), "arguments": .object([:]),
                                                          "origin": "sender", "duplicate": "reuse-nearest"])])])
        }
        let tiles = [
            tile("tile-left", source: "src-left", control: "bed-tile"), tile("tile-right", source: "src-right", control: "bed-tile"),
            tile("tile-wake", source: "src-wake", control: "wake-tile"),
        ]
        var bedControls: [JSONValue] = []
        if bedTarget {
            for (id, kind, label) in [("bed-target", "bed-target", "Bed setting"), ("bed-stage", "bed-stage", "Asleep")] {
                let scope: JSONValue = dynamicScope
                    ? .object([
                        "title": "Set Bed Temperature",
                        "message": .string("{bed} • {phase} • {target}\nTonight changes the current Pod target only. "
                            + "All Nights also becomes the {phase} setting for future nights. "
                            + "Cancel keeps the new target for tonight only."),
                        "tonightLabel": "Tonight", "allNightsLabel": "All Nights", "cancelLabel": "Cancel",
                        "messageFormat": "bed-scope",
                    ])
                    : .object([
                        "title": .string("\(label) duration"), "message": "", "tonightLabel": "Just Tonight",
                        "allNightsLabel": "Every Night", "cancelLabel": "Keep Going",
                    ])
                if projectedTarget && kind == "bed-target" {
                    bedControls.append(.object([
                        "id": .string(id), "type": "dial-control", "title": .string(label),
                        "layout": .object(["span": .number(1)]),
                        "binding": .object(["projection": "bed-side-target@1", "sourceId": .string(targetSource)]),
                        "props": .object([
                            "size": "modal",
                            "stoppers": .array([.object([
                                "id": "target",
                                "label": .object(["type": "literal", "value": "Bed target"]),
                            ])]),
                            "scope": scope,
                            "unavailableText": "Bed target unavailable",
                            "failureText": "Bed target {value} did not respond.",
                        ]),
                        "a11y": .object([
                            "label": .object(["type": "literal", "value": "Alex's Bed target level"]),
                        ]),
                    ]))
                } else {
                    var props: [String: JSONValue] = [
                        "control": .string(kind),
                        "sourceId": .string(kind == "bed-target" ? targetSource : "src-left"),
                        "label": .string(label), "unavailableText": "Unavailable",
                        "scope": scope,
                    ]
                    if kind == "bed-stage" { props["parameter"] = "asleep" }
                    bedControls.append(.object(["id": .string(id), "type": "bedroom-control", "props": .object(props),
                                                "title": .string(label), "layout": .object(["span": .number(1)])]))
                }
            }
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components/0/children", to: .array(
            bedTarget ? bedControls : tiles))
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components/0/props/maxColumns", to: .number(2))
        let existing = try XCTUnwrap(root["capabilities"]?.array?.compactMap(\.string))
        let capabilities = bedTarget
            ? (projectedTarget
                ? ["sh.dial-control@1", "sh.dial-bed-side-target@1", "sh.bindings@1", "sh.bed-stage@1"]
                : ["sh.bed-target@1", "sh.bed-stage@1"])
            : ["sh.bed-tile@1", "sh.wake-tile@1"]
        let optional = dynamicScope ? ["sh.bed-scope-context@1"] : []
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(
            Set(existing + capabilities + optional + ["sh.bedroom-sources@1"]).sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(root)
    }

    private func genericPowerJSON(projectedFace: Bool = false) throws -> JSONValue {
        var root = try ServerUIRendererFixture.json()
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        for (id, provider) in [("generic-left-source", "synthetic-left"), ("generic-right-source", "synthetic-right")] {
            sources.append(.object([
                "id": .string(id), "kind": "model", "model": "bedroom-provider@1",
                "inputs": .object(["providerId": .string(provider), "kind": "bed-side"]),
            ]))
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        root = try ServerUIRendererFixture.changing(root, path: "/document/stateStyles", to: .object([
            "type": "state-styles@1",
            "styles": .array([.object([
                "id": "generic-bed-face", "name": "Generic bed face", "domain": "climate",
                "fallback": .object(["active": .bool(false), "class": "unknown", "icon": "bed.double", "text": "Unavailable"]),
                "rules": .array([
                    .object(["states": .array(["heat", "auto", "on"]), "active": .bool(true), "class": "resting", "icon": "bed.double"]),
                    .object(["states": .array(["off"]), "active": .bool(false), "class": "resting", "icon": "bed.double"]),
                ]),
            ])]),
        ]))
        let left = MasterBedroom.bed(.left)
        let tile: JSONValue = .object([
            "id": "generic-bed-left", "type": "state-tile", "title": .string(left.title),
            "layout": .object(["span": .number(1)]),
            "icon": .object(["type": "sf-symbol", "name": "bed.double", "rendering": "canonical", "unavailable": "fallback"]),
            "binding": projectedFace ? .object(["sourceId": "generic-left-source", "projection": "tile-face@1"])
                : .object(["entityId": .string(left.climateEntityId), "styleId": "generic-bed-face"]),
            "props": .object(["subtitle": .object([
                "type": "read", "from": .object(["type": "source", "sourceId": "generic-left-source",
                                                "path": .array([.string("stateText")])]),
                "as": "string", "missing": "unavailable",
            ]), "discs": .array([.object([
                "id": "power",
                "icon": .object(["type": "sf-symbol", "name": "power", "rendering": "canonical", "unavailable": "fallback"]),
                "label": "Power",
                "action": .object([
                    "type": "domain", "sourceId": "generic-left-source", "intent": "power.toggle",
                    "feedback": "policy", "confirmation": .object(["type": "policy"]),
                ]),
            ])])]),
            "action": .object([
                "type": "present", "modalId": "modal-swatch", "arguments": .object([:]), "ifPresented": "reject",
            ]),
        ])
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components/0/children", to: .array([tile]))
        let existing = try XCTUnwrap(root["capabilities"]?.array?.compactMap(\.string))
        let capabilities = existing + ["sh.bedroom-sources@1", "sh.state-style@1", "sh.tile-parts@1",
                                       "sh.bedside-power-disc@1", "sh.bindings@1"]
            + (projectedFace ? [serverUIBedSideTileFaceCapability] : [])
        return try ServerUIRendererFixture.changing(root, path: "/capabilities",
                                                    to: .array(Set(capabilities).sorted().map(JSONValue.string)))
    }

    private struct GenericRendered {
        let host: UKServerUIRenderer
        let window: UIWindow
        let page: UKServerUIPage
        let tile: UKGlassTileView
        let store: EntityStore
        let log: LoggingResponder
        let left: BedSideController
    }

    private func renderGeneric(_ size: CGSize, away: EntityState? = nil, unavailable: Bool = false,
                               caller: (any HassServiceCalling)? = nil, projectedFace: Bool = false,
                               climateUnavailable: Bool = false, loading: Bool = false,
                               scheduler: any RevertScheduler = TaskRevertScheduler()) throws -> GenericRendered {
        let store = EntityStore()
        var states = BedroomFixtures.states(.default)
        if unavailable { states.removeAll { $0.entityId == MasterBedroom.bed(.left).targetLevelEntityId } }
        if climateUnavailable { states.removeAll { $0.entityId == MasterBedroom.bed(.left).climateEntityId } }
        if let away { states.append(away) }
        if !loading { store.replaceAll(states, freshness: .live) }
        let log = LoggingResponder(caller ?? BedroomGalleryRecorder(store: store))
        let devices = BedroomDevices(store: store, caller: log, scheduler: scheduler)
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(genericPowerJSON(projectedFace: projectedFace)),
                                          context: UKContext(store: store, caller: log).with { $0.valuesPending = loading },
                                          backdrop: ServerUIRendererFixture.backdrop(),
                                          bedroomProviders: [
                                            "synthetic-left": .bed(devices.bed(.left)),
                                            "synthetic-right": .bed(devices.bed(.right)),
                                          ])
        let window = HostedPage.show(host, size: HostedPage.inScene(size))
        HostedPage.wait(0.2)
        let page = try ServerUIRendererFixture.root(host)
        let tile = try XCTUnwrap(page.nodes["generic-bed-left"]?.view as? UKGlassTileView)
        return .init(host: host, window: window, page: page, tile: tile, store: store, log: log, left: devices.bed(.left))
    }

    private func soloTrip(home: String, revision: Int = 5) -> EntityState {
        EntityState(entityId: MasterBedroom.householdAwayEntityId, state: "active", attributes: [
            "mode": "solo_trip", "traveler": home == "alex" ? "sam" : "alex",
            "home_resident": .string(home), "revision": .number(Double(revision)),
            "effects": .object(["wake_light_source": true, "sleepypod_schedule": true, "sleepypod_live_follow": true]),
        ])
    }

    private struct Rendered {
        let host: UKServerUIRenderer
        let window: UIWindow
        let page: UKServerUIPage
        let controls: [UKServerUIBedroomControl]
        let store: EntityStore
        let log: LoggingResponder
        let left: BedSideController
    }

    private func render(_ size: CGSize, bedTarget: Bool = false, projectedTarget: Bool = false,
                        dynamicScope: Bool = false,
                        caller: (any HassServiceCalling)? = nil, away: EntityState? = nil) throws -> Rendered {
        let store = EntityStore()
        var states = BedroomFixtures.states(.default)
        if let away { states.append(away) }
        store.replaceAll(states, freshness: .live)
        let log = LoggingResponder(caller ?? BedroomGalleryRecorder(store: store))
        let devices = BedroomDevices(store: store, caller: log)
        let host = try UKServerUIRenderer(publication: publication(
            bedTarget: bedTarget, projectedTarget: projectedTarget, dynamicScope: dynamicScope),
                                          context: UKContext(store: store, caller: log),
                                          backdrop: ServerUIRendererFixture.backdrop(),
                                          bedroomProviders: ["synthetic-left": .bed(devices.bed(.left)), "synthetic-right": .bed(devices.bed(.right)),
                                                             "synthetic-wake": .wake(devices.wakeLight)])
        let window = HostedPage.show(host, size: HostedPage.inScene(size))
        HostedPage.wait(0.2)
        let page = try ServerUIRendererFixture.root(host)
        window.layoutIfNeeded()
        let controls = try (bedTarget ? ["bed-target", "bed-stage"] : Self.ids).map { id -> UKServerUIBedroomControl in
            let view = try XCTUnwrap(page.nodes[id]?.view, "\(id) is on the page")
            return try XCTUnwrap(([view] + HostedPage.descendants(of: view)).compactMap { $0 as? UKServerUIBedroomControl }.first,
                                 "\(id) is drawn by the real bedroom control")
        }
        return Rendered(host: host, window: window, page: page, controls: controls, store: store, log: log,
                        left: devices.bed(.left))
    }

    private func tile(in control: UKServerUIBedroomControl) throws -> UKGlassTileView {
        try XCTUnwrap(HostedPage.descendants(of: control).compactMap { $0 as? UKGlassTileView }.first,
                      "the control holds its canonical tile")
    }

    // MARK: Wake provider face

    private func wakeFacePublication(sharedFeedback: Bool = false) throws -> ServerUICompositionPublication {
        var root = try ServerUIRendererFixture.json()
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        sources.append(.object(["id": "wake-source", "kind": "model", "model": "bedroom-provider@1",
                                "inputs": .object(["providerId": "synthetic-wake", "kind": "wake-light"])]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        let action: JSONValue = .object(["type": "present", "modalId": "modal-swatch",
                                         "arguments": .object([:]), "ifPresented": "reject"])
        let face: JSONValue = .object([
            "id": "wake-face", "type": "state-tile", "title": "Authored Wake", "layout": .object(["span": .number(1)]),
            "icon": .object(["type": "sf-symbol", "name": "sunrise", "rendering": "canonical", "unavailable": "fallback"]),
            "binding": .object(["sourceId": "wake-source", "projection": "wake-tile-face@1"]),
            "props": .object(["providerFeedback": .object(["label": "Wake status", "unavailableText": "Controller offline"])]),
            "action": action,
        ])
        let legacy: JSONValue = .object([
            "id": "wake-legacy", "type": "bedroom-control", "title": "Legacy Wake", "layout": .object(["span": .number(1)]),
            "props": .object(["control": "wake-tile", "sourceId": "wake-source", "label": "Wake status",
                              "unavailableText": "Controller offline", "action": action]),
        ])
        func summary(_ id: String) -> JSONValue {
            .object(["id": .string(id), "type": "bedroom-control", "title": "Wake summary", "layout": .object(["span": .number(1)]),
                     "props": .object(["control": "wake-summary", "sourceId": "wake-source", "label": "Wake summary",
                                       "unavailableText": "Summary offline"])])
        }
        let grid = "/document/pages/0/components/0"
        let children = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array?.first?["children"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: grid + "/children", to: .array([face, legacy] + children))
        root = try ServerUIRendererFixture.changing(root, path: grid + "/props/maxColumns", to: .number(2))
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals/0/components", to: .array([summary("wake-summary")]))
        if sharedFeedback {
            let components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
            root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components",
                                                        to: .array(components + [summary("page-wake-summary")]))
        }
        let existing = try XCTUnwrap(root["capabilities"]?.array?.compactMap(\.string))
        let capabilities = existing + [serverUIWakeTileFaceCapability, "sh.bedroom-sources@1", "sh.tile-parts@1",
                                       "sh.wake-summary@1", "sh.wake-tile@1"]
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(Set(capabilities).sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(root)
    }

    @MainActor private struct WakeRendered {
        let host: UKServerUIRenderer
        let window: UIWindow
        let view: UKServerUIStateTileWithFeedback
        let legacy: UKGlassTileView
        let store: EntityStore
        let wake: WakeLightController
        let log: LoggingResponder

        var feedback: UILabel? {
            HostedPage.descendants(of: view).compactMap { $0 as? UILabel }
                .first { $0.accessibilityIdentifier == "wake-face.error" }
        }
    }

    private func renderWake(_ size: CGSize, status: EntityState, sharedFeedback: Bool = false, loading: Bool = false) throws -> WakeRendered {
        let store = EntityStore()
        if !loading { store.replaceAll([status], freshness: .live) }
        let log = LoggingResponder()
        let wake = WakeLightController(config: MasterBedroom.wakeLight, store: store, caller: log, canEdit: false)
        let host = try UKServerUIRenderer(publication: wakeFacePublication(sharedFeedback: sharedFeedback),
                                          context: UKContext(store: store, caller: log).with { $0.valuesPending = loading },
                                          backdrop: ServerUIRendererFixture.backdrop(), bedroomProviders: ["synthetic-wake": .wake(wake)])
        let window = HostedPage.show(host, size: HostedPage.inScene(size))
        let page = try ServerUIRendererFixture.root(host)
        page.loadViewIfNeeded()
        let view = try XCTUnwrap(page.nodes["wake-face"]?.view as? UKServerUIStateTileWithFeedback)
        let legacy = try tile(in: XCTUnwrap(page.nodes["wake-legacy"]?.view as? UKServerUIBedroomControl))
        return .init(host: host, window: window, view: view, legacy: legacy, store: store, wake: wake, log: log)
    }

    func testProjectedWakeRetainsItsFaceAndReadOnlyRouteAtEveryFamilyWidthAndAX5() throws {
        let date = Date(timeIntervalSince1970: 1_794_000_000)
        let scheduled = BedroomFixtures.wakeLight(.default, now: date)
        let active = BedroomFixtures.wakeLight(.waking, now: date)
        func status(_ state: String, attributes: [String: JSONValue] = [:]) -> EntityState {
            EntityState(entityId: scheduled.entityId, state: state, attributes: active.attributes.merging(attributes) { _, next in next })
        }
        let cases: [(EntityState, String, Bool)] = [
            (active, "Active • 42%", true), (status("holding"), "Active • 42%", true),
            (status("snoozed"), "Holding Brightness", true), (status("recovering"), "Waiting to Resume", false),
            (status("scheduled", attributes: ["alarms": .array([])]), "Alarms · None Enabled", false),
            (status("scheduled", attributes: ["safety": .object(["vacation_state": "on"])]), "Vacation Mode · Runs Blocked", false),
            (status("scheduled", attributes: ["current_blockers": .array(["demo_block"])]), "Execution Blocked", false),
            (status("ramping", attributes: ["command_available": false]), "Setup · Unavailable", false),
        ]
        for size in Self.sizes {
            let mounted = try renderWake(size, status: scheduled)
            defer { mounted.window.isHidden = true }
            HostedPage.wait(0.2)
            let tile = mounted.view.tile
            let title = mounted.wake.config.title
            XCTAssertTrue(try XCTUnwrap(tile.model.subtitle).hasPrefix("Next Alarm:"))
            XCTAssertTrue(try XCTUnwrap(tile.model.subtitle).hasSuffix("• 30 min ramp"))
            XCTAssertFalse(tile.model.isActive)
            XCTAssertEqual(tile.model.subtitle, mounted.legacy.model.subtitle)
            XCTAssertEqual(tile.bounds.height, mounted.legacy.bounds.height, accuracy: 1)
            mounted.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            for (state, words, filled) in cases {
                mounted.store.apply([state])
                XCTAssertTrue(HostedPage.until {
                    tile.model.subtitle == words && tile.model.isActive == filled
                        && mounted.legacy.model.subtitle == words && mounted.legacy.model.isActive == filled
                },
                              "\(size), \(state.state): the mounted face projects the canonical provider")
                XCTAssertTrue(mounted.view.tile === tile)
                XCTAssertEqual(tile.model.family, .lights)
                XCTAssertEqual(tile.model.symbol, "sunrise")
                XCTAssertEqual(tile.model.kind, .navigate)
                let elements = try XCTUnwrap(tile.accessibilityElements)
                let body = try XCTUnwrap(elements.first as? UKTileAccessibilityElement)
                XCTAssertEqual(body.accessibilityLabel, title)
                XCTAssertEqual(body.accessibilityIdentifier, "room.card.\(title)")
                XCTAssertEqual(body.accessibilityValue, words)
                XCTAssertNil(body.accessibilityHint)
                XCTAssertEqual(body.accessibilityTraits, .button)
                XCTAssertTrue(body.accessibilityCustomActions?.isEmpty != false)
                XCTAssertEqual(elements.count, 2, "The body and subtitle are the only stops.")
                XCTAssertEqual((elements.last as? UIAccessibilityElement)?.accessibilityLabel, words)
                XCTAssertTrue(tile.model.actions.isEmpty)
                XCTAssertNil(tile.swipe)
            }
            mounted.window.layoutIfNeeded()
            XCTAssertEqual(tile.traitCollection.preferredContentSizeCategory, .accessibilityExtraExtraExtraLarge)
            XCTAssertGreaterThanOrEqual(min(tile.bounds.width, tile.bounds.height), 44)
            XCTAssertEqual(tile.bounds.height, mounted.legacy.bounds.height, accuracy: 1)
            let feedback = try XCTUnwrap(mounted.feedback)
            XCTAssertEqual(feedback.text, "Controller offline")
            XCTAssertFalse(feedback.isHidden)
            XCTAssertLessThanOrEqual(tile.convert(tile.bounds, to: mounted.view).maxY, feedback.convert(feedback.bounds, to: mounted.view).minY)
            let body = try XCTUnwrap(tile.accessibilityElements?.first as? UKTileAccessibilityElement)
            XCTAssertTrue(body.accessibilityActivate(), "An attached but unavailable Wake still opens its inspection sheet.")
            XCTAssertTrue(HostedPage.until {
                mounted.host.navigation.snapshot.presentations.last?.modalID == "modal-swatch"
                    && mounted.host.modal?.topViewController is UKServerUIPage && mounted.host.modal?.transitionCoordinator == nil
            })
            let sheet = try XCTUnwrap(mounted.host.modal?.topViewController as? UKServerUIPage)
            XCTAssertNotNil(sheet.nodes["wake-summary"])
            mounted.host.activate(.dismiss(scope: .currentModal), from: sheet)
            XCTAssertTrue(HostedPage.until { mounted.host.modal == nil })
            XCTAssertTrue(mounted.log.calls.isEmpty, "Opening the read-only surface cannot send a device command.")
        }
    }

    func testProjectedWakeRetainsLoadingAndSeparatesProviderFeedback() async throws {
        try await checkWakeFeedback(shared: false, loading: true)
    }

    func testProjectedWakeDefersToSameSourcePageFeedback() async throws {
        try await checkWakeFeedback(shared: true, loading: false)
    }

    private func checkWakeFeedback(shared: Bool, loading: Bool) async throws {
        let date = Date(timeIntervalSince1970: 1_794_000_000)
        let stock = BedroomFixtures.wakeLight(.default, now: date)
        let offline = EntityState(entityId: stock.entityId, state: "unknown")
        let mounted = try renderWake(Self.sizes[0], status: offline, sharedFeedback: shared, loading: loading)
        defer { mounted.window.isHidden = true }
        let tile = mounted.view.tile
        if loading {
            XCTAssertEqual(tile.accessibilityValue, "Loading")
            XCTAssertEqual(tile.accessibilityValue, mounted.legacy.accessibilityValue)
            mounted.store.replaceAll([offline], freshness: .live)
            let ready = await FeatureHost.settleAsync(until: { tile.accessibilityValue == "Setup · Unavailable" })
            XCTAssertTrue(ready, "The first live snapshot replaces the Loading value in place.")
        }
        let feedback = try XCTUnwrap(mounted.feedback)
        XCTAssertEqual(feedback.text, shared ? nil : "Controller offline")
        let accepted = await mounted.wake.updateDefaults(mounted.wake.live.defaults)
        XCTAssertFalse(accepted)
        let error = try XCTUnwrap(mounted.wake.error)
        XCTAssertNotEqual(error, "Controller offline")
        let showedError = await FeatureHost.settleAsync(until: {
            feedback.text == (shared ? nil : error)
                && (!shared || HostedPage.descendants(of: mounted.window).contains { ($0 as? UILabel)?.text == error })
        })
        XCTAssertTrue(showedError, "Wake error must stay separate or defer to the page's shared feedback.")
        let body = try XCTUnwrap(tile.accessibilityElements?.first as? UKTileAccessibilityElement)
        XCTAssertEqual(body.accessibilityValue, "Setup · Unavailable", "The footnote is never part of the body's value.")
        mounted.wake.clearError()
        mounted.store.apply([stock])
        let recovered = await FeatureHost.settleAsync(until: {
            feedback.isHidden && tile.model.subtitle?.hasPrefix("Next Alarm:") == true
        })
        XCTAssertTrue(recovered, "A live provider clears the offline feedback on the mounted tile.")
        XCTAssertTrue(mounted.log.calls.isEmpty)
    }

    // MARK: UX

    func testProjectedBedFaceTracksTheSignedLevelWithoutChangingNavigationOrPower() throws {
        let bed = MasterBedroom.bed(.left)
        for size in Self.sizes {
            let rendered = try renderGeneric(size, projectedFace: true)
            defer { rendered.window.isHidden = true }
            let tile = rendered.tile
            XCTAssertEqual(tile.model.family, .heating)
            rendered.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            for (level, family, value) in [("0", ColorFamily.heating, "Idle • 0"), ("-3", .cooling, "Cooling • -3")] {
                rendered.store.apply([EntityState(entityId: bed.targetLevelEntityId, state: level)])
                XCTAssertTrue(HostedPage.until { tile.model.subtitle == value && tile.model.family == family })
                XCTAssertTrue(tile.model.isActive, "\(size): idle and cooling are both filled while powered")
                XCTAssertEqual(tile.model.actions.first?.isOn, true)
            }
            rendered.store.apply([EntityState(entityId: bed.climateEntityId, state: "off")])
            XCTAssertTrue(HostedPage.until { tile.model.subtitle == "Off" && !tile.model.isActive })
            XCTAssertEqual(tile.model.family, .cooling)
            XCTAssertEqual(tile.model.actions.first?.isOn, false)
            let body = try XCTUnwrap(tile.accessibilityElements?.first as? UKTileAccessibilityElement)
            XCTAssertEqual(body.accessibilityValue, "Off")
            XCTAssertEqual(tile.traitCollection.preferredContentSizeCategory, .accessibilityExtraExtraExtraLarge)
            let disc = try XCTUnwrap(tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
            XCTAssertGreaterThanOrEqual(min(disc.bounds.width, disc.bounds.height), 44)
            XCTAssertTrue(tile.bounds.insetBy(dx: -0.5, dy: -0.5).contains(disc.convert(disc.bounds, to: tile)))
            XCTAssertTrue(body.accessibilityActivate())
            XCTAssertTrue(HostedPage.until { rendered.host.navigation.snapshot.presentations.last?.modalID == "modal-swatch" })
            XCTAssertTrue(rendered.log.calls.isEmpty)
        }
    }

    func testProjectedFaceRecoversFromLoadingAndAHeldTargetLossInPlace() throws {
        let bed = MasterBedroom.bed(.left)
        let scheduler = BedPowerManualScheduler()
        let rendered = try renderGeneric(Self.sizes[0], projectedFace: true, loading: true, scheduler: scheduler)
        defer { rendered.window.isHidden = true }
        let tile = rendered.tile
        let body = try XCTUnwrap(tile.accessibilityElements?.first as? UKTileAccessibilityElement)
        let disc = try XCTUnwrap(tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        XCTAssertEqual(body.accessibilityValue, "Loading")
        XCTAssertEqual(tile.model.family, .neutral)
        XCTAssertFalse(body.accessibilityActivate())
        XCTAssertFalse(disc.isEnabled)

        rendered.store.replaceAll(BedroomFixtures.states(.default), freshness: .live)
        XCTAssertTrue(HostedPage.until { disc.isEnabled && body.accessibilityValue == "Heating • +3" })
        rendered.store.apply([.init(entityId: bed.targetLevelEntityId, state: "unavailable")])
        HostedPage.wait(0.2)
        XCTAssertTrue(disc.isEnabled)
        XCTAssertEqual(body.accessibilityValue, "Heating • +3")

        scheduler.fireAll()
        XCTAssertTrue(HostedPage.until { !disc.isEnabled && tile.model.isUnavailable })
        XCTAssertFalse(body.accessibilityTraits.contains(.notEnabled), "Only Power is blocked when the target is lost.")
        XCTAssertEqual(body.accessibilityValue, "Unavailable")

        rendered.store.apply([.init(entityId: bed.targetLevelEntityId, state: "-3")])
        XCTAssertTrue(HostedPage.until { disc.isEnabled && body.accessibilityValue == "Cooling • -3" })
        XCTAssertEqual(tile.model.family, .cooling)
        XCTAssertTrue(rendered.log.calls.isEmpty)
    }

    func testProjectedUnavailableAndTravelerFacesKeepBodyAndDiscEligibilitySeparate() throws {
        for size in Self.sizes {
            for reason in ["target", "climate", "traveler"] {
                let rendered = try renderGeneric(size, away: reason == "traveler" ? soloTrip(home: "sam") : nil,
                                                 unavailable: reason == "target", projectedFace: true, climateUnavailable: reason == "climate")
                defer { rendered.window.isHidden = true }
                let tile = rendered.tile
                XCTAssertEqual(tile.model.family, reason == "traveler" ? .heating : .neutral)
                XCTAssertFalse(tile.model.isActive)
                XCTAssertEqual(tile.model.isUnavailable, reason != "traveler")
                XCTAssertEqual(tile.model.actions.first?.phase, .unavailable)
                let body = try XCTUnwrap(tile.accessibilityElements?.first as? UKTileAccessibilityElement)
                XCTAssertEqual(body.accessibilityTraits.contains(.notEnabled), reason == "climate")
                XCTAssertEqual(body.accessibilityActivate(), reason != "climate")
                XCTAssertTrue(rendered.log.calls.isEmpty)
            }
        }
    }

    func testProjectedHotFlashKeepsFitAndStopsTickingOnAnotherTab() async throws {
        let bed = MasterBedroom.bed(.left)
        let rendered = try renderGeneric(Self.sizes[0], projectedFace: true)
        defer { rendered.window.isHidden = true }
        let tile = rendered.tile
        let clock = rendered.host.bindings.appState
        XCTAssertFalse(clock.isSecondTicking)
        let finish = ISO8601DateFormatter().string(from: Date().addingTimeInterval(125))
        rendered.store.apply([
            EntityState(entityId: bed.hotFlashActiveEntityId, state: "on"),
            EntityState(entityId: bed.hotFlashTimerEntityId, state: "active", attributes: ["finishes_at": .string(finish)]),
        ])
        let showing = await FeatureHost.settleAsync(until: { tile.model.updatesSubtitleFrequently })
        XCTAssertTrue(showing)
        let firstText = try XCTUnwrap(tile.model.subtitle)
        XCTAssertTrue(firstText.hasSuffix(" Remaining"))
        XCTAssertTrue(tile.model.isActive)
        XCTAssertEqual(tile.model.family, .cooling)
        let candidates = tile.model.stateCandidates
        let size = tile.frame.size
        let updated = await FeatureHost.settleAsync(until: { tile.model.subtitle != firstText })
        XCTAssertTrue(updated)
        XCTAssertEqual(tile.model.stateCandidates, candidates)
        XCTAssertEqual(tile.frame.size, size)
        let body = try XCTUnwrap(tile.accessibilityElements?.first as? UKTileAccessibilityElement)
        XCTAssertTrue(body.accessibilityTraits.contains(.updatesFrequently))
        rendered.host.activate(.selectTab(tabId: "tab-beta"), from: rendered.page)
        let stopped = await FeatureHost.settleAsync(until: { !clock.isSecondTicking })
        XCTAssertTrue(stopped)
        XCTAssertTrue(rendered.log.calls.isEmpty)
    }

    /// The generic body and its provider-owned Power disc are separate 44 pt controls, with the canonical action face.
    func testGenericBedBodyOpensOnlyItsModalAndPowerKeepsItsStableIdentity() throws {
        for size in Self.sizes {
            let rendered = try renderGeneric(size)
            defer { rendered.window.isHidden = true }
            let disc = try XCTUnwrap(rendered.tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
            XCTAssertEqual(disc.accessibilityIdentifier, "generic-bed-left.action.disc:power")
            XCTAssertEqual(disc.accessibilityLabel, "Turn Off \(MasterBedroom.bed(.left).title)")
            XCTAssertTrue(disc.accessibilityTraits.contains(.button))
            XCTAssertGreaterThanOrEqual(disc.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(disc.bounds.height, 44)
            XCTAssertEqual(rendered.tile.model.actions.first?.id, "disc:power")
            XCTAssertEqual(rendered.tile.model.actions.first?.isOn, true)
            XCTAssertEqual(rendered.tile.model.actions.first?.symbol, "power")

            let body = try XCTUnwrap(rendered.tile.accessibilityElements?.first as? UKTileAccessibilityElement)
            XCTAssertTrue(body.accessibilityActivate())
            XCTAssertTrue(HostedPage.until { rendered.host.navigation.snapshot.presentations.last?.modalID == "modal-swatch" })
            XCTAssertTrue(rendered.log.calls.isEmpty)
        }
    }

    /// Stop alone asks the canonical contextual destructive question; cancel, stale phase and confirm take distinct paths.
    func testGenericBedPowerCancellationRevalidationAndControllerCommand() async throws {
        let rendered = try renderGeneric(Self.sizes[0])
        defer { rendered.window.isHidden = true }
        var failures: [UKServerUIRendererError] = []
        rendered.host.onError = { failures.append($0) }
        func disc() throws -> UKTileActionDisc {
            try XCTUnwrap(rendered.tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        }

        try disc().sendActions(for: .touchUpInside)
        var alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
        XCTAssertTrue(rendered.left.hasPendingCommands, "The typed owner reserves the intent before the first question.")
        XCTAssertEqual(alert.title, "Turn off Alex's Bed?")
        let destructive = try XCTUnwrap(alert.actions.first { $0.title == "Turn Off" })
        XCTAssertEqual(destructive.style, .destructive)
        XCTAssertEqual(alert.preferredStyle, .actionSheet)
        XCTAssertTrue(FeatureHost.answer(alert, "Cancel"))
        let cancelled = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: rendered.page) == nil })
        XCTAssertTrue(cancelled)
        XCTAssertFalse(rendered.left.hasPendingCommands)
        XCTAssertTrue(rendered.log.calls.isEmpty)

        try disc().sendActions(for: .touchUpInside)
        alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
        rendered.store.apply([.init(entityId: MasterBedroom.bed(.left).schedulePhaseEntityId, state: "dawn")])
        XCTAssertTrue(FeatureHost.answer(alert, "Turn Off"))
        let rejected = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: rendered.page) == nil })
        XCTAssertTrue(rejected)
        XCTAssertTrue(rendered.log.calls.isEmpty)
        XCTAssertEqual(failures.last?.code, .interactionBlocked)

        rendered.store.apply([.init(entityId: MasterBedroom.bed(.left).schedulePhaseEntityId, state: "asleep")])
        try disc().sendActions(for: .touchUpInside)
        alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
        XCTAssertTrue(FeatureHost.answer(alert, "Turn Off"))
        let sent = await FeatureHost.settleAsync(until: { rendered.log.calls.count == 1 })
        XCTAssertTrue(sent)
        XCTAssertEqual(rendered.log.calls, ["script.\(MasterBedroom.hotFlashBrokerScript)"])
        XCTAssertEqual(rendered.log.data.first?["action"] as? String, "power_off")
        XCTAssertEqual(rendered.log.data.first?["side"] as? String, "left")
    }

    /// Turn On is immediate, keeps the canonical face and still enters the controller's broker route.
    func testGenericBedPowerTurnOnRunsWithoutAQuestion() async throws {
        let rendered = try renderGeneric(Self.sizes[0])
        defer { rendered.window.isHidden = true }
        rendered.store.apply([.init(entityId: MasterBedroom.bed(.left).climateEntityId, state: "off")])
        let disc = try XCTUnwrap(rendered.tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        let ready = await FeatureHost.settleAsync(until: { disc.accessibilityLabel == "Turn On \(MasterBedroom.bed(.left).title)" })
        XCTAssertTrue(ready)
        XCTAssertEqual(rendered.tile.model.actions.first?.isOn, false)
        disc.sendActions(for: .touchUpInside)
        let sent = await FeatureHost.settleAsync(until: { rendered.log.calls.count == 1 })
        XCTAssertTrue(sent)
        XCTAssertNil(FeatureHost.alert(on: rendered.page))
        XCTAssertEqual(rendered.log.calls, ["script.\(MasterBedroom.hotFlashBrokerScript)"])
        XCTAssertEqual(rendered.log.data.first?["action"] as? String, "power_heat")
        XCTAssertEqual(rendered.log.data.first?["side"] as? String, "left")
    }

    /// A refused Power request rolls back, names the refusal on its tile and permits an explicit retry.
    func testGenericBedPowerRefusalUsesOnlyItsCommandFeedback() async throws {
        try await assertBedPowerRefusal(projectedFace: false)
    }

    func testProjectedBedPowerRefusalUsesOnlyItsCommandFeedback() async throws {
        try await assertBedPowerRefusal(projectedFace: true)
    }

    private func assertBedPowerRefusal(projectedFace: Bool) async throws {
        let rendered = try renderGeneric(Self.sizes[0], caller: BedPowerRefusingCaller(), projectedFace: projectedFace)
        defer { rendered.window.isHidden = true }
        let disc = try XCTUnwrap(rendered.tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        rendered.left.overlay.markFailed("target")
        await FeatureHost.settleAsync()
        XCTAssertNotEqual(rendered.tile.model.subtitle, "Didn't Respond")

        func attemptOff() async throws {
            disc.sendActions(for: .touchUpInside)
            let alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
            let presented = await FeatureHost.settleAsync(until: { alert.view.window != nil && !alert.isBeingPresented })
            XCTAssertTrue(presented)
            XCTAssertTrue(FeatureHost.answer(alert, "Turn Off"))
        }

        try await attemptOff()
        let refused = await FeatureHost.settleAsync(until: {
            rendered.host.activeAlert == nil && rendered.tile.model.subtitle == "Didn't Respond"
        })
        XCTAssertTrue(refused)
        XCTAssertEqual(rendered.log.calls.count, 1)
        XCTAssertTrue(rendered.left.isOn)
        XCTAssertTrue(disc.isEnabled)
        XCTAssertEqual(disc.accessibilityValue, "On")
        XCTAssertEqual(rendered.tile.model.actions.first?.isError, true)

        try await attemptOff()
        let retried = await FeatureHost.settleAsync(until: {
            rendered.log.calls.count == 2 && rendered.tile.model.subtitle != "Didn't Respond"
        })
        XCTAssertTrue(retried)
        XCTAssertEqual(rendered.log.data.compactMap { $0["action"] as? String }, ["power_off", "power_off"])
        XCTAssertEqual(rendered.tile.model.actions.first?.isError, false)
    }

    /// An outstanding question cannot survive replacement of its bed provider or detachment of its exact disc tile.
    func testGenericBedPowerConfirmationRevalidatesProviderAndAttachment() async throws {
        for replaceProvider in [true, false] {
            let rendered = try renderGeneric(Self.sizes[0])
            defer { rendered.window.isHidden = true }
            var failures: [UKServerUIRendererError] = []
            rendered.host.onError = { failures.append($0) }
            let disc = try XCTUnwrap(rendered.tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
            disc.sendActions(for: .touchUpInside)
            let alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
            if replaceProvider {
                let left = BedSideController(config: MasterBedroom.bed(.left), store: rendered.store, caller: rendered.log)
                let right = BedSideController(config: MasterBedroom.bed(.right), store: rendered.store, caller: rendered.log)
                rendered.host.bindings.replaceProviders(
                    bedrooms: ["synthetic-left": .bed(left), "synthetic-right": .bed(right)], remotes: [:])
            } else {
                rendered.tile.removeFromSuperview()
            }
            XCTAssertTrue(FeatureHost.answer(alert, "Turn Off"))
            let rejected = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: rendered.page) == nil })
            XCTAssertTrue(rejected)
            XCTAssertTrue(rendered.log.calls.isEmpty)
            XCTAssertEqual(failures.last?.code, .interactionBlocked)
        }
    }

    /// Unavailable and Solo Trip traveler providers keep a visible, inert Power disc while the body remains authored navigation.
    func testGenericBedPowerIsVisibleButDisabledForUnavailableAndTraveler() throws {
        for unavailable in [true, false] {
            let rendered = try renderGeneric(Self.sizes[0],
                                             away: unavailable ? nil : soloTrip(home: "sam"),
                                             unavailable: unavailable)
            defer { rendered.window.isHidden = true }
            let disc = try XCTUnwrap(rendered.tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
            XCTAssertFalse(disc.isHidden)
            XCTAssertFalse(disc.isEnabled)
            XCTAssertEqual(rendered.tile.model.actions.first?.phase, .unavailable)
            disc.sendActions(for: .touchUpInside)
            XCTAssertTrue(rendered.log.calls.isEmpty)
            let body = try XCTUnwrap(rendered.tile.accessibilityElements?.first as? UKTileAccessibilityElement)
            XCTAssertTrue(body.accessibilityActivate())
            XCTAssertTrue(rendered.log.calls.isEmpty)
        }
    }

    /// The home resident's Solo Trip side routes through the whole-bed command, never the broker script or climate service.
    func testGenericBedPowerWholeBedUsesSoloTripControllerRoute() async throws {
        let rendered = try renderGeneric(Self.sizes[0], away: soloTrip(home: "alex"))
        defer { rendered.window.isHidden = true }
        let disc = try XCTUnwrap(rendered.tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        disc.sendActions(for: .touchUpInside)
        let alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
        XCTAssertTrue(FeatureHost.answer(alert, "Turn Off"))
        let sent = await FeatureHost.settleAsync(until: { rendered.log.calls.count == 1 })
        XCTAssertTrue(sent)
        XCTAssertEqual(rendered.log.calls, ["script.demo_household_away_command"])
        XCTAssertEqual(rendered.log.data.first?["action"] as? String, "set_power")
        XCTAssertEqual(rendered.log.data.first?["enabled"] as? Bool, false)
    }

    /// Publication adoption stays pinned through the alert and network write even after the optimistic overlay expires.
    func testGenericBedPowerPinsPublicationAfterOptimismExpires() async throws {
        let store = EntityStore()
        store.replaceAll(BedroomFixtures.states(.default), freshness: .live)
        let caller = BedPowerHeldCaller()
        let scheduler = BedPowerManualScheduler()
        let left = BedSideController(config: MasterBedroom.bed(.left), store: store, caller: caller, scheduler: scheduler)
        let right = BedSideController(config: MasterBedroom.bed(.right), store: store, caller: caller, scheduler: scheduler)
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(genericPowerJSON()),
            context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop(),
            bedroomProviders: ["synthetic-left": .bed(left), "synthetic-right": .bed(right)])
        let window = HostedPage.show(host, size: HostedPage.inScene(Self.sizes[0]))
        defer { window.isHidden = true; caller.complete() }
        HostedPage.wait(0.2)
        let page = try ServerUIRendererFixture.root(host)
        let tile = try XCTUnwrap(page.nodes["generic-bed-left"]?.view as? UKGlassTileView)
        let disc = try XCTUnwrap(tile.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        var candidate = try genericPowerJSON()
        candidate = try ServerUIRendererFixture.changing(candidate,
            path: "/document/pages/0/components/0/children/0/props/discs/0/action/sourceId",
            to: "generic-right-source")

        disc.sendActions(for: .touchUpInside)
        let alert = try XCTUnwrap(FeatureHost.alert(on: page))
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication(candidate)))
        let presented = await FeatureHost.settleAsync(until: { alert.view.window != nil && !alert.isBeingPresented })
        XCTAssertTrue(presented)
        XCTAssertTrue(FeatureHost.answer(alert, "Turn Off"))
        let sent = await FeatureHost.settleAsync(until: { caller.calls.count == 1 && host.activeAlert == nil })
        XCTAssertTrue(sent)

        scheduler.fireAll()
        XCTAssertTrue(left.isOn, "the optimistic value gives way while the network request still owns the action")
        XCTAssertTrue(left.hasPendingCommands, "network lifetime still pins publication after optimism expires")
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication(candidate))) { error in
            XCTAssertEqual((error as? UKServerUIRendererError)?.pointer, "/document")
        }

        caller.complete()
        await left.waitForCalls()
        let accepted = await FeatureHost.settleAsync(until: { !left.hasPendingCommands })
        XCTAssertTrue(accepted)
        XCTAssertNoThrow(try host.validateUpdate(ServerUIRendererFixture.publication(candidate)))
    }

    /// The projection mounts the canonical dial with authored AX/copy and only one Tonight write at every family width.
    func testProjectedBedDialKeepsSignedPresentationAndScopeAtEveryFamilyWidth() async throws {
        for size in Self.sizes {
            let rendered = try render(size, bedTarget: true, projectedTarget: true, dynamicScope: true, caller: LoggingResponder())
            defer { rendered.window.isHidden = true }
            XCTAssertFalse(rendered.host.publication.capabilities.contains("sh.bed-target@1"))
            XCTAssertTrue(rendered.host.publication.capabilities.contains("sh.dial-bed-side-target@1"))

            let bed = MasterBedroom.bed(.left)
            let dial = try XCTUnwrap(
                HostedPage.descendants(of: rendered.controls[0]).compactMap { $0 as? UKDialControlView }.first)
            let content = try XCTUnwrap(dial.content)
            XCTAssertEqual(content.stoppers.first?.label, "Bed target")
            XCTAssertEqual(content.size, .modal)
            XCTAssertEqual(content.center.numberStyle, .signedLevel)
            XCTAssertEqual(try XCTUnwrap(content.reading), 1.454545, accuracy: 0.000001)
            XCTAssertEqual(dial.displayed?.stoppers.first?.value, 3)
            XCTAssertEqual(dial.displayed?.range, .init(min: -10, max: 10, step: 1))
            XCTAssertTrue(content.centerCaption(in: try XCTUnwrap(dial.displayed)).hasPrefix("Currently "))
            let handle = try XCTUnwrap(dial.handleViews["target"])
            XCTAssertEqual(handle.accessibilityLabel, "Bed target")
            XCTAssertTrue(handle.accessibilityTraits.contains(.adjustable))
            XCTAssertEqual(dial.readoutView.accessibilityLabel, "Alex's Bed target level")
            XCTAssertEqual(dial.readoutView.accessibilityValue,
                           "set to " + content.centerCaption(in: try XCTUnwrap(dial.displayed)))

            handle.accessibilityIncrement()
            let asked = await FeatureHost.settleAsync(until: {
                FeatureHost.alert(on: rendered.page)?.isBeingPresented == false && rendered.log.calls.count == 1
            })
            XCTAssertTrue(asked, "\(size): the projected target opens one scope question")
            let alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
            XCTAssertEqual(alert.message, "Alex's Bed • Asleep • +4\n"
                + "Tonight changes the current Pod target only. All Nights also becomes the Asleep setting for future nights. "
                + "Cancel keeps the new target for tonight only.")
            XCTAssertTrue(FeatureHost.answer(alert, "Tonight"))
            await FeatureHost.settleAsync()
            XCTAssertEqual(rendered.log.calls, ["script.\(bed.tonightScript)"])
            XCTAssertEqual(rendered.log.data.first?["level"] as? Double, 4)

            rendered.store.apply([.init(entityId: bed.targetLevelEntityId, state: "4",
                                         attributes: ["min": .number(-10), "max": .number(10), "step": .number(1)])])
            let echoed = await FeatureHost.settleAsync(until: {
                !rendered.left.hasPendingCommands && dial.displayed?.stoppers.first?.value == 4
            })
            XCTAssertTrue(echoed)
            XCTAssertEqual(rendered.log.calls.count, 1, "\(size): the echo is not another write or rebind")

            try XCTUnwrap(dial.handleViews["target"]).accessibilityIncrement()
            let secondQuestion = await FeatureHost.settleAsync(until: {
                FeatureHost.alert(on: rendered.page)?.isBeingPresented == false
                    && FeatureHost.alert(on: rendered.page)?.message?.hasPrefix("Alex's Bed • Asleep • +5\n") == true
                    && rendered.log.calls.count == 2
            })
            XCTAssertTrue(secondQuestion)
            XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: rendered.page)), "All Nights"))
            let recurring = await FeatureHost.settleAsync(until: { rendered.log.calls.count == 3 })
            XCTAssertTrue(recurring)
            XCTAssertEqual(rendered.log.calls.last, "input_number.set_value")
            XCTAssertEqual(rendered.log.data.last?["entity_id"] as? String, bed.stageLevelEntityIds[.asleep])
            XCTAssertEqual(rendered.log.data.last?["value"] as? Double, 5)
        }
    }

    /// A projected question cannot take an action after its provider is replaced, even while Tonight's transport is held.
    func testProjectedBedDialPinsProviderAcrossHeldScopeTransport() async throws {
        let caller = BedPowerHeldCaller()
        let rendered = try render(Self.sizes[0], bedTarget: true, projectedTarget: true,
                                  dynamicScope: true, caller: caller)
        defer { rendered.window.isHidden = true; caller.complete() }
        let dial = try XCTUnwrap(
            HostedPage.descendants(of: rendered.controls[0]).compactMap { $0 as? UKDialControlView }.first)
        try XCTUnwrap(dial.handleViews["target"]).accessibilityIncrement()
        let asked = await FeatureHost.settleAsync(until: {
            FeatureHost.alert(on: rendered.page) != nil && rendered.log.calls.count == 1
        })
        XCTAssertTrue(asked)
        let alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
        let replacement = BedroomDevices(store: rendered.store, caller: rendered.log)
        rendered.host.bindings.replaceProviders(bedrooms: [
            "synthetic-left": .bed(replacement.bed(.left)),
            "synthetic-right": .bed(replacement.bed(.right)),
            "synthetic-wake": .wake(replacement.wakeLight),
        ], remotes: [:])
        XCTAssertTrue(FeatureHost.answer(alert, "All Nights"))
        let dismissed = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: rendered.page) == nil })
        XCTAssertTrue(dismissed)
        XCTAssertEqual(rendered.log.calls, ["script.\(MasterBedroom.bed(.left).tonightScript)"])
        XCTAssertEqual(rendered.log.data.first?["level"] as? Double, 4)
        caller.complete()
        await FeatureHost.settleAsync()
        XCTAssertEqual(rendered.log.calls.count, 1, "the replaced provider cannot run the All Nights ticket")
    }

    /// A changed source cannot rebind the mounted target while its transport or echo is pending.
    func testProjectedBedDialDefersAChangedSourceUntilTransportSettles() async throws {
        let caller = BedPowerHeldCaller()
        let rendered = try render(Self.sizes[0], bedTarget: true, projectedTarget: true, caller: caller)
        defer { rendered.window.isHidden = true; caller.complete() }
        let bed = MasterBedroom.bed(.left)
        rendered.store.apply([.init(entityId: bed.schedulePhaseEntityId, state: "outside")])
        await FeatureHost.settleAsync()
        let dial = try XCTUnwrap(
            HostedPage.descendants(of: rendered.controls[0]).compactMap { $0 as? UKDialControlView }.first)
        try XCTUnwrap(dial.handleViews["target"]).accessibilityIncrement()
        let waiting = await FeatureHost.settleAsync(until: { rendered.log.calls.count == 1 })
        XCTAssertTrue(waiting)
        let changed = try publication(bedTarget: true, projectedTarget: true, targetSource: "src-right")
        XCTAssertThrowsError(try rendered.host.validateUpdate(changed)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        caller.complete()
        let settled = await FeatureHost.settleAsync(until: { !rendered.controls[0].hasTargetInteraction })
        XCTAssertTrue(settled)
        XCTAssertThrowsError(try rendered.host.validateUpdate(changed), "The promoted value still awaits its echo")
        rendered.store.apply([.init(entityId: bed.targetLevelEntityId, state: "4",
                                     attributes: ["min": .number(-10), "max": .number(10), "step": .number(1)])])
        let canReplace = await FeatureHost.settleAsync(until: { !rendered.left.hasPendingCommands })
        XCTAssertTrue(canReplace)
        XCTAssertNoThrow(try rendered.host.validateUpdate(changed))
        XCTAssertEqual(rendered.log.calls.count, 1)
    }

    /// Solo Trip keeps the traveler's projected dial read-only and pins the resident's broker revision.
    func testProjectedBedDialKeepsSoloTripOwnership() async throws {
        let traveler = try render(Self.sizes[0], bedTarget: true, projectedTarget: true,
                                  away: soloTrip(home: "sam"))
        defer { traveler.window.isHidden = true }
        let travelerDial = try XCTUnwrap(
            HostedPage.descendants(of: traveler.controls[0]).compactMap { $0 as? UKDialControlView }.first)
        XCTAssertFalse(try XCTUnwrap(travelerDial.content).enabled)
        XCTAssertTrue(travelerDial.handleViews.isEmpty)
        XCTAssertTrue(traveler.log.calls.isEmpty)

        let resident = try render(Self.sizes[0], bedTarget: true, projectedTarget: true,
                                  dynamicScope: true, away: soloTrip(home: "alex"))
        defer { resident.window.isHidden = true }
        let dial = try XCTUnwrap(
            HostedPage.descendants(of: resident.controls[0]).compactMap { $0 as? UKDialControlView }.first)
        try XCTUnwrap(dial.handleViews["target"]).accessibilityIncrement()
        let asked = await FeatureHost.settleAsync(until: {
            FeatureHost.alert(on: resident.page) != nil && resident.log.calls.count == 1
        })
        XCTAssertTrue(asked)
        XCTAssertEqual(resident.log.calls, ["script.demo_household_away_command"])
        XCTAssertEqual(resident.log.data.first?["action"] as? String, "set_tonight_level")
        XCTAssertEqual(resident.log.data.first?["expected_revision"] as? Int, 5)
        let alert = try XCTUnwrap(FeatureHost.alert(on: resident.page))
        resident.store.apply([soloTrip(home: "alex", revision: 6)])
        let dismissed = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: resident.page) == nil })
        XCTAssertTrue(dismissed)
        XCTAssertTrue(FeatureHost.answer(alert, "All Nights", dismissing: false))
        await FeatureHost.settleAsync()
        XCTAssertEqual(resident.log.calls.count, 1, "the superseded broker revision cannot add a stage write")
    }

    /// A refused projected write returns to live, uses authored value copy, and a changed grid drops an old gesture.
    func testProjectedBedDialRefusalAndGridInvalidation() async throws {
        let refused = try render(Self.sizes[0], bedTarget: true, projectedTarget: true,
                                 caller: BedPowerRefusingCaller())
        defer { refused.window.isHidden = true }
        let bed = MasterBedroom.bed(.left)
        refused.store.apply([.init(entityId: bed.schedulePhaseEntityId, state: "outside")])
        await FeatureHost.settleAsync()
        let dial = try XCTUnwrap(
            HostedPage.descendants(of: refused.controls[0]).compactMap { $0 as? UKDialControlView }.first)
        try XCTUnwrap(dial.handleViews["target"]).accessibilityIncrement()
        XCTAssertEqual(dial.displayed?.stoppers.first?.value, 4)
        await refused.left.waitForCalls()
        let feedback = await FeatureHost.settleAsync(until: {
            HostedPage.descendants(of: refused.controls[0]).compactMap { ($0 as? UILabel)?.text }
                .contains("Bed target +4 did not respond.")
        })
        XCTAssertTrue(feedback, "the failed target uses its authored value copy")
        XCTAssertEqual(dial.displayed?.stoppers.first?.value, 3, "the dial gives the pending value back to the controller")
        XCTAssertEqual(refused.log.calls, ["script.\(bed.outsideScheduleScript)"])
        XCTAssertNil(FeatureHost.alert(on: refused.page))

        let stale = try render(Self.sizes[0], bedTarget: true, projectedTarget: true)
        defer { stale.window.isHidden = true }
        let staleDial = try XCTUnwrap(
            HostedPage.descendants(of: stale.controls[0]).compactMap { $0 as? UKDialControlView }.first)
        let handle = try XCTUnwrap(staleDial.handleViews["target"])
        let face = try XCTUnwrap(handle.coordinateSpaceView)
        let range = try XCTUnwrap(staleDial.displayed?.range)
        let level = try XCTUnwrap(staleDial.displayed?.stoppers.first?.value)
        let side = face.bounds.width - ThermostatDial.gutter * 2
        let point = ThermostatDialGeometry(min: range.min, max: range.max, step: range.step)
            .point(for: level + range.step, side: side)
        let moved = CGPoint(x: point.x + ThermostatDial.gutter, y: point.y + ThermostatDial.gutter)
        handle.onDrag(moved)
        XCTAssertTrue(staleDial.isEditing)
        stale.store.apply([.init(entityId: bed.targetLevelEntityId, state: "3", attributes: [
            "min": .number(-10), "max": .number(10), "step": .number(2),
        ])])
        let invalidated = await FeatureHost.settleAsync(until: { !staleDial.isEditing })
        XCTAssertTrue(invalidated)
        handle.onEnd(moved)
        await FeatureHost.settleAsync()
        XCTAssertTrue(stale.log.calls.isEmpty)
    }

    /// A settled Bed dial has an adjustable signed value; changing phase during a drag cannot edit the new phase.
    func testBedDialCancelsAnOldDragAndSendsOneFreshAdjustmentAtEachWidth() async throws {
        for size in Self.sizes {
            for projected in [false, true] {
                let rendered = try render(size, bedTarget: true, projectedTarget: projected)
                defer { rendered.window.isHidden = true }
                let bed = MasterBedroom.bed(.left)
                rendered.store.apply([.init(entityId: bed.schedulePhaseEntityId, state: "asleep")])
                await FeatureHost.settleAsync()
                let dial = try XCTUnwrap(HostedPage.descendants(of: rendered.controls[0]).compactMap { $0 as? UKDialControlView }.first)
                let content = try XCTUnwrap(dial.content)
                XCTAssertEqual(try XCTUnwrap(content.stoppers.first).trail, .none)
                XCTAssertEqual(content.captionSymbol, "thermometer.medium")
                XCTAssertTrue(content.centerCaption(in: try XCTUnwrap(dial.displayed)).hasPrefix("Currently "))
                let handle = try XCTUnwrap(dial.handleViews["target"])
                XCTAssertTrue(handle.accessibilityTraits.contains(.adjustable), "\(size): the target is adjustable")
                XCTAssertEqual(handle.accessibilityLabel, projected ? "Bed target" : "Bed setting target level")
                XCTAssertGreaterThanOrEqual(handle.bounds.height, 44)
                let face = try XCTUnwrap(handle.coordinateSpaceView)
                let range = try XCTUnwrap(dial.displayed?.range)
                let level = try XCTUnwrap(dial.displayed?.stoppers.first?.value)
                let side = face.bounds.width - ThermostatDial.gutter * 2
                let point = ThermostatDialGeometry(min: range.min, max: range.max, step: range.step)
                    .point(for: level + range.step, side: side)
                let moved = CGPoint(x: point.x + ThermostatDial.gutter, y: point.y + ThermostatDial.gutter)
                handle.onDrag(moved)
                XCTAssertTrue(dial.isEditing)
                XCTAssertEqual(dial.displayed?.stoppers.first?.value, level + range.step)

                rendered.store.apply([.init(entityId: bed.schedulePhaseEntityId, state: "outside")])
                let stopped = await FeatureHost.settleAsync(until: { !dial.isEditing })
                XCTAssertTrue(stopped)
                handle.onEnd(moved)
                await FeatureHost.settleAsync()
                XCTAssertTrue(rendered.log.calls.isEmpty)
                XCTAssertEqual(dial.displayed?.stoppers.first?.value, level)

                try XCTUnwrap(dial.handleViews["target"]).accessibilityIncrement()
                let sent = await FeatureHost.settleAsync(until: { rendered.log.calls.count == 1 })
                XCTAssertTrue(sent)
                XCTAssertEqual(rendered.log.calls, ["script.\(bed.outsideScheduleScript)"])
                XCTAssertEqual(rendered.log.data.first?["level"] as? Double, level + range.step)
            }
        }
    }

    /// The authored target question shows the exact pending provider/phase/level snapshot; Cancel retains tonight's already-sent level.
    func testBedScopeShowsSnapshotCopyAndCancelKeepsTonightAtEveryFamilyWidth() async throws {
        for size in Self.sizes {
            let rendered = try render(size, bedTarget: true, dynamicScope: true)
            defer { rendered.window.isHidden = true }
            let bed = MasterBedroom.bed(.left)
            rendered.store.apply([.init(entityId: bed.schedulePhaseEntityId, state: "asleep")])
            await FeatureHost.settleAsync()
            let dial = try XCTUnwrap(HostedPage.descendants(of: rendered.controls[0]).compactMap { $0 as? UKDialControlView }.first)
            let handle = try XCTUnwrap(dial.handleViews["target"])
            handle.accessibilityIncrement()

            let asked = await FeatureHost.settleAsync(until: {
                FeatureHost.alert(on: rendered.page) != nil && rendered.log.calls.count == 1
            })
            XCTAssertTrue(asked, "\(size): the target opened one scope question")
            let alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
            XCTAssertEqual(alert.title, "Set Bed Temperature")
            XCTAssertEqual(alert.message, "Alex's Bed • Asleep • +4\n"
                + "Tonight changes the current Pod target only. All Nights also becomes the Asleep setting for future nights. "
                + "Cancel keeps the new target for tonight only.")
            XCTAssertEqual(alert.actions.map(\.title), ["Tonight", "All Nights", "Cancel"])

            XCTAssertTrue(FeatureHost.answer(alert, "Cancel"))
            let dismissed = await FeatureHost.settleAsync(until: {
                FeatureHost.alert(on: rendered.page) == nil
            })
            XCTAssertTrue(dismissed, "\(size): Cancel dismisses the scope question")
            XCTAssertEqual(rendered.log.calls, ["script.\(bed.tonightScript)"])
            XCTAssertEqual(rendered.log.data.first?["level"] as? Double, 4)
        }
    }

    /// A contextual question stays on the initiating dial. Neither a phase change nor a detached dial may answer an old question.
    func testBedScopeCannotSaveAllNightsAfterPhaseChangeOrDetachAtEveryFamilyWidth() async throws {
        for size in Self.sizes {
            let rendered = try render(size, bedTarget: true, dynamicScope: true)
            defer { rendered.window.isHidden = true }
            let bed = MasterBedroom.bed(.left)
            let control = rendered.controls[0]
            let dial = try XCTUnwrap(HostedPage.descendants(of: control).compactMap { $0 as? UKDialControlView }.first)
            for detach in [false, true] {
                rendered.window.traitOverrides.preferredContentSizeCategory = detach ? .accessibilityExtraExtraExtraLarge : .large
                rendered.store.apply([.init(entityId: bed.schedulePhaseEntityId, state: "asleep")])
                await FeatureHost.settleAsync()
                let handle = try XCTUnwrap(dial.handleViews["target"])
                handle.accessibilityIncrement()
                let expectedCalls = detach ? 2 : 1
                let asked = await FeatureHost.settleAsync(until: {
                    FeatureHost.alert(on: rendered.page) != nil && rendered.log.calls.count == expectedCalls
                })
                XCTAssertTrue(asked, "\(size): one question for the initiating adjustment")
                let alert = try XCTUnwrap(FeatureHost.alert(on: rendered.page))
                if detach, #available(iOS 26.0, *) {
                    XCTAssertFalse(alert.popoverPresentationController?.sourceView === dial, "\(size): AX text uses no dial anchor")
                } else {
                    let popover = try XCTUnwrap(alert.popoverPresentationController)
                    XCTAssertTrue(popover.sourceView === dial)
                    XCTAssertTrue(popover.sourceRect.intersects(handle.convert(handle.bounds, to: dial)))
                }

                if detach {
                    control.removeFromSuperview()
                } else {
                    rendered.store.apply([.init(entityId: bed.schedulePhaseEntityId, state: "outside")])
                }
                let dismissed = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: rendered.page) == nil })
                XCTAssertTrue(dismissed, "\(size): the invalid scope closed")
                XCTAssertTrue(FeatureHost.answer(alert, "All Nights", dismissing: false))
                await FeatureHost.settleAsync()
                XCTAssertEqual(rendered.log.calls, Array(repeating: "script.\(bed.tonightScript)", count: expectedCalls))
            }
        }
    }

    /// An ordinary live change repaints the retained tile without a hot-flash countdown running.
    func testBedTileRepaintsAndSpeaksLivePowerChangesWithoutACountdown() throws {
        for size in Self.sizes {
            let rendered = try render(size)
            defer { rendered.window.isHidden = true }
            let control = rendered.controls[0]
            let bed = try XCTUnwrap(MasterBedroom.beds.first { $0.side == .left })
            let glass = try tile(in: control)
            let previousSubtitle = glass.model.subtitle
            XCTAssertTrue(glass.model.isActive, "\(size): the synthetic bed starts heating")
            XCTAssertNotEqual(previousSubtitle, "Off")

            rendered.store.apply([EntityState(entityId: bed.climateEntityId, state: "off")])
            let repainted = HostedPage.until { glass.model.subtitle == "Off" }
            guard repainted else {
                XCTFail("\(size): the retained tile did not render the live Off state")
                continue
            }
            XCTAssertTrue(try tile(in: control) === glass)
            XCTAssertFalse(glass.model.isActive)
            let body = try XCTUnwrap(glass.accessibilityElements?.first as? NSObject)
            XCTAssertEqual(body.accessibilityValue, "Off")

            rendered.store.apply([EntityState(entityId: bed.climateEntityId, state: "auto")])
            XCTAssertTrue(HostedPage.until { glass.model.subtitle == previousSubtitle && glass.model.isActive })
            XCTAssertEqual(body.accessibilityValue, previousSubtitle)
        }
    }

    /// UX: every tile the control draws has its tile's height, the glass fills it, no two tiles overlap, and the page scrolls past them.
    func testBedAndWakeTilesHaveHeightAndNothingOverlapsAtEveryFamilyWidth() throws {
        for size in Self.sizes {
            let rendered = try render(size)
            defer { rendered.window.isHidden = true }
            var frames: [CGRect] = []
            for control in rendered.controls {
                let tile = try tile(in: control)
                let host = try XCTUnwrap(tile.superview as? UKMeasuredView<UKGlassTileView>)
                let frame = control.convert(control.bounds, to: nil)
                XCTAssertGreaterThanOrEqual(tile.frame.height, 44, "\(size): the tile has height, not 0 pt: \(tile.frame)")
                XCTAssertGreaterThanOrEqual(frame.height, host.frame.height - 0.5, "\(size): the control holds its tile")
                XCTAssertEqual(tile.frame.height, host.frame.height, accuracy: 0.5, "\(size): the canonical tile fills its host")
                XCTAssertGreaterThan(tile.frame.width, 100, "\(size): the tile has width: \(tile.frame)")
                frames.append(frame)
            }
            for (index, frame) in frames.enumerated() {
                for other in frames[(index + 1)...] {
                    XCTAssertTrue(frame.insetBy(dx: 1, dy: 1).intersection(other.insetBy(dx: 1, dy: 1)).isNull, "\(size): tiles do not overlap: \(frame) \(other)")
                }
            }
            let scroll = try XCTUnwrap(HostedPage.descendants(of: rendered.page.view).compactMap { $0 as? UKPageScrollView }.first)
            let bottom = rendered.controls.map { scroll.convert($0.bounds, from: $0).maxY }.max() ?? 0
            XCTAssertGreaterThanOrEqual(scroll.contentSize.height, bottom - 1, "\(size): the page holds every tile")
        }
    }

    /// UX: on a wide window the grid places the two bed tiles side by side; on a narrow one it stacks them. Either way each is the width
    /// of its track and shows the tile's own minimum.
    func testBedTilesShareARowOnlyWhenTheGridHasRoom() throws {
        for size in Self.sizes {
            let rendered = try render(size)
            defer { rendered.window.isHidden = true }
            let left = rendered.controls[0].convert(rendered.controls[0].bounds, to: nil)
            let right = rendered.controls[1].convert(rendered.controls[1].bounds, to: nil)
            let minimum = try tile(in: rendered.controls[0]).gridMinimumWidth
            let sideBySide = abs(left.minY - right.minY) < 1
            if sideBySide {
                XCTAssertGreaterThanOrEqual(left.width, minimum - 0.5, "\(size): each track holds the tile's minimum")
            } else {
                XCTAssertEqual(left.minX, right.minX, accuracy: 1, "\(size): stacked tiles share a left edge")
            }
            if size.width >= 744 { XCTAssertTrue(sideBySide, "\(size): the grid has room for two columns") }
        }
    }

    /// UX: the control reports the minimum width of its tile (the grid reads it to choose the tracks), as a tile placed directly does.
    func testControlForwardsItsTilesMinimumWidth() throws {
        let rendered = try render(Self.sizes[0])
        defer { rendered.window.isHidden = true }
        for control in rendered.controls {
            let tile = try tile(in: control)
            XCTAssertEqual(control.gridMinimumWidth, tile.gridMinimumWidth, "the control wraps its canonical tile's minimum")
        }
    }

    // MARK: Accessibility

    /// Accessibility: each tile is in the tree as a named button at least 44 pt tall, drawn and not a zero-height frame.
    func testTilesAreNamedButtonsAtLeast44PointTallAtEveryFamilyWidth() throws {
        for size in Self.sizes {
            let rendered = try render(size)
            defer { rendered.window.isHidden = true }
            for control in rendered.controls {
                let glass = try tile(in: control)
                // A tile with a subtitle is a container whose first element is the body; one without is the element itself.
                let elements: [Any] = glass.isAccessibilityElement ? [glass] : (glass.accessibilityElements ?? [])
                let body = try XCTUnwrap(elements.first as? NSObject, "\(size): the tile reaches VoiceOver")
                let label = try XCTUnwrap(body.accessibilityLabel, "\(size): the tile is named")
                XCTAssertTrue(label.contains(glass.model.title), "\(size): the title is in the label: \(label)")
                XCTAssertTrue(body.accessibilityTraits.contains(.button), "\(size): \(label) is a button")
                XCTAssertEqual((body as? UIAccessibilityIdentification)?.accessibilityIdentifier, glass.model.identifier,
                               "\(size): \(label) keeps its tile identifier")
                XCTAssertEqual(glass.model.identifier, "room.card.\(glass.model.title)", "\(size): the legacy identifier is unchanged")
                XCTAssertEqual(glass.model.kind, .navigate, "\(size): \(label) remains a navigation tile")
                XCTAssertGreaterThanOrEqual(glass.convert(glass.bounds, to: nil).height, 44, "\(size): \(label) is drawn")
            }
        }
    }

    // MARK: Scroll cost

    /// UX: scrolling the page lays it out on every frame and measures no bedroom control again.
    func testScrollingMeasuresNoBedroomControlAgain() throws {
        let rendered = try render(Self.sizes[0])
        defer { rendered.window.isHidden = true }
        let scroll = try XCTUnwrap(HostedPage.descendants(of: rendered.page.view).compactMap { $0 as? UKPageScrollView }.first)
        let before = rendered.controls.map(\.fitCache.fits)
        for frame in 1...40 {
            scroll.contentOffset = CGPoint(x: 0, y: CGFloat(frame))
            scroll.setNeedsLayout()
            scroll.layoutIfNeeded()
        }
        XCTAssertEqual(rendered.controls.map(\.fitCache.fits), before, "no control was measured by a scroll")
    }
}
