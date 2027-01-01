@testable import HassCore
import HassDemoHouse
import Observation
import UIKit
import XCTest
import HassDesign
@testable import HassUI

// MARK: - Injected settings controls

@MainActor
private final class SettingsExitSpyProvider: UKServerUISettingsProvider {
    let definition = ServerUISettingsSource(providerId: "private-settings", domain: .feedback)
    var currentSession = true
    var dirty = true
    var discardable = true
    var generation: UInt64 = 0
    private(set) var discardCount = 0
    private(set) var exitCount = 0

    var isCurrentSession: Bool { currentSession }
    var protectsPublication: Bool { dirty }
    var blocksExit: Bool { dirty }
    var canDiscard: Bool { discardable }
    var draftGeneration: UInt64 { generation }

    func accepts(_ control: ServerUISettingsControl) -> Bool { true }
    func make(_ control: ServerUISettingsControl, host: UKServerUISettingsAtom, page: UKServerUIPage) throws -> UIView {
        UIView()
    }

    func discard() {
        discardCount += 1
        dirty = false
        generation &+= 1
    }

    func didExit() { exitCount += 1 }
}

@MainActor
private final class SettingsExitHoldingResponder: HassServiceResponding {
    private var waiter: CheckedContinuation<JSONValue, any Error>?
    private(set) var commands = 0

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {}

    func callServiceWithResponse(_ domain: String, _ service: String,
                                 data: [String: any Sendable]) async throws -> JSONValue {
        commands += 1
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func rejectAsConflict() {
        waiter?.resume(returning: .object([
            "status": .string("rejected"),
            "error_code": .string("conflict"),
        ]))
        waiter = nil
    }
}

@MainActor @Observable
private final class HomeAssistantAccountState {
    var isCurrent = true
    var account: UKServerUIHomeAssistantSnapshot.Account = .loading
    var connection = "Connected"

    var snapshot: UKServerUIHomeAssistantSnapshot {
        .init(address: "replay.example", connection: connection, version: nil,
              houseLayout: .init(hasDocument: true, status: .ready, missing: []),
              account: account,
              role: {
                  if case .ready = account { return "User" }
                  return nil
              }(),
              canAdminister: false)
    }
}

@MainActor
final class ServerUISettingsRendererTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private func publication(kind: String = "household-toggle", item: String = "lamp", title: String = "Alpha",
                             domain: String = "household", controlTitle: String = "Demo Lamp",
                             subtitle: String = "",
                             pageIndex: Int = 0, columns: Bool = false, systemRoute: Bool = false,
                             grouped: Bool = false,
                             additionalControls: [JSONValue] = []) throws -> ServerUICompositionPublication {
        var json = try ServerUIRendererFixture.json()
        json = try ServerUIRendererFixture.changing(json, path: "capabilities",
            to: .array((ServerUICompositionPublication.firstSliceCapabilities + ["sh.settings-controls@1"]
                + (grouped ? ["sh.section@1", "sh.module-settings-rows@1"] : [])
                + (columns ? ["sh.navigation-columns@1"] : [])
                + (systemRoute ? ["sh.native-extensions@1"] : [])).sorted().map(JSONValue.string)))
        let sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "document/dataSources", to: .array(sources + [
            .object(["id": .string("settings"), "kind": .string("model"), "model": .string("settings-provider@1"),
                     "inputs": .object(["providerId": .string("private-settings"), "domain": .string(domain)])]),
        ]))
        let control: JSONValue = .object([
            "id": .string("test-control"), "title": .string(controlTitle), "type": .string("settings-control"),
            "layout": .object(["span": .number(1)]),
            "icon": .object(["type": .string("sf-symbol"), "name": .string("lightbulb"),
                             "rendering": .string("canonical"), "unavailable": .string("reject")]),
            "props": .object(["sourceId": .string("settings"), "kind": .string(kind), "item": .string(item), "subtitle": .string(subtitle)]),
        ])
        let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
        if systemRoute {
            let pageID = try XCTUnwrap(pages.first?["id"]?.string)
            let tabID = try XCTUnwrap(json["document"]?["navigation"]?["tabs"]?.array?.first?["id"]?.string)
            json = try ServerUIRendererFixture.changing(json, path: "document/extensions", to: .object([
                "type": "native-extensions@1", "watch": "stub@1", "cameras": .array([]),
                "routes": .array([.object(["id": "home-link", "path": "home", "pageId": .string(pageID),
                    "tabId": .string(tabID), "title": "Home", "summary": "Your house", "icon": "house.fill"])]),
            ]))
        }
        let components = try XCTUnwrap(pages[pageIndex]["components"]?.array)
        let component: JSONValue = grouped ? .object([
            "id": "test-section", "title": "Server", "type": "section", "layout": .object(["span": .number(1)]),
            "props": .object(["header": "Server", "footer": "", "style": "module-list", "density": "thin",
                              "hasGlyphs": .bool(true), "spacing": .object(["type": "token", "name": "m"])]),
            "children": .array([control] + additionalControls),
        ]) : control
        json = try ServerUIRendererFixture.changing(json, path: "document/pages/\(pageIndex)/components",
                                                   to: .array(components + [component] + (grouped ? [] : additionalControls)))
        if columns {
            for index in pages.indices {
                json = try ServerUIRendererFixture.changing(json, path: "document/pages/\(index)/navigation", to: .object([
                    "type": .string("navigation-columns"), "placeholder": .string("Select an Item"), "standalone": .bool(false),
                ]))
            }
        }
        json = try ServerUIRendererFixture.changing(json, path: "document/pages/0/title", to: .string(title))
        return try ServerUIRendererFixture.publication(json)
    }

    func testNativeBackAndWideExitUseTheRealFeedbackDraftGuard() async throws {
        for wide in [false, true] {
            let model = FeedbackFormModel(kind: .bug, services: FeedbackServices(filer: FeedbackFixtureFiler()))
            let provider = UKServerUIFeedbackProvider(id: "private-settings", model: model, platform: .ios,
                isCurrentSession: { true }) { _ in
                FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                    homeAssistant: "Fixture", accessibility: "Default", locale: "en")
            }
            let publication = try publication(kind: "feedback-field", item: "description", domain: "feedback",
                                              controlTitle: "Description", pageIndex: 1, columns: wide, systemRoute: true)
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
                backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
            let window = HostedPage.show(host, size: wide ? HostedPage.splitSize : HostedPage.inScene(CGSize(width: 390, height: 844)))
            defer { window.isHidden = true }
            if wide { host.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: .regular), forChild: host.tabController) }
            await FeatureHost.settleAsync(0.1)
            let root = try ServerUIRendererFixture.root(host)
            try host.perform(.push(.init(pageId: publication.document.pages[1].id, arguments: .init(),
                                        origin: .sender, duplicate: .reuseNearest)), from: root)
            let stack = try XCTUnwrap(host.stacks[root.root])
            let settled = await FeatureHost.settleAsync(until: {
                host.tabController.view.isUserInteractionEnabled && stack.transitionCoordinator == nil
                    && root.columns?.isTransitioning != true
            })
            XCTAssertTrue(settled, "The push must finish before testing an exit.")
            let detail = try XCTUnwrap((wide ? root.columns?.entries.last?.controller : stack.topViewController) as? UKServerUIPage)
            model.descriptionText = "Keep this feedback until explicitly discarded."
            let beforeRoute = host.navigation.snapshot
            var outcome: UKServerUIRenderer.SystemRouteOutcome?
            try host.openSystemRoute(RouteRequest(path: "home")) { outcome = $0 }
            func asked() -> UIAlertController? {
                guard let alert = FeatureHost.alert(on: host), !alert.isBeingPresented, alert.transitionCoordinator == nil else { return nil }
                return alert
            }
            let routeAsked = await FeatureHost.settleAsync(until: { asked() != nil })
            XCTAssertTrue(routeAsked, "A system route asks through the same exit guard as Back.")
            FeatureHost.answer(try XCTUnwrap(asked()), DiscardChangesCopy.keepEditing)
            let routeKept = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: host) == nil })
            XCTAssertTrue(routeKept)
            XCTAssertEqual(outcome, .stayed)
            XCTAssertEqual(model.descriptionText, "Keep this feedback until explicitly discarded.")
            XCTAssertEqual(host.navigation.snapshot, beforeRoute, "Keep Editing keeps the page and the draft.")
            var wideApproved = false
            if wide {
                XCTAssertTrue(try XCTUnwrap(root.columns).isWide)
                XCTAssertEqual(host.nativeExitGate?.blocksExit(root), true, "The root must discover its wide detail's provider.")
                detail.requestColumnExit { wideApproved = true }
            } else {
                XCTAssertNil(stack.popViewController(animated: false))
                XCTAssertTrue(stack.topViewController === detail)
            }
            let confirmed = await FeatureHost.settleAsync(until: {
                guard let alert = FeatureHost.alert(on: host) else { return false }
                return !alert.isBeingPresented && alert.transitionCoordinator == nil
            })
            XCTAssertTrue(confirmed, "A dirty feedback draft must present a discard decision.")
            XCTAssertTrue(model.hasUnsavedInput)
            XCTAssertFalse(wideApproved)
            let alert = try XCTUnwrap(FeatureHost.alert(on: host))
            XCTAssertTrue(FeatureHost.answer(alert, "Discard Changes", dismissing: false))
            let exited = await FeatureHost.settleAsync(until: {
                wide ? wideApproved : stack.topViewController === root
            })
            XCTAssertTrue(exited, "Discard must finish the originally requested \(wide ? "column" : "native Back") exit.")
            XCTAssertFalse(model.hasUnsavedInput)
            if wide { XCTAssertTrue(wideApproved) }
            else { XCTAssertTrue(stack.topViewController === root) }
            HostedPage.hideTracked()
        }
    }

    func testSettingsExitRejectsAnExpiredSessionWithoutDiscardingOrLeaving() async throws {
        let provider = SettingsExitSpyProvider()
        let publication = try publication(kind: "feedback-field", item: "description", domain: "feedback",
                                          controlTitle: "Description")
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
                                          backdrop: ServerUIRendererFixture.backdrop(),
                                          settingsProviders: ["private-settings": provider])
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        var failures: [UKServerUIRendererError] = []
        var completed = false
        host.onError = { failures.append($0) }

        host.requestSettingsExit(from: page) { completed = true }
        let asked = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: host) != nil })
        XCTAssertTrue(asked)
        provider.currentSession = false
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Discard Changes",
                                         dismissing: false))
        let rejected = await FeatureHost.settleAsync(until: { !failures.isEmpty && FeatureHost.alert(on: host) == nil })
        XCTAssertTrue(rejected)
        XCTAssertEqual(provider.discardCount, 0)
        XCTAssertEqual(provider.exitCount, 0)
        XCTAssertFalse(completed)
        XCTAssertTrue(provider.dirty)
    }

    func testSettingsExitOwnerPlanRejectsAReplacedDraftBeforeTouchingIt() {
        let provider = SettingsExitSpyProvider()
        let plan = UKServerUISettingsExitOwnerPlan(providers: [provider], drafts: [])
        provider.discard()
        provider.dirty = true
        var exitCount = 0
        var completionCount = 0

        XCTAssertFalse(plan.complete(stateIsValid: { _, _ in true }, didExit: {
            exitCount += 1
            return true
        }, continuation: { completionCount += 1 }))
        XCTAssertEqual(provider.discardCount, 1)
        XCTAssertEqual(exitCount, 0)
        XCTAssertEqual(completionCount, 0)
        XCTAssertTrue(provider.dirty)
    }

    func testAwayExitPlanRejectsVacationResetAndReopenBeforeTouchingEitherOwner() throws {
        GalleryHouse.install()
        defer { GalleryHouse.uninstall() }
        let house = DemoHouse.config
        let viewer = try XCTUnwrap(house.chores.people.first)
        let caller = LoggingResponder()
        let away = try UKServerUIHouseholdProviders.away(
            id: "private-settings", configuration: house, authenticatedUserID: viewer.haUserId,
            store: VacationFixtures.store(.ready), caller: caller, current: { true })
        let second = SettingsExitSpyProvider()
        away.vacation.tapCard()
        let plan = UKServerUISettingsExitOwnerPlan(providers: [away, second], drafts: [])
        let openedGeneration = away.vacation.draftGeneration
        away.vacation.updatePendingRange(.init(
            start: WallClock(date: "2040-06-10", time: "08:00"),
            end: WallClock(date: "2040-06-11", time: "18:00")))
        XCTAssertEqual(away.vacation.draftGeneration, openedGeneration)

        away.vacation.cancelConfirmation()
        away.vacation.tapCard()
        var exitCount = 0
        var continuationCount = 0
        XCTAssertTrue(away.vacation.isConfirming)
        XCTAssertFalse(away.blocksExit, "A clean selection closes without a discard prompt.")
        XCTAssertTrue(away.canDiscard)

        XCTAssertFalse(plan.complete(stateIsValid: { _, _ in true }, didExit: {
            exitCount += 1
            return true
        }, continuation: { continuationCount += 1 }))
        XCTAssertNotNil(away.vacation.pendingRange)
        XCTAssertEqual(second.discardCount, 0)
        XCTAssertEqual(second.exitCount, 0)
        XCTAssertEqual(exitCount, 0)
        XCTAssertEqual(continuationCount, 0)
        XCTAssertEqual(away.draftGenerationsByOwner.count, 2)
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testAwayExitPlanRejectsSoloCancelAndReopenOnTheSameProvider() throws {
        GalleryHouse.install()
        defer { GalleryHouse.uninstall() }
        let house = DemoHouse.config
        let viewer = try XCTUnwrap(house.chores.people.first)
        let caller = LoggingResponder()
        let away = try UKServerUIHouseholdProviders.away(
            id: "private-settings", configuration: house, authenticatedUserID: viewer.haUserId,
            store: VacationFixtures.store(.ready), caller: caller, current: { true })
        away.solo.selectTraveler(.resident1)
        away.solo.openEditor()
        let plan = UKServerUISettingsExitOwnerPlan(providers: [away], drafts: [])
        let openedGeneration = away.solo.draftGeneration
        away.solo.scheduleDraft.start = WallClock(date: "2040-06-10", time: "08:00")
        away.solo.scheduleDraft.end = WallClock(date: "2040-06-11", time: "18:00")
        XCTAssertEqual(away.solo.draftGeneration, openedGeneration)

        away.solo.closeEditor()
        away.solo.openEditor()
        var continuationCount = 0
        XCTAssertFalse(plan.complete(
            stateIsValid: { _, _ in true },
            didExit: { XCTFail("A replaced Away draft must not exit"); return true },
            continuation: { continuationCount += 1 }))
        XCTAssertTrue(away.solo.editorOpen)
        XCTAssertNotEqual(away.solo.draftGeneration, openedGeneration)
        XCTAssertEqual(continuationCount, 0)
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testAwayExitPlanRejectsVacationToSoloReplacement() throws {
        GalleryHouse.install()
        defer { GalleryHouse.uninstall() }
        let house = DemoHouse.config
        let viewer = try XCTUnwrap(house.chores.people.first)
        let caller = LoggingResponder()
        let away = try UKServerUIHouseholdProviders.away(
            id: "private-settings", configuration: house, authenticatedUserID: viewer.haUserId,
            store: VacationFixtures.store(.ready), caller: caller, current: { true })
        away.vacation.tapCard()
        let plan = UKServerUISettingsExitOwnerPlan(providers: [away], drafts: [])

        away.vacation.cancelConfirmation()
        away.solo.selectTraveler(.resident1)
        away.solo.openEditor()
        XCTAssertFalse(away.blocksExit, "A clean Solo draft closes without a discard prompt.")
        XCTAssertTrue(away.solo.editorOpen)
        XCTAssertFalse(plan.complete(
            stateIsValid: { _, _ in true },
            didExit: { XCTFail("A replacement owner draft must not exit"); return true },
            continuation: { XCTFail("A replacement owner draft must not continue") }))
        XCTAssertTrue(away.solo.editorOpen)
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testAwayExitPlanRejectsPendingFictionalCommandWithoutDiscarding() async throws {
        GalleryHouse.install()
        defer { GalleryHouse.uninstall() }
        let house = DemoHouse.config
        let viewer = try XCTUnwrap(house.chores.people.first)
        let responder = SettingsExitHoldingResponder()
        let away = try UKServerUIHouseholdProviders.away(
            id: "private-settings", configuration: house, authenticatedUserID: viewer.haUserId,
            store: VacationFixtures.store(.ready), caller: responder, current: { true })
        away.solo.selectTraveler(.resident1)
        away.solo.openEditor()
        let plan = UKServerUISettingsExitOwnerPlan(providers: [away], drafts: [])
        let generation = away.solo.draftGeneration
        let command = Task { await away.solo.confirmSchedule() }
        let pending = await FeatureHost.settleAsync(until: {
            away.solo.household.pending && responder.commands == 1
        })
        XCTAssertTrue(pending)
        var continuationCount = 0

        XCTAssertFalse(plan.complete(
            stateIsValid: { _, _ in true },
            didExit: { XCTFail("A pending Away command must not exit"); return true },
            continuation: { continuationCount += 1 }))
        XCTAssertTrue(away.solo.editorOpen)
        XCTAssertEqual(away.solo.draftGeneration, generation)
        XCTAssertEqual(continuationCount, 0)
        XCTAssertEqual(responder.commands, 1)

        responder.rejectAsConflict()
        await command.value
        XCTAssertFalse(away.solo.household.pending)
        XCTAssertTrue(away.solo.editorOpen)
        XCTAssertEqual(away.solo.draftGeneration, generation)
    }

    func testSettingsExitOwnerPlanPreflightsEveryOwnerBeforeAnyDiscard() {
        let first = SettingsExitSpyProvider()
        let second = SettingsExitSpyProvider()
        let plan = UKServerUISettingsExitOwnerPlan(providers: [first, second], drafts: [])
        second.discardable = false
        var exitCount = 0
        var completionCount = 0

        XCTAssertFalse(plan.complete(stateIsValid: { _, _ in true }, didExit: {
            exitCount += 1
            return true
        }, continuation: { completionCount += 1 }))
        XCTAssertEqual(first.discardCount, 0)
        XCTAssertEqual(second.discardCount, 0)
        XCTAssertEqual(exitCount, 0)
        XCTAssertEqual(completionCount, 0)
    }

    func testSettingsExitOwnerPlanCompletesNormalAndPristineFlowsOnce() {
        for ownerCount in 0...2 {
            let providers = (0..<ownerCount).map { _ in SettingsExitSpyProvider() }
            let attached = ownerCount == 0 ? [SettingsExitSpyProvider()] : providers
            if ownerCount == 0 { attached[0].dirty = false }
            let plan = UKServerUISettingsExitOwnerPlan(
                providers: ownerCount == 0 ? [] : providers, drafts: [])
            var exits = 0
            var completions = 0

            XCTAssertTrue(plan.complete(stateIsValid: { _, _ in true }, didExit: {
                attached.forEach { $0.didExit() }
                exits += 1
                return true
            }, continuation: { completions += 1 }), "owners: \(ownerCount)")
            XCTAssertEqual(providers.reduce(0) { $0 + $1.discardCount }, ownerCount)
            XCTAssertEqual(attached.reduce(0) { $0 + $1.exitCount }, max(ownerCount, 1))
            XCTAssertEqual(exits, 1)
            XCTAssertEqual(completions, 1)
        }
    }

    func testSettingsExitRejectsAChangedOrBusyBlockerAfterConfirmation() async throws {
        for change in ["pristine", "busy"] {
            let provider = SettingsExitSpyProvider()
            let publication = try publication(kind: "feedback-field", item: "description", domain: "feedback",
                                              controlTitle: "Description")
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
                                              backdrop: ServerUIRendererFixture.backdrop(),
                                              settingsProviders: ["private-settings": provider])
            let window = HostedPage.show(host)
            let page = try ServerUIRendererFixture.root(host)
            var failures: [UKServerUIRendererError] = []
            var completed = false
            host.onError = { failures.append($0) }

            host.requestSettingsExit(from: page) { completed = true }
            let asked = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: host) != nil })
            XCTAssertTrue(asked)
            if change == "pristine" { provider.dirty = false }
            else { provider.discardable = false }
            XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Discard Changes",
                                             dismissing: false))
            let rejected = await FeatureHost.settleAsync(until: { !failures.isEmpty && FeatureHost.alert(on: host) == nil })
            XCTAssertTrue(rejected)
            XCTAssertEqual(provider.discardCount, 0, change)
            XCTAssertEqual(provider.exitCount, 0, change)
            XCTAssertFalse(completed, change)
            window.isHidden = true
            HostedPage.hideTracked()
        }
    }

    func testSettingsExitDoesNotPopAReplacementPage() async throws {
        let provider = SettingsExitSpyProvider()
        let publication = try publication(kind: "feedback-field", item: "description", domain: "feedback",
                                          controlTitle: "Description", pageIndex: 1)
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
                                          backdrop: ServerUIRendererFixture.backdrop(),
                                          settingsProviders: ["private-settings": provider])
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let root = try ServerUIRendererFixture.root(host)
        try host.perform(.push(.init(pageId: publication.document.pages[1].id, arguments: .init(),
                                    origin: .sender, duplicate: .reuseNearest)), from: root)
        let stack = try XCTUnwrap(host.stacks[root.root])
        let detail = try XCTUnwrap(stack.topViewController as? UKServerUIPage)
        var failures: [UKServerUIRendererError] = []
        var completed = false
        host.onError = { failures.append($0) }

        host.requestSettingsExit(from: detail) {
            completed = true
            _ = stack.popViewController(animated: false)
        }
        let asked = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: host) != nil })
        XCTAssertTrue(asked)
        let alert = try XCTUnwrap(FeatureHost.alert(on: host))
        let replacement = UIViewController()
        stack.setViewControllers([root, replacement], animated: false)
        XCTAssertTrue(FeatureHost.answer(alert, "Discard Changes", dismissing: false))
        let rejected = await FeatureHost.settleAsync(until: { !failures.isEmpty && FeatureHost.alert(on: host) == nil }, timeout: 2)
        XCTAssertTrue(rejected)
        XCTAssertEqual(provider.discardCount, 0)
        XCTAssertEqual(provider.exitCount, 0)
        XCTAssertFalse(completed)
        XCTAssertTrue(stack.topViewController === replacement)
    }

    func testMissingTargetAndExpiredSessionRejectBeforeRendering() throws {
        let publication = try publication()
        let context = UKContext(store: EntityStore(), caller: HostedCaller())
        XCTAssertThrowsError(try UKServerUIRenderer(publication: publication, context: context,
                                                    backdrop: ServerUIRendererFixture.backdrop()))
        let empty = UKServerUIHouseholdProvider(id: "private-settings", targets: [:], isCurrentSession: { true })
        XCTAssertThrowsError(try UKServerUIRenderer(publication: publication, context: context,
                                                    backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": empty]))
        let stale = UKServerUIHouseholdProvider(id: "private-settings", targets: [:], isCurrentSession: { false })
        XCTAssertThrowsError(try UKServerUISettingsProviders.validate(publication.document, providers: ["private-settings": stale]))
    }

    /// The read-only Server and Account rows keep the grouped form's content inset, including when values stack at AX5.
    func testHomeAssistantValueKeepsFormInsetsAndAccessibleValue() async throws {
        let address = "replay.example"
        let publication = try publication(kind: "ha-value", item: "address", domain: "profile", controlTitle: "Address", grouped: true)
        for width in [402.0, 466.0, 834.0] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let provider = UKServerUIProfileProvider(
                    id: "private-settings", location: nil, people: [:], isCurrentSession: { true },
                    signOut: {}, homeAssistant: { _ in }, homeAssistantSnapshot: {
                        .init(address: address, connection: "Connected", version: nil,
                              houseLayout: .init(hasDocument: true, status: .ready, missing: []),
                              account: .ready("Replay"),
                              role: "User", canAdminister: false)
                    })
                let renderer = try UKServerUIRenderer(
                    publication: publication, context: UKContext(store: EntityStore()),
                    backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
                let window = HostedPage.show(renderer, size: CGSize(width: width, height: 840), inScene: false)
                defer { window.isHidden = true }
                window.traitOverrides.preferredContentSizeCategory = category
                let page = try ServerUIRendererFixture.root(renderer)
                await HostedPage.pump()
                let row = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKRowView }
                    .first { $0.accessibilityIdentifier == "test-control" })
                let children = HostedPage.descendants(of: row)
                let labels = children.compactMap { $0 as? UILabel }
                let title = try XCTUnwrap(labels.first { $0.text == "Address" })
                let value = try XCTUnwrap(labels.first { $0.text == address })
                let titleFrame = title.convert(title.bounds, to: row)
                let valueFrame = value.convert(value.bounds, to: row)
                let context = "\(width) pt \(category.rawValue)"
                XCTAssertEqual(titleFrame.minX, 16, accuracy: 0.5, context)
                if category == .large {
                    XCTAssertEqual(valueFrame.maxX, row.bounds.width - 16, accuracy: 0.5, context)
                } else {
                    XCTAssertEqual(valueFrame.minX, 16, accuracy: 0.5, context)
                    XCTAssertGreaterThanOrEqual(valueFrame.minY, titleFrame.maxY, context)
                }
                let element = try XCTUnwrap(children.first { $0.isAccessibilityElement && $0.accessibilityLabel == "Address" })
                XCTAssertEqual(element.accessibilityValue, address)
                XCTAssertTrue(element.accessibilityTraits.contains(.staticText))
            }
        }
    }

    /// The Account row uses the session's explicit state, never inferring loading or availability from display text.
    func testHomeAssistantAccountFollowsStateWithoutNameSentinels() async throws {
        let role: JSONValue = .object([
            "id": "test-role", "title": "Role", "type": "settings-control", "layout": .object(["span": .number(1)]),
            "icon": .object(["type": "sf-symbol", "name": "person", "rendering": "canonical", "unavailable": "reject"]),
            "props": .object(["sourceId": "settings", "kind": "ha-value", "item": "role", "subtitle": ""]),
        ])
        let publication = try publication(kind: "ha-value", item: "account", domain: "profile",
                                          controlTitle: "Signed in as", grouped: true, additionalControls: [role])
        for width in [402.0, 466.0, 834.0] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let state = HomeAssistantAccountState()
                let provider = UKServerUIProfileProvider(
                    id: "private-settings", location: nil, people: [:],
                    isCurrentSession: { state.isCurrent }, signOut: {}, homeAssistant: { _ in },
                    homeAssistantSnapshot: { state.snapshot })
                let renderer = try UKServerUIRenderer(
                    publication: publication, context: UKContext(store: EntityStore()),
                    backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
                let window = HostedPage.show(renderer, size: CGSize(width: width, height: 840), inScene: false)
                defer { window.isHidden = true }
                window.traitOverrides.preferredContentSizeCategory = category
                let page = try ServerUIRendererFixture.root(renderer)
                await HostedPage.pump()

                func row(_ id: String) throws -> UKRowView {
                    try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKRowView }
                        .first { $0.accessibilityIdentifier == id })
                }
                func isEffectivelyHidden(_ view: UIView) -> Bool {
                    var ancestor: UIView? = view
                    while let current = ancestor {
                        if current.isHidden { return true }
                        ancestor = current.superview
                    }
                    return false
                }
                func assertOneSpokenLoading(on account: UKRowView, file: StaticString = #filePath, line: UInt = #line) {
                    let spoken = HostedPage.descendants(of: account).filter {
                        $0.isAccessibilityElement && $0.accessibilityLabel == "Signed in as"
                    }
                    XCTAssertEqual(spoken.count, 1, file: file, line: line)
                    XCTAssertEqual(spoken.first?.accessibilityValue, "Loading", file: file, line: line)
                }

                let accountRow = try row("test-control")
                let roleRow = try row("test-role")
                let initialSpinner = try XCTUnwrap(HostedPage.descendants(of: accountRow)
                    .compactMap { $0 as? UKArcSpinnerView }.first)
                XCTAssertEqual(HostedPage.descendants(of: accountRow).compactMap { $0 as? UKArcSpinnerView }.count, 1)
                XCTAssertFalse(initialSpinner.isAccessibilityElement)
                assertOneSpokenLoading(on: accountRow)
                XCTAssertTrue(isEffectivelyHidden(roleRow))

                state.connection = "Offline"
                state.account = .ready("Loading")
                await HostedPage.pump()
                XCTAssertNil(initialSpinner.window, "A ready account removes and stops its loading arc.")
                XCTAssertTrue(HostedPage.descendants(of: accountRow).compactMap { $0 as? UKArcSpinnerView }.isEmpty)
                XCTAssertTrue(HostedPage.labels(in: accountRow).contains("Loading"))
                assertOneSpokenLoading(on: accountRow)
                XCTAssertFalse(isEffectivelyHidden(roleRow))

                state.connection = "Reconnecting…"
                await HostedPage.pump()
                XCTAssertTrue(HostedPage.labels(in: accountRow).contains("Loading"))
                XCTAssertTrue(HostedPage.descendants(of: accountRow).compactMap { $0 as? UKArcSpinnerView }.isEmpty)

                state.connection = "Offline"
                state.account = .unavailable
                await HostedPage.pump()
                XCTAssertTrue(HostedPage.labels(in: accountRow).contains("Unavailable offline"))
                XCTAssertTrue(HostedPage.descendants(of: accountRow).compactMap { $0 as? UKArcSpinnerView }.isEmpty)
                XCTAssertTrue(isEffectivelyHidden(roleRow))

                state.connection = "Connected"
                state.account = .ready("Unavailable offline")
                await HostedPage.pump()
                XCTAssertTrue(HostedPage.labels(in: accountRow).contains("Unavailable offline"))
                XCTAssertFalse(isEffectivelyHidden(roleRow), "A literal unavailable name is still ready.")

                state.isCurrent = false
                state.account = .loading
                await HostedPage.pump()
                XCTAssertTrue(isEffectivelyHidden(accountRow))
                XCTAssertTrue(isEffectivelyHidden(roleRow))
                XCTAssertTrue(HostedPage.descendants(of: accountRow).compactMap { $0 as? UKArcSpinnerView }.isEmpty)
            }
        }
    }

    /// The authored description is visible and wraps inside the one actionable row, not a duplicate accessibility hint.
    func testHomeAssistantWebLinkDrawsAndSpeaksAuthoredDescription() async throws {
        let subtitle = "Manage language, theme, security, and notification preferences for this account."
        let publication = try publication(kind: "ha-web", item: "profile", domain: "profile",
                                          controlTitle: "Profile", subtitle: subtitle, grouped: true)
        for width in [402.0, 466.0, 834.0] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let provider = UKServerUIProfileProvider(
                    id: "private-settings", location: nil, people: [:], isCurrentSession: { true },
                    signOut: {}, homeAssistant: { _ in }, homeAssistantSnapshot: {
                        .init(address: "replay.example", connection: "Connected", version: nil,
                              houseLayout: .init(hasDocument: true, status: .ready, missing: []),
                              account: .ready("Replay"),
                              role: "User", canAdminister: false)
                    }, openHomeAssistantWeb: { _, _, _ in })
                let renderer = try UKServerUIRenderer(
                    publication: publication, context: UKContext(store: EntityStore()),
                    backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
                let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900), inScene: false)
                defer { window.isHidden = true }
                window.traitOverrides.preferredContentSizeCategory = category
                let page = try ServerUIRendererFixture.root(renderer)
                await HostedPage.pump()
                let button = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKRowButton }
                    .first { $0.accessibilityIdentifier == "test-control" })
                let description = try XCTUnwrap(HostedPage.descendants(of: button).compactMap { $0 as? UILabel }
                    .first { $0.text == subtitle })
                let allocated = description.convert(description.bounds, to: button)
                let needed = description.sizeThatFits(CGSize(width: allocated.width, height: .greatestFiniteMagnitude)).height
                let context = "\(width) pt \(category.rawValue)"
                XCTAssertFalse(description.isHidden, context)
                XCTAssertGreaterThanOrEqual(allocated.height + 1, needed, context)
                XCTAssertLessThanOrEqual(allocated.maxY, button.bounds.height + 0.5, context)
                if category.isAccessibilityCategory {
                    XCTAssertGreaterThan(allocated.height, description.font.lineHeight, context)
                }
                XCTAssertGreaterThanOrEqual(button.bounds.height, 44, context)
                XCTAssertTrue(button.isAccessibilityElement && button.accessibilityTraits.contains(.button), context)
                XCTAssertTrue(button.accessibilityTraits.contains(.link), context)
                XCTAssertEqual(button.accessibilityLabel, "Profile, \(subtitle)", context)
                XCTAssertNil(button.accessibilityHint, context)
            }
        }
    }

    func testHomeAssistantWebBackKeepsTheFormButCloseGuardsItsDraft() async throws {
        var fixture = try ServerUIRendererFixture.json()
        let link: JSONValue = .object([
            "id": "test-web-link", "title": "Profile", "type": "settings-control", "layout": .object(["span": .number(1)]),
            "icon": .object(["type": "sf-symbol", "name": "person.crop.circle", "rendering": "canonical", "unavailable": "reject"]),
            "props": .object(["sourceId": "web-profile", "kind": "ha-web", "item": "profile", "subtitle": "Your account"]),
        ])
        let note: JSONValue = .object([
            "id": "test-note", "title": "Description", "type": "settings-control", "layout": .object(["span": .number(1)]),
            "icon": .object(["type": "sf-symbol", "name": "note.text", "rendering": "canonical", "unavailable": "reject"]),
            "props": .object(["sourceId": "web-feedback", "kind": "feedback-field", "item": "description", "subtitle": ""]),
        ])
        let sources = try XCTUnwrap(fixture["document"]?["dataSources"]?.array)
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/dataSources", to: .array(sources + [
            .object(["id": "web-profile", "kind": "model", "model": "settings-provider@1",
                     "inputs": .object(["providerId": "web-profile", "domain": "profile"])]),
            .object(["id": "web-feedback", "kind": "model", "model": "settings-provider@1",
                     "inputs": .object(["providerId": "web-feedback", "domain": "feedback"])]),
        ]))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/components", to: .array([link, note]))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/presentation/fullScreen", to: .bool(true))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities
            + ["sh.full-screen-modal@1", "sh.settings-controls@1"]
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(fixture)
        let compatible = try ServerUIRendererFixture.publication(ServerUIRendererFixture.changing(
            fixture, path: "/document/modals/0/title", to: "Settings Detail"))
        let changed = try ServerUIRendererFixture.publication(ServerUIRendererFixture.changing(
            fixture, path: "/document/modals/0/components/0/props/subtitle", to: "Updated account link"))

        let session = AppSession(tokenStore: InMemoryTokenStore())
        let store = EntityStore()
        let connection = HassConnection(server: .example, tokens: TokenManager(store: InMemoryTokenStore()), store: store)
        let context = UKContext(store: store)
        for width in [402.0, 466.0, 834.0] {
            let model = FeedbackFormModel(kind: .bug, services: FeedbackServices(filer: FeedbackFixtureFiler()))
            let feedback = UKServerUIFeedbackProvider(id: "web-feedback", model: model, platform: .ios,
                isCurrentSession: { true }) { _ in
                FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                    homeAssistant: "Fixture", accessibility: "Default", locale: "en")
            }
            let profile = UKServerUIProfileProvider(
                id: "web-profile", location: nil, people: [:], isCurrentSession: { true },
                signOut: {}, homeAssistant: { _ in }, homeAssistantSnapshot: {
                    .init(address: "replay.example", connection: "Connected", version: nil,
                          houseLayout: .init(hasDocument: true, status: .ready, missing: []),
                          account: .ready("Replay"),
                          role: "User", canAdminister: false)
                }, openHomeAssistantWeb: { destination, control, owner in
                    let renderer = try XCTUnwrap(owner.renderer)
                    XCTAssertTrue(try renderer.pushHomeAssistantWeb(control, from: owner) { close in
                        UKHomeAssistantWebPageViewController(page: destination, session: session, connection: connection, close: close)
                    })
                })
            let backdrop = try ServerUIRendererFixture.backdrop()
            let renderer = try UKServerUIRenderer(publication: publication, context: context, backdrop: backdrop,
                settingsProviders: ["web-profile": profile, "web-feedback": feedback])
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            defer { window.isHidden = true }
            let root = try ServerUIRendererFixture.root(renderer)
            try renderer.perform(.present(modalId: publication.document.modals[0].id, arguments: .init(), ifPresented: .reject), from: root)
            let shown = await FeatureHost.settleAsync(until: { renderer.modal?.view.window != nil && renderer.modal?.transitionCoordinator == nil })
            XCTAssertTrue(shown)
            let modal = try XCTUnwrap(renderer.modal)
            let form = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
            let snapshot = renderer.navigation.snapshot

            func linkButton() throws -> UKRowButton {
                try XCTUnwrap(HostedPage.descendants(of: form.view).compactMap { $0 as? UKRowButton }
                    .first { $0.accessibilityIdentifier == "test-web-link" })
            }

            func openWeb() async throws -> UKHomeAssistantWebPageViewController {
                try linkButton().sendActions(for: .touchUpInside)
                let pushed = await FeatureHost.settleAsync(until: {
                    modal.topViewController is UKHomeAssistantWebPageViewController && modal.transitionCoordinator == nil
                })
                XCTAssertTrue(pushed)
                let web = try XCTUnwrap(modal.topViewController as? UKHomeAssistantWebPageViewController)
                XCTAssertNil(modal.presentedViewController)
                XCTAssertTrue(modal.viewControllers.first === form)
                XCTAssertEqual(renderer.navigation.snapshot, snapshot)
                XCTAssertFalse(web.navigationItem.hidesBackButton)
                XCTAssertEqual(web.navigationItem.rightBarButtonItems?.first?.accessibilityIdentifier, "haSettings.done")
                XCTAssertNotNil(FeatureHost.barItem("haWeb.reload", on: web))
                return web
            }

            let web = try await openWeb()
            try renderer.apply(publication: compatible, backdrop: backdrop)
            XCTAssertTrue(modal.topViewController === web, "Unrelated form copy must not reload the mounted WebView.")
            try renderer.apply(publication: changed, backdrop: backdrop)
            XCTAssertTrue(modal.topViewController === form, "An edited link must retire its old native detail.")
            XCTAssertEqual(renderer.navigation.snapshot, snapshot)

            let retainedButton = try linkButton()
            let draft = "Keep this feedback until explicitly discarded."
            model.descriptionText = draft
            let draftWeb = try await openWeb()
            XCTAssertTrue(modal.popViewController(animated: false) === draftWeb)
            XCTAssertTrue(modal.topViewController === form)
            XCTAssertTrue(try linkButton() === retainedButton)
            XCTAssertEqual(renderer.navigation.snapshot, snapshot)
            XCTAssertEqual(model.descriptionText, draft)

            let closeWeb = try await openWeb()
            let close = try XCTUnwrap(FeatureHost.barItem("haSettings.done", on: closeWeb))
            XCTAssertTrue(FeatureHost.press(close))
            let asked = await FeatureHost.settleAsync(until: {
                guard let alert = FeatureHost.alert(on: renderer) else { return false }
                return !alert.isBeingPresented && alert.transitionCoordinator == nil
            })
            XCTAssertTrue(asked)
            XCTAssertEqual(model.descriptionText, draft)
            XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: renderer)), "Discard Changes", dismissing: false))
            let closed = await FeatureHost.settleAsync(until: { renderer.modal == nil })
            XCTAssertTrue(closed)
            XCTAssertFalse(model.hasUnsavedInput)
            XCTAssertTrue(renderer.navigation.snapshot.presentations.isEmpty)
            window.isHidden = true
        }
    }

    func testTripAndVacationDatePairsUseTheirOwnVisibleAndSpokenLabels() throws {
        GalleryHouse.install()
        defer { GalleryHouse.uninstall() }
        let house = DemoHouse.config, store = VacationFixtures.store(.ready), caller = LoggingResponder()
        let viewer = try XCTUnwrap(house.chores.people.first)
        for (kind, labels) in [("solo-dates", [SoloTripCopy.departs, SoloTripCopy.returns]),
                               ("vacation-dates", [Vacation.Copy.starts, Vacation.Copy.ends])] {
            let provider = try UKServerUIHouseholdProviders.away(id: "private-settings", configuration: house,
                authenticatedUserID: viewer.haUserId, store: store, caller: caller, current: { true })
            if kind == "solo-dates" {
                provider.solo.editorOpen = true
            } else {
                XCTAssertTrue(provider.vacation.cardOpensSheet)
                provider.vacation.tapCard()
            }
            let renderer = try UKServerUIRenderer(publication: publication(kind: kind, item: "", domain: "away"),
                context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop(),
                settingsProviders: ["private-settings": provider])
            let window = HostedPage.show(renderer)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(renderer)
            let atom = try XCTUnwrap(page.nodes["test-control"]?.view as? UKServerUISettingsAtom)
            XCTAssertFalse(atom.isHidden)
            let pair = try XCTUnwrap(atom.content as? UKVacationDateFieldsView)
            let rows = HostedPage.descendants(of: pair).compactMap { $0 as? UKScheduleDatePicker }
            XCTAssertEqual(rows.count, 2)
            for (suffix, label) in zip(["start", "end"], labels) {
                let id = "test-control.\(suffix)"
                let row = try XCTUnwrap(rows.first { $0.field.identifier == id })
                let parts = HostedPage.descendants(of: row)
                XCTAssertTrue(parts.compactMap { $0 as? UILabel }.contains { !$0.isHidden && $0.text == label })
                let picker = try XCTUnwrap(parts.compactMap { $0 as? UIDatePicker }.first { $0.accessibilityIdentifier == id })
                XCTAssertEqual(picker.accessibilityLabel, label)
            }
        }
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testVacationConfirmExplainsInvalidDatesAndRestoresItsAuthoredHint() async throws {
        GalleryHouse.install()
        defer { GalleryHouse.uninstall() }
        let house = DemoHouse.config, viewer = try XCTUnwrap(house.chores.people.first)
        let start = WallClock(date: "2040-06-10", time: "08:00"), end = WallClock(date: "2040-06-10", time: "18:00")
        for subtitle in ["Review your draft.", ""] {
            let store = VacationFixtures.store(.ready), caller = LoggingResponder()
            let provider = try UKServerUIHouseholdProviders.away(id: "private-settings", configuration: house,
                authenticatedUserID: viewer.haUserId, store: store, caller: caller, current: { true })
            provider.vacation.tapCard()
            XCTAssertTrue(provider.vacation.isConfirming)
            let renderer = try UKServerUIRenderer(
                publication: publication(kind: "vacation-confirm", item: "", domain: "away", subtitle: subtitle),
                context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop(),
                settingsProviders: ["private-settings": provider])
            let window = HostedPage.show(renderer)
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(renderer)
            let atom = try XCTUnwrap(page.nodes["test-control"]?.view as? UKServerUISettingsAtom)
            let row = try XCTUnwrap(atom.content as? UKGroupedRowButton)
            for (from, to, valid) in [(start, end, true), (end, start, false), (start, start, false), (start, end, true)] {
                provider.vacation.updatePendingRange(.init(start: from, end: to))
                let expected = valid ? subtitle : Vacation.Copy.dateRangeError
                let updated = await HostedPage.settle {
                    row.isEnabled == valid && (row.accessibilityHint ?? "") == expected
                }
                XCTAssertTrue(updated)
                XCTAssertEqual(row.hint, expected)
                XCTAssertEqual(row.accessibilityTraits.contains(.notEnabled), !valid)
                XCTAssertTrue(atom.content === row)
            }
            provider.vacation.updatePendingRange(.init(start: start, end: end))
            store.apply([EntityState(entityId: Vacation.modeEntityId, state: "on")])
            let refused = await HostedPage.settle {
                !row.isEnabled && provider.vacation.cardEnabled && !provider.vacation.canConfirm
            }
            XCTAssertTrue(refused)
            XCTAssertTrue(row.accessibilityTraits.contains(.notEnabled))
            XCTAssertEqual(row.hint, subtitle)
            XCTAssertFalse(provider.vacation.confirm())
            XCTAssertTrue(provider.vacation.isConfirming)

            let edited = Vacation.DateRange(start: start, end: WallClock(date: "2040-06-11", time: "18:00"))
            provider.vacation.updatePendingRange(edited)
            await FeatureHost.settleAsync()
            XCTAssertEqual(provider.vacation.pendingRange, edited)
            XCTAssertTrue(caller.calls.isEmpty)
        }
    }

    func testFeedbackFieldMeasuresRequestedWidthBeforeItsFrameCatchesUp() throws {
        let model = FeedbackFormModel(kind: .bug, services: FeedbackServices(filer: FeedbackFixtureFiler()))
        model.descriptionText = String(repeating: "This description must wrap without clipping or losing text. ", count: 16)
        let provider = UKServerUIFeedbackProvider(id: "private-settings", model: model, platform: .ios,
                                                 isCurrentSession: { true }) { _ in
            FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                homeAssistant: "Fixture", accessibility: "AX5", locale: "en")
        }
        let renderer = try UKServerUIRenderer(
            publication: publication(kind: "feedback-field", item: "description", domain: "feedback", controlTitle: "Description"),
            context: UKContext(store: EntityStore(), caller: HostedCaller()),
            backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
        var heights: [CGFloat] = []
        for width in [390.0, 744.0, 1024.0] {
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            let page = try ServerUIRendererFixture.root(renderer)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            page.view.setNeedsLayout()
            page.view.layoutIfNeeded()
            let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
            let field = try XCTUnwrap(atom.content as? UKFeedbackTextView)
            field.bounds.size.width = 320
            let available = width - 32
            let measured = atom.gridHeight(forWidth: available)
            let expected = ceil(field.sizeThatFits(CGSize(width: available, height: .greatestFiniteMagnitude)).height)
            XCTAssertEqual(measured, expected, accuracy: 1)
            XCTAssertGreaterThan(measured, field.minimumHeight)
            XCTAssertEqual(field.accessibilityLabel, "Description")
            XCTAssertEqual(field.text, model.descriptionText)
            heights.append(measured)
            window.isHidden = true
        }
        XCTAssertGreaterThan(heights[0], heights[2])
    }

    func testFeedbackStopRemeasuresFromHiddenToVisibleWhileUploadingAtEveryFamilyWidth() async throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("fixture.png")
        try png.write(to: source)
        for width in [390.0, 744.0, 1024.0] {
            let staged = try FeedbackPickedMedia.stage(source)
            let model = FeedbackFormModel(kind: .bug, services: FeedbackServices(filer: FeedbackFixtureFiler(delay: .seconds(5))))
            model.title = "[Bug] Synthetic stop control"
            model.descriptionText = "A synthetic report used only to hold the upload state."
            await model.startImportPicked([{ staged }]).value
            await model.checkAvailability()
            XCTAssertEqual(model.attachments.count, 1)
            let provider = UKServerUIFeedbackProvider(id: "private-settings", model: model, platform: .ios,
                                                      isCurrentSession: { true }) { _ in
                FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                    homeAssistant: "Fixture", accessibility: "Default", locale: "en")
            }
            let renderer = try UKServerUIRenderer(
                publication: publication(kind: "feedback-stop", item: "", domain: "feedback", controlTitle: "Stop Sending"),
                context: UKContext(store: EntityStore(), caller: HostedCaller()),
                backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            let page = try ServerUIRendererFixture.root(renderer)
            let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
            let button = try XCTUnwrap(atom.content as? UKPrimaryButton)
            await FeatureHost.settleAsync(0.1)
            XCTAssertTrue(button.isHidden)
            XCTAssertEqual(atom.gridHeight(forWidth: width - 32), 0)

            model.submit(platform: .ios) {
                FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                    homeAssistant: "Fixture", accessibility: "Default", locale: "en")
            }
            let shown = await FeatureHost.settleAsync(until: {
                !button.isHidden && atom.gridHeight(forWidth: width - 32) >= UKPrimaryButtonStyle.height
            })
            XCTAssertTrue(shown, "width \(width): the authored host grows when Stop becomes available")
            page.view.setNeedsLayout()
            page.view.layoutIfNeeded()
            XCTAssertFalse(atom.isHidden)
            XCTAssertGreaterThanOrEqual(atom.bounds.height, UKPrimaryButtonStyle.height, "width \(width): the laid-out host shows Stop")
            XCTAssertTrue(button.accessibilityTraits.contains(.button))
            XCTAssertEqual(button.accessibilityLabel, "Stop Sending")
            XCTAssertEqual(button.accessibilityIdentifier, "test-control")
            model.cancelSubmit()
            await FeatureHost.settleAsync(until: { !model.isSending })
            model.resetDraft()
            window.isHidden = true
        }
    }

    func testFeedbackAttachmentMenuUsesAnEllipsisForTheFilePickerAtEveryFamilyWidth() throws {
        let model = FeedbackFormModel(kind: .feature, services: FeedbackServices(filer: FeedbackFixtureFiler()))
        let provider = UKServerUIFeedbackProvider(id: "private-settings", model: model, platform: .ios,
                                                  isCurrentSession: { true }) { _ in
            FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                homeAssistant: "Fixture", accessibility: "Default", locale: "en")
        }
        let product = try publication(kind: "feedback-media", item: "", domain: "feedback", controlTitle: "Attach Media")
        for width in [390.0, 744.0, 1024.0] {
            let renderer = try UKServerUIRenderer(publication: product, context: UKContext(store: EntityStore(), caller: HostedCaller()),
                                                   backdrop: ServerUIRendererFixture.backdrop(),
                                                   settingsProviders: ["private-settings": provider])
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            let page = try ServerUIRendererFixture.root(renderer)
            let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
            let button = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UIButton }.first)
            let actions = try XCTUnwrap(button.menu?.children.compactMap { ($0 as? UIAction)?.title })
            XCTAssertEqual(actions, ["Photo Library", "Choose File…"], "width \(width)")
            XCTAssertTrue(button.accessibilityTraits.contains(.button))
            window.isHidden = true
        }
    }

    func testPerformanceResetUsesTheOriginalAlertActionOrderAtEveryFamilyWidth() throws {
        let provider = try UKServerUIPerformanceProvider(id: "private-settings", isCurrentSession: { true })
        let product = try publication(kind: "performance-action", item: "reset", domain: "performance",
                                      controlTitle: "Reset Measurements")
        for width in [390.0, 744.0, 1024.0] {
            let renderer = try UKServerUIRenderer(publication: product, context: UKContext(store: EntityStore(), caller: HostedCaller()),
                                                   backdrop: ServerUIRendererFixture.backdrop(),
                                                   settingsProviders: ["private-settings": provider])
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            let page = try ServerUIRendererFixture.root(renderer)
            let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
            let button = try XCTUnwrap(atom.content as? UKPrimaryButton)
            button.sendActions(for: .touchUpInside)
            let alert = try XCTUnwrap(FeatureHost.alert(on: page))
            XCTAssertEqual(alert.actions.map(\.title), ["Cancel", "Reset Measurements"], "width \(width)")
            XCTAssertEqual(alert.actions.map(\.style), [.cancel, .destructive])
            FeatureHost.answer(alert, "Cancel")
            HostedPage.wait(0.1)
            window.isHidden = true
        }
    }

    func testCanonicalTileFitsAllFamiliesAndRetainsIdentityAcrossCompatiblePublication() throws {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off"), EntityState(entityId: "lock.demo_car", state: "locked")])
        let caller = HostedCaller()
        let target = try HouseholdSettingsTarget(kind: .toggle, entityId: "switch.demo_lamp", title: "Demo Lamp")
        let adapter = HouseholdSettingsTargetAdapter(target: target, store: store, caller: caller)
        let car = HouseholdSettingsTargetAdapter(target: try .init(kind: .readOnly, entityId: "lock.demo_car", title: "Car Doors"), store: store, caller: caller)
        let provider = UKServerUIHouseholdProvider(id: "private-settings", targets: ["lamp": adapter, "car": car], isCurrentSession: { true })
        let backdrop = try ServerUIRendererFixture.backdrop()
        let renderer = try UKServerUIRenderer(publication: publication(), context: UKContext(store: store, caller: caller),
                                               backdrop: backdrop, settingsProviders: ["private-settings": provider])
        for width in [390.0, 744.0, 1024.0] {
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            let page = try ServerUIRendererFixture.root(renderer)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            page.view.setNeedsLayout()
            page.view.layoutIfNeeded()
            let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
            XCTAssertGreaterThan(atom.gridHeight(forWidth: width - 32), 44)
            XCTAssertTrue(atom.content is UKGlassTileView)
            let content = atom.content
            XCTAssertNoThrow(try renderer.apply(publication: publication(title: "Updated"), backdrop: backdrop))
            XCTAssertTrue(atom.content === content)
            window.isHidden = true
        }
        let page = try ServerUIRendererFixture.root(renderer)
        let old = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
        try renderer.apply(publication: publication(kind: "household-read-only", item: "car"), backdrop: backdrop)
        let replacement = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
        XCTAssertFalse(old === replacement)
        try adapter.flip(expected: adapter.controller.toggle(target.entityId))
        XCTAssertTrue(provider.protectsPublication)
        XCTAssertThrowsError(try renderer.apply(publication: publication(title: "Changed"), backdrop: backdrop))
    }

    /// With every house-configuration household list empty, a toggle the document places still acts with its authored glyph, and a
    /// reading the document places stays a flat state tile.
    func testToggleWithNoHouseConfigListsStillActsAndAReadingStaysFlat() throws {
        let source = HouseConfigSource()
        try HouseConfigSource.$scoped.withValue(source) {
            XCTAssertTrue(HouseholdSettingsConfig.Admin.securityTiles.isEmpty && HouseholdSettingsConfig.Admin.relayTiles.isEmpty
                && HouseholdSettingsConfig.Admin.showSpecificTiles.isEmpty && HouseholdSettingsConfig.Admin.autoResetTiles.isEmpty)
            let store = EntityStore()
            store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off"), EntityState(entityId: "sensor.demo_car", state: "on")])
            let caller = HostedCaller()
            let lamp = HouseholdSettingsTargetAdapter(target: try .init(kind: .toggle, entityId: "switch.demo_lamp", title: "Demo Lamp"),
                                                      store: store, caller: caller)
            let car = HouseholdSettingsTargetAdapter(target: try .init(kind: .readOnly, entityId: "sensor.demo_car", title: "Car"),
                                                     store: store, caller: caller)
            let provider = UKServerUIHouseholdProvider(id: "private-settings", targets: ["lamp": lamp, "car": car], isCurrentSession: { true })
            let backdrop = try ServerUIRendererFixture.backdrop()
            for (kind, item) in [("household-toggle", "lamp"), ("household-read-only", "car")] {
                let renderer = try UKServerUIRenderer(publication: publication(kind: kind, item: item),
                                                       context: UKContext(store: store, caller: caller), backdrop: backdrop,
                                                       settingsProviders: ["private-settings": provider])
                let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 900))
                let page = try ServerUIRendererFixture.root(renderer)
                page.view.layoutIfNeeded()
                let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
                let tile = try XCTUnwrap(atom.content as? UKGlassTileView)
                if kind == "household-toggle" {
                    XCTAssertEqual(tile.model.behavior, .perform(HouseholdTileActions.powerActionId), "A toggle with no house lists is still a working toggle.")
                    XCTAssertEqual(tile.model.actions.first?.symbol, "power", "The disc draws the action glyph.")
                    XCTAssertEqual(tile.model.symbol, "lightbulb", "The face keeps the authored icon.")
                } else {
                    XCTAssertEqual(tile.model.behavior, .inert, "A reading stays state only.")
                    XCTAssertTrue(tile.model.actions.isEmpty)
                }
                window.isHidden = true
            }
        }
    }

    /// The Auto-Lock role names only the disc glyph: the lock it controls, open while off.
    func testAutoLockRoleDrawsTheLockOnTheDisc() async throws {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off")])
        let caller = HostedCaller()
        let lamp = HouseholdSettingsTargetAdapter(target: try .init(kind: .toggle, entityId: "switch.demo_lamp", title: "Demo Lamp"),
                                                  store: store, caller: caller)
        let provider = UKServerUIHouseholdProvider(id: "private-settings", targets: ["lamp": lamp], autoLock: ["lamp"], isCurrentSession: { true })
        let renderer = try UKServerUIRenderer(publication: publication(), context: UKContext(store: store, caller: caller),
                                               backdrop: try ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 900))
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(renderer)
        page.view.layoutIfNeeded()
        let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
        let tile = try XCTUnwrap(atom.content as? UKGlassTileView)
        XCTAssertEqual(tile.model.actions.first?.symbol, "lock.open")
        store.apply([EntityState(entityId: "switch.demo_lamp", state: "on")])
        // Suspend between checks so the redraw, which rides on a MainActor task, can run.
        let end = Date().addingTimeInterval(5)
        func shown() -> String? { (atom.content as? UKGlassTileView)?.model.actions.first?.symbol }
        while shown() != "lock.fill", Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(shown(), "lock.fill")
    }
}
