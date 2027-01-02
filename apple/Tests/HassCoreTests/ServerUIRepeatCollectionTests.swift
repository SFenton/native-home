import Foundation
import Testing
@testable import HassCore
#if canImport(Darwin)
import Darwin
#endif

struct ServerUIRepeatCollectionTests {
    private struct Reading: ServerUIReading {
        var viewer: ServerUIViewer? { nil }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
    }
    @Test func deduplicatesNFCAndKeepsLatestValueAtFirstPosition() {
        var props = ServerUIRepeatCollection(layout: .list); props.key = ["id"]
        let records: [JSONValue] = [.object(["id": .string("e\u{301}"), "n": .number(1)]), .object(["id": .string("b")]), .object(["id": .string("é"), "n": .number(2)])]
        let result = ServerUIRepeatCollectionEvaluator.evaluate(props, records: records, environment: Reading())
        #expect(result.rows.count == 2)
        #expect(result.rows[0].row["n"] == .number(2))
        #expect(result.rows[1].row["id"] == .string("b"))
    }
    @Test func capsAndSortsStablyWithMissingLast() {
        var props = ServerUIRepeatCollection(layout: .list); props.key = ["id"]
        props.order = [.init(value: .item(path: ["n"]), kind: "number", direction: "descending")]
        let records: [JSONValue] = [.object(["id": .string("a")]), .object(["id": .string("b"), "n": .number(2)]), .object(["id": .string("c"), "n": .number(3)])]
        let result = ServerUIRepeatCollectionEvaluator.evaluate(props, records: records, environment: Reading(), limit: 2)
        #expect(result.rows.map { $0.row["id"]?.string } == ["c", "b"])
        #expect(result.truncated)
    }
    @Test @MainActor func benchmarkScalesBelowThree() {
        var props = ServerUIRepeatCollection(layout: .list); props.key = ["id"]
        props.where = .exists(.item(path: ["n"]))
        props.order = [.init(value: .item(path: ["n"]), kind: "number", direction: "ascending"), .init(value: .item(path: ["title"]), kind: "text", direction: "descending")]
        props.sections = .init(by: .item(path: ["group"]), order: "key", kind: "number", direction: "ascending", values: [], showEmpty: false, label: nil, noneText: nil, showCount: false, header: false)
        func time(_ count: Int) -> Double {
            let rows = (0..<count).map { JSONValue.object(["id": .string("\($0)"), "n": .number(Double(count - $0)), "title": .string("Item \($0)"), "group": .number(Double($0 % 20))]) }
            let store = GenericOptimisticStore()
            for index in 0..<10 {
                store.commit(.init(target: .pipeline("flow", "id", .string("\(index)")), owner: .init("site\(index)", "control\(index)", index + 1), value: .object(["patched": .bool(true)]), op: "patch"), live: nil)
            }
            func now() -> Double {
                #if canImport(Darwin)
                return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000_000
                #else
                return Date().timeIntervalSince1970
                #endif
            }
            let start = now()
            for _ in 0..<15 { _ = ServerUIRepeatCollectionEvaluator.evaluate(props, records: store.project("flow", rows), environment: Reading(), limit: 500) }
            return (now() - start) / 15
        }
        _ = time(250); _ = time(500)
        let samples = (0..<5).map { _ in (time(250), time(500)) }
        let small = samples.map(\.0).sorted()[2], large = samples.map(\.1).sorted()[2]
        #expect(large / small < 3)
        print("G12 repeat evaluator 500=\(large * 1000)ms 250=\(small * 1000)ms ratio=\(large / small)")
    }
    @Test func sharedEvaluationCorpus() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/evaluation")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("repeat-collection-") }.sorted()
        #expect(!files.isEmpty)
        for file in files {
            let json = try JSONDecoder().decode(JSONValue.self, from: ServerUIContractCorpusTests.data( root.appendingPathComponent(file)))
            let raw = try #require(json["props"])
            var props = ServerUIRepeatCollection(layout: .list)
            props.key = raw["key"]?.array?.compactMap(\.string)
            var parser = ServerUIExpressionParser(evaluationOnly: true)
            if let rawWhere = raw["where"] { props.where = parser.predicate(rawWhere, at: "") }
            if let order = raw["order"]?.array {
                props.order = order.compactMap { entry in
                    guard let raw = entry["value"], let value = parser.operand(raw, at: ""), let kind = entry["kind"]?.string, let direction = entry["direction"]?.string else { return nil }
                    return .init(value: value, kind: kind, direction: direction)
                }
            }
            if let sections = raw["sections"] {
                let rawBy = try #require(sections["by"])
                let parsed = parser.operand(rawBy, at: "")
                let by = try #require(parsed)
                let values = (sections["values"]?.array ?? []).compactMap { entry -> ServerUIRepeatCollection.Sections.Value? in
                    guard let key = entry["key"], let title = entry["title"]?.string else { return nil }; return .init(key: key, title: title)
                }
                let label = sections["label"].flatMap { parser.operand($0, at: "") }
                props.sections = .init(by: by, order: sections["order"]?["type"]?.string ?? "first-seen", kind: sections["order"]?["kind"]?.string, direction: sections["order"]?["direction"]?.string, values: values, showEmpty: sections["showEmpty"]?.bool ?? false, label: label, noneText: sections["noneText"]?.string, showCount: sections["showCount"]?.bool ?? false, header: false)
            }
            if let search = raw["search"] { props.search = .init(stateId: search["stateId"]?.string ?? "", placeholder: search["placeholder"]?.string ?? "") }
            props.filters = (raw["filters"]?.array ?? []).compactMap { entry in guard let id = entry["stateId"]?.string, let label = entry["label"]?.string else { return nil }; return .init(stateId: id, label: label) }
            if let sort = raw["sort"] { props.sort = .init(stateId: sort["stateId"]?.string ?? "", label: sort["label"]?.string ?? "", orders: [], reverse: sort["reverse"].flatMap { guard let id = $0["stateId"]?.string, let label = $0["label"]?.string else { return nil }; return .init(stateId: id, label: label) }) }
            let rows = try #require(json["rows"]?.array)
            let state = (json["stateValues"]?.objectValue ?? [:]).reduce(into: [String: JSONValue]()) { result, item in
                result[item.key] = item.value
                if item.key == "search", item.value.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != true { result["w08-search"] = item.value }
            }
            var initial: [String: JSONValue] = [:]
            if let search = props.search { initial[search.stateId] = .string("") }
            for filter in props.filters { initial[filter.stateId] = .bool(false) }
            initial["w08-search"] = .string(""); initial["w08-filter"] = .bool(false)
            let actual = ServerUIRepeatCollectionEvaluator.evaluate(props, records: rows, environment: Reading(), limit: raw["limit"]?.number.map(Int.init) ?? 100, local: state, initial: initial)
            func row(_ value: ServerUIRepeatEvaluation.Row) -> JSONValue { .object(["row": value.row, "key": value.key.map(JSONValue.string) ?? .null, "index": .number(Double(value.index)), "baseIndex": .number(Double(value.baseIndex))]) }
            let sections = actual.sections.map { section in JSONValue.object(["key": section.key, "title": .string(section.title), "index": .number(Double(section.index)), "count": .number(Double(section.count)), "rows": .array(section.rows.map(row))]) }
            let expected = try #require(json["expected"])
            #expect(.array(actual.rows.map(row)) == expected["rows"], "\(file)")
            #expect(.array(sections) == expected["sections"], "\(file)")
            #expect(.number(Double(actual.matchedCount)) == expected["matchedCount"], "\(file)")
            #expect(.bool(actual.truncated) == expected["truncated"], "\(file)")
            #expect(.bool(actual.active) == expected["active"], "\(file)")
            #expect(.bool(actual.noMatch) == expected["noMatch"], "\(file)")
        }
    }
}
