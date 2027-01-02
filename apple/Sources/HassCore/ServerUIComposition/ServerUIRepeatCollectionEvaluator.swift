import Foundation

public struct ServerUIRepeatEvaluation: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var row: JSONValue; public var key: String?; public var index: Int; public var baseIndex: Int
        public init(row: JSONValue, key: String?, index: Int, baseIndex: Int) { self.row = row; self.key = key; self.index = index; self.baseIndex = baseIndex }
    }
    public struct Section: Equatable, Sendable {
        public var key: JSONValue; public var title: String; public var index: Int; public var count: Int; public var rows: [Row]
        public var scope: ServerUISectionScope { .init(key: key, count: count, index: index) }
        public init(key: JSONValue, title: String, index: Int, count: Int, rows: [Row]) { self.key = key; self.title = title; self.index = index; self.count = count; self.rows = rows }
    }
    public var rows: [Row] = []; public var sections: [Section] = []
    public var matchedCount = 0; public var truncated = false; public var active = false; public var noMatch = false
    public var searchOrFilterActive = false
    public var sortActive = false
    public init(rows: [Row] = [], sections: [Section] = [], matchedCount: Int = 0, truncated: Bool = false, active: Bool = false, noMatch: Bool = false) {
        self.rows = rows; self.sections = sections; self.matchedCount = matchedCount; self.truncated = truncated; self.active = active; self.noMatch = noMatch
    }
}

public enum ServerUIRepeatCollectionEvaluator {
    public static func evaluate(_ props: ServerUIRepeatCollection, records: [JSONValue], environment: any ServerUIReading, limit: Int = 100,
                                local: [String: JSONValue] = [:], initial: [String: JSONValue] = [:], phase: String = "ready") -> ServerUIRepeatEvaluation {
        var unique: [ServerUIRepeatEvaluation.Row] = []
        var positions: [String: Int] = [:]
        for (index, row) in records.enumerated() {
            let key = props.key.flatMap { path in ServerUIRepeatCollection.rowKey(ServerUIOperand.value(at: path, in: row)) }
            if let key, let position = positions[key] { unique[position].row = row }
            else { if let key { positions[key] = unique.count }; unique.append(.init(row: row, key: key, index: index, baseIndex: index)) }
        }
        func scope(_ row: JSONValue, _ index: Int, _ section: ServerUISectionScope? = nil) -> any ServerUIReading {
            CollectionReading(base: environment, record: row, position: index, group: section, local: local)
        }
        var matched = unique.filter { props.where == nil || props.where?.evaluate(scope($0.row, $0.baseIndex)) == .yes }
        let selected = props.sort.flatMap { local[$0.stateId]?.string }
        let keys = props.sort?.orders.first(where: { $0.option == selected })?.keys ?? props.order
        let reverse = props.sort?.reverse.map { local[$0.stateId] == .bool(true) } ?? false
        if !keys.isEmpty {
            let keyed = matched.map { entry in (entry, keys.map { key in sortValue(key.value.evaluate(scope(entry.row, entry.baseIndex)).json ?? .null, kind: key.kind, clock: environment.clock) }) }
            matched = keyed.sorted { a, b in
                for index in keys.indices {
                    let x = a.1[index], y = b.1[index]
                    if x == nil || y == nil { if x == nil && y == nil { continue }; return x != nil }
                    let difference = compare(x!, y!)
                    if difference != 0 { return difference * ((keys[index].direction == "descending") != reverse ? -1 : 1) < 0 }
                }
                return a.0.baseIndex < b.0.baseIndex
            }.map(\.0)
        }
        let capped = Array(matched.prefix(limit))
        var rows = capped.enumerated().map { index, entry in ServerUIRepeatEvaluation.Row(row: entry.row, key: entry.key, index: index, baseIndex: entry.baseIndex) }
        let searchOrFilterActive = (props.search.map { local[$0.stateId]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false } ?? false)
            || props.filters.contains { (local[$0.stateId] ?? initial[$0.stateId]) != initial[$0.stateId] }
        let sortActive = props.sort.map { (local[$0.stateId] ?? initial[$0.stateId]) != initial[$0.stateId] || $0.reverse.map { (local[$0.stateId] ?? initial[$0.stateId]) != initial[$0.stateId] } == true } == true
        var result = ServerUIRepeatEvaluation(rows: rows, matchedCount: matched.count, truncated: matched.count > limit, active: searchOrFilterActive || sortActive,
                                               noMatch: rows.isEmpty && searchOrFilterActive && (phase == "ready" || phase == "stale"))
        result.searchOrFilterActive = searchOrFilterActive; result.sortActive = sortActive
        guard let groups = props.sections else { return result }
        var buckets: [String] = []; var values: [String: JSONValue] = [:]; var members: [String: [ServerUIRepeatEvaluation.Row]] = [:]
        func key(_ value: JSONValue) -> String { ServerUIRepeatCollection.rowKey(value) ?? "null" }
        func add(_ value: JSONValue) { let id = key(value); if values[id] == nil { buckets.append(id); values[id] = value; members[id] = [] } }
        if groups.order == "declared" { for item in groups.values { add(item.key) } }
        for row in rows {
            let raw = groups.by.evaluate(scope(row.row, row.index)).json ?? .null
            let value = ServerUIRepeatCollection.rowKey(raw) == nil ? .null : raw
            add(value); members[key(value), default: []].append(row)
        }
        if groups.showEmpty { for item in groups.values { add(item.key) } }
        var ordered = buckets.filter { !(members[$0] ?? []).isEmpty || groups.showEmpty }
        if groups.order == "key" {
            ordered.sort { a, b in
                let x = values[a] ?? .null, y = values[b] ?? .null
                if x == .null || y == .null { return x != .null && y == .null }
                let left = sortValue(x, kind: groups.kind ?? "text", clock: environment.clock), right = sortValue(y, kind: groups.kind ?? "text", clock: environment.clock)
                if left == nil || right == nil { return left != nil && right == nil }
                return compare(left!, right!) * (groups.direction == "descending" ? -1 : 1) < 0
            }
        }
        var index = 0
        result.sections = ordered.enumerated().map { position, id in
            let value = values[id] ?? .null, groupRows = members[id] ?? []
            let section = ServerUISectionScope(key: value, count: groupRows.count, index: position)
            let title = groups.label?.evaluate(scope(.null, position, section)).json?.string
                ?? groups.values.first(where: { key($0.key) == id })?.title ?? ServerUIFlowText.scalarText(value) ?? groups.noneText ?? "Other"
            let numbered = groupRows.map { row in
                let current = index; index += 1
                return ServerUIRepeatEvaluation.Row(row: row.row, key: row.key, index: current, baseIndex: row.baseIndex)
            }
            return .init(key: value, title: title, index: position, count: groupRows.count, rows: numbered)
        }
        result.rows = result.sections.flatMap(\.rows)
        return result
    }

    private enum Key { case text(String), number(Double) }
    private static func sortValue(_ value: JSONValue, kind: String, clock: ServerUIClock?) -> Key? {
        switch kind {
        case "text": return value.string.map { .text($0) }
        case "number": return value.number.flatMap { $0.isFinite ? .number($0) : nil }
        case "date":
            guard let text = value.string, let clock, let instant = ServerUIZonedTime.resolved(text, clock: clock) else { return nil }
            return .number(Double(instant))
        default: return nil
        }
    }
    private static func compare(_ a: Key, _ b: Key) -> Int {
        switch (a, b) {
        case (.text(let x), .text(let y)): return ServerUIFlowText.compare(x, y)
        case (.number(let x), .number(let y)): return x < y ? -1 : x > y ? 1 : 0
        default: return 0
        }
    }
    struct CollectionReading: ServerUIReading {
        let base: any ServerUIReading; let record: JSONValue; let position: Int; let group: ServerUISectionScope?; let local: [String: JSONValue]
        var viewer: ServerUIViewer? { base.viewer }
        var clock: ServerUIClock? { base.clock }
        var locale: Locale? { base.locale }
        var item: JSONValue? { record }
        var index: Int? { group == nil ? position : nil }
        var section: ServerUISectionScope? { group }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { base.read(sourceId: sourceId, path: path) }
        func read(sourceId: String, path: [String], key: String?) -> ServerUIReadResult { base.read(sourceId: sourceId, path: path, key: key) }
        func viewerPersonState() -> ServerUIReadResult { base.viewerPersonState() }
        func localState(_ stateId: String) -> JSONValue? { local[stateId] }
    }
}
