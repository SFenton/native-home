#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKServerUIPictureSurfaceView: UIView, UKGridMeasuring, UIGestureRecognizerDelegate {
    private let stage = UIView(), image = UKCachedImageView(), vectors = CALayer(), overlay = CALayer(), badges = UIView(), scrim = CALayer(), controls = UKMapControlsView()
    private let fallback = UILabel()
    private var regionLayers: [String: CAShapeLayer] = [:], regionKeys: [String: [Double]] = [:]
    private var pathLayers: [String: CAShapeLayer] = [:], pinLayers: [String: CALayer] = [:], handles: [CALayer] = []
    private var value: ServerUIPictureSurface?
    private weak var page: UKServerUIPage?
    private var mapControls: UKServerUIMapControls?
    private var geometry = SurfaceGeometry(width: 1,height: 1,aspect: 1)
    private var zones: [JSONValue] = [], draft: SurfaceRect?, gesture = SurfaceAreaEdit.Gesture.none, draw = false
    private var frameId: String?, activeFrame: String?, oldScroll: Bool?, scroll: UIScrollView?
    private var panStart = SurfacePoint(0,0), panOrigin = SurfacePoint(0,0), pinchAnchor = SurfacePoint(0,0), pinchScale = 1.0
    private var drag: UKSurfaceDragRecognizer!, pinch: UIPinchGestureRecognizer!, tap: UITapGestureRecognizer!, doubleTap: UITapGestureRecognizer!
    private(set) var debugPathBuildCount = 0, debugEntityWriteCount = 0
    override init(frame: CGRect) {
        super.init(frame: frame); clipsToBounds = true; layer.cornerCurve = .continuous
        stage.isUserInteractionEnabled = false; stage.addSubview(image); addSubview(stage)
        layer.addSublayer(vectors); vectors.zPosition = 5; layer.addSublayer(overlay); overlay.zPosition = 10; addSubview(badges); badges.layer.zPosition = 11; badges.isUserInteractionEnabled = false
        layer.addSublayer(scrim); scrim.zPosition = 15; scrim.backgroundColor = UIColor(red:38/255,green:38/255,blue:40/255,alpha:0.28).cgColor; scrim.isHidden = true
        addSubview(controls); controls.layer.zPosition = 20
        fallback.textAlignment = .center; fallback.numberOfLines = 0; fallback.textColor = .white; fallback.isHidden = true; addSubview(fallback)
        drag = UKSurfaceDragRecognizer(target:nil,action:nil); drag.delegate = self; drag.onStart = { [weak self] in self?.begin($0) }; drag.onChange = { [weak self] in self?.change($0) }; drag.onEnd = { [weak self] in self?.end() }; drag.onCancel = { [weak self] in self?.cancel() }; addGestureRecognizer(drag)
        pinch = UIPinchGestureRecognizer(target:self,action:#selector(pinched)); pinch.delegate = self; addGestureRecognizer(pinch)
        tap = UITapGestureRecognizer(target:self,action:#selector(tapped)); tap.delegate = self; addGestureRecognizer(tap)
        doubleTap = UITapGestureRecognizer(target:self,action:#selector(reset)); doubleTap.numberOfTapsRequired = 2; doubleTap.delegate = self; addGestureRecognizer(doubleTap)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func configure(_ value: ServerUIPictureSurface, page: UKServerUIPage) {
        self.value = value; self.page = page
        layer.cornerRadius = value.corner == .card ? 22 : 0
        accessibilityIdentifier = value.node.id
        let reader = page.renderer?.reader()
        let dark = traitCollection.userInterfaceStyle == .dark
        backgroundColor = value.background.map { color($0,dark) } ?? (dark ? UIColor(red:38/255,green:38/255,blue:40/255,alpha:1) : UKInk.moduleThin)
        if let reader { geometry.orientation = value.orientation; if let aspect = value.contentAspect?.evaluate(reader).json?.number { geometry.aspect = max(0.05,min(20,aspect)) } }
        if let imageValue = value.image, let reader {
            switch imageValue {
            case .entity(let source, let entity, let revision, let refresh):
                let id = source.flatMap { page.renderer?.bindings.entityID(for:$0,reader:reader).value } ?? entity?.evaluate(reader).json?.string
                let attribute = id.flatMap { page.context.store.entity($0).state?.attributes["entity_picture"]?.string }
                image.url = id.flatMap { id in page.context.connection.flatMap { $0.server }.flatMap { ServerUIEntityPictureURL.make(server:$0,entity:id,attribute:attribute) } }
                image.revision = revision?.evaluate(reader).json?.string; image.refreshInterval = refresh.map(TimeInterval.init)
            case .http(let ref, let refresh):
                let values = ref.params.mapValues { $0.evaluate(reader).json }; let params = values.compactMapValues { $0 }
                image.url = params.count == values.count ? page.context.connection.flatMap { $0.server }.flatMap { ServerUIHttpImageURL.make(server:$0,requestId:ref.requestId,params:params) } : nil
                image.refreshInterval = refresh.map(TimeInterval.init)
            }
        } else { image.url = nil }
        if let selection = value.selection, let reader {
            frameId = selection.frameId?.evaluate(reader).json?.string
            if frameId != activeFrame { cancel(); activeFrame = frameId }
            zones = reader.localState(selection.stateId)?.array ?? []
        }
        let unavailable = reader.flatMap { value.unavailableWhen?.evaluate($0) == .yes } ?? false
        fallback.isHidden = !unavailable && (value.image == nil || image.hasImage)
        fallback.text = unavailable ? value.unavailableText : value.loadingText
        let dimmed = reader.flatMap { value.dimmedWhen?.evaluate($0) == .yes } ?? false
        stage.alpha = dimmed ? 0.72 : 1; overlay.opacity = dimmed ? 0.72 : 1; badges.alpha = dimmed ? 0.72 : 1; scrim.isHidden = !dimmed
        drag.isEnabled = value.panZoom != nil || value.selection.map { $0.mode != .none } == true
        pinch.isEnabled = value.panZoom != nil; doubleTap.isEnabled = pinch.isEnabled; tap.isEnabled = value.layers.contains { $0.onRegionTap != nil }
        mapControls = UKServerUIMapControls(page:page,owner:value.node.id,onSurfaceCommand:{ [weak self] in self?.command($0) },surfaceCommandState:{ [weak self] in self?.commandState($0) ?? (false,false) })
        mapControls?.sender = self
        controls.onPress = { [weak self] id in guard let self, let button = self.value?.controls.flatMap(\.buttons).first(where:{ $0.id == id }) else { return }; self.mapControls?.press(button) }
        controls.apply(value.controls.map { .init(corner:$0.corner,axis:$0.axis,items:$0.buttons.compactMap { mapControls?.item($0) }) })
        if let reader { renderLayers(reader) }
        setNeedsLayout(); invalidateIntrinsicContentSize()
    }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { switch value?.size { case .height(let h)?: return h; case .ratio(let r)?: return width/r; default: return 220 } }
    override var intrinsicContentSize: CGSize { CGSize(width:UIView.noIntrinsicMetric,height:bounds.width > 0 ? gridHeight(forWidth:bounds.width) : UIView.noIntrinsicMetric) }
    override func layoutSubviews() {
        super.layoutSubviews(); stage.frame = bounds; image.frame = stage.bounds; overlay.frame = bounds; vectors.frame = bounds; scrim.frame = bounds; badges.frame = bounds; controls.frame = bounds; fallback.frame = bounds.insetBy(dx:20,dy:20)
        geometry.width = bounds.width; geometry.height = bounds.height; position()
    }
    private func color(_ ink: ServerUIInk, _ dark: Bool) -> UIColor { let c = ink.color(isDark:dark); return UIColor(red:CGFloat(c.rgb.red)/255,green:CGFloat(c.rgb.green)/255,blue:CGFloat(c.rgb.blue)/255,alpha:c.alpha) }
    private func point(_ raw: JSONValue?) -> SurfacePoint? { guard let a = raw?.array, a.count == 2, let x = a[0].number, let y = a[1].number else { return nil }; return .init(x,y) }
    private func rect(_ raw: JSONValue?) -> SurfaceRect? { guard let a = raw?.array, a.count == 4 else { return nil }; let v = a.compactMap(\.number); return v.count == 4 ? .init(v) : nil }
    private func renderLayers(_ reader: UKServerUIReader) {
        var regions = Set<String>(), paths = Set<String>(), pins = Set<String>()
        for layer in value?.layers ?? [] {
            if layer.visibility?.isShown(reader,previous:true) == false { continue }
            guard let items = layer.items.evaluate(reader).json?.array else { continue }
            for raw in items.prefix(layer.kind == .regions ? 128 : layer.kind == .paths ? 32 : 64) {
                let id = raw["id"]?.string ?? UUID().uuidString
                if layer.kind == .regions {
                    guard let rings = raw["polygons"]?.array?.prefix(64).map({ $0.array?.compactMap { point($0) } ?? [] }), rings.contains(where:{ $0.count >= 3 }) else { continue }
                    regions.insert(id); let key = rings.flatMap { $0.flatMap(\.array) }
                    let shape = regionLayers[id] ?? CAShapeLayer(); if regionLayers[id] == nil { regionLayers[id] = shape; vectors.addSublayer(shape) }
                    if regionKeys[id] != key {
                        regionKeys[id] = key; debugPathBuildCount += 1; let path = UIBezierPath(); for ring in rings where ring.count >= 3 { let points = ring.map { SurfacePoint($0.x*1000,$0.y*1000) }; path.move(to:.init(x:points[0].x,y:points[0].y)); for p in points.dropFirst() { path.addLine(to:.init(x:p.x,y:p.y)) }; path.close() }; shape.path = path.cgPath
                    }
                    let dark = traitCollection.userInterfaceStyle == .dark, selected = layer.selected?.evaluate(reader).json?.array?.contains(.string(id)) == true
                    shape.fillRule = .evenOdd; shape.fillColor = (selected ? layer.selectedStyle?.fill ?? layer.style.fill : layer.style.fill).map { color($0,dark).cgColor }; shape.strokeColor = (selected ? layer.selectedStyle?.stroke ?? layer.style.stroke : layer.style.stroke).map { color($0,dark).cgColor }; shape.lineWidth = ((selected ? layer.selectedStyle?.strokeWidth ?? layer.style.strokeWidth : layer.style.strokeWidth) ?? 1) / max(0.001,geometry.scale)
                } else if layer.kind == .paths {
                    guard let points = raw["points"]?.array?.compactMap({ point($0) }), points.count >= 2 else { continue }; paths.insert(id)
                    let shape = pathLayers[id] ?? CAShapeLayer(); if pathLayers[id] == nil { pathLayers[id] = shape; vectors.addSublayer(shape) }
                    let key = points.flatMap(\.array); if regionKeys[id] != key { regionKeys[id] = key; debugPathBuildCount += 1; let path = UIBezierPath(); let p = points.map { SurfacePoint($0.x*1000,$0.y*1000) }; path.move(to:.init(x:p[0].x,y:p[0].y)); for v in p.dropFirst() { path.addLine(to:.init(x:v.x,y:v.y)) }; shape.path = path.cgPath }
                    shape.fillColor = UIColor.clear.cgColor; shape.strokeColor = layer.style.stroke.map { color($0,traitCollection.userInterfaceStyle == .dark).cgColor }; shape.lineWidth = layer.style.strokeWidth ?? 1; shape.opacity = Float(layer.opacity ?? 1)
                } else if layer.kind == .pins, let p = point(raw["at"]) {
                    pins.insert(id); let pin = pinLayers[id] ?? CALayer(); if pinLayers[id] == nil { pinLayers[id] = pin; overlay.addSublayer(pin) }; let v = geometry.project(p); pin.frame = CGRect(x:v.x-6,y:v.y-6,width:12,height:12); pin.cornerRadius = 6; pin.backgroundColor = layer.tint.map { color($0,traitCollection.userInterfaceStyle == .dark).cgColor }
                }
            }
        }
        for (key, layer) in regionLayers where !regions.contains(key) { layer.removeFromSuperlayer(); regionLayers.removeValue(forKey:key); regionKeys.removeValue(forKey:key) }
        for (key, layer) in pathLayers where !paths.contains(key) { layer.removeFromSuperlayer(); pathLayers.removeValue(forKey:key); regionKeys.removeValue(forKey:key) }
        for (key, layer) in pinLayers where !pins.contains(key) { layer.removeFromSuperlayer(); pinLayers.removeValue(forKey:key) }
    }
    private func position() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let origin = geometry.project(.init(0,0)), x = geometry.project(.init(1,0)), y = geometry.project(.init(0,1)); vectors.transform = CATransform3DMakeAffineTransform(CGAffineTransform(a:(x.x-origin.x)/1000,b:(x.y-origin.y)/1000,c:(y.x-origin.x)/1000,d:(y.y-origin.y)/1000,tx:origin.x,ty:origin.y))
        if let reader = page?.renderer?.reader() { renderLayers(reader) }
        handles.forEach { $0.removeFromSuperlayer() }; handles = []
        for raw in zones {
            guard frameId == nil || raw["frameId"]?.string == frameId, let rect = rect(raw["rect"]) else { continue }
            for corner in rect.corners { let p = geometry.project(corner); let h = CALayer(); h.frame = CGRect(x:p.x-8,y:p.y-8,width:16,height:16); h.cornerRadius = 8; h.backgroundColor = UIColor.white.cgColor; h.borderWidth = 2; h.borderColor = UIColor.systemBlue.cgColor; overlay.addSublayer(h); handles.append(h) }
        }
        CATransaction.commit()
    }
    private func commandState(_ c: ServerUIPictureSurface.SurfaceCommand) -> (visible: Bool, enabled: Bool) {
        switch c { case .resetView: return (true,geometry.scale != 1 || geometry.pan != .init(0,0)); case .zoomIn: return (true,geometry.scale < (value?.panZoom?.maxScale ?? 1)); case .zoomOut: return (true,geometry.scale > (value?.panZoom?.minScale ?? 1)); case .toggleDraw: return (true,value?.selection?.mode != .none); case .clearZones: return (true,!zones.isEmpty) }
    }
    private func command(_ c: ServerUIPictureSurface.SurfaceCommand) {
        switch c { case .resetView: reset(); case .zoomIn: geometry = geometry.zoomAt(geometry.scale*1.5,anchor:.init(bounds.midX,bounds.midY),min:value?.panZoom?.minScale ?? 1,max:value?.panZoom?.maxScale ?? 10); case .zoomOut: geometry = geometry.zoomAt(geometry.scale/1.5,anchor:.init(bounds.midX,bounds.midY),min:value?.panZoom?.minScale ?? 1,max:value?.panZoom?.maxScale ?? 10); case .toggleDraw: draw.toggle(); case .clearZones: write([],"clear",-1,[]) }; position()
    }
    @objc private func reset() { geometry.scale = 1; geometry.pan = .init(0,0); position() }
    private func scrollGate(_ active: Bool) { if active { var v = superview; while let next = v { if let s = next as? UIScrollView { scroll = s; oldScroll = s.isScrollEnabled; s.isScrollEnabled = false; break }; v = next.superview } } else if let scroll, let oldScroll { scroll.isScrollEnabled = oldScroll; self.scroll = nil; self.oldScroll = nil } }
    private func begin(_ p: CGPoint) { guard !controls.point(inside:p,with:nil) else { return }; scrollGate(true); panStart = .init(p.x,p.y); panOrigin = geometry.pan; let point = geometry.unproject(panStart); gesture = SurfaceAreaEdit.begin(point,zones.compactMap { rect($0["rect"]) },draw:draw,geometry,pan:value?.panZoom != nil) }
    private func change(_ p: CGPoint) {
        let point = SurfacePoint(p.x,p.y)
        switch gesture {
        case .draw(let start): let q = geometry.unproject(point); draft = .init(min(start.x,q.x),min(start.y,q.y),max(start.x,q.x),max(start.y,q.y))
        case .move(let i, let origin, let start): let q = geometry.unproject(point); draft = SurfaceAreaEdit.move(origin,.init(q.x-start.x,q.y-start.y)); _ = i
        case .resize(_, let corner, let origin): draft = SurfaceAreaEdit.resize(origin,corner,geometry.unproject(point))
        case .pan: geometry.pan = geometry.clampPan(.init(panOrigin.x+point.x-panStart.x,panOrigin.y+point.y-panStart.y)); position()
        case .none: break
        }
    }
    private func end() { if let draft { let rect = SurfaceAreaEdit.commit(draft); var next = zones; if value?.selection?.mode == .single { next = [] }; if case .move(let i, _, _) = gesture { if next.indices.contains(i) { next[i] = zone(rect) } } else if case .resize(let i, _, _) = gesture { if next.indices.contains(i) { next[i] = zone(rect) } } else { next.append(zone(rect)) }; write(next,"draw",next.count-1,rect.array) }; draft = nil; gesture = .none; scrollGate(false) }
    private func cancel() { draft = nil; gesture = .none; scrollGate(false) }
    private func zone(_ rect: SurfaceRect) -> JSONValue { .object(["rect":.array(rect.array.map(JSONValue.number)),"frameId":.string(frameId ?? "")]) }
    private func write(_ next: [JSONValue], _ change: String, _ index: Int, _ rect: [Double]) {
        guard let selection = value?.selection, let page, let renderer = page.renderer else { return }
        debugEntityWriteCount += 1
        do { try renderer.localState.set(.list(next),for:selection.stateId) } catch { return }
        zones = next; if let action = selection.onZonesChange { let item = JSONValue.object(["change":.string(change),"index":.number(Double(index)),"rect":.array(rect.map(JSONValue.number)),"frameId":.string(frameId ?? ""),"count":.number(Double(next.count))]); renderer.activate(action,from:page,source:self,gestureScope:(item,index)) }; position()
    }
    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        let p = recognizer.location(in:self)
        switch recognizer.state { case .began: scrollGate(true); pinchAnchor = .init(p.x,p.y); pinchScale = geometry.scale; cancel(); case .changed: geometry = geometry.zoomAt(pinchScale*recognizer.scale,anchor:pinchAnchor,min:value?.panZoom?.minScale ?? 1,max:value?.panZoom?.maxScale ?? 10); position(); case .ended,.cancelled,.failed: scrollGate(false); default: break }
    }
    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard let page, let renderer = page.renderer, let reader = page.renderer?.reader() else { return }
        let p = recognizer.location(in:self), hit = geometry.unproject(.init(p.x,p.y))
        for layer in (value?.layers ?? []).reversed() where layer.onRegionTap != nil {
            let items = layer.items.evaluate(reader).json?.array ?? []
            for raw in items.reversed() {
                guard let id = raw["id"]?.string, let rings = raw["polygons"]?.array?.map({ $0.array?.compactMap { point($0) } ?? [] }), SurfaceGeometry.inRegion(hit,rings) else { continue }
                if layer.tapEnabledWhen?.evaluate(reader.scoped(item:raw,index:0)) == .no { continue }
                renderer.activate(layer.onRegionTap!,from:page,source:self,gestureScope:(.object(["id":.string(id),"label":.string(raw["label"]?.string ?? "")]),0)); return
            }
        }
    }
    override func willMove(toWindow newWindow: UIWindow?) { if newWindow == nil { cancel() }; super.willMove(toWindow:newWindow) }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { !controls.point(inside:touch.location(in:controls),with:nil) }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { (gestureRecognizer === drag && other === pinch) || (gestureRecognizer === pinch && other === drag) }
    func panZoom(_ scale: Double, _ x: Double, _ y: Double) { geometry.scale = scale; geometry.pan = geometry.clampPan(.init(x,y)); position() }
}
#endif
