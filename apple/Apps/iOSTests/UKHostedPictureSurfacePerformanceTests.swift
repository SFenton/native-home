import HassCore
import UIKit
import XCTest
@testable import HassUI
@MainActor final class UKHostedPictureSurfacePerformanceTests:XCTestCase {
    func testPanZoomSixtyFramesCost() throws { let v = try PictureSurfaceFixture.view(); v.setRecords("pins",PictureSurfaceFixture.pins()); let initial = v.debugPathBuildCount; XCTAssertGreaterThan(initial,16); let start = Date(); for frame in 0..<60 { v.panZoom(frame<30 ? 1+Double(frame)/10 : 4-Double(frame-30)/10,Double(frame),Double(frame)/2) }; let elapsed = Date().timeIntervalSince(start)*1000/60; XCTAssertEqual(v.debugPathBuildCount,initial); XCTAssertEqual(v.debugEntityWriteCount,0); XCTAssertLessThan(elapsed,8); print("PictureSurfaceFrame mean_ms = \(elapsed) path_rebuilds = \(v.debugPathBuildCount-initial) writes = \(v.debugEntityWriteCount)"); let update = Date(); for i in 0..<30 { v.setRecords("pins",PictureSurfaceFixture.pins().enumerated().map { index,raw in guard case .object(var fields) = raw else { return raw }; fields["at"] = .array([.number(0.1+Double(i)/300),.number(0.2+Double(index)/50)]); return .object(fields) }) }; let ms = Date().timeIntervalSince(update)*1000/30; XCTAssertEqual(v.debugPathBuildCount,initial); XCTAssertLessThan(ms,8); print("PictureSurfaceUpdates mean_ms = \(ms) path_rebuilds = \(v.debugPathBuildCount-initial) writes = \(v.debugEntityWriteCount)") }
}
