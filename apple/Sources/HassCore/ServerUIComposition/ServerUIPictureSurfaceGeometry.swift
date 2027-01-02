import Foundation

public struct SurfacePoint: Equatable, Sendable {
    public var x: Double; public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public init(_ value: [Double]) { x = value[0]; y = value[1] }
    public var array: [Double] { [x, y] }
}

public struct SurfaceRect: Equatable, Sendable {
    public var x1: Double; public var y1: Double; public var x2: Double; public var y2: Double
    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2 }
    public init(_ value: [Double]) { self.init(value[0], value[1], value[2], value[3]) }
    public var array: [Double] { [x1, y1, x2, y2] }
    public var corners: [SurfacePoint] { [.init(x1,y1), .init(x2,y1), .init(x2,y2), .init(x1,y2)] }
    public static let whole = Self(0, 0, 1, 1)
}

public struct SurfaceGeometry: Equatable, Sendable {
    public typealias Orientation = ServerUIPictureSurface.Orientation
    public var width: Double; public var height: Double; public var aspect: Double
    public var orientation = Orientation(); public var scale = 1.0; public var pan = SurfacePoint(0, 0)
    public init(width: Double, height: Double, aspect: Double, orientation: Orientation = .init(), scale: Double = 1, pan: SurfacePoint = .init(0,0)) {
        self.width = width; self.height = height; self.aspect = aspect; self.orientation = orientation; self.scale = scale; self.pan = pan
    }
    private var ratio: (Double, Double) { orientation.rotationDegrees == 0 || orientation.rotationDegrees == 180 ? (aspect, 1) : (1, aspect) }
    private var unit: Double { min(width / ratio.0, height / ratio.1) * scale }
    private func rotate(_ p: SurfacePoint, _ r: Int) -> SurfacePoint {
        switch r { case 90: return .init(-p.y,p.x); case 180: return .init(-p.x,-p.y); case 270: return .init(p.y,-p.x); default: return p }
    }
    private func mirror(_ p: SurfacePoint) -> SurfacePoint { .init(orientation.flipHorizontal ? -p.x : p.x, orientation.flipVertical ? -p.y : p.y) }
    public func project(_ p: SurfacePoint) -> SurfacePoint {
        let v = mirror(rotate(.init((p.x - 0.5) * aspect * unit, (p.y - 0.5) * unit), orientation.rotationDegrees))
        return .init(width / 2 + pan.x + v.x, height / 2 + pan.y + v.y)
    }
    public func unproject(_ p: SurfacePoint) -> SurfacePoint {
        let v = rotate(mirror(.init(p.x - width / 2 - pan.x, p.y - height / 2 - pan.y)), (360 - orientation.rotationDegrees) % 360)
        return .init(v.x / (aspect * unit) + 0.5, v.y / unit + 0.5)
    }
    public var matrix: SurfaceAffine {
        let o = project(.init(0,0)), x = project(.init(1,0)), y = project(.init(0,1))
        return .init(a:(x.x-o.x)/(1000*aspect),b:(x.y-o.y)/(1000*aspect),c:(y.x-o.x)/1000,d:(y.y-o.y)/1000,e:o.x,f:o.y)
    }
    public func clampPan(_ p: SurfacePoint) -> SurfacePoint {
        let w = ratio.0 * unit, h = ratio.1 * unit
        let x = max(0, (w - min(width,w) * 0.25) / 2), y = max(0, (h - min(height,h) * 0.25) / 2)
        return .init(max(-x,min(x,p.x)), max(-y,min(y,p.y)))
    }
    public func zoomAt(_ scale: Double, anchor: SurfacePoint, min minimum: Double, max maximum: Double) -> Self {
        let before = unproject(anchor); var next = self; next.scale = min(maximum,max(minimum,scale)); let after = next.project(before)
        next.pan = next.clampPan(.init(pan.x + anchor.x - after.x, pan.y + anchor.y - after.y)); return next
    }
    public var hatchMirror: Bool { orientation.flipHorizontal != orientation.flipVertical }
    public func pinAngle(_ angle: Double) -> Double {
        let radians = angle * .pi / 180, p = mirror(rotate(.init(cos(radians),sin(radians)), orientation.rotationDegrees))
        return (atan2(p.y,p.x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
    public static func inRing(_ p: SurfacePoint, _ ring: [SurfacePoint]) -> Bool {
        guard ring.count >= 3 else { return false }; var inside = false; var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i], b = ring[j], dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx,dy)
            if length > 0 && abs((p.x-a.x)*dy-(p.y-a.y)*dx)/length <= 1e-9 && p.x >= min(a.x,b.x)-1e-9 && p.x <= max(a.x,b.x)+1e-9 && p.y >= min(a.y,b.y)-1e-9 && p.y <= max(a.y,b.y)+1e-9 { return true }
            if (a.y > p.y) != (b.y > p.y) && p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { inside.toggle() }; j = i
        }; return inside
    }
    public static func inRegion(_ p: SurfacePoint, _ rings: [[SurfacePoint]]) -> Bool { rings.reduce(false) { inside, ring in inRing(p,ring) ? !inside : inside } }
    public static func inside(_ p: SurfacePoint, _ r: SurfaceRect) -> Bool { p.x >= r.x1 && p.x <= r.x2 && p.y >= r.y1 && p.y <= r.y2 }
    public func handleHit(_ p: SurfacePoint, _ rect: SurfaceRect) -> Int {
        var index = -1; var distance = 22.0
        for (i, corner) in rect.corners.enumerated() { let v = project(corner), d = hypot(p.x-v.x,p.y-v.y); if d <= distance && (index < 0 || d < distance) { index = i; distance = d } }
        return index
    }
}
