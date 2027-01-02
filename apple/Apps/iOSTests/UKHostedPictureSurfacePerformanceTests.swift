import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedPictureSurfacePerformanceTests: XCTestCase {
    func testPanZoomSixtyFramesCost() {
        let view = UKServerUIPictureSurfaceView(frame:CGRect(x:0,y:0,width:393,height:420))
        view.layoutIfNeeded()
        let initial = view.debugPathBuildCount
        let start = Date()
        for frame in 0..<60 { view.panZoom(frame < 30 ? 1+Double(frame)/10 : 4-Double(frame-30)/10,Double(frame),Double(frame)/2) }
        let elapsed = Date().timeIntervalSince(start)*1000/60
        XCTAssertEqual(view.debugPathBuildCount,initial)
        XCTAssertEqual(view.debugEntityWriteCount,0)
        XCTAssertLessThan(elapsed,8)
        print("PictureSurfaceFrame mean_ms=\(elapsed) path_rebuilds=\(view.debugPathBuildCount-initial) writes=\(view.debugEntityWriteCount)")
    }
}
