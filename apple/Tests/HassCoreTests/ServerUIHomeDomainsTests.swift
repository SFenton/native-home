import Foundation
import Testing
@testable import HassCore

struct ServerUIHomeDomainsTests {
    @Test func genericHomePrimitivesRemainIndependentlyBuildable() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ServerUICompositionFixture.json")
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: url))
        #expect(!publication.document.pages.isEmpty)
        #expect(publication.capabilities.contains("sh.composition@1"))
    }
}
