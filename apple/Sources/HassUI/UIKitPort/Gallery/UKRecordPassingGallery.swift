#if os(iOS) && DEBUG
import HassCore

/// The isolated Demo Library: fixed records and a scripted page-two failure, with no Home Assistant calls.
@MainActor
final class UKRecordPassingGallery {
    private var failed = false
    private var query = ""

    func search(_ value: String) {
        if query != value { query = value; failed = false }
    }

    func call(_ domain: String, _ service: String, _ data: [String: JSONValue]) throws -> JSONValue? {
        guard (domain == "demo_library" && service == "list") || (domain == "demo" && service == "records") else { return nil }
        let modern = domain == "demo"
        func label(_ index: Int) -> String { modern && index >= 3 ? "\(index + 1)" : Self.letter(index) }
        let matching = (0..<45).filter { query.isEmpty || "\(modern ? "Demo Item" : "Record") \(label($0))".lowercased().contains(query.lowercased()) }
        let start = data["cursor"]?.number.map(Int.init) ?? data["cursor"]?.string.flatMap { Int($0.replacingOccurrences(of: "page-", with: "")) }.map { $0 * 20 } ?? 0
        if start == 20 && !failed && query.isEmpty {
            failed = true
            throw UKServerUIRendererError(code: .unavailableSource, pointer: "/preview/gallery")
        }
        let records = matching.dropFirst(start).prefix(20).map { index -> JSONValue in
            let letter = label(index)
            if modern {
                var item: [String: JSONValue] = ["id": .string(String(format: "item-%02d", index + 1)), "title": .string("Demo Item \(letter)"),
                                                  "entityId": .string("sensor.demo_item_\(letter.lowercased())")]
                if index != 3 { item["category"] = .string(["Alpha", "Beta", "Gamma"][index % 3]) }
                return .object(item)
            }
            return .object(["id": .string("record-\(index + 1)"), "title": .string("Record \(letter)"),
                            "entityId": .string("sensor.demo_record_\(letter.lowercased())"),
                            "detail": index == 2 ? .null : .string("Demo Library detail \(index + 1)")])
        }
        let next = start + records.count
        return .object(["records": .array(records), "next_cursor": next < matching.count ? .number(Double(next)) : .null,
                        "next": next < matching.count ? .string("page-\(next / 20)") : .null, "more": .bool(next < matching.count),
                        "has_more": .bool(next < matching.count)])
    }

    static func letter(_ index: Int) -> String { index < 26 ? String(UnicodeScalar(65 + index)!) : "A" + String(UnicodeScalar(65 + index - 26)!) }
    static func states() -> [EntityState] {
        (0..<45).map { index in
            let name = index < 3 ? letter(index) : "\(index + 1)"
            return EntityState(entityId: "sensor.demo_item_\(name.lowercased())", state: "Live \(name)")
        }
    }
    var clock: ServerUIClock { .init(now: "2026-11-02T09:30:00", utcOffsetMinutes: -480, timeZone: "America/Los_Angeles") }
}
#endif
