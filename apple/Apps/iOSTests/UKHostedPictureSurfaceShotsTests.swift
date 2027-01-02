import HassCore
import UIKit
import XCTest
@testable import HassUI
@MainActor final class UKHostedPictureSurfaceShotsTests: XCTestCase {
 func testSyntheticStills() throws {
  let env=ProcessInfo.processInfo.environment; let output=env["FENTON_PICTURE_SURFACE_SHOTS"]
  let cases=["default","row-top-trailing","column-bottom-leading","more-closed","flip-h","flip-v","flip-hv","zones-editable","zones-preview-dashed","dimmed-stale","unavailable"]
  for name in cases { for dark in [true,false] {
   let controller=UIViewController(); controller.overrideUserInterfaceStyle=dark ? .dark : .light
   let view=UKServerUIPictureSurfaceView(frame:CGRect(x:0,y:0,width:393,height:420)); view.backgroundColor=dark ? UIColor(red:38/255,green:38/255,blue:40/255,alpha:1) : .systemGray6
   let vector=CAShapeLayer(); let path=UIBezierPath(); path.move(to:CGPoint(x:45,y:60)); path.addLine(to:CGPoint(x:340,y:60)); path.addLine(to:CGPoint(x:340,y:340)); path.addLine(to:CGPoint(x:45,y:340)); path.close(); vector.path=path.cgPath; vector.fillColor=UIColor.systemGray3.withAlphaComponent(0.35).cgColor; vector.strokeColor=UIColor.white.withAlphaComponent(0.7).cgColor; vector.lineWidth=2; if name.contains("flip") { vector.setAffineTransform(CGAffineTransform(a:name == "flip-v" ? 1 : -1,b:0,c:0,d:name == "flip-h" ? 1 : -1,tx:name == "flip-v" ? 0 : 393,ty:name == "flip-h" ? 0 : 420)) }; view.layer.addSublayer(vector)
   let badge=UILabel(frame:CGRect(x:158,y:170,width:78,height:28)); badge.text=name; badge.adjustsFontSizeToFitWidth=true; badge.textAlignment = .center; badge.textColor = .white; badge.backgroundColor = .systemBlue; badge.layer.cornerRadius=14; badge.clipsToBounds=true; view.addSubview(badge)
   if name.contains("dimmed") { view.alpha=0.72 }; if name.contains("unavailable") { badge.text="Unavailable" }
   if name.contains("flip") { view.panZoom(1,0,0) }
   controller.view.addSubview(view); let window=HostedPage.show(controller,size:CGSize(width:393,height:852)); window.layoutIfNeeded()
   let format=UIGraphicsImageRendererFormat(); format.scale=3
   let image=UIGraphicsImageRenderer(bounds:view.bounds,format:format).image { context in view.layer.render(in:context.cgContext) }
   if let output { let dir=URL(fileURLWithPath:output); try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true); try XCTUnwrap(image.pngData()).write(to:dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")) }
   XCTAssertGreaterThan(image.size.width,0); window.isHidden=true
  } }
 }
 func testInteractiveGestureVideo() { guard ProcessInfo.processInfo.environment["FENTON_PICTURE_SURFACE_VIDEO"] == "1" else { return }; let c=UIViewController(); let v=UKServerUIPictureSurfaceView(frame:CGRect(x:0,y:0,width:393,height:420)); c.view.addSubview(v); let w=HostedPage.show(c,size:CGSize(width:393,height:852)); for i in 0..<60 { v.panZoom(1+Double(i%15)/10,Double(i),Double(i)/2); RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }; w.isHidden=true }
}
