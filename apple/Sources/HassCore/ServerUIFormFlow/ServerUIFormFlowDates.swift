import Foundation

// MARK: - Calendar date helpers

/// Calendar-only date operations used by form-flow presets and `set today` actions.
public enum ServerUIFormFlowDates {
    /// The calendar date in `timeZone` at `now`.
    public static func clockToday(now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: now)
        return format(year: components.year!, month: components.month!, day: components.day!)
    }

    /// Adds whole calendar days to an ISO calendar date, or returns an empty string when it is invalid.
    public static func addDays(_ value: String, _ days: Int) -> String {
        guard let parsed = parse(value) else { return "" }
        let target = ServerUIDates.civil(fromDays: ServerUIDates.daysFromCivil(year: parsed.year, month: parsed.month, day: parsed.day) + days)
        guard ServerUIDates.isCalendarDate(year: target.year, month: target.month, day: target.day) else { return "" }
        return format(year: target.year, month: target.month, day: target.day)
    }

    /// Adds calendar months, clamping the day to the destination month's last day.
    public static func addCalendarMonths(_ value: String, _ months: Int) -> String {
        guard let parsed = parse(value) else { return "" }
        let zeroBased = parsed.year * 12 + parsed.month - 1 + months
        let year = floorDivided(zeroBased)
        guard (1...9999).contains(year) else { return "" }
        let month = zeroBased - year * 12 + 1
        let lastDay = monthLength(year: year, month: month)
        return format(year: year, month: month, day: min(parsed.day, lastDay))
    }

    // MARK: Helpers

    private static func parse(_ value: String) -> (year: Int, month: Int, day: Int)? {
        let bytes = Array(value.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
              let year = integer(bytes[0..<4]), let month = integer(bytes[5..<7]), let day = integer(bytes[8..<10]),
              ServerUIDates.isCalendarDate(year: year, month: month, day: day) else { return nil }
        return (year, month, day)
    }

    private static func integer(_ bytes: ArraySlice<UInt8>) -> Int? {
        guard bytes.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return bytes.reduce(0) { $0 * 10 + Int($1 - 48) }
    }

    private static func monthLength(year: Int, month: Int) -> Int {
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
    }

    private static func floorDivided(_ value: Int) -> Int {
        let quotient = value / 12
        return value >= 0 || value % 12 == 0 ? quotient : quotient - 1
    }

    private static func format(year: Int, month: Int, day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}
