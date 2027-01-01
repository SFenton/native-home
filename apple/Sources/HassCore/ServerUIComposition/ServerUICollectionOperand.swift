import Foundation

extension ServerUIOperand {
    func evaluateCollection(_ environment: some ServerUIReading) -> ServerUIReadResult {
        guard case .collection(let op, let args, let condition, let path, let lists) = self else { return .unavailable }
        func get(_ key: String) -> ServerUIReadResult { args[key]?.evaluate(environment) ?? .unavailable }
        if op == "concat" {
            let parts = (lists ?? []).map { $0.evaluate(environment) }
            if let blocked = ServerUIReadResult.combine(parts) { return blocked }
            guard parts.allSatisfy({ $0.json?.array != nil }) else { return .unavailable }
            return Self.listResult(parts.flatMap { $0.json?.array ?? [] }, environment)
        }
        let found = get("of")
        guard case .array(let items)? = found.json else { return Self.missing(found) }
        guard items.count <= (environment.isFlow ? 1_000 : 256) else { return .unavailable }
        if op == "join" {
            let found = get("separator")
            guard let separator = Self.textValue(found) else { return Self.missing(found) }
            var parts: [String] = []
            for item in items {
                if item == .null { continue }
                guard let part = Self.scalarText(item) else { return .unavailable }
                parts.append(part)
            }
            return Self.textResult(parts.joined(separator: separator))
        }
        if op == "toggle-member" {
            let found = get("value")
            guard let value = found.json, Self.scalarText(value) != nil else { return Self.missing(found) }
            let exists = items.contains { Self.sameScalar($0, value) }
            return Self.listResult(exists ? items.filter { !Self.sameScalar($0, value) } : items + [value], environment)
        }
        if op == "at" {
            let found = get("index")
            guard let index = Self.integer(found) else { return Self.missing(found) }
            let at = index < 0 ? items.count + index : index
            guard (0..<items.count).contains(at) else { return .unavailable }
            return .value(Self.value(at: path ?? [], in: items[at]))
        }
        var output: [JSONValue] = [], waiting = false
        for (index, item) in items.enumerated() {
            guard environment.collectionVisit() else { return .unavailable }
            let scoped = environment.scoped(item: item, index: index)
            if op == "map" || op == "flat-map" {
                let next = args["select"]?.evaluate(scoped) ?? .unavailable
                if next == .loading { return .loading }
                guard let value = next.json else {
                    if !environment.isFlow { return .unavailable }
                    output.append(.null); continue
                }
                if op == "flat-map" { output += value.array ?? [] } else { output.append(value) }
            } else {
                let answer = condition?.evaluate(scoped) ?? .no
                if answer == .yes, op == "some" { return .value(.bool(true)) }
                if answer == .no, op == "every" { return .value(.bool(false)) }
                if answer == .yes, op == "find" { return .value(Self.value(at: path ?? [], in: item)) }
                if answer == .yes, op == "filter" { output.append(item) }
                if answer == .unknown {
                    if environment.isFlow { if op == "every" { return .value(.bool(false)) } }
                    else if op == "every" { return .value(.bool(false)) }
                    else { waiting = true }
                }
            }
        }
        if op == "map" || op == "flat-map" || op == "filter" { return waiting && op == "filter" ? .loading : Self.listResult(output, environment) }
        if op == "find" { return waiting ? .loading : .unavailable }
        if op == "some" { return waiting ? .loading : .value(.bool(false)) }
        return waiting ? .loading : .value(.bool(true))
    }
}
