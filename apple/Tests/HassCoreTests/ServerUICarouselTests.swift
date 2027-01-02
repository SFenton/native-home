import Foundation
import Testing
@testable import HassCore

struct ServerUICarouselTests {
    private struct Vector: Decodable {
        struct Sizing: Decodable {
            let type: String
            let compact: Int?
            let regular: Int?
            let minimum: Int?
            let scaleByTextSize: [Double]?
            let minItemWidth: Int?
            let maxItemWidth: Int?
        }
        struct Presentation: Decodable {
            let sizing: Sizing
            let snap: String
            let peek: Int?
            let rows: Int?
            let regularRows: Int?
            let buttons: String?
            let buttonPlacement: String?
            var value: ServerUICarouselPresentation {
                let sizing: ServerUICarouselPresentation.Sizing
                switch self.sizing.type {
                case "page": sizing = .page
                case "count": sizing = .count(compact: self.sizing.compact!, regular: self.sizing.regular!, minimum: self.sizing.minimum, scaleByTextSize: self.sizing.scaleByTextSize)
                default: sizing = .width(minItemWidth: self.sizing.minItemWidth!, maxItemWidth: self.sizing.maxItemWidth!)
                }
                return .init(sizing: sizing, rows: rows, regularRows: regularRows, snap: .init(rawValue: snap)!, peek: peek ?? 0,
                             buttons: buttons.flatMap(ServerUICarouselPresentation.Buttons.init(rawValue:)) ?? .never,
                             buttonPlacement: buttonPlacement.flatMap(ServerUICarouselPresentation.ButtonPlacement.init(rawValue:)) ?? .footer)
            }
        }
        struct Expected: Decodable {
            let edgeInset: Double; let viewport: Double; let columns: Int; let rows: Int; let perPage: Int; let pageCount: Int
            let itemWidth: Double; let pageWidth: Double; let stride: Double; let reserve: Double; let trailingPad: Double; let contentWidth: Double
            let maxOffset: Double; let pageStops: [Double]; let snapStops: [Double]
        }
        let name: String; let width: Double; let gap: Double; let itemCount: Int; let regular: Bool; let textStep: Int?
        let presentation: Presentation; let expected: Expected; let currentAtMax: Int
    }
    private struct Corpus: Decodable { let cases: [Vector] }

    @Test func sharedGeometryVectors() throws {
        let root = ServerUIContractCorpusTests.directory.appendingPathComponent("carousel-layout.json")
        let corpus = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: root))
        #expect(corpus.cases.count >= 16)
        for vector in corpus.cases {
            let value = ServerUICarouselLayout(width: vector.width, gap: vector.gap, itemCount: vector.itemCount,
                isRegular: vector.regular, textStep: vector.textStep ?? 0, presentation: vector.presentation.value)
            let e = vector.expected
            #expect(value.edgeInset == e.edgeInset, "\(vector.name) edge")
            #expect(value.viewport == e.viewport, "\(vector.name) viewport")
            #expect(value.columns == e.columns, "\(vector.name) columns")
            #expect(value.activeRows == e.rows, "\(vector.name) rows")
            #expect(value.perPage == e.perPage, "\(vector.name) perPage")
            #expect(value.pageCount == e.pageCount, "\(vector.name) pageCount")
            #expect(abs(value.itemWidth - e.itemWidth) < 0.00001, "\(vector.name) itemWidth")
            #expect(abs(value.pageWidth - e.pageWidth) < 0.00001, "\(vector.name) pageWidth")
            #expect(abs(value.stride - e.stride) < 0.00001, "\(vector.name) stride")
            #expect(abs(value.reserve - e.reserve) < 0.00001, "\(vector.name) reserve")
            #expect(abs(value.trailingPad - e.trailingPad) < 0.00001, "\(vector.name) trailingPad")
            #expect(abs(value.contentWidth - e.contentWidth) < 0.00001, "\(vector.name) contentWidth")
            #expect(abs(value.maxOffset - e.maxOffset) < 0.00001, "\(vector.name) maxOffset")
            #expect(value.pageStops.count == e.pageStops.count && zip(value.pageStops, e.pageStops).allSatisfy { abs($0 - $1) < 0.00001 }, "\(vector.name) pageStops")
            #expect(value.snapStops.count == e.snapStops.count && zip(value.snapStops, e.snapStops).allSatisfy { abs($0 - $1) < 0.00001 }, "\(vector.name) snapStops")
            #expect(value.currentPage(offset: value.maxOffset) == vector.currentAtMax, "\(vector.name) currentAtMax")
        }
    }

    @Test func staticAndRepeatRulesMatchPointers() throws {
        let base = #"{"id":"c","type":"carousel","props":{"sizing":{"type":"page"},"snap":"page","spacing":{"type":"token","name":"s"}},"children":[{"id":"t","type":"text","props":{}}]}"#
        func check(_ node: String, _ code: ServerUICompositionError.Code, _ suffix: String) throws {
            let json = #"{"document":{"pages":[{"components":[\#(node)]}]}}"#
            let issues = ServerUICarouselCheck.issues(in: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
            #expect(issues.contains(.init(code, "/document/pages/0/components/0\(suffix)")))
        }
        let repeating = #"{"id":"r","type":"repeat","props":{"axis":"horizontal"},"children":[{"id":"c","type":"carousel"}]}"#
        try check(repeating, .invalidCombination, "/children/0/type")
        let nested = base.replacingOccurrences(of: #""type":"text""#, with: #""type":"status-rail""#)
        try check(nested, .invalidCombination, "/children/0/type")
        let child = #"{"id":"t","type":"text","props":{}}"#
        let parent = base.replacingOccurrences(of: child, with: #"{"id":"r","type":"repeat","props":{"axis":"horizontal"}}"#)
        try check(parent, .invalidCombination, "/children/0/type")
        let inner = base.replacingOccurrences(of: child, with: #"{"id":"n","type":"carousel","props":{},"children":[]}"#)
        try check(inner, .invalidCombination, "/children/0/type")
        let ref = base.replacingOccurrences(of: child, with: #"{"id":"r","type":"component-ref","componentId":"entry"}"#)
        let library = #"{"document":{"pages":[{"components":[\#(ref)]}],"componentLibrary":[{"id":"entry","node":{"id":"x","type":"stack","children":[{"id":"n","type":"carousel"}]}}]}}"#
        let referenceIssues = ServerUICarouselCheck.issues(in: try JSONDecoder().decode(JSONValue.self, from: Data(library.utf8)))
        #expect(referenceIssues.contains(.init(.invalidCombination, "/document/pages/0/components/0/children/0/componentId")))
    }

    @Test func compilerRefusesInvalidCarouselFields() throws {
        let root = ServerUIContractCorpusTests.directory.appendingPathComponent("accept/grammar-visible-when-in-carousel.json")
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: root))
        func changed(_ path: [String], to value: JSONValue) -> JSONValue {
            var root = raw
            func set(_ at: JSONValue, _ path: ArraySlice<String>) -> JSONValue {
                guard let key = path.first else { return value }
                if let index = Int(key), case .array(var list) = at, list.indices.contains(index) {
                    list[index] = set(list[index], path.dropFirst()); return .array(list)
                }
                guard case .object(var object) = at else { return at }
                object[key] = set(object[key] ?? .null, path.dropFirst()); return .object(object)
            }
            root = set(root, path[...]); return root
        }
        func error(_ path: [String], _ value: JSONValue, _ expected: ServerUICompositionError.Code, _ suffix: String) throws {
            do { _ = try ServerUICompositionPublication.decode(JSONEncoder().encode(changed(path, to: value))); Issue.record("accepted \(suffix)") }
            catch let issue as ServerUICompositionError {
                #expect(issue == .init(expected, "/document/pages/2/components/0\(suffix)"))
            }
        }
        let prefix = ["document", "pages", "2", "components", "0"]
        try error(prefix + ["children"], .array([]), .limitExceeded, "/children")
        try error(prefix + ["props", "snap"], .string("item"), .invalidCombination, "/props/snap")
        try error(prefix + ["props", "rows"], .number(2), .invalidCombination, "/props/rows")
        try error(prefix + ["props", "regularRows"], .number(2), .invalidCombination, "/props/regularRows")
        for (value, suffix) in [
            (JSONValue.object(["type": "count", "compact": .number(2), "regular": .number(4), "minimum": .number(3)]), "/minimum"),
            (.object(["type": "count", "compact": .number(4), "regular": .number(4), "scaleByTextSize": .array([.number(0.5), .number(0.8), .number(0.5), .number(0.2)])]), "/scaleByTextSize"),
            (.object(["type": "width", "minItemWidth": .number(200), "maxItemWidth": .number(100)]), "/minItemWidth")
        ] {
            try error(prefix + ["props", "sizing"], value, .invalidValue, "/props/sizing\(suffix)")
        }
        try error(prefix + ["props", "buttonPlacement"], .string("edges"), .invalidCombination, "/props/buttonPlacement")
        try error(prefix + ["props", "previousLabel"], .string("Previous"), .invalidCombination, "/props/previousLabel")
        try error(prefix + ["props", "nextLabel"], .string("Next"), .invalidCombination, "/props/nextLabel")
    }

    @Test func genericWeatherCardCountGuardNeverWaitsForTheSun() throws {
        struct Reader: ServerUIReading {
            let sun: ServerUIReadResult
            var viewer: ServerUIViewer? { nil }
            func read(sourceId: String, path: [String]) -> ServerUIReadResult { sun }
            func viewerPersonState() -> ServerUIReadResult { .unavailable }
        }
        let raw = #"{"type":"compare","op":"above","left":{"type":"count","of":[{"test":{"type":"state","sourceId":"sun","path":["state"],"in":["below_horizon"]}},{"test":{"type":"compare","op":"eq","left":{"type":"literal","value":1},"right":{"type":"literal","value":1}}}]},"right":{"type":"literal","value":1}}"#
        var parser = ServerUIExpressionParser()
        let guardValue = try #require(parser.predicate(try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)), at: "/guard"))
        #expect(parser.issues.isEmpty)
        #expect(parser.needs.contains("count"))
        #expect(guardValue.evaluate(Reader(sun: .unavailable)) == .no)
        #expect(guardValue.evaluate(Reader(sun: .loading)) == .no)
        #expect(guardValue.evaluate(Reader(sun: .value(.string("above_horizon")))) == .no)
        #expect(guardValue.evaluate(Reader(sun: .value(.string("below_horizon")))) == .yes)
    }
}
