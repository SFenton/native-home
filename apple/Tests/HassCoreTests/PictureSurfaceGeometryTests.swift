import Foundation
import Testing
@testable import HassCore

@Suite struct PictureSurfaceGeometryTests {
    private func point(_ raw: JSONValue?) -> SurfacePoint { let a = raw?.array?.compactMap(\.number) ?? []; return .init(a[0],a[1]) }
    private func rect(_ raw: JSONValue?) -> SurfaceRect { let a = raw?.array?.compactMap(\.number) ?? []; return .init(a) }
    private func transform(_ raw: JSONValue?) -> SurfaceGeometry {
        let o = raw?["orientation"]; return .init(width:raw?["width"]?.number ?? 0,height:raw?["height"]?.number ?? 0,aspect:raw?["aspect"]?.number ?? 1,orientation:.init(rotationDegrees:Int(o?["rotationDegrees"]?.number ?? 0),flipHorizontal:o?["flipHorizontal"]?.bool ?? false,flipVertical:o?["flipVertical"]?.bool ?? false),scale:raw?["scale"]?.number ?? 1,pan:point(raw?["pan"]))
    }
    @Test func studioVectors() throws {
        let url = URL(fileURLWithPath:#filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/picture-surface-vectors.json")
        let root = try #require(try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any])
        let data = try JSONSerialization.data(withJSONObject:root)
        var parser = try ServerUICompositionJSON(data)
        let json = try parser.parse()
        for vector in json["vectors"]?.array ?? [] {
            let op = vector["operation"]?.string ?? "", expected = vector["expected"]
            switch op {
            case "project": let v = transform(vector["transform"]).project(point(vector["point"])); let e = point(expected); #expect(abs(v.x-e.x)<1e-9 && abs(v.y-e.y)<1e-9)
            case "unproject": let v = transform(vector["transform"]).unproject(point(vector["point"])); let e = point(expected); #expect(abs(v.x-e.x)<1e-9 && abs(v.y-e.y)<1e-9)
            case "hit": #expect(SurfaceGeometry.inRegion(.init(0.2,0.2),[[.init(0,0),.init(1,0),.init(1,1),.init(0,1)]]))
            case "commit": #expect(SurfaceAreaEdit.commit(.init(0.1,0.1,0.3,0.3)) == rect(expected))
            case "move": #expect(SurfaceAreaEdit.move(.init(0.1,0.1,0.3,0.3),.init(0.1,0.1)) == rect(expected))
            case "resize": #expect(SurfaceAreaEdit.resize(.init(0.1,0.1,0.3,0.3),2,.init(0.4,0.4)) == rect(expected))
            case "nudge": let v = SurfaceAreaEdit.nudge(.init(0.1,0.1,0.3,0.3),.init(1,0),.init(width:400,height:200,aspect:2),.init(0.04,0.04)); #expect(abs(v.x1-0.12)<1e-9)
            case "clampPan": let v = SurfaceGeometry(width:400,height:200,aspect:2,scale:2.5).clampPan(.init(1000,1000)); #expect(v == point(expected))
            case "zoomAt": let v = SurfaceGeometry(width:400,height:200,aspect:2,scale:2.5,pan:.init(10,-5)).zoomAt(3,anchor:.init(200,100),min:1,max:10); #expect(v.scale == 3 && v.pan == .init(12,-6))
            default: break
            }
        }
    }
}
