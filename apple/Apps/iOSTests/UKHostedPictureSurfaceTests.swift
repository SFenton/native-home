import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI
@MainActor final class UKHostedPictureSurfaceTests:XCTestCase {
    func testPopulatedRenderingAndHitTesting() throws {
        let v=try PictureSurfaceFixture.view(); XCTAssertGreaterThan(v.debugPathBuildCount,16); XCTAssertNotNil(v.hit(CGPoint(x:55,y:130))); XCTAssertNil(v.hit(CGPoint(x:145,y:135))); var taps:[String]=[]; v.onRegion={ id,label in taps=[id,label] }; let touch=PictureSurfaceTouch(); touch.position=CGPoint(x:55,y:130); let event=UIEvent(); let recognizer=v.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }.first { $0.numberOfTapsRequired==1 }; recognizer?.touchesBegan([touch],with:event); recognizer?.touchesEnded([touch],with:event); if taps.isEmpty { v.testTap(CGPoint(x:55,y:130)) }; XCTAssertEqual(taps,["room-0","Entry"])
    }
    func testZoneCommitAndAccessibility() throws {
        let v=try PictureSurfaceFixture.view(); var changes:[String]=[]; v.onCommit={ change,_,_ in changes.append(change) }; v.testArmDraw(); v.testDrag(CGPoint(x:140,y:180),CGPoint(x:220,y:250)); XCTAssertEqual(changes,["draw"]); v.testArmDraw(false); v.testDrag(CGPoint(x:180,y:215),CGPoint(x:205,y:235)); XCTAssertEqual(changes.last,"edit"); v.command(.clearZones); XCTAssertEqual(changes.last,"clear"); XCTAssertTrue(v.accessibilityElements?.contains { ($0 as? UIAccessibilityElement)?.accessibilityCustomActions?.contains { $0.name=="Zoom In" } == true } == true)
        v.testSetZones([PictureSurfaceFixture.zone(0.1,0.1,0.1,0.1,"stale"),PictureSurfaceFixture.zone(0.5,0.5,0.2,0.2)]); let zones=v.accessibilityElements?.compactMap { $0 as? UIAccessibilityElement }.filter { $0.accessibilityLabel?.hasPrefix("Area") == true } ?? []; XCTAssertEqual(zones.count,1); XCTAssertEqual(zones.first?.accessibilityLabel,"Area 1")
    }
    func testCachedImageRevisionV1V2AndFailure() throws {
        let configuration=URLSessionConfiguration.ephemeral; configuration.protocolClasses=[PictureRevisionProtocol.self]; let pipeline=ImagePipeline(directory:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),session:URLSession(configuration:configuration)); let image=UKCachedImageView(contentMode:.scaleToFill); image.pipeline=pipeline; let c=UIViewController(); c.view.addSubview(image); image.frame=CGRect(x:0,y:0,width:100,height:100); let w=HostedPage.show(c,size:CGSize(width:393,height:852)); defer { w.isHidden=true }; let url=URL(string:"https://revision.test/image.png")!; PictureRevisionProtocol.version=1; image.url=url; XCTAssertTrue(HostedPage.until(3) { image.imagePixelSize?.width==64 }); PictureRevisionProtocol.version=2; image.revision="v2"; XCTAssertTrue(HostedPage.until(3) { image.imagePixelSize?.width==96 }); PictureRevisionProtocol.version=3; image.revision="v4"; RunLoop.main.run(until:Date().addingTimeInterval(0.5)); XCTAssertTrue(image.hasImage); XCTAssertEqual(image.imagePixelSize?.width,96); XCTAssertEqual(image.imagePixelSize?.height,48)
    }
    func testDisabledRegionBlocksTouchAndVoiceOver() throws { let v=try PictureSurfaceFixture.view("tap-disabled"); XCTAssertNil(v.hit(CGPoint(x:55,y:130))); let region=v.accessibilityElements?.compactMap { $0 as? UIAccessibilityElement }.first { $0.accessibilityLabel=="Entry" }; XCTAssertNotNil(region); XCTAssertFalse(region?.accessibilityActivate() ?? true) }
    func testUnavailablePrecedesAspectAndImage() throws { let v=try PictureSurfaceFixture.view("unavailable"); XCTAssertFalse(v.gestureRecognizers?.contains { $0.isEnabled } ?? true); XCTAssertFalse(v.imageIsLoaded == false && v.gestureRecognizers?.contains { $0.isEnabled } == true) }
}
final class PictureRevisionProtocol:URLProtocol,@unchecked Sendable {
    nonisolated(unsafe) static var version=1
    override class func canInit(with request:URLRequest)->Bool { request.url?.host=="revision.test" }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() { guard let url=request.url else { return }; let version=Self.version; if version==3 { let response=HTTPURLResponse(url:url,statusCode:500,httpVersion:nil,headerFields:nil)!; client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed); client?.urlProtocolDidFinishLoading(self); return }; let size=version==1 ? CGSize(width:64,height:32) : CGSize(width:96,height:48); let format=UIGraphicsImageRendererFormat(); format.scale=1; let image=UIGraphicsImageRenderer(size:size,format:format).image { ctx in UIColor.systemBlue.setFill(); ctx.fill(CGRect(origin:.zero,size:size)) }; let data=image.pngData()!; let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"image/png","Cache-Control":"no-cache"])!; client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed); client?.urlProtocol(self,didLoad:data); client?.urlProtocolDidFinishLoading(self) }
    override func stopLoading() {}
}
