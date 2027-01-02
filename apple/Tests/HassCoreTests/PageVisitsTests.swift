import Foundation
import Testing
@testable import HassCore

struct PageVisitsTests {
    private func fixture() throws -> JSONValue {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ServerUICompositionFixture.json")
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    }
    private func set(_ root: JSONValue, _ path: [String], _ value: JSONValue) -> JSONValue {
        guard let first = path.first else { return value }
        if case .object(var object) = root {
            object[first] = set(object[first] ?? .null, Array(path.dropFirst()), value)
            return .object(object)
        }
        if case .array(var items) = root, let index = Int(first), items.indices.contains(index) {
            items[index] = set(items[index], Array(path.dropFirst()), value)
            return .array(items)
        }
        return root
    }
    private func decode(_ root: JSONValue) throws -> ServerUICompositionPublication {
        try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
    }
    @Test func authoredPillAndNavigationTileCapabilitiesCompile() throws {
        var root = try fixture()
        let symbol: JSONValue = .object(["type": .string("sf-symbol"), "name": .string("circle"), "rendering": .string("canonical"), "unavailable": .string("fallback")])
        let pill: JSONValue = .object(["id": .string("pill"), "title": .string("Status"), "type": .string("status-pill"), "layout": .object(["span": .number(1)]), "icon": symbol, "props": .object(["value": .object(["type": .string("literal"), "value": .string("On")]), "unavailableText": .string("Unavailable")])])
        root = set(root, ["document", "pages", "2", "components", "0"], pill)
        var caps = root["capabilities"]?.array ?? []
        caps += [.string("sh.status-pill@1"), .string("sh.status-pill-parts@1")]
        root = set(root, ["capabilities"], .array(caps.sorted { $0.string ?? "" < $1.string ?? "" }))
        #expect(try decode(root).capabilities.contains("sh.status-pill-parts@1"))
        root = try fixture()
        root = set(root, ["document", "pages", "1", "components", "1", "props", "title"], .object(["type": .string("literal"), "value": .string("Destination")]))
        caps = root["capabilities"]?.array ?? []
        caps.append(.string("sh.navigation-tile-values@1"))
        root = set(root, ["capabilities"], .array(caps.sorted { $0.string ?? "" < $1.string ?? "" }))
        #expect(try decode(root).capabilities.contains("sh.navigation-tile-values@1"))
    }
    @Test func itemTargetsResolveOnlyKnownTextCandidates() {
        struct Reader: ServerUIReading {
            var viewer: ServerUIViewer? { nil }
            var item: JSONValue? { .object(["pageId": .string("page-b")]) }
            func viewerPersonState() -> ServerUIReadResult { .unavailable }
            func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        }
        let target = ServerUICompositionDocument.PageTarget.item(path: ["pageId"], candidates: ["page-a", "page-b"])
        #expect(target.resolve(Reader()) == "page-b")
        #expect(ServerUICompositionDocument.PageTarget.item(path: ["pageId"], candidates: ["page-a"]).resolve(Reader()) == nil)
    }
    @Test func badgeFaceKeepsLoadingOnlyWhenAReadActuallyWaits() {
        struct Reader: ServerUIReading {
            var viewer: ServerUIViewer? { nil }
            func viewerPersonState() -> ServerUIReadResult { .unavailable }
            func read(sourceId: String, path: [String]) -> ServerUIReadResult { sourceId == "waiting" ? .loading : .unavailable }
        }
        let waiting = ServerUICompositionDocument.Badge(value: .read(sourceId: "waiting", path: ["state"], as: .string))
        #expect(ServerUILooks.badgeFace(waiting, in: Reader()) == .loading)
        let spoken = ServerUICompositionDocument.Badge(value: .literal(.number(3)), spoken: .literal(.string("Three items")))
        #expect(ServerUILooks.badgeFace(spoken, in: Reader()) == .face(text: "3", spoken: "Three items"))
    }
    @Test func stateTileGlyphRulesAreNegotiatedWithoutChangingFixedInk() throws {
        var root = try fixture()
        let rgb: JSONValue = .object(["type": .string("solid-rgb"), "red": .number(1), "green": .number(2), "blue": .number(3)])
        let condition: JSONValue = .object(["type": .string("state"), "sourceId": .string("source-entity"), "path": .array([.string("state")]), "in": .array([.string("on")])])
        let rule: JSONValue = .object(["type": .string("conditional"), "cases": .array([.object(["when": condition, "then": rgb])]), "otherwise": rgb])
        root = set(root, ["document", "pages", "0", "components", "0", "children", "0", "glyphTint"], rule)
        var caps = root["capabilities"]?.array ?? []
        caps += [.string("sh.tile-ink@1"), .string("sh.tile-ink-rules@1"), .string("sh.rules@1")]
        root = set(root, ["capabilities"], .array(caps.sorted { $0.string ?? "" < $1.string ?? "" }))
        #expect(try decode(root).capabilities.contains("sh.tile-ink-rules@1"))
    }
    @Test func visitsAreMonotonicWholeSecondsAndPruned() {
        var visits = PageVisits()
        let now = Date(timeIntervalSince1970: 1_000.9)
        visits.record("a", now: now)
        visits.record("b", now: now)
        visits.record("a", now: Date(timeIntervalSince1970: 900))
        #expect(visits.visits["a"] == "1970-01-01T00:16:42.000Z")
        #expect(visits.visits["b"] == "1970-01-01T00:16:41.000Z")
        visits.prune(["b"])
        #expect(visits.visits.keys.sorted() == ["b"])
    }
    @Test func capRetainsNewestAndKeyedReadsForward() {
        var visits = PageVisits()
        for index in 0..<260 { visits.record("page-\(index)", now: Date(timeIntervalSince1970: 1_000)) }
        #expect(visits.visits.count == 256)
        #expect(visits.visits["page-0"] == nil)
        #expect(visits.visits["page-259"] != nil)
        let state = ServerUIAppState(visits: visits)
        #expect(state.read(.pageVisits, field: "phase") == .value(.string("ready")))
        #expect(state.read(.pageVisits, field: "lastVisitedAt", key: "page-259") != .unavailable)
        struct Reader: ServerUIReading {
            var viewer: ServerUIViewer? { nil }
            func viewerPersonState() -> ServerUIReadResult { .unavailable }
            func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
            func read(sourceId: String, path: [String], key: String?) -> ServerUIReadResult { key == "key" ? .value(.string("yes")) : .unavailable }
        }
        let scoped = ServerUIScopedReading(base: Reader(), item: .object([:]), index: 0)
        #expect(scoped.read(sourceId: "source", path: [], key: "key") == .value(.string("yes")))
        let collection = ServerUIRepeatCollectionEvaluator.CollectionReading(base: Reader(), record: .object([:]), position: 0, group: nil, local: [:])
        #expect(collection.read(sourceId: "source", path: [], key: "key") == .value(.string("yes")))
        let record = ServerUIChart.RecordReading(base: Reader(), item: .object([:]), index: 0)
        #expect(record.read(sourceId: "source", path: [], key: "key") == .value(.string("yes")))
        let action = ActionReading(base: Reader(), results: { [:] }, states: { [:] })
        #expect(action.read(sourceId: "source", path: [], key: "key") == .value(.string("yes")))
        let flow = FlowReading(draft: [:], touched: [], results: [:], states: [:], step: 0, stepId: nil, stepCount: 0, input: nil)
        let engine = EngineReading(base: Reader(), flow: flow)
        #expect(engine.read(sourceId: "source", path: [], key: "key") == .value(.string("yes")))
        var waiting = false
        withUnsafeMutablePointer(to: &waiting) { pointer in
            let watched = ServerUIWatchedReader(base: Reader(), waiting: pointer)
            #expect(watched.read(sourceId: "source", path: [], key: "key") == .value(.string("yes")))
        }
    }
}
