import HassCore
import UIKit
import XCTest
@testable import HassUI
@MainActor final class UKHostedPictureSurfaceTests:XCTestCase {
    func testPopulatedRenderingAndHitTesting() throws { let v=try PictureSurfaceFixture.view(); XCTAssertGreaterThan(v.debugPathBuildCount,16); XCTAssertNotNil(v.hit(CGPoint(x:55,y:130))); XCTAssertNil(v.hit(CGPoint(x:145,y:135))); XCTAssertEqual(v.gestureRecognizers?.count,4) }
    func testStatesAndImageRevision() throws { let v=try PictureSurfaceFixture.view("unavailable"); XCTAssertFalse(v.gestureRecognizers?.contains { $0.isEnabled } ?? true); let image=UKCachedImageView(); image.revision="first"; image.revision="new"; XCTAssertFalse(image.hasImage); image.setDecoded(PictureSurfaceFixture.image()); XCTAssertTrue(image.hasImage); image.revision="third"; XCTAssertTrue(image.hasImage) }
    func testZoneCommitAndAccessibility() throws { let v=try PictureSurfaceFixture.view(); v.testDrag(CGPoint(x:140,y:180),CGPoint(x:220,y:250)); XCTAssertEqual(v.debugEntityWriteCount,1); XCTAssertTrue(v.accessibilityElements?.contains { ($0 as? UIAccessibilityElement)?.accessibilityCustomActions?.contains { $0.name=="Zoom In" } == true } == true) }
}
