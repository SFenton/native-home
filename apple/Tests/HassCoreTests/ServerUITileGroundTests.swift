import Foundation
@testable import HassCore
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ServerUITileGroundTests {
    private static let corpus = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus")

    private static func publication(_ name: String) throws -> ServerUICompositionPublication {
        try ServerUICompositionPublication.decode(Data(contentsOf: corpus.appendingPathComponent("accept/tile-ground-\(name).json")))
    }

    private static func tile(_ publication: ServerUICompositionPublication) throws -> ServerUICompositionDocument.StateTile {
        try #require(publication.document.pages[2].surface.components.first.flatMap {
            if case .stateTile(let tile) = $0 { return tile }
            return nil
        })
    }

    @Test func exactAndAppearanceGroundsDecodeIndependently() throws {
        let exact = try Self.tile(Self.publication("off-fill"))
        #expect(exact.ground.offFill?.packed(isDark: false) == 0x3A3A3C)
        #expect(exact.ground.offFill?.packed(isDark: true) == 0x3A3A3C)
        #expect(exact.ground.disabledFill == nil && exact.ground.isDeclared)
        let pair = try Self.tile(Self.publication("off-fill-pair"))
        #expect(pair.ground.offFill?.packed(isDark: false) == 0xFFFFFF)
        #expect(pair.ground.offFill?.packed(isDark: true) == 0x3A3A3C)
        let disabled = try Self.tile(Self.publication("disabled-fill"))
        #expect(disabled.ground.offFill == nil && disabled.ground.disabledFill?.packed(isDark: true) == 0x3A3A3C)
        let both = try Self.tile(Self.publication("both"))
        #expect(both.ground.offFill?.packed(isDark: true) == 0x3A3A3C && both.ground.disabledFill?.packed(isDark: false) == 0x7A3FB0)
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
