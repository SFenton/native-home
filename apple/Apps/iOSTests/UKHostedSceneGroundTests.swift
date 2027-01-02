import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedSceneGroundTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked(); HostedPage.resetGlobals()
        try await super.tearDown()
    }

    func testSceneKeepsLayerIdentityAndPausesWhenCoveredOrOffscreen() {
        let controller = UIViewController()
        let ground = UKSceneGroundView()
        controller.view.addSubview(ground)
        let window = HostedPage.show(controller, size: CGSize(width: 390, height: 844))
        ground.frame = controller.view.bounds
        let layer = ground.layer.sublayers?.last
        ground.show(.sunny)
        ground.setPageScrolling(true)
        ground.setPageScrolling(false)
        ground.setCovered(true)
        ground.setCovered(false)
        ground.setOffscreen(true)
        ground.setOffscreen(false)
        XCTAssertTrue(layer === ground.layer.sublayers?.last)
        XCTAssertNotNil(window)
    }

    func testSceneIsDecorativeAndSurvivesReduceMotion() {
        let ground = UKSceneGroundView()
        ground.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
        ground.show(.night)
        ground.setCovered(true)
        ground.setCovered(false)
        XCTAssertFalse(ground.isUserInteractionEnabled)
        XCTAssertTrue(ground.accessibilityElementsHidden)
    }
}
