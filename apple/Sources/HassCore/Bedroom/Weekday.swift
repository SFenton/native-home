import Foundation

/// A day of the week as Home Assistant names it.
public enum Weekday: String, CaseIterable, Hashable, Sendable, Codable {
    case sunday, monday, tuesday, wednesday, thursday, friday, saturday

    /// `Sun` … `Sat`.
    public var shortTitle: String { String(rawValue.prefix(3)).capitalized }
    /// `Sunday` … `Saturday`.
    public var title: String { rawValue.capitalized }

    /// The following day (Saturday → Sunday).
    public var next: Weekday {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}
