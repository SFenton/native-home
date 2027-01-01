import Foundation

extension ServerUIOperand {
    static func nfc(_ text: String) -> String { text.precomposedStringWithCanonicalMapping }
    static let trimScalars: Set<UInt32> = Set(Array(0x09...0x0d) + [0x20, 0x85, 0xa0, 0x1680] + Array(0x2000...0x200a) + [0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff])
    static func trim(_ text: String) -> String {
        let chars = Array(text.unicodeScalars)
        var start = 0, end = chars.count
        while start < end, trimScalars.contains(chars[start].value) { start += 1 }
        while end > start, trimScalars.contains(chars[end - 1].value) { end -= 1 }
        return String(String.UnicodeScalarView(chars[start..<end]))
    }
    static func asciiCase(_ text: String, upper: Bool) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            let n = $0.value
            if upper, (97...122).contains(n) { return Unicode.Scalar(n - 32)! }
            if !upper, (65...90).contains(n) { return Unicode.Scalar(n + 32)! }
            return $0
        }))
    }
    static func textResult(_ value: String?) -> ServerUIReadResult {
        guard let value, value.unicodeScalars.count <= 10_000 else { return .unavailable }
        return .value(.string(value))
    }
    static func listResult(_ value: [JSONValue], _ environment: some ServerUIReading) -> ServerUIReadResult {
        value.count <= (environment.isFlow ? 1_000 : 256) ? .value(.array(value)) : .unavailable
    }
    static func integer(_ value: ServerUIReadResult) -> Int? {
        guard case .number(let n)? = value.json, n.isFinite, n.rounded() == n, n >= Double(Int.min), n < Double(Int.max) else { return nil }
        return Int(n)
    }
    static func textValue(_ value: ServerUIReadResult) -> String? { value.json?.string.map(nfc) }
    static func missing(_ value: ServerUIReadResult) -> ServerUIReadResult { value == .loading ? .loading : .unavailable }
    func evaluateText(_ environment: some ServerUIReading) -> ServerUIReadResult {
        guard case .text(let op, let subject, let args) = self else { return .unavailable }
        let raw = subject.evaluate(environment)
        guard let of = Self.textValue(raw) else { return Self.missing(raw) }
        func get(_ key: String) -> ServerUIReadResult { args[key]?.evaluate(environment) ?? .unavailable }
        switch op {
        case "trim": return Self.textResult(Self.trim(of))
        case "lower": return Self.textResult(Self.asciiCase(of, upper: false))
        case "upper": return Self.textResult(Self.asciiCase(of, upper: true))
        case "length": return .value(.number(Double(of.unicodeScalars.count)))
        case "contains", "starts-with", "replace":
            let search = get("search")
            guard let needle = Self.textValue(search) else { return Self.missing(search) }
            if op == "contains" { return .value(.bool(needle.isEmpty || of.range(of: needle) != nil)) }
            if op == "starts-with" { return .value(.bool(of.hasPrefix(needle))) }
            let with = get("with")
            guard let replacement = Self.textValue(with) else { return Self.missing(with) }
            return Self.textResult(needle.isEmpty ? of : of.replacingOccurrences(of: needle, with: replacement, options: .literal))
        case "split":
            let separator = get("separator")
            guard let needle = Self.textValue(separator) else { return Self.missing(separator) }
            if needle.isEmpty { return .unavailable }
            if of.isEmpty { return Self.listResult([], environment) }
            return Self.listResult(of.components(separatedBy: needle).map { .string($0) }, environment)
        case "slice":
            let from = get("start"), to = args["end"]?.evaluate(environment)
            guard let start = Self.integer(from) else { return Self.missing(from) }
            let end = to.flatMap(Self.integer)
            if let to, end == nil { return Self.missing(to) }
            let chars = Array(of.unicodeScalars)
            func index(_ n: Int) -> Int { min(chars.count, max(0, n < 0 ? chars.count + n : n)) }
            let a = index(start), b = end.map(index) ?? chars.count
            return Self.textResult(a >= b ? "" : String(String.UnicodeScalarView(chars[a..<b])))
        default: return .unavailable
        }
    }
}
