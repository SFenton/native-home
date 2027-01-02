import Foundation
@testable import HassCore
import Testing

/// `sh.tile-body@1`: a tile whose body runs a button, a button that holds the in-progress look and a title that follows the viewer.
/// The refusals run in ``ServerUIContractCorpusTests``.
@Suite(.timeLimit(.minutes(1)))
struct ServerUITileBodyTests {
    private static func publication(_ name: String) throws -> ServerUICompositionPublication {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent("accept/tile-body-\(name).json")
        return try ServerUICompositionPublication.decode(ServerUIContractCorpusTests.data( url))
    }

    private static func tile(_ name: String) throws -> ServerUICompositionDocument.StateTile {
        try #require(publication(name).document.pages[2].surface.components.first.flatMap {
            if case .stateTile(let tile) = $0 { return tile }
            return nil
        })
    }

    @Test func eachFieldDecodesAlone() throws {
        let body = try Self.tile("runs-a-button")
        #expect(body.parts.bodyDiscId == "start" && body.parts.discs.map(\.holdsProgress) == [false] && body.personalization == nil)
        let holds = try Self.tile("holds-progress")
        #expect(holds.parts.bodyDiscId == nil && holds.parts.discs.map(\.holdsProgress) == [true])
        let personal = try #require(Self.tile("personalization").personalization)
        #expect(personal.residentId == "demo-resident" && personal.ownTitle == "Your Machine" && personal.otherTitle == "Alex’s Machine")
    }

    @Test func aButtonMayChooseItsActionByRule() throws {
        let tile = try Self.tile("runs-an-action-by-rule")
        guard case .conditional(let rule)? = tile.parts.discs.first?.action else { Issue.record("no rule"); return }
        #expect(tile.parts.bodyDiscId == "start" && rule.cases.count == 1 && rule.actions.count == 2)
        #expect(try Self.publication("runs-an-action-by-rule").capabilities.contains("sh.action-rules@1"))
    }

    @Test func theCapabilityIsNeededOnlyByItsFields() throws {
        for name in ["runs-a-button", "holds-progress", "personalization", "all", "on-component-template-node"] {
            #expect(try Self.publication(name).capabilities.contains("sh.tile-body@1"), "\(name)")
        }
        #expect(try !Self.publication("absent-needs-no-capability").capabilities.contains("sh.tile-body@1"))
        #expect(ServerUIIngestedCapabilities.all.contains("sh.tile-body@1"))
    }
}
