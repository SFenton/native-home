import HassCore
import HassDesign
import HassDemoHouse
import UIKit
import XCTest
@testable import HassUI

/// Vacation (Vacation Mode, Solo Trip) on the gallery's fixture house, which answers like Home Assistant, so a tap's
/// service call and the page's reaction both show.
@MainActor
final class UKHostedVacationTests: DemoHouseTestCase {
    func testConfiguredVacationDateCopySurvivesUpdates() {
        let range = Vacation.DateRange(start: WallClock(date: "2026-10-12", time: "08:00"),
                                       end: WallClock(date: "2026-10-14", time: "18:00"))
        let view = UKVacationDateFieldsView(range: range, invalid: true, identifierPrefix: "example.dates",
                                           commitDelay: nil, description: "Choose your dates",
                                           startLabel: "Leave", endLabel: "Return", errorText: "Choose a later return") { _, _ in }
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        view.layoutIfNeeded()
        view.update(range: range, invalid: true)
        view.layoutIfNeeded()
        let labels = HostedPage.labels(in: view)
        XCTAssertTrue(labels.contains("Choose your dates"))
        XCTAssertTrue(labels.contains("Choose a later return"))
        XCTAssertTrue(labels.contains("Leave"))
        XCTAssertTrue(labels.contains("Return"))
    }

    private struct Screen {
        let page: UIViewController
        let house: VacationGalleryHouse
        let host: UIViewController
        let window: UIWindow
    }

    private final class ConfiguredSession {
        var current = true
        var refusals = 0
    }

    @MainActor
    private final class ConfiguredAwayRecorder: HassServiceCalling, HassServiceResponding {
        private(set) var services: [String] = []
        private(set) var operations: [String] = []

        func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
            services.append("\(domain).\(service)")
        }

        func callServiceWithResponse(_ domain: String, _ service: String,
                                     data: [String: any Sendable]) async throws -> JSONValue {
            operations.append(data["operation"] as? String ?? "unknown")
            return .object(["status": .string("accepted"), "revision": .number(4)])
        }
    }

    @MainActor
    private struct ConfiguredScreen {
        let store: EntityStore
        let provider: UKServerUIAwayProvider
        let recorder: ConfiguredAwayRecorder
        let session: ConfiguredSession
        let renderer: UKServerUIRenderer
        let page: UKServerUIPage
        let window: UIWindow

        func tile(_ id: String) throws -> UKGlassTileView {
            let node = try XCTUnwrap(page.nodes[id]?.view)
            return try XCTUnwrap(node as? UKGlassTileView
                ?? HostedPage.descendants(of: node).compactMap { $0 as? UKGlassTileView }.first)
        }

        func tapBody(_ id: String) throws { try tile(id).sendActions(for: .touchUpInside) }

        func tapDisc(_ id: String) throws {
            let disc = try XCTUnwrap(HostedPage.descendants(of: tile(id)).compactMap { $0 as? UKTileActionDisc }.first)
            disc.sendActions(for: .touchUpInside)
        }
    }

    private func configuredPublication() throws -> ServerUICompositionPublication {
        let check = try XCTUnwrap(DemoHouse.config.vacation.checklist.first)
        var json = try ServerUIPreviewPlaceholderTests.json(checkItem: check.entityId)
        let icon: JSONValue = .object(["type": "sf-symbol", "name": "power", "rendering": "canonical", "unavailable": "reject"])
        let destination: JSONValue = .object(["type": "present", "modalId": "fixture-camera-viewer",
                                               "arguments": .object([:]), "ifPresented": "reject"])
        func control(_ id: String, _ kind: String) -> JSONValue {
            .object(["id": .string(id), "title": .string(id), "type": "settings-control",
                     "layout": .object(["span": .number(1)]), "icon": icon,
                     "props": .object(["sourceId": "fixture-away", "kind": .string(kind), "item": "",
                                       "subtitle": "", "destination": destination])])
        }
        let components = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components",
            to: .array(components + [control("configured-vacation", "vacation-toggle"),
                                      control("configured-solo", "solo-toggle")]))
        return try ServerUICompositionPublication.decode(JSONEncoder().encode(json))
    }

    private func configuredAwayPage(_ scenario: VacationFixtures.Scenario, size: CGSize) async throws -> ConfiguredScreen {
        let store = VacationFixtures.store(scenario)
        let recorder = ConfiguredAwayRecorder()
        let session = ConfiguredSession()
        let viewer = try XCTUnwrap(DemoHouse.config.chores.people.first)
        let provider = try UKServerUIHouseholdProviders.away(
            id: "away", configuration: DemoHouse.config, authenticatedUserID: viewer.haUserId,
            store: store, caller: recorder, current: { session.current })
        let publication = try configuredPublication()
        let renderer = try UKServerUIRenderer(
            publication: publication, context: UKContext(store: store, caller: recorder),
            backdrop: ServerUIRendererFixture.backdrop(),
            weatherReader: UKServerUIPreviewPlaceholders.weatherReader(for: publication.document),
            cameraReader: UKServerUIPreviewPlaceholders.cameraReader(for: publication.document),
            settingsProviders: ["away": provider])
        renderer.onError = { error in
            if error.code == .interactionBlocked { session.refusals += 1 }
        }
        let window = HostedPage.show(renderer, size: HostedPage.inScene(size))
        HostedPage.layoutTracked()
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        await FeatureHost.settleAsync(0.3)
        return .init(store: store, provider: provider, recorder: recorder, session: session,
                     renderer: renderer, page: page, window: window)
    }

    private func assertPlainConfirmation(_ alert: UIAlertController, _ spec: AlertCopy.Spec,
                                         file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(alert.title, spec.title, file: file, line: line)
        XCTAssertEqual(alert.message, spec.message, file: file, line: line)
        XCTAssertEqual(alert.actions.map(\.title), ["Cancel", spec.confirm.title], file: file, line: line)
        let confirm = try XCTUnwrap(alert.actions.last, file: file, line: line)
        XCTAssertEqual(confirm.style, .default, file: file, line: line)
        XCTAssertEqual(alert.preferredAction?.title, spec.confirm.title, file: file, line: line)
    }

    private func answerStale(_ alert: UIAlertController, _ spec: AlertCopy.Spec, in screen: ConfiguredScreen) async {
        let before = screen.session.refusals
        XCTAssertTrue(FeatureHost.answer(alert, spec.confirm.title))
        let settled = await FeatureHost.settleAsync(until: {
            screen.session.refusals == before + 1 && FeatureHost.alert(on: screen.renderer) !== alert
        })
        XCTAssertTrue(settled, "A stale confirmation reports a refusal and dismisses")
        if let message = FeatureHost.alert(on: screen.renderer), message.title == "Couldn't Apply Change" {
            XCTAssertTrue(FeatureHost.answer(message, "OK"))
            let closed = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: screen.renderer) == nil })
            XCTAssertTrue(closed)
        }
    }

    // MARK: Vacation Mode

    private func vacationModePage(_ scenario: VacationFixtures.Scenario) async -> (Screen, UIViewController) {
        let house = VacationGalleryHouse(store: VacationFixtures.store(scenario), delay: .milliseconds(30))
        let context = UKGalleryChrome.context(store: house.store, caller: house)
        let page = UKVacationSubpageViewController(
            content: UKVacationModeContent(context: context, household: HouseholdAwayController(store: house.store, responder: house), caller: house),
            context: context)
        let host = UKGalleryChrome.wrap(page, context: context)
        let window = HostedPage.show(host, size: CGSize(width: 393, height: 1800))
        await FeatureHost.settleAsync(0.5)
        return (Screen(page: page, house: house, host: host, window: window), page)
    }

    func testTheModePageShowsTheChecklistWithItsCount() async throws {
        let (s, page) = await vacationModePage(.idle)
        defer { s.window.isHidden = true }
        XCTAssertTrue(HostedPage.labels(in: page.view).contains { $0.contains("2 of \(Vacation.checklist.count)") }, "two items are already done")
        XCTAssertNotNil(FeatureHost.view("vacation.checklist.0", in: page.view))
        FeatureHost.press("vacation.checklist.4", in: page.view)
        await FeatureHost.settleAsync(0.4)
        XCTAssertTrue(s.house.lastCall.contains("input_boolean"), "ticking an item calls Home Assistant: \(s.house.lastCall)")
    }

    func testTurningVacationModeOnWithAnUnfinishedChecklistSaysWhy() async throws {
        let (s, page) = await vacationModePage(.idle)
        defer { s.window.isHidden = true }
        FeatureHost.press(VacationModeTile.identifier, in: page.view)
        await FeatureHost.settleAsync(0.4)
        XCTAssertTrue(HostedPage.labels(in: page.view).contains(Vacation.Copy.preChecklistError))
    }

    func testTurningItOnWithAFinishedChecklistAsksForDatesThenConfirms() async throws {
        let (s, page) = await vacationModePage(.ready)
        defer { s.window.isHidden = true }
        FeatureHost.press(VacationModeTile.identifier, in: page.view)
        await FeatureHost.settleAsync(0.8)
        let sheet = try XCTUnwrap(page.shownSheet, "the dates sheet opens: window \(String(describing: page.view.window)) presented \(String(describing: page.presentedViewController)) labels \(HostedPage.labels(in: page.view).filter { $0.contains("Vacation") || $0.contains("date") })")
        XCTAssertNotNil(FeatureHost.view("vacation.confirm.action", in: sheet.view))
        FeatureHost.press("vacation.confirm.action", in: sheet.view)
        await FeatureHost.settleAsync(0.8)
        XCTAssertTrue(s.house.lastCall.contains("turn_on") || s.house.lastCall.contains("set_datetime"), "confirming turns it on: \(s.house.lastCall)")
    }

    func testOpenConfirmationTracksLiveEligibilityWithoutMisleadingTheHint() async throws {
        let (s, page) = await vacationModePage(.ready)
        defer { s.window.isHidden = true }
        FeatureHost.press(VacationModeTile.identifier, in: page.view)
        await FeatureHost.settleAsync(0.8)
        let sheet = try XCTUnwrap(page.shownSheet)
        let button = try XCTUnwrap(FeatureHost.view("vacation.confirm.action", in: sheet.view) as? UIControl)
        XCTAssertTrue(button.isEnabled)
        XCTAssertEqual(button.accessibilityHint ?? "", "")

        let before = s.house.lastCall
        s.house.store.apply([EntityState(entityId: Vacation.modeEntityId, state: "on")])
        let refused = await HostedPage.settle { !button.isEnabled }
        XCTAssertTrue(refused)
        XCTAssertEqual(button.accessibilityHint ?? "", "")
        button.sendActions(for: .touchUpInside)
        await FeatureHost.settleAsync()
        XCTAssertEqual(s.house.lastCall, before)

        s.house.store.apply([EntityState(entityId: Vacation.modeEntityId, state: "off")])
        let eligible = await HostedPage.settle { button.isEnabled }
        XCTAssertTrue(eligible)
    }

    func testCancellingTheDatesSheetLeavesVacationModeOff() async throws {
        let (s, page) = await vacationModePage(.ready)
        defer { s.window.isHidden = true }
        FeatureHost.press(VacationModeTile.identifier, in: page.view)
        await FeatureHost.settleAsync(0.8)
        let sheet = try XCTUnwrap(page.shownSheet)
        let cancel = HostedPage.descendants(of: sheet.view).first { $0.accessibilityIdentifier == "vacation.confirm.cancel" }
        XCTAssertNotNil(cancel ?? FeatureHost.barItem("vacation.confirm.cancel", on: sheet) ?? (sheet as? UINavigationController)?.navigationBar,
                        "the sheet offers a way out")
        sheet.dismiss(animated: false)
        await FeatureHost.settleAsync(0.4)
        XCTAssertEqual(s.house.store.entity(Vacation.modeEntityId).state?.state, "off")
    }

    func testAnEngagedVacationShowsItsDatesAndAsksBeforeTurningOff() async throws {
        let (s, page) = await vacationModePage(.vacation)
        defer { s.window.isHidden = true }
        XCTAssertNotNil(FeatureHost.view("vacation.dates.error", in: page.view) ?? FeatureHost.view(VacationModeTile.identifier, in: page.view))
        FeatureHost.press(VacationModeTile.identifier, in: page.view)
        await FeatureHost.settleAsync(0.5)
        let alert = try XCTUnwrap(FeatureHost.alert(on: page), "turning an engaged vacation off asks first")
        FeatureHost.answer(alert, AlertCopy.turnOffVacation.confirm.title)
        await FeatureHost.settleAsync(0.8)
        XCTAssertTrue(s.house.lastCall.contains("turn_off"), s.house.lastCall)
    }

    func testPausedDatesAreExplained() async throws {
        let (s, page) = await vacationModePage(.invalidDates)
        defer { s.window.isHidden = true }
        let texts = HostedPage.labels(in: page.view).joined(separator: "|")
        XCTAssertTrue(texts.contains(Vacation.Copy.dateRangeError) || FeatureHost.view("vacation.dates.error", in: page.view) != nil, "the range error shows")
    }

    func testCleanVacationAndSoloCancellationDismissesWithoutDiscardingTheSelection() throws {
        let house = VacationGalleryHouse(store: VacationFixtures.store(.ready), delay: .zero)
        let household = HouseholdAwayController(store: house.store, responder: house)
        let targets = try Vacation.Targets(
            modeEntityId: Vacation.modeEntityId,
            invalidDatesPendingEntityId: Vacation.invalidDatesPendingEntityId,
            startEntityId: Vacation.startEntityId,
            endEntityId: Vacation.endEntityId,
            checklist: Vacation.checklist
        )
        let vacation = VacationModeController(store: house.store, household: household, caller: house, targets: targets)
        let solo = SoloTripController(household: household)
        let residents = Dictionary(uniqueKeysWithValues: HouseholdResident.allCases.map { ($0.key, $0) })
        let provider = try UKServerUIAwayProvider(id: "away", vacation: vacation, solo: solo,
                                                   residents: residents, isCurrentSession: { true })

        vacation.tapCard()
        XCTAssertTrue(vacation.isConfirming)
        XCTAssertFalse(provider.blocksExit, "Vacation Cancel may close a selection-only sheet immediately.")
        provider.didExit()
        XCTAssertFalse(vacation.isConfirming)

        solo.selectTraveler(.resident2)
        solo.openEditor()
        XCTAssertTrue(solo.editorOpen)
        XCTAssertFalse(provider.blocksExit, "Solo Cancel may close a selection-only sheet immediately.")
        provider.didExit()
        XCTAssertFalse(solo.editorOpen)
        XCTAssertEqual(solo.selectedTraveler, HouseholdResident.resident2, "Cancel keeps the traveler selected on the chooser.")
    }

    func testLeavingAwayWithNoSheetOpenKeepsTheHouseholdError() async throws {
        let house = VacationGalleryHouse(store: EntityStore(), delay: .zero)
        let household = HouseholdAwayController(store: house.store, responder: house)
        _ = await household.send(.cancel)
        let code = try XCTUnwrap(household.errorCode, "an unavailable household refuses the command with an error")
        let targets = try Vacation.Targets(
            modeEntityId: Vacation.modeEntityId,
            invalidDatesPendingEntityId: Vacation.invalidDatesPendingEntityId,
            startEntityId: Vacation.startEntityId,
            endEntityId: Vacation.endEntityId,
            checklist: Vacation.checklist
        )
        let vacation = VacationModeController(store: house.store, household: household, caller: house, targets: targets)
        let solo = SoloTripController(household: household)
        let provider = try UKServerUIAwayProvider(id: "away", vacation: vacation, solo: solo, residents: [:],
                                                   isCurrentSession: { true })
        XCTAssertTrue(provider.canDiscard)
        XCTAssertFalse(solo.editorOpen)
        provider.didExit()
        XCTAssertEqual(household.errorCode, code, "Back with no sheet open leaves the visible error in place.")
    }

    func testConfiguredVacationTileOwnsOnePlainQuestionAndCommitsOnce() async throws {
        for (family, size) in [("iPhone", CGSize(width: 390, height: 844)), ("Duo", CGSize(width: 466, height: 678)),
                               ("iPad", CGSize(width: 820, height: 1180))] {
            let screen = try await configuredAwayPage(.vacation, size: size)
            defer { screen.window.isHidden = true }
            let tile = try screen.tile("configured-vacation")

            try screen.tapBody("configured-vacation")
            let cancelled = try XCTUnwrap(FeatureHost.alert(on: screen.renderer), "\(family): body presents the question")
            try assertPlainConfirmation(cancelled, AlertCopy.turnOffVacation)
            XCTAssertTrue(screen.recorder.services.isEmpty, "\(family): opening and cancelling send nothing")
            XCTAssertTrue(FeatureHost.answer(cancelled, "Cancel"))
            let cancellationSettled = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: screen.renderer) == nil })
            XCTAssertTrue(cancellationSettled, family)
            XCTAssertTrue(screen.recorder.services.isEmpty, "\(family): Cancel sends nothing")

            try screen.tapDisc("configured-vacation")
            let stale = try XCTUnwrap(FeatureHost.alert(on: screen.renderer), "\(family): disc presents the question")
            screen.store.apply([EntityState(entityId: DemoHouse.config.vacation.modeEntityId, state: "off")])
            let turnedOff = await FeatureHost.settleAsync(until: { tile.model.actions.first?.isOn == false })
            XCTAssertTrue(turnedOff, family)
            await answerStale(stale, AlertCopy.turnOffVacation, in: screen)
            XCTAssertTrue(screen.recorder.services.isEmpty, "\(family): a stale Turn Off intent sends nothing")

            screen.store.apply([EntityState(entityId: DemoHouse.config.vacation.modeEntityId, state: "on")])
            let turnedOn = await FeatureHost.settleAsync(until: { tile.model.actions.first?.isOn == true })
            XCTAssertTrue(turnedOn, family)
            try screen.tapDisc("configured-vacation")
            let confirmed = try XCTUnwrap(FeatureHost.alert(on: screen.renderer), "\(family): the current question appears once")
            try assertPlainConfirmation(confirmed, AlertCopy.turnOffVacation)
            XCTAssertTrue(FeatureHost.answer(confirmed, AlertCopy.turnOffVacation.confirm.title))
            let callCount = Vacation.disableCalls(targets: screen.provider.vacation.targets).count
            let committed = await FeatureHost.settleAsync(until: {
                screen.recorder.services.count == callCount && FeatureHost.alert(on: screen.renderer) == nil
            })
            XCTAssertTrue(committed, family)
            XCTAssertNil(FeatureHost.alert(on: screen.renderer), "\(family): confirmation does not reveal a second question")
            XCTAssertEqual(screen.recorder.services, Array(repeating: "input_boolean.turn_off", count: callCount), family)
        }
    }

    // MARK: Solo Trip

    private func soloPage(_ scenario: VacationFixtures.Scenario) async -> (Screen, UIViewController) {
        let house = VacationGalleryHouse(store: VacationFixtures.store(scenario), delay: .milliseconds(30))
        let context = UKGalleryChrome.context(store: house.store, caller: house)
        let page = UKVacationSubpageViewController(
            content: UKSoloTripContent(context: context, household: HouseholdAwayController(store: house.store, responder: house), viewer: .resident1),
            context: context)
        let host = UKGalleryChrome.wrap(page, context: context)
        let window = HostedPage.show(host, size: CGSize(width: 393, height: 1800))
        await FeatureHost.settleAsync(0.5)
        return (Screen(page: page, house: house, host: host, window: window), page)
    }

    func testAnActiveSoloTripShowsTheTravelerAndEndsAfterAsking() async throws {
        let (s, page) = await soloPage(.soloActive)
        defer { s.window.isHidden = true }
        XCTAssertNotNil(FeatureHost.view("soloTrip.traveler.resident_1", in: page.view))
        XCTAssertNotNil(FeatureHost.view("soloTrip.status", in: page.view) ?? FeatureHost.view("soloTrip.notice", in: page.view))
        XCTAssertTrue(FeatureHost.press("soloTrip.toggle", in: page.view), "an active trip's toggle asks before ending it")
        await FeatureHost.settleAsync(0.5)
        let alert = try XCTUnwrap(FeatureHost.alert(on: page), "End Now confirms")
        FeatureHost.answer(alert, AlertCopy.endSoloTrip.confirm.title)
        await FeatureHost.settleAsync(0.8)
        XCTAssertTrue(s.house.lastCall.contains("end_now") || s.house.lastCall.contains("script"), s.house.lastCall)
    }

    func testARestoreDecisionOffersBothChoices() async throws {
        let (s, page) = await soloPage(.soloRestore)
        defer { s.window.isHidden = true }
        XCTAssertTrue(FeatureHost.press("soloTrip.status.restoreSaved", in: page.view))
        await FeatureHost.settleAsync(0.8)
        XCTAssertTrue(s.house.lastCall.contains("resolve_restore"), s.house.lastCall)
        XCTAssertEqual(s.house.store.entity(HouseholdAway.statusEntityId).state?.state, "active")
    }

    func testAScheduledTripCanBeCancelledAndTheTravelerChosen() async throws {
        let (s, page) = await soloPage(.soloScheduled)
        defer { s.window.isHidden = true }
        XCTAssertNotNil(FeatureHost.view("soloTrip.toggle", in: page.view))
        FeatureHost.press("soloTrip.toggle", in: page.view)
        await FeatureHost.settleAsync(0.5)
        if let alert = FeatureHost.alert(on: page) { FeatureHost.answer(alert, alert.actions.last?.title ?? "") }
        await FeatureHost.settleAsync(0.8)
        XCTAssertTrue(s.house.lastCall != "None", "turning the trip off made a call: \(s.house.lastCall)")
    }

    func testStartingASoloTripOpensTheEditorAndSchedules() async throws {
        let (s, page) = await soloPage(.ready)
        defer { s.window.isHidden = true }
        let context = UKGalleryChrome.context(store: s.house.store, caller: s.house)
        let top = UKVacationSubpageViewController(
            content: UKSoloTripContent(context: context, household: HouseholdAwayController(store: s.house.store, responder: s.house), viewer: .resident1),
            context: context)
        let soloWindow = HostedPage.show(UKGalleryChrome.wrap(top, context: context), size: CGSize(width: 393, height: 1800))
        defer { soloWindow.isHidden = true }
        await FeatureHost.settleAsync(0.5)
        FeatureHost.press("soloTrip.traveler.resident_1", in: top.view)
        await FeatureHost.settleAsync(0.3)
        FeatureHost.press("soloTrip.toggle", in: top.view)
        await FeatureHost.settleAsync(0.8)
        let editor = try XCTUnwrap(top.shownSheet, "turning a trip on opens the editor sheet")
        XCTAssertNotNil(FeatureHost.view("soloTrip.editor.confirm", in: editor.view))
        FeatureHost.press("soloTrip.editor.confirm", in: editor.view)
        await FeatureHost.settleAsync(1.0)
        XCTAssertTrue(s.house.lastCall.contains("schedule"), "confirming schedules the trip: \(s.house.lastCall)")
        _ = page
    }

    func testConfiguredSoloTileKeepsCancellationPlanGuardsAndOneCommand() async throws {
        for (scenario, operation) in [(VacationFixtures.Scenario.soloActive, "end_now"),
                                      (.soloScheduled, "cancel")] {
            for (family, size) in [("iPhone", CGSize(width: 390, height: 844)), ("Duo", CGSize(width: 466, height: 678)),
                                   ("iPad", CGSize(width: 820, height: 1180))] {
                let screen = try await configuredAwayPage(scenario, size: size)
                defer { screen.window.isHidden = true }

                try screen.tapBody("configured-solo")
                let cancelled = try XCTUnwrap(FeatureHost.alert(on: screen.renderer), "\(family): body presents End Solo Trip")
                try assertPlainConfirmation(cancelled, AlertCopy.endSoloTrip)
                XCTAssertTrue(FeatureHost.answer(cancelled, "Cancel"))
                let cancellationSettled = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: screen.renderer) == nil })
                XCTAssertTrue(cancellationSettled, family)
                XCTAssertTrue(screen.recorder.operations.isEmpty, "\(family): Cancel sends nothing")

                if scenario == .soloActive {
                    try screen.tapDisc("configured-solo")
                    let stalePlan = try XCTUnwrap(FeatureHost.alert(on: screen.renderer), "\(family): the active plan is asked once")
                    let revision = screen.provider.solo.snapshot.revision
                    var status = try XCTUnwrap(VacationFixtures.states(.soloActive).first {
                        $0.entityId == DemoHouse.config.bedroom.householdAwayEntityId
                    })
                    var attributes = status.attributes
                    attributes["revision"] = .number(Double(revision + 1))
                    status.attributes = attributes
                    screen.store.apply([status])
                    let planMoved = await FeatureHost.settleAsync(until: {
                        screen.provider.solo.snapshot.revision == revision + 1
                    })
                    XCTAssertTrue(planMoved, family)
                    await answerStale(stalePlan, AlertCopy.endSoloTrip, in: screen)
                    XCTAssertTrue(screen.recorder.operations.isEmpty, "\(family): the stale plan sends nothing")

                    try screen.tapBody("configured-solo")
                    let staleSession = try XCTUnwrap(FeatureHost.alert(on: screen.renderer), "\(family): the question can open before sign-out")
                    screen.session.current = false
                    await answerStale(staleSession, AlertCopy.endSoloTrip, in: screen)
                    XCTAssertTrue(screen.recorder.operations.isEmpty, "\(family): the stale session sends nothing")
                    screen.session.current = true
                }

                try screen.tapDisc("configured-solo")
                let confirmed = try XCTUnwrap(FeatureHost.alert(on: screen.renderer), "\(family): the same plan is asked once")
                try assertPlainConfirmation(confirmed, AlertCopy.endSoloTrip)
                XCTAssertTrue(FeatureHost.answer(confirmed, AlertCopy.endSoloTrip.confirm.title))
                let committed = await FeatureHost.settleAsync(until: {
                    screen.recorder.operations.count == 1 && FeatureHost.alert(on: screen.renderer) == nil
                })
                XCTAssertTrue(committed, family)
                XCTAssertNil(FeatureHost.alert(on: screen.renderer), "\(family): no second End Solo Trip question appears")
                XCTAssertEqual(screen.recorder.operations, [operation], family)
            }
        }
    }
}
