import Foundation

/// The part of a Home Assistant schedule helper the native editor can safely read and update.
public struct HassScheduleBlock: Equatable, Sendable {
    public var from: String
    public var to: String
    public var data: [String: JSONValue]
    public var extra: [String: JSONValue]
    public init(from: String, to: String, data: [String: JSONValue] = [:], extra: [String: JSONValue] = [:]) {
        self.from = from; self.to = to; self.data = data; self.extra = extra
    }
    public var json: JSONValue {
        .object(extra.merging(["from": .string(from), "to": .string(to), "data": .object(data)]) { _, new in new })
    }
}

/// A schedule's raw, day-indexed blocks; unknown blocks are never overwritten.
public struct HassSchedule: Equatable, Sendable {
    public var id: String
    public var name: String?
    public var icon: String?
    public var days: [Weekday: [HassScheduleBlock]]
    public var extra: [String: JSONValue]
    public var hasUnsupportedBlocks: Bool
    public init(id: String, name: String? = nil, icon: String? = nil, days: [Weekday: [HassScheduleBlock]] = [:],
                extra: [String: JSONValue] = [:], hasUnsupportedBlocks: Bool = false) {
        self.id = id; self.name = name; self.icon = icon; self.days = days; self.extra = extra; self.hasUnsupportedBlocks = hasUnsupportedBlocks
    }
    public init?(json: JSONValue) {
        guard let id = (json["id"]?.string ?? json["schedule_id"]?.string), !id.isEmpty else { return nil }
        var days: [Weekday: [HassScheduleBlock]] = [:], unsupported = false
        var extra: [String: JSONValue] = [:]
        guard case .object(let object) = json else { return nil }
        for (key, value) in object where !["id", "schedule_id", "name", "icon", "entity_id"].contains(key) && Weekday(rawValue: key) == nil {
            extra[key] = value
        }
        for day in Weekday.allCases {
            guard let value = object[day.rawValue] else { continue }
            guard case .array(let blocks) = value else { unsupported = true; continue }
            days[day] = blocks.compactMap { block in
                guard case .object(let members) = block, let from = members["from"]?.string, let to = members["to"]?.string,
                      Self.validTime(from), Self.validTime(to) else { unsupported = true; return nil }
                let fields = Set(members.keys).subtracting(["from", "to", "data"])
                if !fields.isEmpty { unsupported = true }
                let data: [String: JSONValue]
                if let value = members["data"] {
                    guard case .object(let object) = value else { unsupported = true; return nil }
                    data = object
                } else { data = [:] }
                return HassScheduleBlock(from: from, to: to, data: data,
                    extra: members.filter { fields.contains($0.key) })
            }
        }
        self.init(id: id, name: object["name"]?.string, icon: object["icon"]?.string, days: days, extra: extra, hasUnsupportedBlocks: unsupported)
    }
    public static func validTime(_ value: String) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, parts[0].count == 2, parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...24).contains(hour), (0...59).contains(minute),
              hour < 24 || minute == 0, parts.count == 2 || (parts[2].count == 2 && Int(parts[2]).map { (0...59).contains($0) && (hour < 24 || $0 == 0) } == true) else { return false }
        return true
    }
    public var updateData: [String: any Sendable] {
        var data: [String: any Sendable] = ["schedule_id": id]
        if let name { data["name"] = name }
        if let icon { data["icon"] = icon }
        for (key, value) in extra { data[key] = value.foundationValue }
        for day in Weekday.allCases { data[day.rawValue] = (days[day] ?? []).map { $0.json.foundationValue } }
        return data
    }
}

@MainActor
public protocol HassScheduleStoring: AnyObject, Sendable {
    func listSchedules() async throws -> [HassSchedule]
    func updateSchedule(_ schedule: HassSchedule) async throws
    func userIsAdmin() async throws -> Bool
}

/// An isolated schedule store for the demo house and tests; it never contacts Home Assistant.
@MainActor
public final class InMemoryHassScheduleStore: HassScheduleStoring {
    public var schedules: [HassSchedule]
    public var isAdmin: Bool
    public private(set) var updates: [HassSchedule] = []
    public var listError: (any Error)?
    public var updateError: (any Error)?
    public var adminError: (any Error)?
    public init(schedules: [HassSchedule] = [], isAdmin: Bool = true) {
        self.schedules = schedules; self.isAdmin = isAdmin
    }
    public func listSchedules() async throws -> [HassSchedule] {
        if let listError { throw listError }; return schedules
    }
    public func updateSchedule(_ schedule: HassSchedule) async throws {
        if let updateError { throw updateError }
        updates.append(schedule)
        if let index = schedules.firstIndex(where: { $0.id == schedule.id }) { schedules[index] = schedule } else { schedules.append(schedule) }
    }
    public func userIsAdmin() async throws -> Bool {
        if let adminError { throw adminError }; return isAdmin
    }
}
