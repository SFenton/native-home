#if os(iOS) && DEBUG
import HassCore

/// The isolated Demo Library: fixed records and a scripted page-two failure, with no Home Assistant calls.
@MainActor
final class UKRecordPassingGallery {
    private var failed = false

    func call(_ domain: String, _ service: String, _ data: [String: JSONValue]) throws -> JSONValue? {
        guard domain == "demo_library", service == "list" else { return nil }
        let start = data["cursor"]?.number.map(Int.init) ?? 0
        if start == 20 && !failed {
            failed = true
            throw UKServerUIRendererError(code: .unavailableSource, pointer: "/preview/gallery")
        }
        let records = (start..<min(start + 20, 45)).map { index in
            JSONValue.object(["id": .string("record-\(index + 1)"), "title": .string("Record \(index + 1)"),
                              "detail": index == 2 ? .null : .string("Demo Library detail \(index + 1)")])
        }
        let next = start + records.count
        return .object(["records": .array(records), "next_cursor": next < 45 ? .number(Double(next)) : .null, "has_more": .bool(next < 45)])
    }

    var clock: ServerUIClock { .init(now: "2026-11-02T09:30:00", utcOffsetMinutes: -480, timeZone: "America/Los_Angeles") }
}
#endif
