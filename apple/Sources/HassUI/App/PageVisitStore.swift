import CryptoKit
import Foundation
import HassCore
import Observation

/// A scoped, observed page-recency store; galleries can retain an unscoped in-memory copy.
@MainActor
@Observable
public final class PageVisitStore {
    public private(set) var visits = PageVisits()
    @ObservationIgnored private var scope: String?
    @ObservationIgnored private let defaults: UserDefaults?
    public init(defaults: UserDefaults? = nil) { self.defaults = defaults }
    public func setScope(origin: String, userID: String) {
        let bytes = Data((origin + "\n" + userID).utf8)
        let key = Self.prefix + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard key != scope else { return }
        scope = key
        visits = defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(PageVisits.self, from: $0) } ?? PageVisits()
    }
    public func record(_ pageID: String, now: Date = Date()) { visits.record(pageID, now: now); save() }
    public func prune(_ ids: Set<String>) { let previous = visits; visits.prune(ids); if previous != visits { save() } }
    public func clear() { visits = PageVisits(); scope = nil }
    public static let prefix = "serverui.pageVisits.v1."
    public static func clearAll(_ defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) { defaults.removeObject(forKey: key) }
    }
    private func save() {
        guard let scope, let defaults, let data = try? JSONEncoder().encode(visits) else { return }
        defaults.set(data, forKey: scope)
    }
}
