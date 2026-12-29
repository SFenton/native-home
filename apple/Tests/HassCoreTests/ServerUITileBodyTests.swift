import Foundation
@testable import HassCore
import Testing

/// `sh.tile-body@1`: a tile whose body runs a button, a button that holds the in-progress look and a title that follows the viewer.
/// The refusals run in ``ServerUIContractCorpusTests``.
@Suite(.timeLimit(.minutes(1)))
struct ServerUITileBodyTests {
    private static func publication(_ name: String) throws -> ServerUICompositionPublication {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent("accept/tile-body-\(name).json")
        return try ServerUICompositionPublication.decode(Data(contentsOf: url))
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

    @Test func theCapabilityIsNeededOnlyByItsFields() throws {
        for name in ["runs-a-button", "holds-progress", "personalization", "all", "on-component-template-node"] {
            #expect(try Self.publication(name).capabilities.contains("sh.tile-body@1"), "\(name)")
        }
        #expect(try !Self.publication("absent-needs-no-capability").capabilities.contains("sh.tile-body@1"))
        #expect(ServerUIIngestedCapabilities.all.contains("sh.tile-body@1"))
    }
}
