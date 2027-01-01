import Foundation

/// Canonical JSON schedule; unknown properties are preserved, and malformed documents never overwrite a source.
public struct ScheduleEntriesDocument: Equatable, Sendable {
    public var entries: [GenericScheduleRule]
    public var extra: [String: JSONValue]
    public init(entries: [GenericScheduleRule] = [], extra: [String: JSONValue] = [:]) { self.entries = entries; self.extra = extra }
    public static func decode(_ value: JSONValue) -> Self? {
        if value == .null { return .init() }
        var value = value
        if case .string(let text) = value {
            guard text.utf8.count <= 65_536, let data = text.data(using: .utf8), let decoded = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
            value = decoded
        }
        guard case .object(let object) = value, object["version"] == .number(1), case .array(let entries) = object["entries"] else { return nil }
        var rules: [GenericScheduleRule] = []
        var ids = Set<String>()
        for item in entries {
            guard case .object(let entry) = item, let id = entry["id"]?.string, case .array(let days) = entry["days"] else { return nil }
            guard ids.insert(id).inserted else { return nil }
            let weekdays = days.compactMap { $0.string.flatMap(Weekday.init(rawValue:)) }
            guard weekdays.count == days.count, Set(weekdays).count == weekdays.count else { return nil }
            for key in ["time", "start", "end"] where entry[key] != nil {
                guard let time = entry[key]?.string, HassSchedule.validTime(time) else { return nil }
            }
            if let label = entry["label"], label.string == nil { return nil }
            if let enabled = entry["enabled"], enabled.bool == nil { return nil }
            if let values = entry["values"], case .object = values {} else if entry["values"] != nil { return nil }
            let values: [String: JSONValue]
            if case .object(let object)? = entry["values"] { values = object } else { values = [:] }
            let extra = entry.filter { !["id", "label", "days", "time", "start", "end", "enabled", "values"].contains($0.key) }
            var rule = GenericScheduleRule(id: id, label: entry["label"]?.string ?? "", days: Weekday.ordered(weekdays),
                start: entry["start"]?.string ?? "", end: entry["end"]?.string ?? "", values: values, extraData: extra)
            if let time = entry["time"]?.string { rule.start = time }
            if let enabled = entry["enabled"] { rule.extraData["enabled"] = enabled }
            rules.append(rule)
        }
        return .init(entries: rules, extra: object.filter { !["version", "entries"].contains($0.key) })
    }
    public func json(mode: String, names: Bool, enabled: Bool) -> JSONValue {
        var output = extra; output["version"] = .number(1)
        let sorted = entries.sorted { a, b in
            let x = a.days.compactMap { Weekday.allCases.firstIndex(of: $0) }.min() ?? 7
            let y = b.days.compactMap { Weekday.allCases.firstIndex(of: $0) }.min() ?? 7
            if x != y { return x < y }; if a.start != b.start { return a.start < b.start }; return a.id < b.id
        }
        output["entries"] = .array(sorted.map { rule in
            var value = rule.extraData; value["id"] = .string(rule.id); value["days"] = .array(Weekday.ordered(rule.days).map { .string($0.rawValue) })
            if names { value["label"] = .string(rule.label) }
            if mode == "point" { value["time"] = .string(rule.start) }
            if mode == "range" { value["start"] = .string(rule.start); value["end"] = .string(rule.end) }
            if enabled { value["enabled"] = rule.extraData["enabled"] ?? .bool(true) }
            value["values"] = .object(rule.values); return .object(value)
        })
        return .object(output)
    }
}
