import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class ServerUIHomeDomainsHostedTests: XCTestCase {
    func testGenericHomeCompositionHostsWithoutLegacyModels() throws {
        let publication = try ServerUIRendererFixture.publication()
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        XCTAssertNotNil(try ServerUIRendererFixture.root(host))
    }
}
