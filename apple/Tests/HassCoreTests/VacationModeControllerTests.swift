import Foundation
@testable import HassCore
import Testing
import HassTestSupport

@MainActor
@Suite(.serialized, .demoHouse)
struct VacationModeControllerTests {
    struct Harness {
        let controller: VacationModeController
        let store: EntityStore
        let caller: RecordingCaller
        let scheduler: ManualScheduler
        let responder: ScriptedResponder
    }

    func make(mode: String = "off", checklist: [String]? = nil, invalidPending: String = "off",
              start: String = "2026-10-20 09:00:00", end: String = "2026-10-27 18:00:00",
              away: EntityState = awayEntity()) -> Harness {
        var states: [String: String] = [
            Vacation.modeEntityId: mode,
            Vacation.invalidDatesPendingEntityId: invalidPending,
            Vacation.startEntityId: start,
            Vacation.endEntityId: end,
        ]
        for (index, item) in Vacation.checklist.enumerated() { states[item.entityId] = checklist?[index] ?? "off" }
        let store = makeStore(states)
        store.apply([away])
        let caller = RecordingCaller()
        let scheduler = ManualScheduler()
        let responder = ScriptedResponder()
        let household = HouseholdAwayController(store: store, responder: responder)
        let controller = VacationModeController(store: store, household: household, caller: caller, scheduler: scheduler,
                                                now: { AwayTestClock.now }, calendar: AwayTestClock.calendar)
        return Harness(controller: controller, store: store, caller: caller, scheduler: scheduler, responder: responder)
    }

    let allDone = Array(repeating: "on", count: 5)

    @Test func offWithIncompleteChecklistShowsTheChecklistAndBlocks() {
        let h = make(checklist: ["on", "off", "on", "on", "on"])
        let vacation = h.controller
        #expect(!vacation.cardEnabled)
        #expect(!vacation.showsInlineDates)
        #expect(vacation.cardSubtitle == "Off")
        #expect(!vacation.cardOpensSheet)
        vacation.tapCard()
        #expect(vacation.showsPreChecklistError)
        #expect(!vacation.isConfirming)
        // Finishing the checklist clears the error.
        vacation.toggle(Vacation.checklist[1])
        #expect(vacation.isChecked(Vacation.checklist[1]))
        #expect(vacation.checklistComplete)
        #expect(!vacation.blockedEnableAttempted)
        #expect(!vacation.showsPreChecklistError)
    }

    @Test func checklistTogglesAreExplicitAndOptimistic() async {
        let h = make(checklist: allDone)
        h.controller.toggle(Vacation.checklist[0])
        #expect(!h.controller.isChecked(Vacation.checklist[0]))
        await h.controller.drain()
        #expect(h.caller.calls == [.init(domain: "input_boolean", service: "turn_off", data: ["entity_id": Vacation.checklist[0].entityId])])
        // No echo: the optimistic value reverts.
        h.scheduler.fireAll()
        #expect(h.controller.isChecked(Vacation.checklist[0]))
    }

    @Test func unavailableChecklistRowsDoNothing() async {
        let h = make(checklist: ["unavailable", "on", "on", "on", "on"])
        #expect(h.controller.isUnavailable(Vacation.checklist[0]))
        h.controller.toggle(Vacation.checklist[0])
        await h.controller.drain()
        #expect(h.caller.calls.isEmpty)
        #expect(!h.controller.checklistComplete)
    }

    @Test func enablingAsksForDatesThenConfirms() async {
        let h = make(checklist: allDone)
        let vacation = h.controller
        #expect(vacation.cardOpensSheet)
        #expect(!vacation.canConfirm)
        #expect(!vacation.confirm())
        vacation.tapCard()
        #expect(vacation.isConfirming)
        #expect(vacation.cardSubtitle == "Pending")
        #expect(vacation.dateRange == .makeDefault(now: AwayTestClock.now, calendar: AwayTestClock.calendar))
        let picked = Vacation.DateRange(start: WallClock(date: "2026-11-01", time: "06:00"), end: WallClock(date: "2026-11-08", time: "22:00"))
        vacation.updatePendingRange(picked)
        #expect(vacation.dateRange == picked)
        #expect(vacation.canConfirm)
        #expect(vacation.confirm())
        #expect(!vacation.isConfirming)
        #expect(vacation.modeOn)
        #expect(vacation.showsInlineDates)
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime", "set_datetime", "turn_off", "turn_on"])
        #expect(h.caller.calls[0].data["date"] == "2026-11-01")
        #expect(h.caller.calls[1].data["time"] == "22:00:00")
    }

    @Test func confirmationGenerationTracksLifetimesNotDateValues() async {
        let h = make(checklist: allDone)
        let vacation = h.controller
        let initial = vacation.draftGeneration
        vacation.tapCard()
        let confirming = vacation.draftGeneration
        #expect(confirming != initial)
        #expect(vacation.canConfirm)

        let picked = Vacation.DateRange(start: WallClock(date: "2026-11-01", time: "06:00"),
                                        end: WallClock(date: "2026-11-08", time: "22:00"))
        vacation.updatePendingRange(picked)
        #expect(vacation.draftGeneration == confirming)
        vacation.updatePendingRange(.init(start: picked.end, end: picked.start))
        #expect(!vacation.canConfirm)
        #expect(!vacation.confirm())
        await vacation.drain()
        #expect(h.caller.calls.isEmpty)
        #expect(vacation.draftGeneration == confirming)

        vacation.cancelConfirmation()
        let cancelled = vacation.draftGeneration
        #expect(cancelled != confirming)
        vacation.cancelConfirmation()
        #expect(vacation.draftGeneration == cancelled)
        vacation.tapCard()
        #expect(vacation.draftGeneration != cancelled)
        #expect(vacation.dateRange != picked)
    }

    @Test func tappingWhileConfirmingCancels() {
        let h = make(checklist: allDone)
        h.controller.tapCard()
        h.controller.tapCard()
        #expect(!h.controller.isConfirming)
        h.controller.tapCard()
        h.controller.cancelConfirmation()
        #expect(!h.controller.isConfirming)
        // Edits outside the sheet are ignored.
        h.controller.updatePendingRange(.makeDefault())
        #expect(!h.controller.isConfirming)
    }

    @Test func invalidPendingRangeCannotConfirm() async {
        let h = make(checklist: allDone)
        h.controller.tapCard()
        h.controller.updatePendingRange(Vacation.DateRange(start: WallClock(date: "2026-11-08", time: "06:00"), end: WallClock(date: "2026-11-01", time: "06:00")))
        #expect(h.controller.invalidDateRange)
        #expect(!h.controller.recoveringInvalidDates)
        h.controller.confirm()
        await h.controller.drain()
        #expect(h.caller.calls.isEmpty)
        #expect(h.controller.isConfirming)
    }

    @Test func disablingResetsEverything() async {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        #expect(vacation.cardEnabled)
        #expect(vacation.showsInlineDates)
        #expect(vacation.cardSubtitle == "On")
        vacation.tapCard()
        #expect(vacation.isConfirmingDisable)
        vacation.confirmDisable()
        #expect(!vacation.isConfirmingDisable)
        #expect(!vacation.modeOn)
        await vacation.drain()
        #expect(h.caller.calls.count == 7)
        #expect(h.caller.calls.allSatisfy { $0.service == "turn_off" })
    }

    @Test func liveChangeClearsTheOptimisticValue() async {
        let h = make(mode: "on", checklist: allDone)
        h.controller.tapCard()
        h.controller.confirmDisable()
        #expect(!h.controller.modeOn)
        h.store.apply([EntityState(entityId: Vacation.modeEntityId, state: "off")])
        await Task.yield()
        await Task.yield()
        #expect(h.scheduler.pending.isEmpty || !h.controller.modeOn)
        #expect(!h.controller.modeOn)
    }

    /// Turning an engaged vacation off asks first; Cancel changes nothing (owner, 2026-10-13).
    @Test func disablingAsksFirstAndCancelKeepsItOn() async {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        vacation.tapCard()
        #expect(vacation.isConfirmingDisable)
        #expect(vacation.modeOn)
        #expect(vacation.cardAccessibilityHint == "Asks before turning Vacation Mode off.")
        vacation.cancelDisable()
        #expect(!vacation.isConfirmingDisable)
        await vacation.drain()
        #expect(vacation.modeOn)
        #expect(h.caller.calls.isEmpty)
        // Yes works even when SwiftUI cleared the alert's binding first.
        vacation.tapCard()
        vacation.cancelDisable()
        vacation.confirmDisable()
        #expect(!vacation.modeOn)
        await vacation.drain()
        #expect(h.caller.calls.count == 7)
        #expect(h.caller.calls.allSatisfy { $0.service == "turn_off" })
    }

    @Test func staleCancelAndConfirmDoNotAffectReopenedDisablePrompt() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        vacation.tapCard()
        let old = try #require(vacation.disableConfirmation)
        #expect(vacation.cancelDisable(old))

        vacation.tapCard()
        let current = try #require(vacation.disableConfirmation)
        #expect(current != old)
        #expect(!vacation.cancelDisable(old))
        #expect(vacation.isConfirmingDisable)
        #expect(!vacation.confirmDisable(old))
        #expect(vacation.isConfirmingDisable)
        #expect(vacation.modeOn)
        await vacation.drain()
        #expect(h.caller.calls.isEmpty)
    }

    @Test func alertOwnershipRejectsDuplicateAndStaleReleases() throws {
        var ownership = ScopedPresentationOwnership()
        let firstReceipt = ownership.begin()
        let first = try #require(firstReceipt)
        let duplicate = ownership.begin()
        #expect(ownership.isActive)
        #expect(duplicate == nil)
        let releasedFirst = ownership.finish(first)
        #expect(releasedFirst)

        let secondReceipt = ownership.begin()
        let second = try #require(secondReceipt)
        let rejectedOld = ownership.finish(first)
        #expect(!rejectedOld)
        #expect(ownership.isActive)
        let releasedSecond = ownership.finish(second)
        #expect(releasedSecond)
        let repeatedSecond = ownership.finish(second)
        #expect(!repeatedSecond)
        #expect(!ownership.isActive)
    }

    @Test func changedPlanRejectsThePresentedDisablePromptWithoutACommand() async throws {
        let h = make(mode: "on", checklist: allDone,
                     away: awayEntity("active", awayAttributes(mode: "vacation", revision: 3,
                                                                 startsAt: "2026-10-20T09:00:00Z")))
        let vacation = h.controller
        vacation.tapCard()
        let oldPlan = try #require(vacation.disableConfirmation)
        h.store.apply([awayEntity("active", awayAttributes(mode: "vacation", revision: 4,
                                                           startsAt: "2026-11-01T09:00:00Z"))])
        await Task.yield()
        await Task.yield()
        #expect(vacation.household.snapshot.revision == 4)

        #expect(!vacation.confirmDisable(oldPlan))
        #expect(vacation.modeOn)
        #expect(!vacation.isConfirmingDisable)
        await vacation.drain()
        #expect(h.caller.calls.isEmpty)
    }

    @Test func alertOwnershipRejectsAnotherScopesFirstReceipt() throws {
        var first = ScopedPresentationOwnership(), second = ScopedPresentationOwnership()
        let firstPrompt = first.begin(), secondPrompt = second.begin()
        let a = try #require(firstPrompt), b = try #require(secondPrompt)
        let releasedPeer = second.finish(a)
        #expect(!releasedPeer)
        #expect(second.isActive)
        let releasedOwn = second.finish(b)
        #expect(releasedOwn)
        #expect(first.isActive)
    }

    @Test func changedPlanRejectsThePresentedCancelWithoutClearingAReplacementPrompt() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        vacation.tapCard()
        let oldPlan = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.endEntityId, state: "2026-11-08 18:00:00")])
        await Task.yield()
        await Task.yield()

        #expect(!vacation.cancelDisable(oldPlan))
        #expect(!vacation.isConfirmingDisable)
        vacation.tapCard()
        let replacement = try #require(vacation.disableConfirmation)
        #expect(replacement != oldPlan)
        #expect(!vacation.cancelDisable(oldPlan))
        #expect(vacation.isConfirmingDisable)
        await vacation.drain()
        #expect(h.caller.calls.isEmpty)
    }

    @Test func currentDisablePromptConfirmsOnceAndRepeatedAnswersAreInert() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        vacation.tapCard()
        let current = try #require(vacation.disableConfirmation)

        #expect(vacation.confirmDisable(current))
        #expect(!vacation.confirmDisable(current))
        #expect(!vacation.cancelDisable(current))
        await vacation.drain()
        #expect(h.caller.calls.count == 7)
        #expect(h.caller.calls.allSatisfy { $0.service == "turn_off" })
    }

    @Test func inlineRangeReplacementRejectsOldDisablePromptWithoutTurningOff() async throws {
        let h = make(mode: "on", checklist: allDone,
                     away: awayEntity("active", awayAttributes(mode: "vacation", revision: 3,
                                                                 startsAt: "2026-10-20T09:00:00Z")))
        let vacation = h.controller
        vacation.tapCard()
        let old = try #require(vacation.disableConfirmation)
        var replacement = vacation.dateRange
        replacement.end = WallClock(date: "2026-11-03", time: "20:30")

        vacation.updateSavedRange(replacement, changedEnd: true)
        #expect(vacation.dateRange == replacement)
        #expect(vacation.savedRange != replacement)
        #expect(vacation.household.snapshot.revision == 3)
        #expect(!vacation.confirmDisable(old))
        #expect(!vacation.isConfirmingDisable)
        #expect(vacation.modeOn)
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])
        let dateWrite = try #require(h.caller.calls.first)
        #expect(dateWrite.data["entity_id"] == Vacation.endEntityId)
    }

    @Test func replacementPromptSurvivesItsSamePlanEchoAndDisablesOnce() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        vacation.tapCard()
        let old = try #require(vacation.disableConfirmation)
        var replacementRange = vacation.dateRange
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        #expect(!vacation.confirmDisable(old))
        await vacation.drain()

        vacation.tapCard()
        let replacement = try #require(vacation.disableConfirmation)
        #expect(replacement != old)
        h.store.apply([EntityState(entityId: Vacation.endEntityId,
                                   state: replacementRange.end.date + " " + replacementRange.end.timeWithSeconds)])
        await Task.yield()
        await Task.yield()
        #expect(vacation.confirmedRange == nil)
        #expect(vacation.dateRange == replacementRange)

        #expect(vacation.confirmDisable(replacement))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"] + Array(repeating: "turn_off", count: 7))
    }

    @Test func replacementPromptRejectsAConflictingHelperChangeWithoutDisabling() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        await vacation.drain()

        vacation.tapCard()
        let replacement = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.endEntityId, state: "2026-11-04 20:30:00")])
        await Task.yield()
        await Task.yield()

        #expect(vacation.dateRange == replacementRange)
        #expect(!vacation.confirmDisable(replacement))
        #expect(vacation.modeOn)
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])
    }

    @Test func replacementPromptRejectsConflictOnTheUneditedHelper() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        await vacation.drain()

        vacation.tapCard()
        let replacement = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: "2026-10-21 10:15:00")])
        await Task.yield()
        await Task.yield()

        #expect(!vacation.confirmDisable(replacement))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])
    }

    @Test func replacementPromptRejectsHelperWithdrawal() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        await vacation.drain()

        vacation.tapCard()
        let replacement = try #require(vacation.disableConfirmation)
        h.store.apply([], removing: [Vacation.endEntityId], freshness: .live)
        await Task.yield()
        await Task.yield()

        #expect(!vacation.confirmDisable(replacement))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])
    }

    @Test func anObservedConflictStillRejectsAfterTheExpectedEchoArrives() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        await vacation.drain()

        vacation.tapCard()
        let replacement = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.endEntityId, state: "2026-11-04 20:30:00")])
        await Task.yield()
        await Task.yield()
        h.store.apply([EntityState(entityId: Vacation.endEntityId, state: "2026-11-03 20:30:00")])
        await Task.yield()
        await Task.yield()

        #expect(!vacation.confirmDisable(replacement))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])
    }

    @Test func replacementPromptAcceptsAPartialExpectedEcho() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.start = WallClock(date: "2026-10-21", time: "10:15")
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        await vacation.drain()

        vacation.tapCard()
        let replacement = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: "2026-10-21 10:15:00")])
        await Task.yield()
        await Task.yield()

        #expect(vacation.confirmDisable(replacement))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime", "set_datetime"]
            + Array(repeating: "turn_off", count: 7))
    }

    @Test(arguments: [
        "2026-10-20 09:00",
        "2026-10-20T09:00",
        "2026-10-20 09:00:00",
        "2026-10-20T09:00:59",
    ])
    func replacementPromptAcceptsLegitimatePresentedVariants(_ current: String) async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.start = WallClock(date: "2026-10-21", time: "10:15")
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        await vacation.drain()

        vacation.tapCard()
        let confirmation = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: current)])
        await Task.yield()
        await Task.yield()

        #expect(vacation.confirmDisable(confirmation))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"]
            + Array(repeating: "turn_off", count: 7))
    }

    @Test(arguments: [
        "2026-10-21 10:15",
        "2026-10-21T10:15",
        "2026-10-21 10:15:00",
        "2026-10-21T10:15:59",
    ])
    func replacementPromptAcceptsLegitimateExpectedEchoVariants(_ current: String) async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.start = WallClock(date: "2026-10-21", time: "10:15")
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        await vacation.drain()

        vacation.tapCard()
        let confirmation = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: current)])
        await Task.yield()
        await Task.yield()

        #expect(vacation.confirmDisable(confirmation))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"]
            + Array(repeating: "turn_off", count: 7))
    }

    @Test(arguments: [false, true])
    func malformedDisplayEchoKeepsFeedbackWithoutAuthorizingDisable(_ withdraw: Bool) async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        let replacementRange = Vacation.DateRange(
            start: WallClock(date: "2026-10-11", time: "16:30"),
            end: vacation.savedRange.end
        )
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        await vacation.drain()

        vacation.tapCard()
        let confirmation = try #require(vacation.disableConfirmation)
        if withdraw {
            h.store.apply([], removing: [Vacation.startEntityId], freshness: .live)
        } else {
            h.store.apply([EntityState(entityId: Vacation.startEntityId,
                                       state: "2026-10-11 16:30garbage")])
        }
        await Task.yield()
        await Task.yield()

        #expect(vacation.savedRange == replacementRange)
        #expect(vacation.confirmedRange == replacementRange)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: "2026-10-20 09:00:00")])
        await Task.yield()
        await Task.yield()

        #expect(vacation.confirmedRange == replacementRange)
        #expect(!vacation.confirmDisable(confirmation))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])

        h.store.apply([EntityState(entityId: Vacation.endEntityId, state: "2026-10-27T18:00:59")])
        await Task.yield()
        await Task.yield()
        #expect(vacation.confirmedRange == replacementRange)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: "2026-10-11T16:30:00")])
        await Task.yield()
        await Task.yield()

        #expect(vacation.confirmedRange == nil)
        #expect(vacation.dateRange == replacementRange)
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])
    }

    @Test(arguments: [
        (true, "2026-10-21 10:15", "2026-11-03T20:30:59"),
        (false, "2026-10-21T10:15:00", "2026-11-03 20:30"),
    ])
    func validEditedHelperEchoesClearFeedbackInEitherOrder(
        _ startFirst: Bool, _ start: String, _ end: String
    ) async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        let replacementRange = Vacation.DateRange(
            start: WallClock(date: "2026-10-21", time: "10:15"),
            end: WallClock(date: "2026-11-03", time: "20:30")
        )
        vacation.updateSavedRange(
            .init(start: replacementRange.start, end: vacation.savedRange.end),
            changedEnd: false
        )
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        await vacation.drain()

        let first = EntityState(
            entityId: startFirst ? Vacation.startEntityId : Vacation.endEntityId,
            state: startFirst ? start : end
        )
        let second = EntityState(
            entityId: startFirst ? Vacation.endEntityId : Vacation.startEntityId,
            state: startFirst ? end : start
        )
        h.store.apply([first])
        await Task.yield()
        await Task.yield()
        #expect(vacation.confirmedRange == replacementRange)

        h.store.apply([second])
        await Task.yield()
        await Task.yield()
        #expect(vacation.confirmedRange == nil)
        #expect(vacation.dateRange == replacementRange)
        #expect(h.caller.calls.map(\.service) == ["set_datetime", "set_datetime"])
    }

    @Test(arguments: [
        "2026-10-20 09:00invalid",
        "2026-10-21 10:15invalid",
        "2026-10-21 10:15:60",
        "2026-10-21T10:15:00.000",
        "2026-10-21T10:15:00+00:00",
    ])
    func replacementPromptRejectsMalformedOrOutOfContractHelperChanges(_ current: String) async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.start = WallClock(date: "2026-10-21", time: "10:15")
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        await vacation.drain()

        vacation.tapCard()
        let confirmation = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: current)])
        await Task.yield()
        await Task.yield()

        #expect(!vacation.confirmDisable(confirmation))
        #expect(vacation.modeOn)
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])
    }

    @Test(arguments: [
        ("2026-00-20 09:00:00", "2026-00-20T09:00:59"),
        ("2026-13-20 09:00:00", "2026-13-20T09:00:59"),
        ("2026-02-29 09:00:00", "2026-02-29T09:00:59"),
        ("0000-01-01 09:00:00", "0000-01-01T09:00:59"),
    ])
    func replacementPromptRejectsMalformedCalendarRepresentationChanges(_ presented: String,
                                                                         _ current: String) async throws {
        let h = make(mode: "on", checklist: allDone, start: presented)
        let vacation = h.controller
        let replacementRange = Vacation.DateRange(
            start: WallClock(date: "2026-10-21", time: "10:15"),
            end: WallClock(date: "2026-10-27", time: "18:00")
        )
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        await vacation.drain()
        let callCountBeforeConfirmation = h.caller.calls.count

        vacation.tapCard()
        let confirmation = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: current)])
        await Task.yield()
        await Task.yield()

        #expect(!vacation.confirmDisable(confirmation))
        #expect(vacation.modeOn)
        await vacation.drain()
        #expect(h.caller.calls.count == callCountBeforeConfirmation)
    }

    @Test(arguments: [
        ("2024-02-29 09:00:00", "2024-02-29T09:00:59", "2024-03-01 18:00:00"),
        ("0001-01-01 09:00:00", "0001-01-01T09:00:59", "0001-01-02 18:00:00"),
        ("9999-12-31 09:00:00", "9999-12-31T09:00:59", "9999-12-31 18:00:00"),
    ])
    func replacementPromptAcceptsGregorianCalendarRepresentationChanges(
        _ presented: String, _ current: String, _ end: String
    ) async throws {
        let h = make(mode: "on", checklist: allDone, start: presented, end: end)
        let vacation = h.controller
        vacation.tapCard()
        let confirmation = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: current)])
        await Task.yield()
        await Task.yield()

        #expect(vacation.confirmDisable(confirmation))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == Array(repeating: "turn_off", count: 7))
    }

    @Test func replacementPromptRetainsByteIdenticalMalformedStillPresentBehavior() async throws {
        let h = make(mode: "on", checklist: allDone, start: "2026-13-20 09:00:00")
        let vacation = h.controller
        let replacementRange = Vacation.DateRange(
            start: WallClock(date: "2026-10-21", time: "10:15"),
            end: WallClock(date: "2026-10-27", time: "18:00")
        )
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        await vacation.drain()
        let servicesBeforeConfirmation = h.caller.calls.map(\.service)

        vacation.tapCard()
        let confirmation = try #require(vacation.disableConfirmation)

        #expect(vacation.confirmDisable(confirmation))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == servicesBeforeConfirmation
            + Array(repeating: "turn_off", count: 7))
    }

    @Test func replacementPromptRejectsAnObservedExpectedEchoThatRollsBack() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        let presentedRange = vacation.savedRange
        var replacementRange = presentedRange
        replacementRange.start = WallClock(date: "2026-10-21", time: "10:15")
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        await vacation.drain()

        vacation.tapCard()
        let replacement = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: "2026-10-21T10:15")])
        await Task.yield()
        await Task.yield()
        #expect(vacation.isConfirmingDisable)
        #expect(vacation.savedRange.start == replacementRange.start)
        #expect(vacation.dateRange == replacementRange)

        h.store.apply([EntityState(entityId: Vacation.startEntityId,
                                   state: presentedRange.start.date + " " + presentedRange.start.timeWithSeconds)])
        await Task.yield()
        await Task.yield()
        h.store.apply([EntityState(entityId: Vacation.endEntityId, state: "2026-11-03 20:30")])
        await Task.yield()
        await Task.yield()
        #expect(vacation.savedRange.start == presentedRange.start)
        #expect(vacation.savedRange.end == replacementRange.end)
        #expect(vacation.dateRange == replacementRange)

        #expect(!vacation.confirmDisable(replacement))
        #expect(vacation.modeOn)
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime", "set_datetime"])

        vacation.tapCard()
        let fresh = try #require(vacation.disableConfirmation)
        #expect(fresh != replacement)
        #expect(vacation.confirmDisable(fresh))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime", "set_datetime"]
            + Array(repeating: "turn_off", count: 7))
    }

    @Test func cancellingAfterAnEchoDoesNotCarryHelperHistoryToAQueuedPrompt() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.start = WallClock(date: "2026-10-21", time: "10:15")
        vacation.updateSavedRange(replacementRange, changedEnd: false)
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        #expect(vacation.pendingBatches == 2)

        vacation.tapCard()
        let cancelled = try #require(vacation.disableConfirmation)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: "2026-10-21 10:15:00")])
        await Task.yield()
        await Task.yield()
        #expect(vacation.cancelDisable(cancelled))
        await vacation.drain()

        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: "2026-10-20 09:00:00")])
        await Task.yield()
        await Task.yield()
        vacation.tapCard()
        let fresh = try #require(vacation.disableConfirmation)
        #expect(fresh != cancelled)
        #expect(vacation.confirmDisable(fresh))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime", "set_datetime"]
            + Array(repeating: "turn_off", count: 7))
    }

    @Test func directDisableStillUsesCurrentReadinessAfterAHelperConflict() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        var replacementRange = vacation.dateRange
        replacementRange.end = WallClock(date: "2026-11-03", time: "20:30")
        vacation.updateSavedRange(replacementRange, changedEnd: true)
        await vacation.drain()
        vacation.tapCard()
        h.store.apply([EntityState(entityId: Vacation.endEntityId, state: "2026-11-04 20:30:00")])
        await Task.yield()
        await Task.yield()

        vacation.confirmDisable()
        await vacation.drain()
        #expect(!vacation.modeOn)
        #expect(h.caller.calls.map(\.service) == ["set_datetime"]
            + Array(repeating: "turn_off", count: 7))
    }

    @Test func identicalInlineRangeKeepsThePresentedDisablePromptCurrent() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        vacation.tapCard()
        let current = try #require(vacation.disableConfirmation)

        vacation.updateSavedRange(vacation.dateRange, changedEnd: true)
        #expect(vacation.confirmDisable(current))
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"] + Array(repeating: "turn_off", count: 7))
    }

    @Test func unrelatedChecklistChangeKeepsThePresentedDisablePromptCurrent() async throws {
        let h = make(mode: "on", checklist: allDone)
        let vacation = h.controller
        vacation.tapCard()
        let current = try #require(vacation.disableConfirmation)

        vacation.toggle(Vacation.checklist[0])
        #expect(vacation.confirmDisable(current))
        await vacation.drain()
        #expect(h.caller.calls.count == 8)
        #expect(h.caller.calls.allSatisfy { $0.service == "turn_off" })
    }

    @Test func householdPendingStateRejectsDisablePromptWithoutVacationCommand() async throws {
        let h = make(mode: "on", checklist: allDone,
                     away: awayEntity("active", awayAttributes(mode: "vacation", revision: 3)))
        let vacation = h.controller
        vacation.tapCard()
        let current = try #require(vacation.disableConfirmation)
        h.responder.delay = .seconds(1)
        let householdCommand = Task { await vacation.household.endNow() }
        for _ in 0..<100 where !vacation.household.pending { await Task.yield() }
        #expect(vacation.household.pending)

        #expect(!vacation.confirmDisable(current))
        #expect(!vacation.isConfirmingDisable)
        #expect(vacation.modeOn)
        await householdCommand.value
        await vacation.drain()
        #expect(h.caller.calls.isEmpty)
    }

    @Test func cardHintSaysWhatATapDoes() {
        #expect(make(checklist: allDone).controller.cardAccessibilityHint == "Asks for the vacation dates.")
        #expect(make().controller.cardAccessibilityHint == "")
        #expect(make(mode: "unavailable").controller.cardAccessibilityHint == "")
    }

    /// The helpers echo one at a time: after the new start lands but before the new end, the saved range is
    /// the new start against the last vacation's end. The confirmed dates stay on screen until both echo,
    /// so the range error never flashes (owner report, 2026-10-13).
    @Test func confirmedDatesHoldUntilBothHelpersEcho() async {
        let h = make(checklist: allDone, start: "2026-10-01 09:00:00", end: "2026-10-05 18:00:00")
        let vacation = h.controller
        vacation.tapCard()
        let picked = Vacation.DateRange(start: WallClock(date: "2026-10-13", time: "08:00"), end: WallClock(date: "2026-10-14", time: "08:00"))
        vacation.updatePendingRange(picked)
        vacation.confirm()
        #expect(vacation.dateRange == picked)
        h.store.apply([EntityState(entityId: Vacation.startEntityId, state: "2026-10-13 08:00:00")])
        await Task.yield()
        await Task.yield()
        // The saved range alone is reversed here, which used to show the error.
        #expect(vacation.savedRange.isInvalid(calendar: AwayTestClock.calendar))
        #expect(!vacation.invalidDateRange)
        #expect(!vacation.recoveringInvalidDates)
        #expect(vacation.dateRange == picked)
        h.store.apply([EntityState(entityId: Vacation.endEntityId, state: "2026-10-14 08:00:00")])
        await Task.yield()
        await Task.yield()
        #expect(vacation.confirmedRange == nil)
        #expect(vacation.dateRange == picked)
    }

    @Test func inlineDateChangesSaveOneHelper() async {
        let h = make(mode: "on")
        let range = h.controller.savedRange
        var changed = range
        changed.end = WallClock(date: "2026-10-30", time: "18:00")
        h.controller.updateSavedRange(changed, changedEnd: true)
        changed.start = WallClock(date: "2026-10-21", time: "09:00")
        h.controller.updateSavedRange(changed, changedEnd: false)
        await h.controller.drain()
        #expect(h.caller.calls.map { $0.data["entity_id"] } == [Vacation.endEntityId, Vacation.startEntityId])
    }

    @Test func fixingPausedDatesReenables() async {
        let h = make(mode: "off", invalidPending: "on", start: "2026-10-27 09:00:00", end: "2026-10-20 09:00:00")
        let vacation = h.controller
        #expect(vacation.invalidDateRange)
        #expect(vacation.recoveringInvalidDates)
        #expect(vacation.cardEnabled)
        #expect(vacation.cardDisabled)
        vacation.tapCard()
        var fixed = vacation.savedRange
        fixed.end = WallClock(date: "2026-11-02", time: "09:00")
        vacation.updateSavedRange(fixed, changedEnd: true)
        await vacation.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime", "turn_on", "turn_off"])
    }

    @Test func pastDatesDoNotReenable() async {
        let h = make(mode: "off", invalidPending: "on", start: "2026-10-01 09:00:00", end: "2026-10-02 09:00:00")
        var range = h.controller.savedRange
        range.start = WallClock(date: "2026-10-01", time: "08:00")
        h.controller.updateSavedRange(range, changedEnd: false)
        await h.controller.drain()
        #expect(h.caller.calls.map(\.service) == ["set_datetime"])
    }

    @Test func unavailableModeDisablesTheCard() {
        let h = make(mode: "unavailable", checklist: allDone)
        #expect(h.controller.modeUnavailable)
        #expect(h.controller.cardDisabled)
        #expect(h.controller.cardSubtitle == "Unavailable")
        h.controller.tapCard()
        #expect(!h.controller.isConfirming)
    }

    @Test func backendVacationAndSoloTrip() {
        let backend = make(away: awayEntity("active", awayAttributes(mode: "vacation")))
        #expect(backend.controller.backendVacationEngaged)
        #expect(backend.controller.cardEnabled)
        let solo = make(away: awayEntity("active", awayAttributes(mode: "solo_trip", traveler: "sam")))
        #expect(solo.controller.soloTripEngaged)
    }

    @Test func configuredTargetsKeepChecklistAndAllWritesOnTheirOwnHelpers() async throws {
        let checklist = [
            Vacation.ChecklistItem(title: "Secure doors", entityId: "input_boolean.example_doors"),
            Vacation.ChecklistItem(title: "Check windows", entityId: "input_boolean.example_windows"),
        ]
        let targets = try Vacation.Targets(modeEntityId: "input_boolean.example_mode",
            invalidDatesPendingEntityId: "input_boolean.example_invalid",
            startEntityId: "input_datetime.example_start", endEntityId: "input_datetime.example_end", checklist: checklist)
        let store = makeStore([
            targets.modeEntityId: "off", targets.invalidDatesPendingEntityId: "off",
            targets.startEntityId: "2026-10-20 09:00:00", targets.endEntityId: "2026-10-27 18:00:00",
            checklist[0].entityId: "on", checklist[1].entityId: "on",
        ])
        store.apply([awayEntity()])
        let caller = RecordingCaller()
        let household = HouseholdAwayController(store: store, responder: ScriptedResponder())
        let controller = VacationModeController(store: store, household: household, caller: caller, targets: targets,
            now: { AwayTestClock.now }, calendar: AwayTestClock.calendar)
        #expect(controller.checklist == checklist)
        controller.toggle(.init(title: "Foreign", entityId: "input_boolean.demo_not_in_source"))
        controller.tapCard()
        #expect(controller.hasPendingInteraction)
        controller.confirm()
        await controller.drain()
        #expect(caller.calls.map { $0.data["entity_id"] } == [
            targets.startEntityId, targets.endEntityId, targets.invalidDatesPendingEntityId, targets.modeEntityId,
        ])
        #expect(controller.hasPendingInteraction)
        let confirmed = controller.dateRange
        store.apply([
            EntityState(entityId: targets.startEntityId, state: confirmed.start.date + " " + confirmed.start.timeWithSeconds),
            EntityState(entityId: targets.endEntityId, state: confirmed.end.date + " " + confirmed.end.timeWithSeconds),
            EntityState(entityId: targets.modeEntityId, state: "on"),
        ])
        for _ in 0..<100 where controller.hasPendingInteraction { await Task.yield() }
        #expect(!controller.hasPendingInteraction)
    }

    @Test func confirmingRevalidatesChecklistAndDoesNotEnableAfterFailedDateWrite() async throws {
        let h = make(checklist: allDone)
        h.controller.tapCard()
        h.store.apply([EntityState(entityId: Vacation.checklist[0].entityId, state: "off")])
        #expect(!h.controller.canConfirm)
        #expect(!h.controller.confirm())
        await h.controller.drain()
        #expect(h.caller.calls.isEmpty)
        #expect(h.controller.isConfirming)

        h.store.apply([EntityState(entityId: Vacation.checklist[0].entityId, state: "on")])
        let draft = h.controller.draftGeneration
        h.caller.failNext = true
        h.controller.confirm()
        #expect(h.controller.pendingBatches == 1)
        await h.controller.drain()
        #expect(h.controller.commandFailed)
        #expect(h.caller.calls.count == 1)
        #expect(h.caller.calls[0].service == "set_datetime")
        #expect(h.controller.pendingBatches == 0)
        h.controller.updateSavedRange(h.controller.dateRange, changedEnd: true)
        await h.controller.drain()
        #expect(!h.controller.commandFailed)
        #expect(h.controller.lastSuccessfulConfirmation != draft)
    }

    @Test func liveModeAndDraftEditsReuseAdmissionWithoutQueueingOnRefusal() async {
        let h = make(checklist: allDone)
        let vacation = h.controller
        vacation.tapCard()
        #expect(vacation.canConfirm)

        h.store.apply([EntityState(entityId: Vacation.modeEntityId, state: "on")])
        await Task.yield()
        await Task.yield()
        #expect(vacation.cardEnabled)
        #expect(!vacation.canConfirm)
        #expect(!vacation.confirm())
        #expect(vacation.isConfirming)
        #expect(h.caller.calls.isEmpty)

        let edited = Vacation.DateRange(start: WallClock(date: "2026-11-02", time: "07:00"),
                                        end: WallClock(date: "2026-11-09", time: "19:00"))
        vacation.updatePendingRange(edited)
        #expect(vacation.dateRange == edited)
        #expect(!vacation.confirm())
        #expect(h.caller.calls.isEmpty)

        h.store.apply([EntityState(entityId: Vacation.modeEntityId, state: "off")])
        await Task.yield()
        await Task.yield()
        #expect(vacation.canConfirm)
        #expect(h.caller.calls.isEmpty)
    }

    @Test func malformedDraftCannotBeConfirmedOrWrittenInline() async {
        let h = make(checklist: allDone)
        h.controller.tapCard()
        let malformed = Vacation.DateRange(start: WallClock(date: "invalid", time: "09:00"),
                                           end: WallClock(date: "2026-10-30", time: "10:00"))
        h.controller.updatePendingRange(malformed)
        #expect(h.controller.invalidDateRange)
        #expect(!h.controller.canConfirm)
        #expect(!h.controller.confirm())
        h.controller.updateSavedRange(malformed, changedEnd: false)
        await h.controller.drain()
        #expect(h.caller.calls.isEmpty)
    }

    @Test func explicitTargetsRejectDuplicatesWrongDomainsAndEmptyChecklist() throws {
        let item = Vacation.ChecklistItem(title: "Task", entityId: "input_boolean.example_task")
        func make(_ mode: String, _ start: String, _ tasks: [Vacation.ChecklistItem]) throws -> Vacation.Targets {
            try .init(modeEntityId: mode, invalidDatesPendingEntityId: "input_boolean.example_invalid",
                      startEntityId: start, endEntityId: "input_datetime.example_end", checklist: tasks)
        }
        #expect(throws: AwayTargetValidation.Error.invalidTarget) { try make("switch.example", "input_datetime.example_start", [item]) }
        #expect(throws: AwayTargetValidation.Error.invalidTarget) { try make("input_boolean.example_mode", "input_datetime.example_start", []) }
        #expect(throws: AwayTargetValidation.Error.invalidTarget) { try make("input_boolean.example_mode", "input_datetime.example_start", [item, item]) }
        #expect(throws: AwayTargetValidation.Error.invalidTarget) { try make("input_boolean.example_mode", "input_datetime.example_end", [item]) }
        #expect(throws: AwayTargetValidation.Error.invalidTarget) {
            try HouseholdAway.Targets(statusEntityId: "sensor.example\n", commandService: "example")
        }
    }
}
