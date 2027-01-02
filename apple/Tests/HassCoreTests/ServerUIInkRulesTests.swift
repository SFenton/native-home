import Foundation
@testable import HassCore
import Testing

// MARK: - Colours that follow state (`sh.ink-rules@1`) and the disc behind a symbol (`sh.symbol-disc@1`)

/// Which colour a rule gives now, for each slot that takes one, and a grouped stack inside a saved component keeping its children. The refusals
/// are the shared corpus's (`ink-rules-*`).
@Suite struct ServerUIInkRulesTests {
    private struct Reader: ServerUIReading {
        var state: String?
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { path == ["state"] ? state.map { .value(.string($0)) } ?? .unavailable : .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        var viewer: ServerUIViewer? { nil }
        var controlValue: JSONValue? { nil }
    }

    private static func all(_ components: [ServerUICompositionDocument.Component]) -> [ServerUICompositionDocument.Component] {
        components.flatMap { [$0] + all($0.childComponents) }
    }

    private static func nodes(_ file: String) throws -> [ServerUICompositionDocument.Component] {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent("accept/\(file).json")
        return try all(ServerUICompositionPublication.decode(ServerUIContractCorpusTests.data( url)).document.pages[2].surface.components)
    }

    private static func rgb(_ red: Int, _ green: Int, _ blue: Int) -> ServerUIInk.Color { .init(rgb: ServerUIRGB(red: red, green: green, blue: blue)) }

    @Test func everySlotTakesTheColourItsRulePicks() throws {
        let nodes = try Self.nodes("ink-rules-every-slot"), on = Reader(state: "on"), off = Reader(state: "off"), gone = Reader(state: nil)
        let white = Self.rgb(255, 255, 255), blue = Self.rgb(30, 136, 229)
        for node in nodes {
            switch node {
            case .stack(let stack):
                guard case .fill(let fill, let border, _)? = stack.drawnSurface(in: on), case .fill(let idle, _, _)? = stack.drawnSurface(in: off),
                      case .fill(let unknown, _, _)? = stack.drawnSurface(in: gone) else { Issue.record("Expected a fill"); return }
                #expect(fill.light == blue && border?.ink.light == white)
                #expect(idle.light != blue && unknown == idle, "a state that cannot be read takes the last colour")
            case .text(let text): #expect(text.look.ink?.ruled(text.look.inkRule, in: on).light == white)
            case .shape(let shape): #expect(shape.fill.ruled(shape.fillRule, in: on).light == blue)
            case .symbol(let symbol):
                let disc = try #require(symbol.disc)
                #expect(symbol.tint?.ruled(symbol.tintRule, in: on).light == white && disc.size == 44)
                #expect(disc.fill.ruled(disc.fillRule, in: on).light == blue && disc.fill.ruled(disc.fillRule, in: off).light != blue)
            default: Issue.record("Unexpected node")
            }
        }
        #expect(nodes.count == 4)
    }

    /// The groups name the body's own ids; each use renames its nodes, so the groups must follow or the row draws nothing.
    @Test func aGroupedStackInsideASavedComponentKeepsItsChildren() throws {
        let row = try #require(try Self.nodes("ink-rules-template-card").lazy.compactMap { node -> ServerUIStack? in
            if case .stack(let stack) = node, stack.groups != nil { stack } else { nil }
        }.first)
        #expect(row.groups?.flatMap(\.children) == row.children.map(\.node.id))
        #expect(row.children.map(\.node.id) == ["demo-card~security-badge", "demo-card~security-state", "demo-card~security-detail"])
    }
}
