import Foundation

public enum SurfaceAreaEdit {
    public enum Gesture: Equatable { case none, draw(SurfacePoint), move(Int, SurfaceRect, SurfacePoint), resize(Int, Int, SurfaceRect), pan }
    public static func clamp(_ v: Double, _ min: Double, _ max: Double) -> Double { Swift.max(min, Swift.min(max, v)) }
    public static func commit(_ rect: SurfaceRect, editable e: SurfaceRect = .whole, minimum m: SurfacePoint = .init(0.02,0.02)) -> SurfaceRect {
        let mw = min(m.x,e.x2-e.x1), mh = min(m.y,e.y2-e.y1)
        var x1 = clamp(min(rect.x1,rect.x2),e.x1,e.x2-mw), y1 = clamp(min(rect.y1,rect.y2),e.y1,e.y2-mh)
        var x2 = clamp(max(rect.x1,rect.x2),x1+mw,e.x2), y2 = clamp(max(rect.y1,rect.y2),y1+mh,e.y2)
        x1 = max(e.x1,ceil(x1*1e5-1e-8)/1e5); y1 = max(e.y1,ceil(y1*1e5-1e-8)/1e5)
        x2 = min(e.x2,floor(x2*1e5+1e-8)/1e5); y2 = min(e.y2,floor(y2*1e5+1e-8)/1e5)
        if x2-x1 < mw-1e-12 { if x1-1e-5 >= e.x1 { x1 -= 1e-5 } else { x2 += 1e-5 } }
        if y2-y1 < mh-1e-12 { if y1-1e-5 >= e.y1 { y1 -= 1e-5 } else { y2 += 1e-5 } }
        return .init((x1*1e5).rounded()/1e5,(y1*1e5).rounded()/1e5,(x2*1e5).rounded()/1e5,(y2*1e5).rounded()/1e5)
    }
    public static func move(_ rect: SurfaceRect, _ delta: SurfacePoint, _ e: SurfaceRect = .whole) -> SurfaceRect {
        let w = rect.x2-rect.x1, h = rect.y2-rect.y1, x = clamp(rect.x1+delta.x,e.x1,e.x2-w), y = clamp(rect.y1+delta.y,e.y1,e.y2-h)
        return .init(x,y,x+w,y+h)
    }
    public static func resize(_ rect: SurfaceRect, _ corner: Int, _ p: SurfacePoint, _ e: SurfaceRect = .whole, _ m: SurfacePoint = .init(0.02,0.02)) -> SurfaceRect {
        var r = rect
        if corner == 0 || corner == 3 { r.x1 = clamp(p.x,e.x1,r.x2-m.x) } else { r.x2 = clamp(p.x,r.x1+m.x,e.x2) }
        if corner < 2 { r.y1 = clamp(p.y,e.y1,r.y2-m.y) } else { r.y2 = clamp(p.y,r.y1+m.y,e.y2) }
        return r
    }
    public static func nudge(_ rect: SurfaceRect, _ direction: SurfacePoint, _ t: SurfaceGeometry, _ m: SurfacePoint = .init(0.02,0.02), _ e: SurfaceRect = .whole) -> SurfaceRect {
        var v = SurfacePoint(t.orientation.flipHorizontal ? -direction.x : direction.x, t.orientation.flipVertical ? -direction.y : direction.y)
        switch (360-t.orientation.rotationDegrees)%360 { case 90: v = .init(-v.y,v.x); case 180: v = .init(-v.x,-v.y); case 270: v = .init(v.y,-v.x); default: break }
        return move(rect,.init(v.x*max(0.02,m.x/2),v.y*max(0.02,m.y/2)),e)
    }
    public static func begin(_ p: SurfacePoint, _ zones: [SurfaceRect], draw: Bool, _ t: SurfaceGeometry, pan: Bool, editable: SurfaceRect = .whole, minimum: SurfacePoint = .init(0.02,0.02)) -> Gesture {
        guard p.x >= editable.x1 && p.x <= editable.x2 && p.y >= editable.y1 && p.y <= editable.y2 else { return pan ? .pan : .none }
        if draw { return .draw(p) }
        for (i,rect) in zones.enumerated().reversed() { let corner = t.handleHit(t.project(p),rect); if corner >= 0 { return .resize(i,corner,rect) } }
        for (i,rect) in zones.enumerated().reversed() where SurfaceGeometry.inside(p,rect) { return .move(i,rect,p) }
        return pan ? .pan : .none
    }
    public static func update(_ gesture: Gesture, _ point: SurfacePoint, editable: SurfaceRect = .whole, minimum: SurfacePoint = .init(0.02,0.02)) -> SurfaceRect? {
        switch gesture {
        case .draw(let start): return commit(.init(min(start.x,point.x),min(start.y,point.y),max(start.x,point.x),max(start.y,point.y)),editable:editable,minimum:minimum)
        case .move(_, let origin, let start): return move(origin,.init(point.x-start.x,point.y-start.y),editable)
        case .resize(_, let corner, let origin): return resize(origin,corner,point,editable,minimum)
        default: return nil
        }
    }
}
