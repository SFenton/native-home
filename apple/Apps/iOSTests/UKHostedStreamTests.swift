import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedStreamTests: XCTestCase {
    func testVideoIsNonInteractiveAndMeasuresItsAspect() {
        let view = UKStreamVideoView()
        XCTAssertFalse(view.isUserInteractionEnabled)
        XCTAssertEqual(view.gridHeight(forWidth: 320), 180, accuracy: 0.01)
    }
    func testStreamStateAndURLs() {
        XCTAssertEqual(ServerUIStream.phase(pending: false, hidden: false, entity: nil, live: false, offline: false, poster: true, attempt: true, previouslyLive: true), "reconnecting")
        XCTAssertFalse(ServerUIStream.validURL("https://example.com?"))
        XCTAssertFalse(ServerUIStream.validHAPath("/api/services/light/turn_on"))
    }
}
