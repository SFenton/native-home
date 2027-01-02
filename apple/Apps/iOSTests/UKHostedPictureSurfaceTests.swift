import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedPictureSurfaceTests: XCTestCase {
    func testSurfaceAndDragRecognizersAreIndependent() {
        let view = UKServerUIPictureSurfaceView(frame:CGRect(x:0,y:0,width:393,height:300))
        XCTAssertEqual(view.gridHeight(forWidth:393),220)
        XCTAssertTrue(view.gestureRecognizers?.contains { $0 is UKSurfaceDragRecognizer } == true)
        XCTAssertTrue(view.gestureRecognizers?.contains { $0 is UIPinchGestureRecognizer } == true)
    }
    func testCachedImageReopeningWithNewRevision() {
        let view = UKCachedImageView()
        view.revision = "first"; view.revision = "newer"
        XCTAssertFalse(view.hasImage)
    }
}
