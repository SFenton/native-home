import Foundation

public struct ServerUIFlowPaging: Equatable, Sendable {
    public enum Next: Equatable, Sendable { case ready, end, error }
    public var records: [JSONValue] = []
    public var cursor: JSONValue?
    public var next: Next = .end
    public var seen: Set<String> = []
    public var pages = 0

    public init() {}

    public mutating func merge(_ incoming: [JSONValue], response: JSONValue, paging: ServerUIFlow.Paging) -> Bool {
        let identity = paging.identity ?? ["id"]
        var keys = records.compactMap { Self.key($0, identity) }
        var positions = Dictionary(keys.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var held = records
        for record in incoming {
            guard let key = Self.key(record, identity) else { return false }
            if let index = positions[key] { held[index] = record }
            else { positions[key] = held.count; keys.append(key); held.append(record) }
        }
        records = Array(held.prefix(paging.maximumItems))
        pages += 1
        let candidate = ServerUIOperand.value(at: paging.nextCursor, in: response)
        let more = paging.hasMore.map { ServerUIOperand.value(at: $0, in: response) }
        let key = Self.cursorKey(candidate)
        if more == .bool(true), key == nil { next = .error; return true }
        if candidate == .null || candidate == .string("") || more == .bool(false) || pages >= paging.maxPages || records.count >= paging.maximumItems {
            cursor = nil; next = .end
        } else if let key, !seen.contains(key) {
            seen.insert(key); cursor = candidate; next = .ready
        } else { next = .error }
        return true
    }

    private static func key(_ value: JSONValue, _ path: [String]) -> String? {
        let found = ServerUIOperand.value(at: path, in: value)
        switch found {
        case .string(let text): return "s:" + text.precomposedStringWithCanonicalMapping
        case .number(let number) where number.isFinite: return ServerUIFlowText.scalarText(.number(number)).map { "n:" + $0 }
        case .bool(let bool): return "b:" + String(bool)
        default: return nil
        }
    }
    private static func cursorKey(_ value: JSONValue) -> String? {
        switch value {
        case .string(let text) where !text.isEmpty && text.unicodeScalars.count <= 2_000: return "s:" + text
        case .number(let number) where number.isFinite: return ServerUIFlowText.scalarText(.number(number)).map { "n:" + $0 }
        default: return nil
        }
    }
}
