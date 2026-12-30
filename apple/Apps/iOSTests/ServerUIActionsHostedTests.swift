@testable import HassCore
import HassDesign
import os
import UIKit
import XCTest
@testable import HassUI

// MARK: - Authored rules, calls and bound controls

/// Hosted journeys for `visibleWhen`, `call-service` and `bound-control` (note 06). Each runs unchanged at the widths of the parent's
/// iPhone, Duo (folded and unfolded) and iPad destinations.
@MainActor
final class ServerUIActionsHostedTests: XCTestCase {
    /// One width per family: iPhone, Duo folded, Duo unfolded, iPad.
    private static let widths: [CGFloat] = [390, 540, 720, 1024]

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    // MARK: Fixture

    private static let bound = ["sh.bound-control@1", "sh.call-service@1", "sh.operands@1"]
    private static let fan = "fan.demo_bath_fan"

    private static func call(_ service: String, optimistic: String? = nil, confirmed: Bool = false, data: String = "") -> String {
        let optimistic = optimistic.map { ",\"optimistic\":[{\"sourceId\":\"guest-fan\",\"value\":\"\($0)\",\"revertAfterSeconds\":30,\"failsOnTimeout\":false}]" } ?? ""
        let confirmation = confirmed ? ",\"confirmation\":{\"type\":\"additional\",\"style\":\"alert\",\"title\":\"Are you sure?\",\"message\":\"It runs now.\",\"confirmLabel\":\"Do it\",\"cancelLabel\":\"Cancel\",\"destructive\":false,\"exemptUserIds\":[\"nobody\"]}" : ""
        return "{\"type\":\"call-service\",\"domain\":\"fan\",\"service\":\"\(service)\",\"target\":{\"entity_id\":{\"type\":\"literal\",\"value\":\"\(fan)\"}}\(data)\(optimistic)\(confirmation)}"
    }

    private static let isOn = "{\"type\":\"state\",\"sourceId\":\"guest-fan\",\"path\":[\"state\"],\"in\":[\"on\"]}"

    private static func row(id: String, surface: String = "row", on: String, off: String) -> String {
        "{\"id\":\"\(id)\",\"title\":\"Guest Fan\",\"type\":\"bound-control\",\"layout\":{\"span\":1},\"props\":{\"kind\":\"toggle\",\"surface\":\"\(surface)\",\"isOn\":\(isOn),\"unavailableText\":\"Unavailable\"},\"icon\":{\"type\":\"sf-symbol\",\"name\":\"fan\",\"rendering\":\"canonical\",\"unavailable\":\"reject\"},\"onAction\":\(on),\"offAction\":\(off)}"
    }

    private static let note = "{\"id\":\"note\",\"title\":\"Note\",\"type\":\"text\",\"layout\":{\"span\":1},\"visibleWhen\":\(isOn),\"props\":{\"value\":{\"type\":\"literal\",\"value\":\"Running\"},\"style\":\"body\",\"unavailableText\":\"None\"}}"

    private static let kick = "{\"id\":\"kick\",\"title\":\"Kick\",\"type\":\"bound-control\",\"layout\":{\"span\":1},\"props\":{\"kind\":\"button\",\"unavailableText\":\"U\"},\"action\":\(call("turn_on", confirmed: true))}"

    private static func button(id: String, action: String, enabledWhen: String? = nil) -> String {
        let rule = enabledWhen.map { ",\"enabledWhen\":\($0)" } ?? ""
        return "{\"id\":\"\(id)\",\"title\":\"Kick\",\"type\":\"bound-control\",\"layout\":{\"span\":1}\(rule),\"props\":{\"kind\":\"button\",\"unavailableText\":\"U\"},\"action\":\(action)}"
    }

    private static func publication(components: [String], sources: [String] = [],
                                    capabilities: [String] = bound) throws -> ServerUICompositionPublication {
        var root = try ServerUIRendererFixture.json()
        let decoder = JSONDecoder()
        func json(_ text: String) throws -> JSONValue { try decoder.decode(JSONValue.self, from: Data(text.utf8)) }
        let original = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(original + components.map(json)))
        let existing = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        let extra = ["{\"id\":\"guest-fan\",\"kind\":\"ha-entity\",\"entityId\":{\"type\":\"literal\",\"value\":\"\(fan)\"}}"] + sources
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(existing + extra.map(json)))
        let allowed = ServerUICompositionPublication.firstSliceCapabilities + capabilities
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities",
                                                     to: .array(Array(Set(allowed)).sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(root)
    }

    private func renderer(width: CGFloat, state: String = "off", components: [String], sources: [String] = [], caller: HostedCaller,
                           entities: [EntityState] = [], capabilities more: [String], localState: [JSONValue] = [], seed: String? = nil,
                           edit: (JSONValue) throws -> JSONValue = { $0 }) async throws -> (UKServerUIRenderer, EntityStore, UIWindow) {
        var root = try ServerUIRendererFixture.json()
        let decoder = JSONDecoder()
        func json(_ text: String) throws -> JSONValue { try decoder.decode(JSONValue.self, from: Data(text.utf8)) }
        let original = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(original + components.map(json)))
        let existing = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        let extra = ["{\"id\":\"guest-fan\",\"kind\":\"ha-entity\",\"entityId\":{\"type\":\"literal\",\"value\":\"\(Self.fan)\"}}"] + sources
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(existing + extra.map(json)))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities + more
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(Array(Set(capabilities)).sorted().map(JSONValue.string)))
        if !localState.isEmpty {
            let fields = root["document"]?["localState"]?.array ?? []
            root = try ServerUIRendererFixture.changing(root, path: "/document/localState", to: .array(fields + localState))
        }
        root = try edit(root)
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off"), EntityState(entityId: Self.fan, state: state)] + entities)
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root),
                                          context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop())
        host.viewerSource.seed(userID: seed)
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 900)))
        await HostedPage.pump(passes: 3)
        return (host, store, window)
    }

    /// Lets the observation hops the last change started land. The bound nodes have no common "done" flag across tests, so this
    /// suspends for a few passes (a suspension runs the main-actor tasks a spin would starve); a test that can name the state it
    /// waits for uses ``HostedPage/settle(passes:step:_:)`` instead.
    private func settle() async {
        for _ in 0..<6 { await Task.yield() }
        await HostedPage.pump(passes: 3)
    }

    private static func repeatRecord(at: String, id: String? = nil, position: Int,
                                     value: Double? = nil, label: String? = "enabled") -> JSONValue {
        var record: [String: JSONValue] = [
            "id": .string(id ?? at),
            "at": .string(at),
            "position": .number(Double(position)),
        ]
        if let value { record["value"] = .number(value) }
        if let label { record["label"] = .string(label) }
        return .object(record)
    }

    private func repeatRenderer(records: [JSONValue], caller: HostedCaller,
                                authoredControl: JSONValue? = nil, constantRecordIdentity: Bool = false,
                                viewerID: String? = nil) async throws
        -> (UKServerUIRenderer, ServerUIRowCollection, UKServerUIPage, UKRepeatView, UIWindow) {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var root = try JSONDecoder().decode(
            JSONValue.self,
            from: Data(contentsOf: apple.appendingPathComponent(
                "Tests/HassCoreTests/ContractCorpus/accept/repeat-vertical.json")))
        let pages = try XCTUnwrap(root["document"]?["pages"]?.array)
        let originalFirst = try XCTUnwrap(pages[0]["components"]?.array)
        guard case .object(var repeatNode) = try XCTUnwrap(pages[2]["components"]?.array?.first) else {
            throw XCTSkip("the accepted repeat fixture did not have the expected first component")
        }
        let control = if let authoredControl { authoredControl } else {
            try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"id":"fan-row","title":"Guest Fan","type":"bound-control","layout":{"span":1},
         "enabledWhen":{"condition":{"type":"all","of":[
           {"type":"compare","op":"eq","left":{"type":"item","path":["position"]},"right":{"type":"index"}},
           {"type":"compare","op":"eq","left":{"type":"item","path":["label"]},"right":{"type":"literal","value":"enabled"}}]},
           "whenUnknown":"keep"},
         "props":{"kind":"toggle","surface":"row",
                  "isOn":{"type":"compare","op":"eq","left":{"type":"item","path":["value"]},"right":{"type":"literal","value":1}},
                  "unavailableText":"Unavailable"},
         "onAction":{"type":"call-service","domain":"fan","service":"turn_on",
                     "target":{"entity_id":{"type":"literal","value":"\(Self.fan)"}},
                     "data":{"type":"object","fields":{"at":{"type":"item","path":["at"]},"position":{"type":"index"},
                                                       "requested":{"type":"control"}}}},
         "offAction":{"type":"call-service","domain":"fan","service":"turn_off",
                      "target":{"entity_id":{"type":"literal","value":"\(Self.fan)"}},
                      "data":{"type":"object","fields":{"at":{"type":"item","path":["at"]},"position":{"type":"index"},
                                                        "requested":{"type":"control"}}}}}
        """.utf8))
        }
        repeatNode["children"] = .array([control])
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array([.object(repeatNode)]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/2/components", to: .array(originalFirst))
        var existingSources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        let seriesIndex = try XCTUnwrap(existingSources.firstIndex { $0["id"] == .string("series") })
        guard case .object(var series) = existingSources[seriesIndex],
              case .object(var inputs)? = series["inputs"],
              case .array(var steps)? = inputs["steps"],
              case .object(var mapped) = steps.last,
              case .object(var fields)? = mapped["fields"],
              case .object(var schema)? = inputs["schema"],
              case .object(var itemSchema)? = schema["of"],
              case .object(var schemaFields)? = itemSchema["fields"] else {
            throw XCTSkip("the repeat fixture no longer has the expected map and record schema")
        }
        fields["id"] = constantRecordIdentity
            ? .object(["type": .string("literal"), "value": .string("one-row")])
            : .object(["type": .string("item"), "path": .array([.string("datetime")])])
        mapped["fields"] = .object(fields)
        steps[steps.count - 1] = .object(mapped)
        inputs["steps"] = .array(steps)
        schemaFields["id"] = .object(["shape": .object(["kind": .string("string")])])
        itemSchema["fields"] = .object(schemaFields)
        schema["of"] = .object(itemSchema)
        inputs["schema"] = .object(schema)
        series["inputs"] = .object(inputs)
        existingSources[seriesIndex] = .object(series)
        let buttonRule = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"id":"button-rule","kind":"ha-entity","entityId":{"type":"literal","value":"switch.demo_button_rule"}}
        """.utf8))
        root = try ServerUIRendererFixture.changing(
            root, path: "/document/dataSources", to: .array(existingSources + [buttonRule]))
        var added = Self.bound
        if control["enabledWhen"] != nil { added += ["sh.conditions@1", "sh.enabled-when@1"] }
        let replaced = Set(["sh.rules@1", "sh.stack@1", "sh.text-style@1"])
        let capabilities = Set(try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string)
            .filter { !replaced.contains($0) } + added)
        root = try ServerUIRendererFixture.changing(
            root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
        let collection = ServerUIRowCollection()
        try collection.apply(records: records, phase: .ready)
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_button_rule", state: "enabled")])
        let host = try UKServerUIRenderer(
            publication: ServerUIRendererFixture.publication(root),
            context: UKContext(store: store, caller: caller),
            backdrop: ServerUIRendererFixture.backdrop(),
            collections: ["series": collection])
        host.viewerSource.seed(userID: viewerID)
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 900)))
        await HostedPage.pump(passes: 3)
        let page = try ServerUIRendererFixture.root(host)
        let repeatView = try XCTUnwrap(page.nodes["items"]?.view as? UKRepeatView)
        return (host, collection, page, repeatView, window)
    }

    private static func number(_ value: (any Sendable)?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let number = value as? Int { return Double(number) }
        if let number = value as? Double { return number }
        return nil
    }

    // MARK: visibleWhen

    func testVisibleWhenTogglesInPlaceAndTheGridReflows() async throws {
        for width in Self.widths {
            let (host, store, window) = try await renderer(width: width, components: [Self.note], caller: HostedCaller(), capabilities: ["sh.visible-when@1"])
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let view = try XCTUnwrap(page.nodes["note"]?.view)
            XCTAssertTrue(view.isHidden, "off: the rule says hidden (width \(width))")
            store.apply([EntityState(entityId: Self.fan, state: "on")])
            await settle()
            XCTAssertFalse(view.isHidden)
            XCTAssertTrue(page.nodes["note"]?.view === view, "the node is the same view: no reload")
            page.view.layoutIfNeeded()
            XCTAssertGreaterThan(view.frame.height, 0)
            store.apply([EntityState(entityId: Self.fan, state: "off")])
            await settle()
            XCTAssertTrue(view.isHidden)
            // `unavailable` keeps what was last shown (the default whenUnknown).
            store.apply([EntityState(entityId: Self.fan, state: "on")])
            await settle()
            store.apply([EntityState(entityId: Self.fan, state: "unavailable")])
            await settle()
            XCTAssertFalse(view.isHidden, "an unknown answer leaves the node as it was")
            HostedPage.hideTracked()
        }
    }

    /// A section draws its own header and footer after its rule first answers; doing so must not show it again.
    func testASectionFollowsItsRuleFromTheFirstLoad() async throws {
        let child = Self.note.replacingOccurrences(of: ",\"visibleWhen\":\(Self.isOn)", with: "")
        let row = Self.row(id: "row", on: Self.call("turn_on"), off: Self.call("turn_off"))
        for (style, child) in [("plain", child), ("module-list", row)] {
            let section = "{\"id\":\"group\",\"title\":\"Group\",\"type\":\"section\",\"layout\":{\"span\":1},\"visibleWhen\":\(Self.isOn),\"props\":{\"style\":\"\(style)\",\"density\":\"thin\",\"hasGlyphs\":false,\"header\":\"Group\",\"footer\":\"\",\"spacing\":{\"type\":\"token\",\"name\":\"m\"}},\"children\":[\(child)]}"
            for width in Self.widths {
                let (host, store, window) = try await renderer(width: width, components: [section], caller: HostedCaller(), capabilities: ["sh.section@1", "sh.visible-when@1"] + (style == "plain" ? [] : Self.bound))
                defer { window.isHidden = true }
                let page = try ServerUIRendererFixture.root(host)
                let view = try XCTUnwrap(page.nodes["group"]?.view)
                XCTAssertTrue(view.isHidden, "off at the first load (\(style), width \(width))")
                store.apply([EntityState(entityId: Self.fan, state: "on")])
                await settle()
                XCTAssertFalse(view.isHidden, "\(style), width \(width)")
                page.view.layoutIfNeeded()
                XCTAssertGreaterThan(view.frame.height, 0)
                store.apply([EntityState(entityId: Self.fan, state: "off")])
                await settle()
                XCTAssertTrue(view.isHidden, "\(style), width \(width)")
                HostedPage.hideTracked()
            }
        }
    }

    // MARK: - Headless deferred bound-call admission

    private struct ConfirmationReader {
            var owner: String?
            var currentOn: Bool?
            var enabled = true
            var onAction = "fan.turn_on"
            var operand = "fresh"
        }

        private final class ConfirmationRecorder {
            var calls: [String] = []
        }

        func testValidDeferredConfirmationReadsFreshOperandsAndRestoresScope() {
            let scope = FictionalScope()
            var reader = ConfirmationReader(owner: "row-a", currentOn: false)
            let recorder = ConfirmationRecorder()
            let confirmation = UKServerUIBoundToggleConfirmation(
                requestedOn: true, slot: "on", action: "fan.turn_on")
            let deferred = UKServerUIDeferredCallConfirmation<String>(
                revision: 7,
                currentRevision: { 7 },
                resolve: {
                    scope.withCurrentCell("row-a") {
                        guard confirmation.admits(ownerIsCurrent: reader.owner == "row-a",
                                                   enabled: reader.enabled,
                                                   currentOn: reader.currentOn,
                                                   currentAction: reader.onAction) else { return nil }
                        return "\(reader.onAction):\(reader.operand)"
                    }
                })

            XCTAssertNil(recorder.calls.first)
            reader.operand = "after-confirm"
            if let resolved = deferred.resolved() { recorder.calls.append(resolved) }
            XCTAssertEqual(recorder.calls, ["fan.turn_on:after-confirm"])
            XCTAssertEqual(scope.current, "outer")
        }

        func testStaleOrChangedBoundSenderCannotReachTheRecorder() {
            let cases: [(String, ConfirmationReader)] = [
                ("unknown", ConfirmationReader(owner: "row-a", currentOn: nil)),
                ("already satisfied", ConfirmationReader(owner: "row-a", currentOn: true)),
                ("disabled rule", ConfirmationReader(owner: "row-a", currentOn: false, enabled: false)),
                ("changed owner", ConfirmationReader(owner: "row-b", currentOn: false)),
                ("absent owner", ConfirmationReader(owner: nil, currentOn: false)),
                ("changed action", ConfirmationReader(owner: "row-a", currentOn: false, onAction: "fan.toggle")),
            ]
            for (name, reader) in cases {
                let recorder = ConfirmationRecorder()
                let confirmation = UKServerUIBoundToggleConfirmation(
                    requestedOn: true, slot: "on", action: "fan.turn_on")
                let deferred = UKServerUIDeferredCallConfirmation<String>(
                    revision: 7,
                    currentRevision: { 7 },
                    resolve: {
                        guard confirmation.admits(ownerIsCurrent: reader.owner == "row-a",
                                                   enabled: reader.enabled,
                                                   currentOn: reader.currentOn,
                                                   currentAction: reader.onAction) else { return nil }
                        return reader.onAction
                    })

                if let resolved = deferred.resolved() { recorder.calls.append(resolved) }
                XCTAssertTrue(recorder.calls.isEmpty, name)
            }
        }

        func testOriginalTogglePolarityAndSlotNeverSelectTheOppositeAction() {
            let on = UKServerUIBoundToggleConfirmation(
                requestedOn: true, slot: "on", action: "fan.turn_on")
            let off = UKServerUIBoundToggleConfirmation(
                requestedOn: false, slot: "off", action: "fan.turn_off")
            let changedSlot = UKServerUIBoundToggleConfirmation(
                requestedOn: true, slot: "off", action: "fan.turn_on")

            XCTAssertTrue(on.admits(ownerIsCurrent: true, enabled: true, currentOn: false,
                                    currentAction: "fan.turn_on"))
            XCTAssertFalse(on.admits(ownerIsCurrent: true, enabled: true, currentOn: true,
                                     currentAction: "fan.turn_on"))
            XCTAssertTrue(off.admits(ownerIsCurrent: true, enabled: true, currentOn: true,
                                     currentAction: "fan.turn_off"))
            XCTAssertFalse(off.admits(ownerIsCurrent: true, enabled: true, currentOn: false,
                                      currentAction: "fan.turn_off"))
            XCTAssertFalse(changedSlot.admits(ownerIsCurrent: true, enabled: true, currentOn: false,
                                              currentAction: "fan.turn_on"))
        }

        func testConfirmationRequiresTheOriginalRevision() {
            var revision = 7
            var reads = 0
            let recorder = ConfirmationRecorder()
            let deferred = UKServerUIDeferredCallConfirmation(
                revision: revision,
                currentRevision: { revision },
                resolve: {
                    reads += 1
                    return "fresh"
                })

            revision = 8
            if let resolved = deferred.resolved() { recorder.calls.append(resolved) }
            XCTAssertTrue(recorder.calls.isEmpty)
            XCTAssertEqual(reads, 0, "a new revision is refused before another operand read")

            revision = 7
            if let resolved = deferred.resolved() { recorder.calls.append(resolved) }
            XCTAssertEqual(recorder.calls, ["fresh"])
            XCTAssertEqual(reads, 1)
        }

        func testDeferredRepeatItemAdmissionPinsSourceIdentityWithoutFreezingFreshOperands() {
            final class Owner {}
            let targetOwner = Owner()
            let peerOwner = Owner()
            var target = UKServerUIDeferredRepeatItemLifetime<String>()
            var peer = UKServerUIDeferredRepeatItemLifetime<String>()
            target.recordChanged(to: "forecast-10")
            peer.recordChanged(to: "forecast-11")

            func claim(_ ticket: UKServerUIDeferredRepeatItemTicket<String>?)
                -> UKServerUIDeferredRepeatItemClaim<String> {
                ticket.map { .identified($0) } ?? .indeterminate
            }

            let requested = claim(target.ticket(for: targetOwner, isUnique: true))
            let requestedPeer = claim(peer.ticket(for: peerOwner, isUnique: true))
            target.recordChanged(to: "forecast-10")
            var operand = "fresh-target"
            var calls: [String] = []
            var optimistic: [String] = []
            let sameRecord = UKServerUIDeferredCallConfirmation<String>(
                revision: 1,
                currentRevision: { 1 },
                resolve: {
                    guard requested.admits(claim(target.ticket(for: targetOwner, isUnique: true))) else { return nil }
                    return operand
                })
            operand = "freshest-target"
            if let resolved = sameRecord.resolved() {
                calls.append(resolved)
                optimistic.append("on")
            }
            XCTAssertEqual(calls, ["freshest-target"])
            XCTAssertEqual(optimistic, ["on"])

            peer.recordChanged(to: "forecast-12")
            XCTAssertFalse(requestedPeer.admits(claim(peer.ticket(for: peerOwner, isUnique: true))))
            XCTAssertTrue(requested.admits(claim(target.ticket(for: targetOwner, isUnique: true))),
                          "a retained peer may change without retargeting the requested item")

            target.recordChanged(to: "forecast-12")
            XCTAssertFalse(requested.admits(claim(target.ticket(for: targetOwner, isUnique: true))))
            target.recordChanged(to: "forecast-10")
            XCTAssertFalse(requested.admits(claim(target.ticket(for: targetOwner, isUnique: true))),
                           "replacement and back is a new lifetime even when the source id returns")

            let ambiguous = claim(target.ticket(for: targetOwner, isUnique: false))
            let missingOwner = Owner()
            var missing = UKServerUIDeferredRepeatItemLifetime<String>()
            missing.recordChanged(to: nil)
            let missingIdentity = claim(missing.ticket(for: missingOwner, isUnique: true))
            calls.removeAll()
            optimistic.removeAll()
            for refused in [ambiguous, missingIdentity] {
                let deferred = UKServerUIDeferredCallConfirmation<String>(
                    revision: 1, currentRevision: { 1 },
                    resolve: {
                        guard refused.admits(claim(target.ticket(for: targetOwner, isUnique: true))) else { return nil }
                        return "not-admitted"
                    })
                if let resolved = deferred.resolved() {
                    calls.append(resolved)
                    optimistic.append("on")
                }
            }
            XCTAssertTrue(calls.isEmpty, "a missing or ambiguous item never reaches the runner")
            XCTAssertTrue(optimistic.isEmpty, "a refusal creates no optimistic feedback")

            XCTAssertTrue(UKServerUIDeferredRepeatItemClaim<String>.outsideRepeat
                .admits(.indeterminate), "ordinary nonrepeat re-evaluation keeps its existing behavior")
        }

        func testHeadlessBoundButtonAdmissionKeepsOwnerRuleAndRepeatClaimAtTheAffirmativeBoundary() {
            final class Owner {}
            let originalOwner = Owner()
            let replacementOwner = Owner()
            let restoredOwner = Owner()
            let targetCell = Owner()
            let peerCell = Owner()
            var target = UKServerUIDeferredRepeatItemLifetime<String>()
            var peer = UKServerUIDeferredRepeatItemLifetime<String>()
            target.recordChanged(to: "A")
            peer.recordChanged(to: "B")

            func claim(_ lifetime: UKServerUIDeferredRepeatItemLifetime<String>, _ owner: Owner)
                -> UKServerUIDeferredRepeatItemClaim<String> {
                lifetime.ticket(for: owner, isUnique: true).map { .identified($0) } ?? .indeterminate
            }

            let requested = UKServerUIBoundButtonAdmission(repeatItem: claim(target, targetCell))
            let requestedPeer = UKServerUIBoundButtonAdmission(repeatItem: claim(peer, peerCell))
            var currentOwner: Owner? = originalOwner
            var enabled = true
            var operand = "initial"
            let recorder = ConfirmationRecorder()
            let deferred = UKServerUIDeferredCallConfirmation<String>(
                revision: 7,
                currentRevision: { 7 },
                resolve: {
                    guard requested.admits(ownerIsCurrent: currentOwner === originalOwner,
                                           enabled: enabled,
                                           currentRepeatItem: claim(target, targetCell)) else { return nil }
                    return operand
                })

            operand = "fresh"
            if let resolved = deferred.resolved() { recorder.calls.append(resolved) }
            XCTAssertEqual(recorder.calls, ["fresh"], "the current button resolves its operand at continuation")

            enabled = false
            XCTAssertNil(deferred.resolved(), "a changed known rule refuses the same-definition unchanged revision")
            enabled = true
            currentOwner = replacementOwner
            XCTAssertNil(deferred.resolved())
            currentOwner = restoredOwner
            XCTAssertNil(deferred.resolved(), "A to B to A is a third callback installation")
            currentOwner = nil
            XCTAssertNil(deferred.resolved(), "a retired entry cannot continue")

            currentOwner = originalOwner
            target.recordChanged(to: "C")
            target.recordChanged(to: "A")
            XCTAssertNil(deferred.resolved(), "the old repeat record cannot survive replacement and return")
            XCTAssertTrue(requestedPeer.admits(ownerIsCurrent: true, enabled: true,
                                               currentRepeatItem: claim(peer, peerCell)),
                          "a target replacement leaves an independent peer untouched")

            XCTAssertTrue(UKServerUIBoundButtonAdmission<String>(repeatItem: .outsideRepeat)
                .admits(ownerIsCurrent: true, enabled: true, currentRepeatItem: .indeterminate),
                          "ordinary nonrepeat buttons retain their existing identity behavior")
            XCTAssertEqual(recorder.calls, ["fresh"], "every refusal stays out of the runner recorder")
        }

        private final class FictionalScope {
            var current: String? = "outer"

            func withCurrentCell<T>(_ cell: String, _ body: () -> T) -> T {
                let outer = current
                current = cell
                defer { current = outer }
                return body()
            }
        }

    // MARK: call-service

    func testToggleRowSendsTheAuthoredCallWithOptimisticFeedback() async throws {
        for width in Self.widths {
            let caller = HostedCaller()
            let components = [Self.row(id: "fan-row", on: Self.call("turn_on", optimistic: "on"), off: Self.call("turn_off", optimistic: "off"))]
            let (host, _, window) = try await renderer(width: width, components: components, caller: caller, capabilities: Self.bound)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let control = try XCTUnwrap(page.nodes["fan-row"]?.view as? UKServerUILocalControl)
            let toggle = try XCTUnwrap(control.drawnControl as? UISwitch ?? HostedPage.descendants(of: control).compactMap { $0 as? UISwitch }.first)
            XCTAssertFalse(toggle.isOn)
            toggle.isOn = true
            toggle.sendActions(for: .valueChanged)
            XCTAssertEqual(host.callRunner.pendingState(Self.fan), "on", "optimistic state shows at once")
            await host.callRunner.waitForCalls()
            XCTAssertEqual(caller.calls, ["fan.turn_on"])
            XCTAssertEqual(caller.data.first?["entity_id"] as? String, Self.fan)
            HostedPage.hideTracked()
        }
    }

    func testInjectedToggleCallbackRejectsMissingUnavailableAndAlreadyMatchingState() async throws {
        for state in ["missing", "unavailable", "on"] {
            let caller = HostedCaller()
            let component = Self.row(id: "fan-row", on: Self.call("turn_on"), off: Self.call("turn_off"))
            let (host, store, window) = try await renderer(width: 390, components: [component], caller: caller, capabilities: Self.bound)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let control = try XCTUnwrap(page.nodes["fan-row"]?.view as? UKServerUILocalControl)
            let toggle = try XCTUnwrap(control.drawnControl as? UISwitch)
            switch state {
            case "missing":
                store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off")])
            case "unavailable":
                store.apply([EntityState(entityId: Self.fan, state: "unavailable")])
            case "on":
                store.apply([EntityState(entityId: Self.fan, state: "on")])
            default:
                XCTFail("Unexpected fixture state \(state)")
            }
            toggle.isOn = true
            toggle.sendActions(for: .valueChanged)
            await host.callRunner.waitForCalls()
            XCTAssertTrue(caller.calls.isEmpty, "\(state): a directly injected request cannot use a stale polarity or unknown state")
            HostedPage.hideTracked()
        }
    }

    func testEnabledRuleIsRecheckedByAnInjectedToggleCallbackWithoutWaitingForARerender() async throws {
        let source = """
        {"id":"fan-rule","kind":"ha-entity","entityId":{"type":"literal","value":"switch.demo_lamp"}}
        """
        let condition = """
        {"type":"state","sourceId":"fan-rule","path":["state"],"in":["on"]}
        """
        let component = """
        {"id":"fan-row","title":"Guest Fan","type":"bound-control","layout":{"span":1},
         "enabledWhen":{"condition":\(condition),"whenUnknown":"disabled"},
         "props":{"kind":"toggle","surface":"row","isOn":\(Self.isOn),"unavailableText":"Unavailable"},
         "onAction":\(Self.call("turn_on")),"offAction":\(Self.call("turn_off"))}
        """
        let caller = HostedCaller()
        let (host, store, window) = try await renderer(width: 390, components: [component], sources: [source], caller: caller,
                                                       entities: [EntityState(entityId: "switch.demo_lamp", state: "on")],
                                                       capabilities: Self.bound + ["sh.enabled-when@1"])
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let control = try XCTUnwrap(page.nodes["fan-row"]?.view as? UKServerUILocalControl)
        let toggle = try XCTUnwrap(control.drawnControl as? UISwitch)
        store.apply([EntityState(entityId: "switch.demo_lamp", state: "off")])
        toggle.isOn = true
        toggle.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "the callback reads the rule now, not the last drawn enabled flag")

        store.apply([EntityState(entityId: "switch.demo_lamp", state: "on")])
        await settle()
        toggle.isOn = true
        toggle.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls, ["fan.turn_on"], "the same retained control can send once the current rule allows it")
    }

    /// Directly injected UIControl events in the test host, not touch, accessibility activation or a real service transport.
    func testInjectedButtonAdmissionRefreshesRulesAndPayloadAcrossAdditionalConfirmation() async throws {
        let rule = """
        {"condition":{"type":"state","sourceId":"fan-rule","path":["state"],"in":["on"]},"whenUnknown":"disabled"}
        """
        let sources = [
            #"{"id":"fan-rule","kind":"ha-entity","entityId":{"type":"literal","value":"switch.demo_lamp"}}"#,
            #"{"id":"button-payload","kind":"ha-entity","entityId":{"type":"literal","value":"sensor.demo_button_payload"}}"#,
        ]
        let data = #","data":{"type":"object","fields":{"payload":{"type":"read","from":{"type":"source","sourceId":"button-payload","path":["state"]},"as":"string","missing":"unavailable"}}}"#
        let action = Self.call("turn_on", confirmed: true, data: data)
        let component = Self.button(id: "fan-button", action: action, enabledWhen: rule)
        let caller = HostedCaller()
        let (host, store, window) = try await renderer(
            width: 390, components: [component], sources: sources, caller: caller,
            entities: [EntityState(entityId: "switch.demo_lamp", state: "on"),
                       EntityState(entityId: "sensor.demo_button_payload", state: "initial")],
            capabilities: Self.bound + ["sh.enabled-when@1"])
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let button = try XCTUnwrap((page.nodes["fan-button"]?.view as? UKServerUIPrimaryButton)?.button)
        let revision = host.publication.revision

        store.apply([EntityState(entityId: "switch.demo_lamp", state: "off")])
        button.sendActions(for: .touchUpInside)
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "a cached enabled face cannot admit a freshly disabled button")
        XCTAssertNil(FeatureHost.alert(on: host))

        store.apply([EntityState(entityId: "switch.demo_lamp", state: "on")])
        await settle()
        button.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        store.apply([EntityState(entityId: "switch.demo_lamp", state: "off")])
        await settle()
        XCTAssertEqual(host.publication.revision, revision)
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "the affirmative rechecks the known-false rule at the same revision")

        store.apply([EntityState(entityId: "switch.demo_lamp", state: "on")])
        await settle()
        button.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        store.apply([EntityState(entityId: "sensor.demo_button_payload", state: "fresh")])
        await settle()
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls, ["fan.turn_on"])
        XCTAssertEqual(caller.data.last?["payload"] as? String, "fresh",
                       "the affirmative resolves operands without treating the modal block as node refusal")
    }

    func testAnABAButtonOrRetiredEntryCannotContinueItsOriginalPrompt() async throws {
        let initial = Self.button(id: "fan-button", action: Self.call("turn_on", confirmed: true))
        let replacement = Self.button(id: "fan-button", action: Self.call("toggle", confirmed: true))
        let peer = Self.button(id: "peer-button", action: Self.call("turn_off", confirmed: true))
        let caller = HostedCaller()
        let (host, _, window) = try await renderer(
            width: 390, components: [initial], caller: caller, capabilities: Self.bound)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let button = try XCTUnwrap((page.nodes["fan-button"]?.view as? UKServerUIPrimaryButton)?.button)
        let revision = host.publication.revision

        button.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        try host.apply(publication: Self.publication(components: [replacement]),
                       backdrop: ServerUIRendererFixture.backdrop())
        await settle()
        try host.apply(publication: Self.publication(components: [initial]),
                       backdrop: ServerUIRendererFixture.backdrop())
        await settle()
        XCTAssertEqual(host.publication.revision, revision)
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "A to B to A has a third owner")

        button.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        try host.apply(publication: Self.publication(components: [peer]),
                       backdrop: ServerUIRendererFixture.backdrop())
        await settle()
        XCTAssertNil(page.nodes["fan-button"])
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "the retired entry cannot continue into the identically shaped peer")
        let retiredAlertDismissed = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: host) == nil })
        XCTAssertTrue(retiredAlertDismissed)

        let current = try XCTUnwrap((page.nodes["peer-button"]?.view as? UKServerUIPrimaryButton)?.button)
        current.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls, ["fan.turn_off"])
    }

    func testAnABAToggleRebindDoesNotReviveTheOriginalCallback() async throws {
        let initial = Self.row(id: "fan-row", on: Self.call("turn_on"), off: Self.call("turn_off"))
        let replacement = Self.row(id: "fan-row", on: Self.call("toggle"), off: Self.call("toggle"))
        let caller = HostedCaller()
        let (host, _, window) = try await renderer(width: 390, components: [initial], caller: caller, capabilities: Self.bound)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let control = try XCTUnwrap(page.nodes["fan-row"]?.view as? UKServerUILocalControl)
        let stale = try XCTUnwrap(control.drawnControl as? UISwitch)

        try host.apply(publication: Self.publication(components: [replacement]), backdrop: ServerUIRendererFixture.backdrop())
        await settle()
        let intermediate = try XCTUnwrap(control.drawnControl as? UISwitch)
        XCTAssertFalse(stale === intermediate, "a changed source or call needs new callbacks even when the visual spec is equal")

        try host.apply(publication: Self.publication(components: [initial]), backdrop: ServerUIRendererFixture.backdrop())
        await settle()
        let current = try XCTUnwrap(control.drawnControl as? UISwitch)
        XCTAssertFalse(intermediate === current)
        XCTAssertFalse(stale === current)
        stale.isOn = true
        stale.sendActions(for: .valueChanged)
        intermediate.isOn = true
        intermediate.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "neither retained callback survives A to B to identical A")

        current.isOn = true
        current.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls, ["fan.turn_on"])
    }

    func testInjectedRepeatButtonKeepsPeerMemoryAndRejectsAReplacedItemPrompt() async throws {
        let caller = HostedCaller()
        let action = Self.call(
            "turn_on", optimistic: "on", confirmed: true,
            data: #","data":{"type":"object","fields":{"at":{"type":"item","path":["at"]},"position":{"type":"index"}}}"#)
        let control = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"id":"fan-button","title":"Guest Fan","type":"bound-control","layout":{"span":1},
         "enabledWhen":{"condition":{"type":"compare","op":"eq","left":{"type":"item","path":["label"]},
           "right":{"type":"read","from":{"type":"source","sourceId":"button-rule","path":["state"]},
             "as":"string","missing":"unavailable"}},"whenUnknown":"keep"},
         "props":{"kind":"button","unavailableText":"Unavailable"},"action":\(action)}
        """.utf8))
        let firstID = "2026-01-01T10:00:00Z"
        let original = [
            Self.repeatRecord(at: "A", id: firstID, position: 0, label: "disabled"),
            Self.repeatRecord(at: "B", id: "2026-01-01T11:00:00Z", position: 1, label: "enabled"),
        ]
        let (host, collection, page, _, window) = try await repeatRenderer(
            records: original, caller: caller, authoredControl: control)
        defer { window.isHidden = true }
        let first = try XCTUnwrap((page.nodes["fan-button#0"]?.view as? UKServerUIPrimaryButton)?.button)
        let second = try XCTUnwrap((page.nodes["fan-button#1"]?.view as? UKServerUIPrimaryButton)?.button)

        first.sendActions(for: .touchUpInside)
        XCTAssertNil(FeatureHost.alert(on: host))
        second.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Cancel"))
        await settle()
        XCTAssertTrue(caller.calls.isEmpty)

        host.pageContext.store.apply([EntityState(entityId: "switch.demo_button_rule", state: "disabled")])
        await settle()
        XCTAssertTrue(first.isEnabled)
        XCTAssertFalse(second.isEnabled)
        host.pageContext.store.apply([EntityState(entityId: "switch.demo_button_rule", state: "unavailable")])
        await settle()
        XCTAssertTrue(first.isEnabled, "the true peer keeps its own latest known answer")
        XCTAssertFalse(second.isEnabled, "the false peer cannot borrow that answer")

        first.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        try collection.apply(records: [
            Self.repeatRecord(at: "C", id: "2026-01-01T12:00:00Z", position: 0, label: "disabled"),
            original[1],
        ], phase: .ready)
        await settle()
        try collection.apply(records: [
            Self.repeatRecord(at: "A returned", id: firstID, position: 0, label: "disabled"),
            original[1],
        ], phase: .ready)
        await settle()
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "an A/C/A item replacement cannot continue its old prompt")
        XCTAssertNil(host.callRunner.pendingState(Self.fan), "refusal creates no optimistic state")
        let alertDismissed = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: host) == nil })
        XCTAssertTrue(alertDismissed)

        first.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        try collection.apply(records: [
            Self.repeatRecord(at: "A fresh", id: firstID, position: 0, label: "disabled"),
            original[1],
        ], phase: .ready)
        await settle()
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls, ["fan.turn_on"])
        XCTAssertEqual(caller.data.last?["at"] as? String, "A fresh")
        XCTAssertEqual(Self.number(caller.data.last?["position"]), 0)
        XCTAssertFalse(second.isEnabled, "the untouched false peer remains independently disabled")
    }

    func testProjectedConstantCannotReadmitItsChangedRepeatItem() async throws {
        let caller = HostedCaller()
        let action = Self.call(
            "turn_on", optimistic: "on", confirmed: true,
            data: #","data":{"type":"object","fields":{"at":{"type":"item","path":["at"]}}}"#)
        let control = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"id":"fan-button","title":"Guest Fan","type":"bound-control","layout":{"span":1},
         "props":{"kind":"button","unavailableText":"Unavailable"},"action":\(action)}
        """.utf8))
        let (host, collection, page, _, window) = try await repeatRenderer(
            records: [Self.repeatRecord(at: "10:00 sunny", id: "one-row", position: 0)],
            caller: caller, authoredControl: control, constantRecordIdentity: true)
        defer { window.isHidden = true }
        let button = try XCTUnwrap((page.nodes["fan-button#0"]?.view as? UKServerUIPrimaryButton)?.button)

        button.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        try collection.apply(records: [
            Self.repeatRecord(at: "11:00 cloudy", id: "one-row", position: 0),
        ], phase: .ready)
        await settle()
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "a compiler-admitted literal id is not source identity")
        XCTAssertNil(host.callRunner.pendingState(Self.fan), "a refused constant claim creates no optimistic state")
    }

    func testDuplicateRepeatIdentityAtEitherConfirmationEndpointRefusesInertly() async throws {
        let caller = HostedCaller()
        let action = Self.call(
            "turn_on", optimistic: "on", confirmed: true,
            data: #","data":{"type":"object","fields":{"position":{"type":"index"}}}"#)
        let control = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"id":"fan-button","title":"Guest Fan","type":"bound-control","layout":{"span":1},
         "props":{"kind":"button","unavailableText":"Unavailable"},"action":\(action)}
        """.utf8))
        let target = "2026-01-01T10:00:00Z"
        let other = "2026-01-01T11:00:00Z"
        let records = [
            Self.repeatRecord(at: "target", id: target, position: 0),
            Self.repeatRecord(at: "peer", id: other, position: 1),
        ]
        let duplicate = Self.repeatRecord(at: "duplicate", id: target, position: 1)
        let (host, collection, page, _, window) = try await repeatRenderer(
            records: [records[0], duplicate], caller: caller, authoredControl: control)
        defer { window.isHidden = true }
        let button = try XCTUnwrap((page.nodes["fan-button#0"]?.view as? UKServerUIPrimaryButton)?.button)

        button.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        try collection.apply(records: records, phase: .ready)
        await settle()
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "a duplicate at ask cannot become evidence later")
        XCTAssertNil(host.callRunner.pendingState(Self.fan))

        button.sendActions(for: .touchUpInside)
        await HostedPage.settle { FeatureHost.alert(on: host) != nil }
        try collection.apply(records: [records[0], duplicate], phase: .ready)
        await settle()
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "a duplicate at confirm refuses the captured ticket")
        XCTAssertNil(host.callRunner.pendingState(Self.fan))
    }

    func testDirectAndExemptRepeatCallsDoNotScanForDeferredIdentity() async throws {
        let cases = [
            (Self.call("turn_on"), nil as String?),
            (Self.call("turn_on", confirmed: true).replacingOccurrences(of: "nobody", with: "exempt"), "exempt"),
        ]
        for (action, viewerID) in cases {
            let control = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"id":"fan-button","title":"Guest Fan","type":"bound-control","layout":{"span":1},
             "props":{"kind":"button","unavailableText":"Unavailable"},"action":\(action)}
            """.utf8))
            let caller = HostedCaller()
            let records = [Self.repeatRecord(
                at: "2026-01-01T10:00:00Z", id: "2026-01-01T10:00:00Z", position: 0)]
            let (host, _, page, _, window) = try await repeatRenderer(
                records: records, caller: caller, authoredControl: control, viewerID: viewerID)
            let button = try XCTUnwrap((page.nodes["fan-button#0"]?.view as? UKServerUIPrimaryButton)?.button)
            let scope = try XCTUnwrap(UKServerUIRenderer.cellScope(of: button))
            let original = scope.listRecords
            var identityReads = 0
            scope.listRecords = {
                identityReads += 1
                return original?() ?? []
            }

            button.sendActions(for: .touchUpInside)
            await host.callRunner.waitForCalls()
            XCTAssertNil(FeatureHost.alert(on: host))
            XCTAssertEqual(caller.calls, ["fan.turn_on"])
            XCTAssertEqual(identityReads, 0, "the actual direct policy needs no repeat-list scan")
            window.isHidden = true
        }
    }

    /// Directly injected UIControl events, not real touch or accessibility activation.
    func testInjectedRepeatToggleCallbacksUseTheirCurrentCellWithoutRebuildingTheFace() async throws {
        let caller = HostedCaller()
        let original = [
            Self.repeatRecord(at: "A", position: 0, value: 0, label: "disabled"),
            Self.repeatRecord(at: "B", position: 1, value: 1),
        ]
        let (host, collection, page, _, window) = try await repeatRenderer(records: original, caller: caller)
        defer { window.isHidden = true }
        let firstNode = try XCTUnwrap(page.nodes["fan-row#0"])
        let secondNode = try XCTUnwrap(page.nodes["fan-row#1"])
        let firstControl = try XCTUnwrap(firstNode.view as? UKServerUILocalControl)
        let secondControl = try XCTUnwrap(secondNode.view as? UKServerUILocalControl)
        let first = try XCTUnwrap(firstControl.drawnControl as? UISwitch)
        let second = try XCTUnwrap(secondControl.drawnControl as? UISwitch)

        first.isOn = true
        first.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "the first cell's authored item rule disables its directly injected request")

        second.isOn = false
        second.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls, ["fan.turn_off"])
        XCTAssertEqual(caller.data.last?["at"] as? String, "B")
        XCTAssertEqual(Self.number(caller.data.last?["position"]), 1)
        XCTAssertNil(host.bindings.cell, "the sender cell is restored after the direct callback")

        let updated = [
            Self.repeatRecord(at: "A", position: 0, value: 0, label: nil),
            Self.repeatRecord(at: "B", position: 1, value: 0),
        ]
        try collection.apply(records: updated, phase: .ready)
        await settle()
        XCTAssertTrue(page.nodes["fan-row#0"] === firstNode && page.nodes["fan-row#1"] === secondNode)
        XCTAssertTrue(firstControl.drawnControl === first && secondControl.drawnControl === second,
                      "record-only updates retain both installed faces and callbacks")

        first.isOn = true
        first.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls.count, 1, "keep for the first cell cannot borrow the enabled answer from its peer")

        second.isOn = true
        second.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls, ["fan.turn_off", "fan.turn_on"])
        XCTAssertEqual(caller.data.last?["at"] as? String, "B")
        XCTAssertEqual(Self.number(caller.data.last?["position"]), 1)
        XCTAssertEqual(caller.data.last?["requested"] as? Bool, true)
        XCTAssertNil(host.bindings.cell)

        try collection.apply(records: [
            updated[0],
            Self.repeatRecord(at: "B", position: 1, value: nil),
        ], phase: .ready)
        await settle()
        XCTAssertTrue(secondControl.drawnControl === second, "a missing repeated value keeps the same face")
        second.isOn = false
        second.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls.count, 2, "a missing item state cannot choose a stale polarity or call")
    }

    func testAWithdrawnSameTitleRowCannotRedirectItsCallbackToTheCurrentPeer() async throws {
        let first = Self.row(id: "fan-first", on: Self.call("turn_on"), off: Self.call("turn_off"))
        let peer = Self.row(id: "fan-peer", on: Self.call("toggle"), off: Self.call("toggle"))
        let caller = HostedCaller()
        let (host, _, window) = try await renderer(width: 390, components: [first], caller: caller, capabilities: Self.bound)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let withdrawn = try XCTUnwrap(page.nodes["fan-first"]?.view as? UKServerUILocalControl)
        let stale = try XCTUnwrap(withdrawn.drawnControl as? UISwitch)

        try host.apply(publication: Self.publication(components: [peer]), backdrop: ServerUIRendererFixture.backdrop())
        await settle()
        XCTAssertNil(page.nodes["fan-first"])
        stale.isOn = true
        stale.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "the withdrawn row is not the identically titled peer's sender")

        let current = try XCTUnwrap((page.nodes["fan-peer"]?.view as? UKServerUILocalControl)?.drawnControl as? UISwitch)
        current.isOn = true
        current.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        XCTAssertEqual(caller.calls, ["fan.toggle"])
    }

    func testAFailedCallRollsTheOptimisticValueBack() async throws {
        let caller = HostedCaller()
        caller.fails = true
        let components = [Self.row(id: "fan-row", on: Self.call("turn_on", optimistic: "on"), off: Self.call("turn_off", optimistic: "off"))]
        let (host, _, window) = try await renderer(width: 390, components: components, caller: caller, capabilities: Self.bound)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let control = try XCTUnwrap(page.nodes["fan-row"]?.view as? UKServerUILocalControl)
        let toggle = try XCTUnwrap(control.drawnControl as? UISwitch)
        toggle.isOn = true
        toggle.sendActions(for: .valueChanged)
        await host.callRunner.waitForCalls()
        await settle()
        XCTAssertNil(host.callRunner.pendingState(Self.fan), "a rejected call shows Home Assistant's own value again")
        XCTAssertFalse(toggle.isOn)
    }

    func testBoundStepperSendsOnlyEnabledDirectionsAndReadsItsAuthoredUnavailableValue() async throws {
        let entity = "number.demo_timer"
        let source = """
        {"id":"timer","kind":"ha-entity","entityId":{"type":"literal","value":"\(entity)"}}
        """
        let component = """
        {"id":"timer-step","title":"Timer","type":"bound-control","layout":{"span":1},
         "enabledWhen":{"condition":\(Self.isOn),"whenUnknown":"disabled"},
         "props":{"kind":"stepper","value":{"type":"read","from":{"type":"source","sourceId":"timer","path":["state"]},"as":"number","missing":"unavailable"},
                  "range":{"min":0,"max":4,"step":2},"format":"{value} minutes","unavailableText":"No timer reading"},
         "action":{"type":"call-service","domain":"number","service":"set_value",
                   "target":{"entity_id":{"type":"literal","value":"\(entity)"}},
                   "data":{"type":"object","fields":{"value":{"type":"control"}}}}}
        """
        for width in Self.widths {
            let caller = HostedCaller()
            let (host, store, window) = try await renderer(width: width, state: "on", components: [component],
                sources: [source], caller: caller, entities: [EntityState(entityId: entity, state: "0")],
                capabilities: Self.bound + ["sh.enabled-when@1"])
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let row = try XCTUnwrap(page.nodes["timer-step"]?.view)
            let buttons = HostedPage.descendants(of: row).compactMap { $0 as? UIButton }
            let decrement = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "Decrement" })
            let increment = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "Increment" })
            XCTAssertEqual(decrement.accessibilityLabel, "Timer, Decrement")
            XCTAssertEqual(increment.accessibilityLabel, "Timer, Increment")
            XCTAssertFalse(decrement.isEnabled)
            XCTAssertTrue(increment.isEnabled)
            decrement.sendActions(for: .primaryActionTriggered)
            increment.sendActions(for: .primaryActionTriggered)
            await host.callRunner.waitForCalls()
            XCTAssertEqual(caller.calls, ["number.set_value"])
            XCTAssertEqual(caller.data.first?["entity_id"] as? String, entity)
            XCTAssertEqual(caller.data.first?["value"] as? Int, 2)
            XCTAssertEqual(increment.accessibilityValue, "0 minutes", "The call is not a new value until the entity reports it")

            store.apply([EntityState(entityId: entity, state: "2"), EntityState(entityId: Self.fan, state: "off")])
            await settle()
            for button in [decrement, increment] {
                XCTAssertFalse(button.isEnabled, "An authored rule can disable a readable value")
                XCTAssertEqual(button.accessibilityValue, "2 minutes")
                button.sendActions(for: .primaryActionTriggered)
            }

            store.apply([EntityState(entityId: entity, state: "unavailable"), EntityState(entityId: Self.fan, state: "on")])
            await settle()
            for button in [decrement, increment] {
                XCTAssertFalse(button.isEnabled, "An unavailable value stays disabled even when the rule says yes")
                XCTAssertEqual(button.accessibilityValue, "No timer reading")
                button.sendActions(for: .primaryActionTriggered)
            }
            await host.callRunner.waitForCalls()
            XCTAssertEqual(caller.calls, ["number.set_value"])

            store.apply([EntityState(entityId: entity, state: "2")])
            await settle()
            for button in [decrement, increment] {
                XCTAssertTrue(button.isEnabled)
                XCTAssertEqual(button.accessibilityValue, "2 minutes")
            }
            XCTAssertTrue(page.nodes["timer-step"]?.view === row)
            HostedPage.hideTracked()
        }
    }

    func testAuthoredConfirmationAsksBeforeAnythingIsSent() async throws {
        for width in Self.widths {
            let caller = HostedCaller()
            let (host, _, window) = try await renderer(width: width, components: [Self.kick], caller: caller, capabilities: Self.bound)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let button = try XCTUnwrap(HostedPage.descendants(of: page.nodes["kick"]?.view ?? UIView()).compactMap { $0 as? UKPrimaryButton }.first)
            button.sendActions(for: .touchUpInside)
            await HostedPage.settle { FeatureHost.alert(on: host) != nil }
            XCTAssertTrue(caller.calls.isEmpty, "asks first")
            let alert = try XCTUnwrap(FeatureHost.alert(on: host))
            XCTAssertEqual(alert.title, "Are you sure?")
            XCTAssertEqual(alert.actions.map(\.title), ["Cancel", "Do it"])
            XCTAssertTrue(FeatureHost.answer(alert, "Cancel"))
            await host.callRunner.waitForCalls()
            XCTAssertTrue(caller.calls.isEmpty, "cancel sends nothing")
            button.sendActions(for: .touchUpInside)
            await HostedPage.settle { FeatureHost.alert(on: host) != nil }
            XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Do it"))
            await host.callRunner.waitForCalls()
            XCTAssertEqual(caller.calls, ["fan.turn_on"])
            HostedPage.hideTracked()
        }
    }

    // MARK: Accessibility

    func testBoundControlsAreLabelledAndKeepTheirTraits() async throws {
        for width in Self.widths {
            let components = [Self.row(id: "fan-row", on: Self.call("turn_on"), off: Self.call("turn_off")),
                              Self.row(id: "fan-tile", surface: "tile", on: Self.call("turn_on"), off: Self.call("turn_off")), Self.kick]
            let (host, _, window) = try await renderer(width: width, components: components, caller: HostedCaller(), capabilities: Self.bound)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let row = try XCTUnwrap(page.nodes["fan-row"]?.view)
            let toggle = try XCTUnwrap((row as? UKServerUILocalControl)?.drawnControl as? UISwitch)
            XCTAssertTrue(HostedPage.labels(in: row).contains("Guest Fan"), "the row says what it controls (width \(width))")
            XCTAssertTrue(toggle.isAccessibilityElement || toggle.accessibilityLabel != nil || row.isAccessibilityElement || !(row.accessibilityElements ?? []).isEmpty)
            let tile = try XCTUnwrap(page.nodes["fan-tile"]?.view as? UKGlassTileView)
            XCTAssertEqual(tile.accessibilityIdentifier, "fan-tile.tile")
            XCTAssertFalse((tile.accessibilityElements ?? []).isEmpty)
            let button = try XCTUnwrap(HostedPage.descendants(of: page.nodes["kick"]?.view ?? UIView()).compactMap { $0 as? UKPrimaryButton }.first)
            XCTAssertTrue(button.accessibilityTraits.contains(.button))
            XCTAssertEqual(button.accessibilityIdentifier, "kick")
            HostedPage.hideTracked()
        }
    }

    // MARK: Performance

    /// 300 predicate nodes, each reading its own entity; one entity changes. The change must touch one node's observation only.
    /// Signposted (`ServerUI.visibleWhen`) for Instruments; the budget follows `.agents/testing/apple/performance.md`.
    func testOneEntityChangeTouchesOnlyTheNodesThatReadIt() async throws {
        let count = 300
        let sources = (0..<count).map { "{\"id\":\"s\($0)\",\"kind\":\"ha-entity\",\"entityId\":{\"type\":\"literal\",\"value\":\"sensor.demo_perf_\($0)\"}}" }
        let leaves = (0..<count).map {
            "{\"id\":\"n\($0)\",\"title\":\"N\",\"type\":\"text\",\"layout\":{\"span\":1},\"visibleWhen\":{\"type\":\"state\",\"sourceId\":\"s\($0)\",\"path\":[\"state\"],\"in\":[\"on\"]},\"props\":{\"value\":{\"type\":\"literal\",\"value\":\"v\"},\"style\":\"body\",\"unavailableText\":\"None\"}}"
        }
        let nodes = (0..<3).map { group in
            "{\"id\":\"g\(group)\",\"title\":\"G\",\"type\":\"section\",\"layout\":{\"span\":1},\"props\":{\"header\":\"G\",\"footer\":\"\",\"style\":\"plain\",\"density\":\"thin\",\"hasGlyphs\":false,\"spacing\":{\"type\":\"token\",\"name\":\"m\"}},\"children\":[" + leaves[(group * 100)..<(group * 100 + 100)].joined(separator: ",") + "]}"
        }
        let entities = (0..<count).map { EntityState(entityId: "sensor.demo_perf_\($0)", state: "off") }
        let (host, store, window) = try await renderer(width: 390, components: nodes, sources: sources, caller: HostedCaller(), entities: entities,
                                                capabilities: ["sh.visible-when@1", "sh.section@1"])
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        XCTAssertTrue((0..<count).allSatisfy { page.nodes["n\($0)"]?.view.isHidden == true })
        let signposter = OSSignposter(subsystem: "app.sh.hosted", category: "ServerUI.visibleWhen")
        var samples: [Double] = []
        let rounds = 20
        for round in 0..<rounds {
            let target = round * 7
            let node = try XCTUnwrap(page.nodes["n\(target)"]?.view)
            let clock = ContinuousClock()
            let state = signposter.beginInterval("one-entity-change")
            let start = clock.now
            store.apply([EntityState(entityId: "sensor.demo_perf_\(target)", state: "on")])
            // The sample ends when the observation has re-run and shown the node, polled by suspending (the re-run is a main-actor
            // task a spinning wait would starve); the one-millisecond step bounds how far the reading can overshoot the re-run.
            let shownNode = await HostedPage.settle(passes: 2000, step: .milliseconds(1)) { !node.isHidden }
            let elapsed = start.duration(to: clock.now)
            signposter.endInterval("one-entity-change", state)
            XCTAssertTrue(shownNode, "the changed entity's node shows after its observation re-runs (round \(round))")
            samples.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
            let shown = (0..<count).filter { page.nodes["n\($0)"]?.view.isHidden == false }
            XCTAssertEqual(shown.count, round + 1, "only the changed entity's node changed")
        }
        samples.sort()
        let p95 = samples[Int(Double(samples.count - 1) * 0.95)]
        print("PERF visibleWhen 300 nodes, one change: p50 \(samples[samples.count / 2]) ms, p95 \(p95) ms, worst \(samples.last ?? 0) ms")
        XCTAssertLessThan(p95, 16, "one entity change stays inside a 60 Hz frame on the main thread")
    }

    // MARK: Viewer, tabs, local tabs and the pending-command guard

    private static func note(id: String = "note", rule: String) -> String {
        "{\"id\":\"\(id)\",\"title\":\"Note\",\"type\":\"text\",\"layout\":{\"span\":1},\"visibleWhen\":\(rule),\"props\":{\"value\":{\"type\":\"literal\",\"value\":\"Hi\"},\"style\":\"body\",\"unavailableText\":\"None\"}}"
    }

    func testViewerRulesResolveFromTheCachedUserAtTheFirstFrameAndFollowTheLoadedUser() async throws {
        let mine = Self.note(id: "mine", rule: "{\"type\":\"viewer\",\"userIds\":[\"u1\"]}")
        let theirs = Self.note(id: "theirs", rule: "{\"type\":\"viewer\",\"userIds\":[\"u2\"]}")
        let admin = Self.note(id: "admin", rule: "{\"type\":\"viewer\",\"isAdmin\":true}")
        let adminHidden = Self.note(id: "admin-hidden", rule: "{\"type\":\"viewer\",\"isAdmin\":true}")
            .replacingOccurrences(of: "\"visibleWhen\"", with: "\"whenUnknown\":\"hide\",\"visibleWhen\"")
        for width in Self.widths {
            let (host, _, window) = try await renderer(width: width, components: [mine, theirs, admin, adminHidden], caller: HostedCaller(),
                                                 capabilities: ["sh.visible-when@1"], seed: "u1")
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            // Nothing has been loaded from the connection: the seeded id alone answers on the first frame.
            XCTAssertNil(host.viewerSource.user)
            XCTAssertEqual(page.nodes["mine"]?.view.isHidden, false, "the seeded user's own rule shows without a flicker (width \(width))")
            XCTAssertEqual(page.nodes["theirs"]?.view.isHidden, true)
            XCTAssertEqual(page.nodes["admin"]?.view.isHidden, false, "isAdmin is unknown: a never-answered keep rule shows")
            XCTAssertEqual(page.nodes["admin-hidden"]?.view.isHidden, true, "whenUnknown hide holds the node back until the connection says")
            host.viewerSource.set(HassUser(id: "u1", name: "One", isOwner: false, isAdmin: true))
            await settle()
            XCTAssertEqual(page.nodes["admin"]?.view.isHidden, false)
            XCTAssertEqual(page.nodes["admin-hidden"]?.view.isHidden, false)
            XCTAssertEqual(page.nodes["mine"]?.view.isHidden, false)
            HostedPage.hideTracked()
        }
    }

    func testTabRuleLeavesAndRejoinsTheBarInPlaceAndNeverRemovesTheSelectedTab() async throws {
        let tabRule = "{\"type\":\"state\",\"sourceId\":\"guest-fan\",\"path\":[\"state\"],\"in\":[\"on\"]}"
        for width in Self.widths {
            let (host, store, window) = try await renderer(width: width, components: [], caller: HostedCaller(), capabilities: ["sh.visible-when@1"]) { root in
                let tabs = try XCTUnwrap(root["document"]?["navigation"]?["tabs"]?.array)
                guard case .object(var second) = tabs[1] else { throw ServerUIRecordFailure.invalidField }
                second["visibleWhen"] = try JSONDecoder().decode(JSONValue.self, from: Data(tabRule.utf8))
                return try ServerUIRendererFixture.changing(root, path: "/document/navigation/tabs/1", to: .object(second))
            }
            defer { window.isHidden = true }
            XCTAssertFalse(host.isTabShown("tab-beta"), "the rule starts false (width \(width))")
            XCTAssertEqual(host.tabController.viewControllers?.count, 1)
            let first = host.tabController.viewControllers?.first
            store.apply([EntityState(entityId: Self.fan, state: "on")])
            await settle()
            XCTAssertTrue(host.isTabShown("tab-beta"))
            XCTAssertEqual(host.tabController.viewControllers?.count, 2)
            XCTAssertTrue(host.tabController.viewControllers?.first === first, "the existing stack is untouched")
            try host.routeExternal(tabID: "tab-beta")
            await settle()
            store.apply([EntityState(entityId: Self.fan, state: "off")])
            await settle()
            XCTAssertFalse(host.isTabShown("tab-beta"))
            XCTAssertEqual(host.tabController.viewControllers?.count, 2, "the tab being shown stays until the person leaves it")
            HostedPage.hideTracked()
        }
    }

    func testLocalTabsSelectOnceWhenARuleNewlyMatchesAndThePersonsChoiceStands() async throws {
        let tabs = """
        {"id":"tabs","title":"Tabs","type":"local-tabs","layout":{"span":1},
         "props":{"stateId":"panel","transition":"canonical-swap@1","automatic":[{"tabId":"b","selectedWhen":\(Self.isOn)}]},
         "tabs":[{"id":"a","label":"A","children":[]},{"id":"b","label":"B","children":[]}]}
        """
        let state = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"id":"panel","type":"choice","initial":"a","options":[{"id":"a","label":"A"},{"id":"b","label":"B"}]}
        """.utf8))
        for width in Self.widths {
            let (host, store, window) = try await renderer(width: width, components: [tabs], caller: HostedCaller(),
                capabilities: ["sh.local-tabs@1", "sh.local-state@1", "sh.selected-when@1"], localState: [state])
            defer { window.isHidden = true }
            XCTAssertEqual(host.localState.values["panel"], .string("a"), "no rule matches at first (width \(width))")
            store.apply([EntityState(entityId: Self.fan, state: "on")])
            await settle()
            XCTAssertEqual(host.localState.values["panel"], .string("b"), "the rule newly matches: its panel is selected")
            let page = try ServerUIRendererFixture.root(host)
            try host.perform(.setLocal(stateId: "panel", value: .string("a")), from: page)
            await settle()
            XCTAssertEqual(host.localState.values["panel"], .string("a"), "the person's own choice stands while the rule keeps holding")
            HostedPage.hideTracked()
        }
    }

    func testANodeWithACallOnItsWayIsNotHiddenUnderTheFinger() async throws {
        let caller = HostedCaller()
        let row = Self.row(id: "fan-row", on: Self.call("turn_on", optimistic: "on"), off: Self.call("turn_off", optimistic: "off"))
            .replacingOccurrences(of: "\"layout\":{\"span\":1},", with: "\"layout\":{\"span\":1},\"visibleWhen\":\(Self.isOn),")
        let (host, store, window) = try await renderer(width: 390, state: "on", components: [row], caller: caller, capabilities: Self.bound + ["sh.visible-when@1"])
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let view = try XCTUnwrap(page.nodes["fan-row"]?.view)
        XCTAssertFalse(view.isHidden)
        let control = try XCTUnwrap(view as? UKServerUILocalControl)
        let toggle = try XCTUnwrap(control.drawnControl as? UISwitch ?? HostedPage.descendants(of: control).compactMap { $0 as? UISwitch }.first)
        XCTAssertTrue(toggle.isOn)
        toggle.isOn = false
        toggle.sendActions(for: .valueChanged)
        await settle()
        XCTAssertEqual(host.callRunner.pendingState(Self.fan), "off", "the optimistic value now says the rule is false")
        XCTAssertFalse(view.isHidden, "the control with a call on its way stays on screen")
        store.apply([EntityState(entityId: Self.fan, state: "off")])
        await host.callRunner.waitForCalls()
        await settle()
        XCTAssertTrue(view.isHidden, "once the call is settled the rule applies")
    }
}
