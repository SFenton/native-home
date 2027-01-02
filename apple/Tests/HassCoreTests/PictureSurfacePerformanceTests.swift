import Foundation
import Testing
@testable import HassCore

@Suite struct PictureSurfacePerformanceTests {
    @Test func geometryFrameCost() {
        let t = SurfaceGeometry(width:393,height:420,aspect:1.4), ring = [SurfacePoint(0,0),.init(1,0),.init(1,1),.init(0,1)]
        let start = Date()
        for _ in 0..<1000 { let p = t.project(.init(0.3,0.4)); _ = t.unproject(p); _ = SurfaceGeometry.inRegion(.init(0.3,0.4),[ring]) }
        #expect(Date().timeIntervalSince(start) < 0.05)
    }
}
