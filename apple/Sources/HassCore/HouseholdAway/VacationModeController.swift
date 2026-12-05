import Foundation
import Observation

/// A single presentation owner. Each receipt identifies one prompt and contains no personal data.
public struct ScopedPresentationOwnership: Equatable, Sendable {
    /// The one presentation admitted by ``begin()``.
    public struct Receipt: Equatable, Sendable {
        fileprivate let id: UUID
    }

    private var owner: Receipt?

    /// Whether one presentation currently owns this scope.
    public var isActive: Bool { owner != nil }

    public init() {}

    /// Admits one presentation. A second presentation cannot replace the current owner.
    public mutating func begin() -> Receipt? {
        guard owner == nil else { return nil }
        let receipt = Receipt(id: UUID())
        owner = receipt
        return receipt
    }

    /// Releases only the presentation that still owns this scope.
    @discardableResult
    public mutating func finish(_ receipt: Receipt) -> Bool {
        guard owner == receipt else { return false }
        owner = nil
        return true
    }
}

/// The Vacation Mode page's state (web `DashboardViewPage.tsx` `VacationModePage`, `VacationModeCard`,
/// `VacationChecklistSection`, `VacationDateControls`).
///
/// Enabling needs every checklist task done, then asks for dates in a confirmation sheet. While enabled the
/// page shows the dates inline (each change saves at once); disabling resets the checklist. If Home
/// Assistant paused the vacation for invalid dates, fixing them re-enables it.
@MainActor
@Observable
public final class VacationModeController {
    fileprivate struct DisablePlan: Equatable, Sendable {
        struct HelperEchoes: Equatable, Sendable {
            var start = false
            var end = false
        }

        let mode: String?
        let invalidDatesPending: String?
        let effectiveRange: Vacation.DateRange
        let startState: String?
        let endState: String?
        let localPlanRevision: UInt64
        let readyToDisable: Bool
        let householdMode: HouseholdAway.Mode
        let householdState: HouseholdAway.State
        let householdRevision: Int
        let householdStart: String?
        let householdEnd: String?

        func permits(_ current: Self, helperEchoes: inout HelperEchoes) -> Bool {
            mode == current.mode
                && invalidDatesPending == current.invalidDatesPending
                && effectiveRange == current.effectiveRange
                && localPlanRevision == current.localPlanRevision
                && readyToDisable == current.readyToDisable
                && householdMode == current.householdMode
                && householdState == current.householdState
                && householdRevision == current.householdRevision
                && householdStart == current.householdStart
                && householdEnd == current.householdEnd
                && helpersPermit(current, helperEchoes: &helperEchoes)
        }

        func helpersPermit(_ current: Self, helperEchoes: inout HelperEchoes) -> Bool {
            let startPermits = helperPermits(current.startState, from: startState, expected: effectiveRange.start,
                                            acknowledged: &helperEchoes.start)
            let endPermits = helperPermits(current.endState, from: endState, expected: effectiveRange.end,
                                          acknowledged: &helperEchoes.end)
            return startPermits && endPermits
        }

        private func helperPermits(_ current: String?, from presented: String?, expected: WallClock,
                                   acknowledged: inout Bool) -> Bool {
            let presentedValue = Self.parsedInputDateTime(presented)
            let currentValue = Self.parsedInputDateTime(current)
            let expectsEcho = presentedValue != expected
            if expectsEcho && currentValue == expected {
                acknowledged = true
                return true
            }
            let stillPresented = current == presented
                || (currentValue != nil && currentValue == presentedValue)
            return stillPresented && !acknowledged
        }

        fileprivate static func hasValidEchoes(for range: Vacation.DateRange, start: String?, end: String?) -> Bool {
            parsedInputDateTime(start) == range.start && parsedInputDateTime(end) == range.end
        }

        /// Parses the complete helper-state contract without narrowing ``WallClock/init(parsing:)`` for backend timestamps.
        /// The four-digit proleptic-Gregorian date is checked without calendar normalization or local time-zone rules.
        private static func parsedInputDateTime(_ state: String?) -> WallClock? {
            guard let state else { return nil }
            let bytes = Array(state.utf8.prefix(20))
            guard bytes.count == 16 || bytes.count == 19,
                  bytes[4] == 45, bytes[7] == 45,
                  bytes[10] == 84 || bytes[10] == 32,
                  bytes[13] == 58 else {
                return nil
            }

            func number(at start: Int, count: Int) -> Int? {
                var value = 0
                for index in start..<(start + count) {
                    let byte = bytes[index]
                    guard byte >= 48, byte <= 57 else { return nil }
                    value = value * 10 + Int(byte - 48)
                }
                return value
            }

            guard let year = number(at: 0, count: 4), (1...9999).contains(year),
                  let month = number(at: 5, count: 2), (1...12).contains(month),
                  let day = number(at: 8, count: 2),
                  let hour = number(at: 11, count: 2), hour < 24,
                  let minute = number(at: 14, count: 2), minute < 60 else {
                return nil
            }
            let leapYear = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
            let daysInMonth = switch month {
            case 2: leapYear ? 29 : 28
            case 4, 6, 9, 11: 30
            default: 31
            }
            guard (1...daysInMonth).contains(day) else { return nil }
            if bytes.count == 19 {
                guard bytes[16] == 58,
                      let second = number(at: 17, count: 2), second < 60 else {
                    return nil
                }
            }
            return WallClock(parsing: state)
        }
    }

    /// One exact turn-off prompt. The receipt is opaque, ephemeral and contains no entity or resident identifiers.
    public struct DisableConfirmation: Equatable, Sendable {
        fileprivate let owner: UUID
        fileprivate let session: UInt64
        fileprivate let plan: DisablePlan
    }

    // MARK: - Dependencies

    public let store: EntityStore
    /// Household Away, for a backend vacation plan and the Solo Trip conflict.
    public let household: HouseholdAwayController

    /// Explicit helper targets, or the legacy house configuration for existing feature callers.
    public let targets: Vacation.Targets?
    @ObservationIgnored private let caller: any HassServiceCalling
    @ObservationIgnored private let overlay: OptimisticOverlay
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let calendar: Calendar

    /// How long a tapped toggle or checkbox shows its new value without an echo (web `DEFAULT_OPTIMISTIC_REVERT_MS`).
    public static let optimisticRevert: Duration = .seconds(2)

    // MARK: - Page state

    /// The enable was refused because the checklist isn't done.
    public private(set) var blockedEnableAttempted = false
    /// Dates being confirmed; non-nil while the confirmation sheet is open.
    public private(set) var pendingRange: Vacation.DateRange? {
        didSet {
            if (oldValue == nil) != (pendingRange == nil) { draftGeneration &+= 1 }
        }
    }
    /// Dates just confirmed, shown until both helpers echo them. Without it the inline dates showed the
    /// previous vacation's helpers (often an end before the new start) and flashed the range error.
    public private(set) var confirmedRange: Vacation.DateRange?
    /// The turn-off alert is showing.
    public private(set) var isConfirmingDisable = false {
        didSet {
            if oldValue != isConfirmingDisable { draftGeneration &+= 1 }
        }
    }
    /// The prompt an asynchronously delivered alert answer must match.
    @ObservationIgnored public private(set) var disableConfirmation: DisableConfirmation?
    @ObservationIgnored private var disableConfirmationSession: UInt64 = 0
    @ObservationIgnored private let disableConfirmationOwner = UUID()
    @ObservationIgnored private var disableConfirmationHasHelperConflict = false
    @ObservationIgnored private var disableConfirmationHelperEchoes = DisablePlan.HelperEchoes()
    /// Advances for an effective local date replacement, never for an echo or the same date values.
    @ObservationIgnored private var localDisablePlanRevision: UInt64 = 0
    /// Advances at confirmation-lifetime boundaries, never for date or checklist values.
    @ObservationIgnored public private(set) var draftGeneration: UInt64 = 0
    /// The open draft whose own confirmation batch most recently completed all of its writes.
    public private(set) var lastSuccessfulConfirmation: UInt64?
    /// At least one ordered helper batch has not finished.
    public private(set) var pendingBatches = 0
    /// A helper call failed; the remainder of that batch was not sent.
    public private(set) var commandFailed = false
    @ObservationIgnored private var confirmedRangeTimer: Task<Void, Never>?

    /// How long confirmed dates wait for the helpers' echo before the live values win again.
    public static let confirmedRangeRevert: Duration = .seconds(10)

    // MARK: - Init

    /// Creates the page state.
    public init(
        store: EntityStore,
        household: HouseholdAwayController,
        caller: any HassServiceCalling,
        targets: Vacation.Targets? = nil,
        scheduler: any RevertScheduler = TaskRevertScheduler(),
        now: @escaping @MainActor () -> Date = { .now },
        calendar: Calendar = .current
    ) {
        self.store = store
        self.household = household
        self.caller = caller
        self.targets = targets
        self.now = now
        self.calendar = calendar
        var rules: [String: OptimisticOverlay.ClearRule] = [targets?.modeEntityId ?? Vacation.modeEntityId: .liveChange]
        for item in targets?.checklist ?? Vacation.checklist { rules[item.entityId] = .liveChange }
        overlay = OptimisticOverlay(rules: rules, scheduler: scheduler)
        liveDidChange()
        observeLive()
    }

    // MARK: - Reading

    private func live(_ entityId: String) -> String? { store.entity(entityId).state?.state }
    private func displayed(_ entityId: String) -> String? { overlay.displayed(entityId, live: live(entityId)) }
    private var modeId: String { targets?.modeEntityId ?? Vacation.modeEntityId }
    private var invalidDatesId: String { targets?.invalidDatesPendingEntityId ?? Vacation.invalidDatesPendingEntityId }
    private var startId: String { targets?.startEntityId ?? Vacation.startEntityId }
    private var endId: String { targets?.endEntityId ?? Vacation.endEntityId }
    /// Checklist order and labels supplied by the source.
    public var checklist: [Vacation.ChecklistItem] { targets?.checklist ?? Vacation.checklist }
    /// Drafts, confirmations and running commands must survive a publication update.
    public var hasPendingInteraction: Bool {
        isConfirming || isConfirmingDisable || pendingBatches > 0 || household.pending
            || confirmedRange != nil || !overlay.pending.isEmpty
    }

    /// The mode entity is missing, unavailable or unknown.
    public var modeUnavailable: Bool {
        guard let state = live(modeId) else { return true }
        return state == "unavailable" || state == "unknown"
    }

    /// The mode shows on (optimistically).
    public var modeOn: Bool { displayed(modeId) == "on" }

    /// The confirmation sheet is open.
    public var isConfirming: Bool { pendingRange != nil }

    /// The current draft is still admitted by the same rules as ``confirm()``.
    public var canConfirm: Bool {
        guard let range = pendingRange,
              range.start.date(in: calendar) != nil, range.end.date(in: calendar) != nil,
              !range.isInvalid(calendar: calendar) else { return false }
        return checklistComplete && !modeUnavailable && !household.pending
            && !soloTripEngaged && !cardEnabled
    }

    /// The helpers' saved range.
    public var savedRange: Vacation.DateRange {
        Vacation.DateRange(startState: live(startId), endState: live(endId), now: now(), calendar: calendar)
    }

    /// The range shown: the sheet's draft while confirming, the just-confirmed dates until they echo, else the saved one.
    public var dateRange: Vacation.DateRange { pendingRange ?? confirmedRange ?? savedRange }

    /// Start is not before end.
    public var invalidDateRange: Bool {
        dateRange.start.date(in: calendar) == nil || dateRange.end.date(in: calendar) == nil
            || dateRange.isInvalid(calendar: calendar)
    }

    /// Home Assistant paused the vacation for invalid dates (or they are invalid now).
    public var recoveringInvalidDates: Bool {
        !isConfirming && (invalidDateRange || live(invalidDatesId) == "on")
    }

    /// A backend Household Away vacation is engaged.
    public var backendVacationEngaged: Bool { household.snapshot.isEngaged(.vacation) }

    /// The card shows enabled.
    public var cardEnabled: Bool { modeOn || recoveringInvalidDates || backendVacationEngaged }

    /// Show the dates instead of the checklist.
    public var showsInlineDates: Bool { cardEnabled }

    /// A Solo Trip owns the plan; the page shows its status instead.
    public var soloTripEngaged: Bool { household.snapshot.mode == .soloTrip }

    /// A checklist task is done (optimistically).
    public func isChecked(_ item: Vacation.ChecklistItem) -> Bool { displayed(item.entityId) == "on" }

    /// A checklist task can't be changed.
    public func isUnavailable(_ item: Vacation.ChecklistItem) -> Bool {
        let state = displayed(item.entityId) ?? "unavailable"
        return state == "unavailable" || state == "unknown"
    }

    /// Every checklist task is done.
    public var checklistComplete: Bool { !checklist.isEmpty && checklist.allSatisfy(isChecked) }

    /// Show the "finish the checklist" error.
    public var showsPreChecklistError: Bool {
        blockedEnableAttempted && !checklistComplete && !showsInlineDates && !isConfirming
    }

    /// The card can't be tapped.
    public var cardDisabled: Bool {
        modeUnavailable || household.pending || (recoveringInvalidDates && invalidDateRange)
    }

    /// The card subtitle (web `formatCompactEntityState`).
    public var cardSubtitle: String {
        if isConfirming { return Vacation.Copy.pending }
        if modeUnavailable { return Vacation.Copy.unavailable }
        return cardEnabled ? Vacation.Copy.on : Vacation.Copy.off
    }

    /// What tapping the card does, for VoiceOver.
    public var cardAccessibilityHint: String {
        if cardOpensSheet { return "Asks for the vacation dates." }
        return cardEnabled && !cardDisabled ? "Asks before turning Vacation Mode off." : ""
    }

    /// The card leads to the confirmation sheet.
    public var cardOpensSheet: Bool { !cardDisabled && !cardEnabled && !isConfirming && checklistComplete }

    // MARK: - Actions

    /// Taps the Vacation Mode card (web `toggleVacationMode`). Turning an engaged vacation off asks first
    /// (owner, 2026-10-13; HIG Alerts: confirm a destructive action).
    public func tapCard() {
        guard !cardDisabled else { return }
        if cardEnabled {
            pendingRange = nil
            guard !isConfirmingDisable, disableConfirmationSession < .max else { return }
            disableConfirmationSession += 1
            disableConfirmationHasHelperConflict = false
            disableConfirmationHelperEchoes = .init()
            disableConfirmation = .init(owner: disableConfirmationOwner, session: disableConfirmationSession,
                                        plan: currentDisablePlan)
            isConfirmingDisable = true
            return
        }
        if isConfirming {
            pendingRange = nil
            return
        }
        guard checklistComplete else {
            blockedEnableAttempted = true
            return
        }
        pendingRange = .makeDefault(now: now(), calendar: calendar)
        blockedEnableAttempted = false
    }

    /// Turns the vacation off after the alert's Turn Off. Doesn't depend on ``isConfirmingDisable``: SwiftUI may
    /// clear the alert's binding before or after it runs the button's action.
    public func confirmDisable() {
        clearDisableConfirmation()
        sendDisableIfReady()
    }

    /// Admits an answer from the exact prompt that requested the turn-off.
    @discardableResult
    public func confirmDisable(_ confirmation: DisableConfirmation) -> Bool {
        guard consumeDisableConfirmation(confirmation) else { return false }
        return sendDisableIfReady()
    }

    /// Dismisses the turn-off alert, leaving the vacation on.
    public func cancelDisable() { clearDisableConfirmation() }

    /// Cancels only the turn-off prompt that requested cancellation.
    @discardableResult
    public func cancelDisable(_ confirmation: DisableConfirmation) -> Bool {
        consumeDisableConfirmation(confirmation)
    }

    /// Checks or unchecks a task.
    public func toggle(_ item: Vacation.ChecklistItem) {
        guard checklist.contains(item), !isUnavailable(item) else { return }
        let checked = isChecked(item)
        overlay.commit(item.entityId, value: checked ? "off" : "on", live: live(item.entityId), revertAfter: Self.optimisticRevert)
        if checklistComplete { blockedEnableAttempted = false }
        send([Vacation.setBoolean(item.entityId, on: !checked)])
    }

    /// Changes the sheet's draft.
    public func updatePendingRange(_ range: Vacation.DateRange) {
        guard isConfirming else { return }
        pendingRange = range
    }

    /// Closes the confirmation sheet without enabling.
    public func cancelConfirmation() { pendingRange = nil }

    /// Saves the sheet's dates and enables the mode.
    /// - Returns: Whether this click was accepted and queued at this instant.
    @discardableResult
    public func confirm() -> Bool {
        guard canConfirm, let range = pendingRange else { return false }
        let draft = draftGeneration
        send(Vacation.confirmCalls(range, targets: targets)) { [weak self] in
            self?.lastSuccessfulConfirmation = draft
        }
        confirmedRange = range
        scheduleConfirmedRangeRevert()
        pendingRange = nil
        blockedEnableAttempted = false
        overlay.commit(modeId, value: "on", live: live(modeId), revertAfter: Self.optimisticRevert)
        return true
    }

    /// Saves one inline date change; a fix to paused dates re-enables the vacation.
    /// - Parameters:
    ///   - range: The range after the change.
    ///   - changedEnd: The end changed (else the start).
    public func updateSavedRange(_ range: Vacation.DateRange, changedEnd: Bool) {
        guard range.start.date(in: calendar) != nil, range.end.date(in: calendar) != nil else { return }
        let recovering = recoveringInvalidDates
        if range != dateRange { localDisablePlanRevision &+= 1 }
        // Show the edited range until it echoes, so the untouched side doesn't fall back to a stale helper.
        confirmedRange = range
        scheduleConfirmedRangeRevert()
        var calls = [changedEnd
            ? Vacation.setDateTime(endId, range.end)
            : Vacation.setDateTime(startId, range.start)]
        if recovering, !range.isInvalid(calendar: calendar), range.isFuture(now: now(), calendar: calendar) {
            calls += Vacation.recoveryCalls(targets: targets)
        }
        send(calls)
    }

    // MARK: - Private

    @ObservationIgnored private var lastSend: Task<Void, Never>?

    /// Clears the displayed transport failure after the user acknowledges it.
    public func clearCommandError() { commandFailed = false }

    private var currentDisablePlan: DisablePlan {
        let snapshot = household.snapshot
        return .init(mode: live(modeId), invalidDatesPending: live(invalidDatesId),
                     effectiveRange: dateRange, startState: live(startId), endState: live(endId),
                     localPlanRevision: localDisablePlanRevision,
                     readyToDisable: cardEnabled && !cardDisabled && !soloTripEngaged,
                     householdMode: snapshot.mode, householdState: snapshot.state,
                     householdRevision: snapshot.revision, householdStart: snapshot.startsAt,
                     householdEnd: snapshot.endsAt)
    }

    private func consumeDisableConfirmation(_ expected: DisableConfirmation) -> Bool {
        guard let current = disableConfirmation,
              current.owner == expected.owner, current.session == expected.session else {
            return false
        }
        let remainsCurrent = !disableConfirmationHasHelperConflict
            && current.plan == expected.plan
            && expected.plan.permits(currentDisablePlan, helperEchoes: &disableConfirmationHelperEchoes)
        clearDisableConfirmation()
        return remainsCurrent
    }

    private func clearDisableConfirmation() {
        disableConfirmation = nil
        isConfirmingDisable = false
        disableConfirmationHasHelperConflict = false
        disableConfirmationHelperEchoes = .init()
    }

    @discardableResult
    private func sendDisableIfReady() -> Bool {
        guard cardEnabled, !cardDisabled, !soloTripEngaged else { return false }
        confirmedRange = nil
        overlay.commit(modeId, value: "off", live: live(modeId), revertAfter: Self.optimisticRevert)
        send(Vacation.disableCalls(targets: targets))
        return true
    }

    /// Sends calls in order after any earlier batch; never enables after a failed date write.
    private func send(_ calls: [ServiceCall], onSuccess: (@MainActor () -> Void)? = nil) {
        let previous = lastSend
        let caller = caller
        if pendingBatches == 0 { commandFailed = false }
        pendingBatches += 1
        lastSend = Task { @MainActor [self] in
            await previous?.value
            defer { pendingBatches -= 1 }
            for call in calls {
                do { try await caller.call(call) }
                catch {
                    commandFailed = true
                    return
                }
            }
            onSuccess?()
        }
    }

    /// Waits for every sent call (tests).
    func drain() async { await lastSend?.value }

    private func liveDidChange() {
        for key in overlay.trackedKeys { overlay.liveChanged(key, to: live(key)) }
        if !disableConfirmationHasHelperConflict,
           let plan = disableConfirmation?.plan,
           !plan.helpersPermit(currentDisablePlan, helperEchoes: &disableConfirmationHelperEchoes) {
            disableConfirmationHasHelperConflict = true
        }
        if let confirmedRange,
           DisablePlan.hasValidEchoes(for: confirmedRange, start: live(startId), end: live(endId)) {
            self.confirmedRange = nil
        }
    }

    private func scheduleConfirmedRangeRevert() {
        confirmedRangeTimer?.cancel()
        confirmedRangeTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.confirmedRangeRevert)
            guard !Task.isCancelled else { return }
            self?.confirmedRange = nil
        }
    }

    private func observeLive() {
        withObservationTracking {
            for id in targets?.pageEntityIds ?? Vacation.pageEntityIds { _ = store.entity(id).state }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.liveDidChange()
                self?.observeLive()
            }
        }
    }
}
