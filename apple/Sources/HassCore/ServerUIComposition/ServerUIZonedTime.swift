import Foundation

public enum ServerUIZonedTime {
    static let tokens = ["YYYY", "YY", "MMMM", "MMM", "MM", "M", "DD", "D", "dddd", "ddd", "HH", "H", "hh", "h", "mm", "m", "ss", "s", "A", "a"]
    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static func offset(_ zone: String, _ instant: Int) -> Int? {
        guard let timeZone = TimeZone(identifier: zone) else { return nil }
        return ServerUIDates.floorDivide(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(instant))), 60)
    }
    static func wallAt(_ instant: Int, _ zone: String) -> ServerUIWallTime? {
        guard let offset = offset(zone, instant) else { return nil }
        let total = instant + offset * 60, days = ServerUIDates.floorDivide(total, 86_400)
        return .init(days: days, seconds: total - days * 86_400)
    }
    static func resolve(_ wall: Int, _ zone: String, preferred: Int? = nil) -> Int? {
        guard let before = offset(zone, wall - 86_400), let after = offset(zone, wall + 86_400) else { return nil }
        let valid = Set([before, after]).filter { offset(zone, wall - $0 * 60) == $0 }
        if valid.isEmpty { return wall - before * 60 }
        if let preferred, valid.contains(preferred) { return wall - preferred * 60 }
        return valid.max().map { wall - $0 * 60 }
    }
    static func clockInstant(_ clock: ServerUIClock) -> Int? {
        guard let wall = ServerUIDates.time(of: clock) else { return nil }
        return wall.instant - clock.utcOffsetMinutes * 60
    }
    static func inZone(_ clock: ServerUIClock, _ zone: String) -> ServerUIClock? {
        guard let instant = clockInstant(clock), let wall = wallAt(instant, zone), let date = civilText(wall.days), let offset = offset(zone, instant) else { return nil }
        return .init(now: "\(date)T\(pad(wall.seconds / 3_600)):\(pad(wall.seconds / 60 % 60)):\(pad(wall.seconds % 60))", utcOffsetMinutes: offset, timeZone: zone)
    }
    struct Local { let wall: ServerUIWallTime; let offset: Int?; let dateOnly: Bool }
    static func localDate(_ text: String, clock: ServerUIClock) -> Local? {
        guard let raw = ServerUIDates.parse(text, utcOffsetMinutes: nil) else { return nil }
        let dateOnly = text.utf8.count == 10
        if let own = explicitOffset(text) {
            guard let wall = wallAt(raw.instant - own * 60, clock.timeZone) else { return nil }
            return .init(wall: wall, offset: own, dateOnly: false)
        }
        return .init(wall: raw, offset: nil, dateOnly: dateOnly)
    }
    static func explicitOffset(_ text: String) -> Int? {
        guard text.utf8.count > 10 else { return nil }
        if text.hasSuffix("Z") { return 0 }
        guard text.utf8.count >= 6 else { return nil }
        let suffix = Array(text.utf8.suffix(6))
        guard suffix[0] == 43 || suffix[0] == 45, suffix[3] == 58,
              suffix[1] >= 48, suffix[1] <= 57, suffix[2] >= 48, suffix[2] <= 57,
              suffix[4] >= 48, suffix[4] <= 57, suffix[5] >= 48, suffix[5] <= 57 else { return nil }
        return (suffix[0] == 45 ? -1 : 1) * ((Int(suffix[1] - 48) * 10 + Int(suffix[2] - 48)) * 60 + Int(suffix[4] - 48) * 10 + Int(suffix[5] - 48))
    }
    public static func resolved(_ text: String, clock: ServerUIClock) -> Int? {
        guard let local = localDate(text, clock: clock) else { return nil }
        if let own = local.offset, let raw = ServerUIDates.parse(text, utcOffsetMinutes: nil) { return raw.instant - own * 60 }
        return resolve(local.wall.instant, clock.timeZone)
    }
    static func civilText(_ days: Int) -> String? {
        let civil = ServerUIDates.civil(fromDays: days)
        guard ServerUIDates.isCalendarDate(year: civil.year, month: civil.month, day: civil.day) else { return nil }
        return "\(String(format: "%04d", civil.year))-\(pad(civil.month))-\(pad(civil.day))"
    }
    static func pad(_ n: Int, _ width: Int = 2) -> String { String(repeating: "0", count: max(0, width - String(n).count)) + String(n) }
    static func offsetText(_ minutes: Int) -> String { "\(minutes < 0 ? "-" : "+")\(pad(abs(minutes) / 60)):\(pad(abs(minutes) % 60))" }
    static func zonedText(_ wall: ServerUIWallTime, _ zone: String, preferred: Int? = nil) -> String? {
        guard civilText(wall.days) != nil, let instant = resolve(wall.instant, zone, preferred: preferred),
              let local = wallAt(instant, zone), let date = civilText(local.days), let offset = offset(zone, instant) else { return nil }
        return "\(date)T\(pad(local.seconds / 3_600)):\(pad(local.seconds / 60 % 60)):\(pad(local.seconds % 60))\(offsetText(offset))"
    }
    static func addDays(_ text: String, _ days: Int, _ clock: ServerUIClock) -> String? {
        guard (-36_600...36_600).contains(days), let local = localDate(text, clock: clock) else { return nil }
        let wall = ServerUIWallTime(days: local.wall.days + days, seconds: local.wall.seconds)
        return local.dateOnly ? civilText(wall.days) : zonedText(wall, clock.timeZone, preferred: local.offset)
    }
    public static func calendarDate(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(pad(parts.year ?? 1, 4))-\(pad(parts.month ?? 1))-\(pad(parts.day ?? 1))"
    }
    public static func addCalendarDays(_ text: String, _ days: Int) -> String {
        guard let wall = ServerUIDates.parse(text, utcOffsetMinutes: nil), text.utf8.count == 10,
              let result = civilText(wall.days + days) else { return "" }
        return result
    }
    public static func addCalendarMonths(_ text: String, _ months: Int) -> String {
        guard let wall = ServerUIDates.parse(text, utcOffsetMinutes: nil), text.utf8.count == 10 else { return "" }
        let date = ServerUIDates.civil(fromDays: wall.days), index = date.year * 12 + date.month - 1 + months
        let year = ServerUIDates.floorDivide(index, 12), month = index - year * 12 + 1
        guard (1...9999).contains(year) else { return "" }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let max = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
        return "\(pad(year, 4))-\(pad(month))-\(pad(min(date.day, max)))"
    }
    static func parseTime(_ text: String, _ on: String?, _ clock: ServerUIClock) -> String? {
        let trimmed = ServerUIOperand.trim(text)
        let pattern = "^(?:(\\d{1,2}):(\\d{2})(?::(\\d{2}))? ?([AaPp][Mm])|(\\d{1,2}):(\\d{2})(?::(\\d{2}))?)$"
        guard let match = trimmed.range(of: pattern, options: .regularExpression) else { return nil }
        let regex = try? NSRegularExpression(pattern: pattern)
        guard let parts = regex?.firstMatch(in: trimmed, range: NSRange(match, in: trimmed)) else { return nil }
        func part(_ i: Int) -> String? { guard let r = Range(parts.range(at: i), in: trimmed) else { return nil }; return String(trimmed[r]) }
        var hour = Int(part(1) ?? part(5) ?? "") ?? 0
        let minute = Int(part(2) ?? part(6) ?? "") ?? 0, second = Int(part(3) ?? part(7) ?? "0") ?? 0
        if let period = part(4) { guard (1...12).contains(hour) else { return nil }; hour = hour % 12 + (period.uppercased() == "PM" ? 12 : 0) }
        guard hour < 24, minute < 60, second < 60, let date = localDate(on ?? clock.now, clock: clock) else { return nil }
        return zonedText(.init(days: date.wall.days, seconds: hour * 3_600 + minute * 60 + second), clock.timeZone)
    }
    static func weekday(_ days: Int) -> Int { ((days + 3) % 7 + 7) % 7 + 1 }
    enum PatternToken { case literal(String), token(String) }
    static func patternTokens(_ pattern: String) -> [PatternToken]? {
        var result: [PatternToken] = [], chars = Array(pattern.unicodeScalars), index = 0
        while index < chars.count {
            let char = chars[index]
            if char == "'" {
                index += 1; var literal = ""
                while index < chars.count {
                    if chars[index].value < 32 { return nil }
                    if chars[index] == "'" {
                        if index + 1 < chars.count, chars[index + 1] == "'" { literal += "'"; index += 2; continue }
                        break
                    }
                    literal.unicodeScalars.append(chars[index]); index += 1
                }
                if index == chars.count { return nil }
                result.append(.literal(literal)); index += 1; continue
            }
            let remaining = String(String.UnicodeScalarView(chars[index...]))
            if let token = tokens.first(where: { remaining.hasPrefix($0) }) { result.append(.token(token)); index += token.count; continue }
            if " -/:.,()|·".unicodeScalars.contains(char) { result.append(.literal(String(char))); index += 1; continue }
            return nil
        }
        return result
    }
    static func formatPattern(_ pattern: String, _ text: String, _ clock: ServerUIClock) -> String? {
        guard let tokens = patternTokens(pattern), let found = localDate(text, clock: clock) else { return nil }
        let civil = ServerUIDates.civil(fromDays: found.wall.days), hour = found.wall.seconds / 3_600, minute = found.wall.seconds / 60 % 60, second = found.wall.seconds % 60
        guard (1...9999).contains(civil.year) else { return nil }
        let weekday = weekdays[((found.wall.days + 4) % 7 + 7) % 7]
        let values = ["YYYY": pad(civil.year, 4), "YY": pad(civil.year % 100), "MMMM": months[civil.month - 1], "MMM": String(months[civil.month - 1].prefix(3)), "MM": pad(civil.month), "M": String(civil.month), "DD": pad(civil.day), "D": String(civil.day), "dddd": weekday, "ddd": String(weekday.prefix(3)), "HH": pad(hour), "H": String(hour), "hh": pad(hour % 12 == 0 ? 12 : hour % 12), "h": String(hour % 12 == 0 ? 12 : hour % 12), "mm": pad(minute), "m": String(minute), "ss": pad(second), "s": String(second), "A": hour < 12 ? "AM" : "PM", "a": hour < 12 ? "am" : "pm"]
        return tokens.map { switch $0 { case .literal(let text): text; case .token(let token): values[token] ?? "" } }.joined()
    }
}
