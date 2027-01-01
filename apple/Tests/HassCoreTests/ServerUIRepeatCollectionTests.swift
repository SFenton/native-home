import Foundation
import Testing
@testable import HassCore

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
    @Test func benchmarkScalesBelowThree() {
        var props = ServerUIRepeatCollection(layout: .list); props.key = ["id"]
        props.order = [.init(value: .item(path: ["n"]), kind: "number", direction: "ascending")]
        func time(_ count: Int) -> Double {
            let rows = (0..<count).map { JSONValue.object(["id": .string("\($0)"), "n": .number(Double(count - $0))]) }
            let start = Date()
            for _ in 0..<15 { _ = ServerUIRepeatCollectionEvaluator.evaluate(props, records: rows, environment: Reading(), limit: 500) }
            return Date().timeIntervalSince(start) / 15
        }
        _ = time(250); let small = time(250), large = time(500)
        #expect(large / small < 3)
        print("G12 repeat evaluator 500=\(large * 1000)ms 250=\(small * 1000)ms ratio=\(large / small)")
    }
    @Test func sharedEvaluationCorpus() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/evaluation")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("repeat-collection-") }.sorted()
        #expect(!files.isEmpty)
        for file in files {
            let json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: root.appendingPathComponent(file)))
            let raw = try #require(json["props"])
            var props = ServerUIRepeatCollection(layout: .list)
            props.key = raw["key"]?.array?.compactMap(\.string)
            var parser = ServerUIExpressionParser(evaluationOnly: true)
            if let sections = raw["sections"] {
                let rawBy = try #require(sections["by"])
                let parsed = parser.operand(rawBy, at: "")
                let by = try #require(parsed)
                let values = (sections["values"]?.array ?? []).compactMap { entry -> ServerUIRepeatCollection.Sections.Value? in
                    guard let key = entry["key"], let title = entry["title"]?.string else { return nil }; return .init(key: key, title: title)
                }
                props.sections = .init(by: by, order: sections["order"]?["type"]?.string ?? "first-seen", kind: sections["order"]?["kind"]?.string, direction: sections["order"]?["direction"]?.string, values: values, showEmpty: sections["showEmpty"]?.bool ?? false, label: nil, noneText: sections["noneText"]?.string, showCount: sections["showCount"]?.bool ?? false, header: false)
            }
            if let search = raw["search"] { props.search = .init(stateId: search["stateId"]?.string ?? "", placeholder: search["placeholder"]?.string ?? "") }
            let rows = try #require(json["rows"]?.array)
            let actual = ServerUIRepeatCollectionEvaluator.evaluate(props, records: rows, environment: Reading())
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
