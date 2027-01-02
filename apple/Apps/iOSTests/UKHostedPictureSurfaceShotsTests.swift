import HassCore
import UIKit
import XCTest
@testable import HassUI
@MainActor final class UKHostedPictureSurfaceShotsTests:XCTestCase {
    func testSyntheticStills() throws {
        let output=ProcessInfo.processInfo.environment["FENTON_PICTURE_SURFACE_SHOTS"], ipad=UIDevice.current.userInterfaceIdiom == .pad
        for name in ["default","row-top-trailing","column-bottom-leading","more-closed","flip-h","flip-v","flip-hv","zones-editable","zones-preview-dashed","dimmed-stale","unavailable"] { for dark in [true,false] {
            let c=UIViewController(); c.overrideUserInterfaceStyle=dark ? .dark : .light; let v=try PictureSurfaceFixture.view(name,ipad,load:false); v.overrideUserInterfaceStyle=dark ? .dark : .light; v.backgroundColor=dark ? UIColor(red:38/255,green:38/255,blue:40/255,alpha:1) : UIColor(red:242/255,green:242/255,blue:247/255,alpha:1); c.view.addSubview(v); let size=CGSize(width:ipad ? 1024 : 393,height:ipad ? 768 : 852); let w=HostedPage.show(c,size:size); w.layoutIfNeeded(); if name != "unavailable" { XCTAssertTrue(HostedPage.until(3) { v.imageIsLoaded }) }; let format=UIGraphicsImageRendererFormat(); format.scale=ipad ? 2 : 3; let image=UIGraphicsImageRenderer(bounds:w.bounds,format:format).image { context in (dark ? UIColor(red:38/255,green:38/255,blue:40/255,alpha:1) : UIColor(red:242/255,green:242/255,blue:247/255,alpha:1)).setFill(); context.fill(w.bounds); v.layer.render(in:context.cgContext) }; if let output { let dir=URL(fileURLWithPath:output); try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true); try XCTUnwrap(image.pngData()).write(to:dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")) }; XCTAssertEqual(image.size.width,ipad ? 1024 : 393); w.isHidden=true
        } }
    }
    func testInteractiveGestureVideo() throws {
        guard ProcessInfo.processInfo.environment["FENTON_PICTURE_SURFACE_VIDEO"] == "1" else { return }
        let c=UIViewController(),v=try PictureSurfaceFixture.view(); v.frame.size.height=300; v.overrideUserInterfaceStyle = .dark; c.view.addSubview(v); let w=HostedPage.show(c,size:CGSize(width:393,height:852)); w.layoutIfNeeded(); RunLoop.main.run(until:Date().addingTimeInterval(1))
        let event=UIEvent(); func drag(_ a:CGPoint,_ b:CGPoint) { let touch=PictureSurfaceTouch(); touch.position=a; let recognizer=v.gestureRecognizers?.compactMap { $0 as? UKSurfaceDragRecognizer }.first; recognizer?.touchesBegan([touch],with:event); for i in 1...8 { touch.position=CGPoint(x:a.x+(b.x-a.x)*CGFloat(i)/8,y:a.y+(b.y-a.y)*CGFloat(i)/8); touch.currentPhase = .moved; recognizer?.touchesMoved([touch],with:event); RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }; touch.currentPhase = .ended; recognizer?.touchesEnded([touch],with:event) }
        let tap=PictureSurfaceTouch(); tap.position=CGPoint(x:55,y:130); let single=v.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }.first { $0.numberOfTapsRequired==1 }; single?.touchesBegan([tap],with:event); single?.touchesEnded([tap],with:event); RunLoop.main.run(until:Date().addingTimeInterval(0.8)); drag(CGPoint(x:140,y:180),CGPoint(x:220,y:250)); drag(CGPoint(x:180,y:215),CGPoint(x:205,y:235)); drag(CGPoint(x:220,y:250),CGPoint(x:255,y:280)); for i in 0..<30 { v.panZoom(1+Double(i)/15,Double(i),Double(i)/2); RunLoop.main.run(until:Date().addingTimeInterval(0.08)) }; v.command(.resetView); RunLoop.main.run(until:Date().addingTimeInterval(1)); w.isHidden=true

    }

}
