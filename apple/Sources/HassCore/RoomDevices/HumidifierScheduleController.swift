import Foundation
@preconcurrency import HAKit
import Observation

/// Reads and writes Home Assistant `schedule` helpers. ``HassConnection`` is the app's implementation; the gallery
/// and tests use in-memory ones.
@MainActor
public protocol HassScheduleStoring: AnyObject {
    /// `schedule/list`.
    func listSchedules() async throws -> [HassSchedule]
    /// `schedule/update` with `message` (its `type` is ignored); returns the saved schedule.
    func updateSchedule(_ message: [String: JSONValue]) async throws -> HassSchedule
    /// Whether the signed-in user is an administrator (only they may edit helpers).
    func userIsAdmin() async throws -> Bool
}

/// The humidifier's Schedules tab (web `useHumidifierScheduleController`): loads the activities from the
/// `schedule` helper, saves edits back, and turns scheduling on or off through its `input_boolean`.
@MainActor
@Observable
public final class HumidifierScheduleController {
    /// Why the current helper contents could not be confirmed.
    public enum ReadFailure: Error, Equatable, Sendable {
        case missingHelper, refused, unconfirmedUpdate

        var message: String {
            switch self {
            case .missingHelper: "The humidifier schedule helper was not found."
            case .refused: "Could not load scheduled activities."
            case .unconfirmedUpdate: "Could not confirm the schedule change. Reload scheduled activities before editing."
            }
        }
    }

    struct ActivityVersion: Equatable, Sendable {
        let id: String
        let blocks: [Weekday: [HassScheduleBlock]]
    }

    enum EditFailure: Error {
        case unavailable, notAdministrator, busy, staleActivity, invalidActivity, unsupportedBlocks, overlap(Weekday), refused, unconfirmed

        var message: String {
            switch self {
            case .unavailable: "Reload scheduled activities before editing."
            case .notAdministrator: "Only a confirmed administrator can edit scheduled activities."
            case .busy: "Wait for the current schedule update to finish."
            case .staleActivity: "This activity changed. Reopen it before editing."
            case .invalidActivity: "Check the activity's fields before saving."
            case .unsupportedBlocks: "This schedule contains blocks the app cannot safely edit."
            case .overlap(let day): "This activity overlaps another activity on \(day.title)."
            case .refused: "Could not save scheduled activities."
            case .unconfirmed: ReadFailure.unconfirmedUpdate.message
            }
        }
    }

    public let config: HumidifierConfig
    public let commands: RoomDeviceCommands

    public private(set) var rules: [HumidifierScheduleRule] = []
    public private(set) var loading = true
    public private(set) var saving = false
    public private(set) var error: String?
    /// Read status is separate from edit errors and survives clearing their visible copy.
    public private(set) var readFailure: ReadFailure?
    /// Last-known role; pair with ``roleVerified`` before allowing edits.
    public private(set) var canEdit = true
    /// Whether the last role request succeeded.
    public private(set) var roleVerified = false
    private var schedule: HassSchedule?
    @ObservationIgnored private var reading = false

    @ObservationIgnored private let storage: any HassScheduleStoring

    /// Creates the controller and starts loading.
    public init(config: HumidifierConfig, store: EntityStore, caller: any HassServiceCalling, storage: any HassScheduleStoring,
                scheduler: any RevertScheduler = TaskRevertScheduler()) {
        self.config = config
        self.storage = storage
        commands = RoomDeviceCommands(store: store, caller: caller, rules: [config.scheduleEnabledEntityId: .confirmation],
                                      scheduler: scheduler)
    }

    // MARK: - State

    /// The helper was loaded, so activities can be added and saved.
    public var ready: Bool { schedule != nil }
    public var masterAvailable: Bool { !EntityState.isUnavailable(commands.entity(config.scheduleEnabledEntityId)?.state) }
    public var enabled: Bool { commands.displayed(config.scheduleEnabledEntityId) == "on" }
    public var scheduleActive: Bool { commands.entity(config.scheduleEntityId)?.state == "on" }
    public var vacationActive: Bool { commands.entity(config.vacationModeEntityId)?.state == "on" }
    public var activeRuleId: String? { commands.entity(config.scheduleEntityId)?.attributes["rule_id"]?.string }

    /// The rule running now, if any.
    public func isRunning(_ rule: HumidifierScheduleRule) -> Bool { scheduleActive && activeRuleId == rule.id }

    /// The scheduling switch's title.
    public var toggleTitle: String {
        if !masterAvailable { return "Scheduling Unavailable" }
        if vacationActive { return "Paused for Vacation" }
        return enabled ? "Scheduling On" : "Scheduling Paused"
    }

    /// The scheduling switch's subtitle.
    public var toggleSubtitle: String {
        if !masterAvailable { return "Home Assistant schedule control is unavailable" }
        if vacationActive { return "Vacation mode disables scheduled runs" }
        if scheduleActive { return "Activity running now" }
        if rules.isEmpty { return "Add an activity to enable scheduling" }
        return "\(rules.count) \(rules.count == 1 ? "activity" : "activities") configured"
    }

    /// Only a successfully loaded helper with activities can be toggled.
    public var toggleDisabled: Bool {
        loading || saving || !ready || readFailure != nil || !masterAvailable || rules.isEmpty || vacationActive
    }

    /// The rules the editor would save: `draft` replacing its original, or appended when new.
    public func rules(saving draft: HumidifierScheduleRule) -> [HumidifierScheduleRule] {
        rules.contains { $0.id == draft.id } ? rules.map { $0.id == draft.id ? draft : $0 } : rules + [draft]
    }

    /// The first overlap `draft` would cause.
    public func conflict(for draft: HumidifierScheduleRule) -> ScheduleConflict? {
        HumidifierSchedule.conflicts(in: rules(saving: draft)).first
    }

    // MARK: - Loading

    /// Loads the helper and the user's role. Safe to call again (pull to refresh).
    public func load() async {
        guard !reading, !saving else { return }
        reading = true
        loading = true
        roleVerified = false
        defer { reading = false }
        async let role: Void = refreshRole()
        do {
            try await refreshHelper()
            error = nil
        } catch {
            self.error = error.message
        }
        loading = false
        await role
    }

    private func refreshRole() async {
        do {
            canEdit = try await storage.userIsAdmin()
            roleVerified = true
        } catch {
            roleVerified = false
        }
    }

    private func refreshHelper() async throws(ReadFailure) {
        let fetched: [HassSchedule]
        do {
            fetched = try await storage.listSchedules()
        } catch {
            readFailure = .refused
            throw .refused
        }
        guard let found = fetched.first(where: { $0.id == config.scheduleId }) else {
            readFailure = .missingHelper
            throw .missingHelper
        }
        schedule = found
        rules = HumidifierSchedule.rules(from: found)
        readFailure = nil
    }

    // MARK: - Actions

    /// Turns scheduling on or off.
    public func toggleEnabled() {
        guard !toggleDisabled else { return }
        setEnabled(!enabled)
    }

    private func setEnabled(_ on: Bool) {
        commands.perform(ServiceCall("input_boolean", on ? "turn_on" : "turn_off", target: config.scheduleEnabledEntityId),
                         intents: [OptimisticIntent(config.scheduleEnabledEntityId, on ? "on" : "off", revertAfter: HumidifierController.revert)])
    }

    /// Saves `draft` (new or edited). Returns whether it saved.
    @discardableResult
    public func save(_ draft: HumidifierScheduleRule) async -> Bool {
        do {
            try await editActivity(activityVersion(draft.id), replacement: draft)
            return true
        } catch { return false } // editActivity retains the failure for the caller.
    }

    /// Deletes the rule with `id`. Returns whether it saved.
    @discardableResult
    public func delete(_ id: String) async -> Bool {
        do {
            try await editActivity(activityVersion(id), replacement: nil)
            return true
        } catch { return false }
    }

    /// Clears the error line (opening the editor).
    public func clearError() { error = nil }

    func activityVersion(_ id: String) -> ActivityVersion {
        ActivityVersion(id: id, blocks: schedule?.activityBlocks(id) ?? [:])
    }

    /// Checks the selected activity against a fresh helper and role before writing the merged week.
    func editActivity(_ expected: ActivityVersion, replacement: HumidifierScheduleRule?) async throws(EditFailure) {
        guard !saving, !reading else {
            error = EditFailure.busy.message
            throw .busy
        }
        saving = true
        error = nil
        defer { saving = false }
        do {
            try await commitActivity(expected, replacement: replacement)
            error = nil
        } catch {
            self.error = error.message
            throw error
        }
    }

    private func commitActivity(_ expected: ActivityVersion, replacement: HumidifierScheduleRule?) async throws(EditFailure) {
        guard ready, readFailure == nil else { throw .unavailable }
        guard roleVerified, canEdit else { throw .notAdministrator }
        var replacement = replacement
        if let value = replacement {
            guard value.id == expected.id, value.isValidForSave else { throw .invalidActivity }
            replacement?.label = value.label.trimmingCharacters(in: .whitespaces)
        } else if expected.blocks.isEmpty {
            throw .staleActivity
        }
        await refreshRole()
        guard roleVerified, canEdit else { throw .notAdministrator }
        do {
            try await refreshHelper()
        } catch { throw .unavailable }
        guard let schedule, activityVersion(expected.id) == expected else { throw .staleActivity }
        let blocks: [Weekday: [HassScheduleBlock]]
        do {
            blocks = try HumidifierSchedule.replacingActivity(in: schedule, id: expected.id, with: replacement)
        } catch {
            switch error {
            case .unsupported: throw .unsupportedBlocks
            case .overlap(let day): throw .overlap(day)
            }
        }

        // Home Assistant has no version precondition for this full-week write.
        let updated: HassSchedule
        do {
            updated = try await storage.updateSchedule(HumidifierSchedule.updateMessage(schedule, blocks: blocks))
        } catch {
            if error is CommandTimeout || error is HassConnection.UnexpectedSchedule || error is CancellationError {
                readFailure = .unconfirmedUpdate
                throw .unconfirmed
            }
            throw .refused
        }
        guard HumidifierSchedule.confirmsUpdate(updated, to: schedule, blocks: blocks) else {
            readFailure = .unconfirmedUpdate
            throw .unconfirmed
        }
        self.schedule = updated
        rules = HumidifierSchedule.rules(from: updated)
        if !schedule.hasBlocks, updated.hasBlocks, !enabled, !vacationActive, masterAvailable {
            setEnabled(true)
        } else if schedule.hasBlocks, !updated.hasBlocks, enabled, masterAvailable {
            setEnabled(false)
        }
    }

    /// Waits for scheduling-switch calls (tests).
    public func waitForCalls() async { await commands.waitForCalls() }
}

// MARK: - Home Assistant

extension HassConnection: HassScheduleStoring {
    /// A schedule response with an invalid shape or ambiguous identity.
    public struct UnexpectedSchedule: Error, Equatable {}

    private static let scheduleCommandTimeout: Duration = .seconds(10)

    public func listSchedules() async throws -> [HassSchedule] {
        let response = try await sendCommand("schedule/list", data: [:], timeout: Self.scheduleCommandTimeout)
        guard let items = JSONValue(haData: response).array else { throw UnexpectedSchedule() }
        var ids = Set<String>()
        return try items.map { item in
            guard let schedule = HassSchedule(json: item), ids.insert(schedule.id).inserted else { throw UnexpectedSchedule() }
            return schedule
        }
    }

    public func updateSchedule(_ message: [String: JSONValue]) async throws -> HassSchedule {
        var data = message
        data["type"] = nil
        let response = try await sendCommand("schedule/update", data: data.mapValues(\.foundationValue), timeout: Self.scheduleCommandTimeout)
        guard let schedule = HassSchedule(json: JSONValue(haData: response)) else {
            throw UnexpectedSchedule()
        }
        return schedule
    }

    public func userIsAdmin() async throws -> Bool {
        let response = try await sendCommand("auth/current_user", data: [:], timeout: Self.scheduleCommandTimeout)
        return try HAResponseCurrentUser(data: response).isAdmin
    }
}
