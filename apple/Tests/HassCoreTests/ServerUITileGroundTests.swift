import Foundation
@testable import HassCore
import Testing

private struct Tint: ServerUIReading {
    var result: ServerUIReadResult
    var viewer: ServerUIViewer? { nil }
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { result }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
}

@Suite(.timeLimit(.minutes(1)))
struct ServerUITileGroundTests {
    private static let corpus = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus")

    private static func publication(_ name: String) throws -> ServerUICompositionPublication {
        try ServerUICompositionPublication.decode(ServerUIContractCorpusTests.data( corpus.appendingPathComponent("accept/tile-ground-\(name).json")))
    }

    private static func tile(_ publication: ServerUICompositionPublication) throws -> ServerUICompositionDocument.StateTile {
        try #require(publication.document.pages[2].surface.components.first.flatMap {
            if case .stateTile(let tile) = $0 { return tile }
            return nil
        })
    }

    private static func packed(_ fill: ServerUICompositionDocument.TileFill, isDark: Bool) -> Int? {
        fill.rgb(isDark: isDark).map { $0.red << 16 | $0.green << 8 | $0.blue }
    }

    @Test func exactAndAppearanceGroundsDecodeIndependently() throws {
        let exact = try Self.tile(Self.publication("off-fill"))
        #expect(exact.ground.offFill.flatMap { Self.packed($0, isDark: false) } == 0x3A3A3C)
        #expect(exact.ground.offFill.flatMap { Self.packed($0, isDark: true) } == 0x3A3A3C)
        #expect(exact.ground.disabledFill == nil && exact.ground.isDeclared)
        let pair = try Self.tile(Self.publication("off-fill-pair"))
        #expect(pair.ground.offFill.flatMap { Self.packed($0, isDark: false) } == 0xFFFFFF)
        #expect(pair.ground.offFill.flatMap { Self.packed($0, isDark: true) } == 0x3A3A3C)
        let disabled = try Self.tile(Self.publication("disabled-fill"))
        #expect(disabled.ground.offFill == nil && disabled.ground.disabledFill.flatMap { Self.packed($0, isDark: true) } == 0x3A3A3C)
        let both = try Self.tile(Self.publication("both"))
        #expect(both.ground.offFill.flatMap { Self.packed($0, isDark: true) } == 0x3A3A3C && both.ground.disabledFill.flatMap { Self.packed($0, isDark: false) } == 0x7A3FB0)
    }

    @Test func aBoundGroundFollowsTheEntitysColorAndKeepsItWhileLoading() throws {
        let publication = try Self.publication("bound-color")
        #expect(publication.capabilities.contains("sh.rules@1"))
        let ground = try Self.tile(publication).ground
        let shown = ground.resolved(in: Tint(result: .value(.string("rgba(255, 215, 0, 1)"))))
        let color = try #require(shown.offFill?.rgb(isDark: true))
        #expect(color == ServerUIColorText.clamped(ServerUIRGB(red: 255, green: 215, blue: 0), role: .fill), "White words read on it")
        #expect(ground.resolved(in: Tint(result: .loading), keeping: shown) == shown)
        #expect(ground.resolved(in: Tint(result: .value(.string("Unknown")))).offFill == ground.offFill)
        let rule = try Self.tile(Self.publication("conditional")).ground
        #expect(rule.resolved(in: Tint(result: .value(.string("off")))).disabledFill == .solidRGB(red: 58, green: 58, blue: 60))
        #expect(rule.resolved(in: Tint(result: .value(.string("on")))).disabledFill?.rgb(isDark: false) == ServerUIRGB(red: 255, green: 255, blue: 255))
    }

    @Test func defaultAndComponentLibraryCapabilityAreExact() throws {
        let absent = try Self.publication("absent-needs-no-capability")
        #expect(!absent.capabilities.contains("sh.tile-ground@1"))
        #expect(try Self.tile(absent).ground == ServerUITileGround())
        let library = try Self.publication("on-component-template-node")
        #expect(library.capabilities.contains("sh.tile-ground@1"))
        #expect(ServerUIIngestedCapabilities.all.contains("sh.tile-ground@1"))
        #expect(try Self.publication("off-fill-pair").capabilities.contains("sh.solid-appearance@1"))
    }
}
