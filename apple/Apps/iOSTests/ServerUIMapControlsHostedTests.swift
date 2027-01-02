import HassCore
import UIKit
import XCTest
@testable import HassUI
@MainActor final class ServerUIMapControlsHostedTests: XCTestCase {
 func testGenericCornerControls() {
  let controls=UKMapControlsView(frame:CGRect(x:0,y:0,width:393,height:300))
  controls.apply([.init(corner:.topLeading,axis:.column,items:[.init(id:"reset",symbol:"arrow.counterclockwise",label:"Reset",hint:nil,value:nil,identifier:"surface.control.reset")])]); controls.layoutIfNeeded()
  XCTAssertNotNil(controls.button(identifier:"surface.control.reset"))
 }
}
