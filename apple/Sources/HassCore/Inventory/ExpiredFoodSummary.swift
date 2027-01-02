import Foundation

/// Expired food shown by the inventory collection.
public enum ExpiredFoodSummary {
    public static let foodTitle = "No Expired Food"
    public static let foodDescription = "Everything in the kitchen is still within date."
    public struct EmptyCopy: Equatable, Sendable { public var title: String; public var description: String }
    public static var noExpiredFood: EmptyCopy { .init(title: foodTitle, description: foodDescription) }
    public static func expiredFoodCount(_ state: EntityState?, now: Date = .now, calendar: Calendar = .current) -> Int? { guard let state, !state.isUnavailable else { return nil }; return expiredItems(state, now: now, calendar: calendar).count }
    public static func expiredFoodEmpty(count: Int?, vacationMode: Bool) -> EmptyCopy? { if vacationMode { return .init(title: count == 0 ? foodTitle : "Expired Food Hidden", description: "Enjoy vacation!") }; return count == 0 ? noExpiredFood : nil }
    // MARK: - Expired food

    /// One expired item from the sensor's `expired_list`.
    public struct ExpiredItem: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        /// The EverShelf location key (`frigo`), mapped through ``locationTitle``.
        public var location: String
        /// The item's expiry date, local calendar day.
        public var expiryDate: Date
        /// Whole days since it expired (1 or more).
        public var daysAgo: Int

        /// The place's name ("Fridge") for a location key, or the key tidied up.
        public var locationTitle: String {
            FoodConfig.spaces.first { $0.location == FoodConfig.normalizedLocation(location) }?.title
                ?? location.replacingOccurrences(of: "_", with: " ").capitalized
        }

        /// "Expired Yesterday", "Expired 6 Days Ago".
        public var expiredText: String {
            daysAgo == 1 ? "Expired Yesterday" : "Expired \(daysAgo) Days Ago"
        }
    }

    /// Items expired on the local calendar, most overdue first (web `countLocallyExpired`: EverShelf computes
    /// `days_remaining` in UTC, so from about 5 pm Pacific an item dated today already reads -1; the app classifies by
    /// the local day instead, in one place).
    public static func expiredItems(_ state: EntityState?, now: Date = .now, calendar: Calendar = .current) -> [ExpiredItem] {
        guard let list = state?.attributes["expired_list"]?.array else { return [] }
        let today = calendar.startOfDay(for: now)
        var items: [ExpiredItem] = []
        for (index, raw) in list.enumerated() {
            guard let text = raw["expiry_date"]?.string, let date = dateOnly(text, calendar: calendar),
                  let days = calendar.dateComponents([.day], from: date, to: today).day, days > 0 else { continue }
            let name = raw["name"]?.string ?? "Item"
            let id = raw["inventory_id"]?.finiteNumber.map { "\(Int($0))" } ?? "\(index)-\(name)"
            items.append(ExpiredItem(id: id, name: name, location: raw["location"]?.string ?? "", expiryDate: date, daysAgo: days))
        }
        return items.sorted { $0.daysAgo > $1.daysAgo }
    }

    /// `YYYY-MM-DD…` as a local calendar day (web `parseIsoDateOnly`).
    static func dateOnly(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard text.count >= 10, parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

}
