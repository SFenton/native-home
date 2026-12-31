import Foundation

// MARK: - Value-only status projection

/// Native domain formatting over injected entity reads. Missing members never imply all-clear.
public enum ServerUIHomeStatus {
    /// The authored value.
    public struct Value: Equatable, Sendable {
        public let state: String
        public let text: String
        public let spoken: String
        public let active: Bool
        public let unavailable: Bool
        /// How many members are active (lit); `nil` when that cannot be said (loading, redacted, every member
        /// missing, or a projection with no notion of active). Read as `count` (`sh.home-status-counts@1`).
        public var count: Int?
        /// How many members the status names. Read as `total`.
        public var total = 0
        /// How many members are unavailable or missing. Read as `unavailableCount`.
        public var unavailableCount = 0
    }

    /// Projects the authored status onto the current entity values, with the counts of its members.
    ///
    /// `words` are the room overview tile's own (`sh.state-words@1`); where both it and the source's labels hold a word, the tile's wins.
    public static func project(_ configuration: ServerUICompositionDocument.HomeStatus, pending: Bool = false,
                               redacted: Bool = false, words: ServerUIStateWords? = nil, read: @escaping (String) -> EntityState?) -> Value {
        var value = projectState(configuration, pending: pending, redacted: redacted, words: words, read: read)
        let entities = configuration.entityIds.map(read)
        value.total = entities.count
        value.unavailableCount = entities.count { $0?.isUnavailable ?? true }
        guard !["loading", "hidden", "unavailable"].contains(value.state) else { return value }
        if configuration.projection == .lights { value.count = entities.compactMap { $0 }.count { RoomFormat.isActive($0) } }
        return value
    }

    private static func projectState(_ configuration: ServerUICompositionDocument.HomeStatus, pending: Bool,
                                     redacted: Bool, words: ServerUIStateWords?, read: @escaping (String) -> EntityState?) -> Value {
        let c = configuration
        let unavailableWord = words?.unavailable ?? c.labels.unavailable
        func value(_ state: String, _ text: String, active: Bool = false, unavailable: Bool = false,
                   spoken: String? = nil) -> Value {
            Value(state: state, text: text, spoken: spoken ?? text, active: active, unavailable: unavailable)
        }
        if redacted { return value("hidden", c.labels.hidden) }
        if pending { return value("loading", c.labels.loading) }
        if c.entityIds.isEmpty { return value("empty", c.labels.empty) }
        let entities = c.entityIds.map(read)
        let missing = entities.count { $0?.isUnavailable ?? true }
        guard missing < entities.count else { return value("unavailable", unavailableWord, unavailable: true) }
        if c.projection == .entity {
            guard let entity = entities.first ?? nil else { return value("unavailable", unavailableWord, unavailable: true) }
            return value(entity.state, entity.state)
        }
        // Lights that cannot be read cannot vouch for a dark house.
        let group = RoomGroup("", entityId: c.rangeEntityId, c.entityIds.map { RoomGroupItem("", $0) })
        let safeRead: RoomOverview.Read = { id in
            guard let entity = read(id), !entity.isUnavailable else { return nil }
            return entity
        }
        let count = RoomOverview.lightActiveCount(group, read: safeRead)
        let active = c.format == .summary ? count > 0 : RoomOverview.isActive(group, read: safeRead)
        if missing > 0, !active { return value("unavailable", unavailableWord, unavailable: true) }
        let text = switch c.format {
        case .item: RoomFormat.compact(entities.first ?? nil)
        case .room, .detail: RoomOverview.lightSubtitle(group, read: safeRead, words: words)
        case .summary: active ? "\(count)\(c.labels.countSuffix)" : c.labels.idle
        }
        return value(active ? "active" : "idle", text, active: active, spoken: missing > 0 ? "\(text), \(missing) \(unavailableWord)" : text)
    }
}
