import Foundation
import Observation

/// An editable activity. Extra data belongs to an unedited rule and is preserved on its next save.
public struct GenericScheduleRule: Equatable, Sendable {
    public var id: String
    public var label: String
    public var days: [Weekday]
    public var start: String
    public var end: String
    public var values: [String: JSONValue]
    public var extraData: [String: JSONValue]
    public init(id: String = UUID().uuidString, label: String = "", days: [Weekday] = [], start: String = "09:00", end: String = "10:00",
                values: [String: JSONValue] = [:], extraData: [String: JSONValue] = [:]) {
        self.id = id; self.label = label; self.days = days; self.start = start; self.end = end; self.values = values; self.extraData = extraData
    }
}

/// A generic schedule editor controller: no domain, device, or house-specific decisions.
@MainActor @Observable
public final class GenericScheduleController {
    public enum Failure: Error, Equatable { case unavailable, readOnly, unsupported, stale, conflict, invalid, notFound }
    public private(set) var rules: [GenericScheduleRule] = []
    public private(set) var isAdmin = false
    public private(set) var hasUnsupportedBlocks = false
    public private(set) var loading = false
    public private(set) var ready = false
    public private(set) var saving = false
    public private(set) var error: (any Error)?
    public var canEdit: Bool { isAdmin && ready && !hasUnsupportedBlocks }
    public let definition: ServerUIScheduleEditor
    private let store: any HassScheduleStoring
    private let caller: (any HassServiceCalling)?
    private let state: (String) -> String?
    private let activeRuleID: () -> String?
    private let now: () -> Date
    private var baseline: HassSchedule?
    private var generation = 0
    private static let metadata: Set<String> = ["rule_id", "label", "rule_days", "start_time", "end_time"]

    public init(definition: ServerUIScheduleEditor, store: any HassScheduleStoring, caller: (any HassServiceCalling)? = nil,
                state: @escaping (String) -> String? = { _ in nil }, now: @escaping () -> Date = Date.init,
                activeRuleID: @escaping () -> String? = { nil }) {
        self.definition = definition; self.store = store; self.caller = caller; self.state = state; self.now = now; self.activeRuleID = activeRuleID
    }
    public func load() async {
        generation += 1
        let ticket = generation
        loading = true; error = nil
        do {
            async let schedules = store.listSchedules()
            async let admin = store.userIsAdmin()
            let (items, permission) = try await (schedules, admin)
            guard ticket == generation else { return }
            isAdmin = permission
            if let found = items.first(where: { $0.id == definition.scheduleId }) {
                baseline = found; hasUnsupportedBlocks = found.hasUnsupportedBlocks; rules = Self.rules(in: found)
                for index in rules.indices {
                    for field in definition.fields where rules[index].values[field.key] == nil {
                        rules[index].values[field.key] = field.kind.defaultValue.json
                    }
                }
            } else {
                baseline = nil; hasUnsupportedBlocks = false; rules = []
            }
            ready = true
        } catch {
            guard ticket == generation else { return }
            self.error = error
        }
        loading = false
    }
    public func reload() async { await load() }
    public func newDraft() -> GenericScheduleRule {
        .init(label: definition.defaults.label, days: definition.defaults.days, start: definition.defaults.start, end: definition.defaults.end,
              values: Dictionary(uniqueKeysWithValues: definition.fields.map { ($0.key, $0.kind.defaultValue.json) }))
    }
    public func save(_ draft: GenericScheduleRule) async throws {
        guard isAdmin else { throw Failure.readOnly }
        guard !hasUnsupportedBlocks else { throw Failure.unsupported }
        guard isValid(draft) else { throw Failure.invalid }
        if conflict(for: draft) != nil { throw Failure.conflict }
        var draft = draft
        for field in definition.fields where !isFieldVisible(field, in: draft.values) {
            if let hidden = field.valueWhenHidden { draft.values[field.key] = hidden.json }
        }
        saving = true; defer { saving = false }
        let old = rules.count
        let next = try await updated { schedule in
            if let index = rules.firstIndex(where: { $0.id == draft.id }) {
                schedule = Self.remove(draft.id, from: schedule)
                rules[index] = draft
            } else {
                rules.append(draft)
            }
            Self.insert(draft, into: &schedule)
        }
        baseline = next
        if old == 0 && !rules.isEmpty { await toggle(true) }
    }
    public func delete(_ ruleID: String) async throws {
        guard isAdmin else { throw Failure.readOnly }
        guard !hasUnsupportedBlocks else { throw Failure.unsupported }
        guard rules.contains(where: { $0.id == ruleID }) else { throw Failure.notFound }
        let old = rules.count
        let next = try await updated { schedule in
            schedule = Self.remove(ruleID, from: schedule)
            rules.removeAll { $0.id == ruleID }
        }
        baseline = next
        if old > 0 && rules.isEmpty { await toggle(false) }
    }
    private func updated(_ edit: (inout HassSchedule) -> Void) async throws -> HassSchedule {
        let current = try await store.listSchedules().first { $0.id == definition.scheduleId }
        guard current == baseline else { throw Failure.stale }
        guard let current else { throw Failure.unavailable }
        guard !current.hasUnsupportedBlocks else { hasUnsupportedBlocks = true; throw Failure.unsupported }
        let previous = rules
        var next = current
        edit(&next)
        do { try await store.updateSchedule(next) }
        catch { rules = previous; throw error }
        return next
    }
    private func toggle(_ on: Bool) async {
        guard let entity = definition.enabledEntityId, let caller,
              !on || state(definition.vacationEntityId ?? "") != "on" else { return }
        let parts = entity.split(separator: ".", maxSplits: 1)
        guard parts.count == 2 else { return }
        try? await caller.callService(String(parts[0]), on ? "turn_on" : "turn_off", data: ["entity_id": entity])
    }
    public func conflict(for draft: GenericScheduleRule) -> GenericScheduleRule? {
        let times = Self.blocks(draft)
        for rule in rules where rule.id != draft.id {
            for (day, block) in Self.blocks(rule) {
                for (otherDay, other) in times where day == otherDay {
                    if (Self.minutes(block.from) ?? 0) < (Self.minutes(other.to) ?? 0) &&
                        (Self.minutes(other.from) ?? 0) < (Self.minutes(block.to) ?? 0) { return rule }
                }
            }
        }
        return nil
    }
    public func isValid(_ draft: GenericScheduleRule) -> Bool {
        guard !draft.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, draft.label.utf16.count <= 40,
              !draft.days.isEmpty, Set(draft.days).count == draft.days.count,
              Self.clock(draft.start) != nil, Self.clock(draft.end) != nil, draft.start != draft.end else { return false }
        for field in definition.fields where isFieldVisible(field, in: draft.values) {
            let value = draft.values[field.key]
            switch field.kind {
            case .choice(_, let options, _): guard let value, options.contains(where: { $0.value.json == value }) else { return false }
            case .number(_, let min, let max, _, _, _, _, _):
                guard let value = value?.number, value.isFinite, value >= min, value <= max else { return false }
            case .boolean: guard value?.bool != nil else { return false }
            case .text(_, let max, _): guard let value = value?.string, value.utf16.count <= (max ?? 200) else { return false }
            }
        }
        return true
    }
    public func isRunning(_ rule: GenericScheduleRule) -> Bool {
        let scheduleState = state(definition.scheduleEntityId)
        if scheduleState == "off" { return false }
        if scheduleState == "on", let active = activeRuleID(), !active.isEmpty { return active == rule.id }
        guard Self.clock(rule.start) != nil, Self.clock(rule.end) != nil else { return false }
        let date = now(), weekday = Calendar.current.component(.weekday, from: date)
        let day = Weekday.allCases[(weekday - 1) % 7]
        let minute = Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
        return Self.blocks(rule).contains { $0.day == day && (Self.minutes($0.block.from) ?? 0) <= minute &&
            minute < (Self.minutes($0.block.to) ?? 0) }
    }
    public func summaryText(for rule: GenericScheduleRule) -> String {
        let matching = definition.summary.filter { $0.when?.matches(rule.values) ?? true }
        let templates = matching.map { ruleTemplate in
            var text = ruleTemplate.template
            for field in definition.fields {
                let value = rule.values[field.key]
                let label: String
                if case .choice(_, let options, _) = field.kind, let value {
                    label = options.first(where: { $0.value.json == value })?.label ?? ""
                } else { label = Self.render(value) }
                text = text.replacingOccurrences(of: "{\(field.key):label}", with: label)
                text = text.replacingOccurrences(of: "{\(field.key)}", with: Self.render(value))
            }
            return text
        }
        return templates.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    public func daysSummary(for days: [Weekday]) -> String {
        if Set(days) == Set(Weekday.allCases) { return "Every day" }
        let ordered = Weekday.allCases.filter { days.contains($0) }
        if ordered == [.monday, .tuesday, .wednesday, .thursday, .friday] { return "Weekdays" }
        if ordered == [.sunday, .saturday] { return "Weekends" }
        return ordered.map(\.shortTitle).joined(separator: ", ")
    }
    public func timeRangeText(start: String, end: String) -> String {
        "\(Self.displayTime(start))–\(Self.displayTime(end))"
    }
    public func isFieldVisible(_ field: ServerUIScheduleEditor.Field, in values: [String: JSONValue]) -> Bool {
        field.visibleWhen?.matches(values) ?? true
    }
    private static func displayTime(_ value: String) -> String {
        guard let minutes = clock(value) else { return value }
        return "\(minutes / 60 % 12 == 0 ? 12 : minutes / 60 % 12):\(String(format: "%02d", minutes % 60)) \(minutes < 720 ? "AM" : "PM")"
    }
    private static func render(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        switch value {
        case .string(let value): return value
        case .number(let value): return value.rounded() == value ? String(Int(value)) : String(value)
        case .bool(let value): return value ? "true" : "false"
        default: return ""
        }
    }
    private static func clock(_ value: String) -> Int? {
        guard value.range(of: ServerUIScheduleEditor.timePattern, options: .regularExpression) != nil,
              value.count == 5 else { return nil }
        return minutes(value)
    }
    private static func minutes(_ value: String) -> Int? {
        let parts = value.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return hour * 60 + minute
    }
    private static func normalized(_ value: String) -> String { String(value.prefix(5)) }
    private static func blocks(_ rule: GenericScheduleRule) -> [(day: Weekday, block: HassScheduleBlock)] {
        rule.days.flatMap { day -> [(day: Weekday, block: HassScheduleBlock)] in
            if rule.end > rule.start { return [(day, .init(from: rule.start, to: rule.end))] }
            var values: [(Weekday, HassScheduleBlock)] = [(day, .init(from: rule.start, to: "24:00"))]
            if rule.end != "00:00" { values.append((day.next, .init(from: "00:00", to: rule.end))) }
            return values
        }
    }
    private static func rules(in schedule: HassSchedule) -> [GenericScheduleRule] {
        var found: [String: (rule: GenericScheduleRule, days: Set<Weekday>)] = [:]
        for day in Weekday.allCases {
            for block in schedule.days[day] ?? [] {
                let data = block.data
                let id = Self.ruleID(block)
                if let existing = found[id] {
                    if data["rule_days"] == nil, !existing.days.contains(day) {
                        var item = existing; item.rule.days.append(day); item.days.insert(day); found[id] = item
                    }
                    continue
                }
                let days: [Weekday]
                switch data["rule_days"] {
                case .string(let value):
                    days = value.split(separator: ",").compactMap { Weekday(rawValue: String($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
                case .array(let values):
                    days = values.compactMap { $0.string.flatMap(Weekday.init(rawValue:)) }
                default:
                    days = [day]
                }
                let values = data.filter { !metadata.contains($0.key) }
                let rule = GenericScheduleRule(id: id, label: data["label"]?.string ?? "", days: days,
                    start: normalized(data["start_time"]?.string ?? block.from), end: normalized(data["end_time"]?.string ?? block.to),
                    values: values, extraData: values)
                found[id] = (rule, [day])
            }
        }
        return found.values.map(\.rule).sorted { $0.start == $1.start ? $0.label < $1.label : $0.start < $1.start }
    }
    private static func insert(_ rule: GenericScheduleRule, into schedule: inout HassSchedule) {
        var data = rule.extraData.merging(rule.values) { _, new in new }
        data["rule_id"] = .string(rule.id); data["label"] = .string(rule.label)
        data["rule_days"] = .string(Weekday.allCases.filter { rule.days.contains($0) }.map(\.rawValue).joined(separator: ","))
        data["start_time"] = .string(rule.start); data["end_time"] = .string(rule.end)
        for (day, block) in blocks(rule) {
            var block = block; block.data = data
            schedule.days[day, default: []].append(block)
        }
    }
    private static func remove(_ id: String, from schedule: HassSchedule) -> HassSchedule {
        var schedule = schedule
        for day in Weekday.allCases { schedule.days[day] = schedule.days[day]?.filter { ruleID($0) != id } }
        return schedule
    }
    private static func ruleID(_ block: HassScheduleBlock) -> String {
        if let id = block.data["rule_id"]?.string { return id }
        let raw = block.data.filter { !metadata.contains($0.key) }
        return "legacy-" + ServerUICompositionJSON.canonical(.object(raw.merging([
            "label": block.data["label"] ?? .null, "start": .string(block.from), "end": .string(block.to)
        ]) { _, new in new }))
    }
}
