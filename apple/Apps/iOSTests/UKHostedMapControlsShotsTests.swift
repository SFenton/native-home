import HassCore
import UIKit
import XCTest
@testable import HassUI
@MainActor final class UKHostedMapControlsShotsTests: XCTestCase {
 func testGenericControlsStill() { let v=UKMapControlsView(frame:CGRect(x:0,y:0,width:393,height:300)); v.layoutIfNeeded(); XCTAssertEqual(v.bounds.width,393) }
}
