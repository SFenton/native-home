import Foundation

/// The per-viewer page recency, strictly increasing at whole-second resolution.
public struct PageVisits: Codable, Equatable, Sendable {
    public private(set) var visits: [String: String]
    public init(_ visits: [String: String] = [:]) { self.visits = visits }
    public mutating func record(_ pageId: String, now: Date) {
        let seconds = Int(now.timeIntervalSince1970.rounded(.down))
        let latest = visits.values.compactMap(Self.seconds).max()
        let next = latest.map { max(seconds, $0 + 1) } ?? seconds
        visits[pageId] = Self.iso(next)
        if visits.count > 256 {
            let ordered = visits.sorted { if $0.value == $1.value { return $0.key < $1.key }; return $0.value > $1.value }
            visits = Dictionary(uniqueKeysWithValues: ordered.prefix(256).map { ($0.key, $0.value) })
        }
    }
    public mutating func prune(_ valid: Set<String>) { visits = visits.filter { valid.contains($0.key) } }
    public static func seconds(_ text: String) -> Int? {
        guard let date = formatter.date(from: text) else { return nil }
        return Int(date.timeIntervalSince1970)
    }
    public static func iso(_ seconds: Int) -> String { formatter.string(from: Date(timeIntervalSince1970: TimeInterval(seconds))) }
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'.000Z'"
        return formatter
    }()
}
