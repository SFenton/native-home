#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKServerUIPictureSurfaceView: UIView, UKGridMeasuring, UIGestureRecognizerDelegate {
    private let stage = UIView(), image = UKCachedImageView(contentMode:.scaleToFill), vectors = CALayer(), overlay = CALayer(), badges = UIView(), scrim = CALayer(), controls = UKMapControlsView(), fallback = UILabel()
    private var regionLayers: [String: CAShapeLayer] = [:], pathLayers: [String: CAShapeLayer] = [:], hatchLayers: [String: CAShapeLayer] = [:], hatchContainers: [String: CALayer] = [:], pinLayers: [String: CALayer] = [:], badgeViews: [String: UILabel] = [:], labelViews: [String: UILabel] = [:], zoneLayers: [CALayer] = []
    private var hatchPaths: [String: CGPath] = [:]
    private var pinBitmaps: [String: CGImage] = [:]
    private var regionKeys: [String: [Double]] = [:], pathKeys: [String: [Double]] = [:], hatchKeys: [String: String] = [:]
    private var hitRegions: [(String,String,[[SurfacePoint]],ServerUIPictureSurface.Layer,JSONValue)] = [], pinRecords: [(String,SurfacePoint,JSONValue,ServerUIPictureSurface.Layer)] = []
    private var value: ServerUIPictureSurface?, reader: (any ServerUIReading)?
    private weak var page: UKServerUIPage?
    private var mapControls: UKServerUIMapControls?, geometry = SurfaceGeometry(width:1,height:1,aspect:1)
    private var zones: [JSONValue] = [], draft: SurfaceRect?, gesture = SurfaceAreaEdit.Gesture.none, draw = false
    private var frameId: String?, activeFrame: String?, savedScrollEnabled: Bool?, scroll: UIScrollView?, activeScrollGates = Set<String>(), failed = false, naturalAspect: Double?, aspectValid = true, aspectLoading = false
    private var panStart = SurfacePoint(0,0), panOrigin = SurfacePoint(0,0), pinchAnchor = SurfacePoint(0,0), pinchScale = 1.0
    private var drag: UKSurfaceDragRecognizer!, pinch: UIPinchGestureRecognizer!, tap: UITapGestureRecognizer!, doubleTap: UITapGestureRecognizer!
    private var visibleLayers: [String: Bool] = [:]
    private var minimumScale = 1.0
    private var renderedAspect: Double?
    private var stageUnit: Double { let m=geometry.matrix; return max(0.001,hypot(m.a,m.b)) }
    var onCommit: ((String,Int,[Double])->Void)?
    var onCommitPayload: ((JSONValue)->Void)?
    var onRegion: ((String,String)->Void)?
    var onRegionPayload: ((JSONValue)->Void)?
    private(set) var debugPathBuildCount = 0, debugEntityWriteCount = 0
    private var ready: Bool { !unavailable && !(value?.image != nil && !image.hasImage) && aspectValid }
    private var unavailable: Bool { reader.flatMap { value?.unavailableWhen?.evaluate($0) == .yes } ?? false }
    private var editable: Bool { frameAvailable && value?.selection.map { $0.mode != .none } == true }
    private var frameAvailable: Bool { guard let selection=value?.selection else { return false }; if selection.frameId == nil { return true }; return frameId.map { !$0.isEmpty } ?? false }
    private var boundsRect: SurfaceRect { reader.flatMap { value?.selection?.editable?.evaluate($0).json }.flatMap(rect) ?? .whole }
    private var minimum: SurfacePoint { reader.flatMap { value?.selection?.minimumSize?.evaluate($0).json }.flatMap(point) ?? .init(0.02,0.02) }
    private var live: [(Int,JSONValue,SurfaceRect)] { guard frameAvailable else { return [] }; return zones.enumerated().compactMap { i,z in guard let r = rect(z["rect"]), value?.selection?.frameId == nil || z["frameId"]?.string == frameId else { return nil }; return (i,z,r) } }
    override init(frame: CGRect) {
        super.init(frame:frame); clipsToBounds=true; layer.cornerCurve = .continuous
        stage.isUserInteractionEnabled=false; stage.layer.anchorPoint = .zero; stage.layer.position = .zero; stage.addSubview(image); stage.layer.addSublayer(vectors); addSubview(stage)
        layer.addSublayer(overlay); overlay.zPosition=10; addSubview(badges); badges.layer.zPosition=11; badges.isUserInteractionEnabled=false
        layer.addSublayer(scrim); scrim.zPosition=15; scrim.backgroundColor=UIColor(red:38/255,green:38/255,blue:40/255,alpha:0.28).cgColor; scrim.isHidden=true
        addSubview(controls); controls.layer.zPosition=20; fallback.textAlignment = .center; fallback.numberOfLines=0; fallback.textColor = .white; fallback.isHidden=true; fallback.layer.zPosition=25; addSubview(fallback)
        image.onStateChange={ [weak self] done,size in guard let self else { return }; if let size, size.height>0 { self.naturalAspect=size.width/size.height; self.failed=false; if self.value?.contentAspect == nil { self.geometry.aspect=max(0.05,min(20,size.width/size.height)) } } else if done, !self.image.hasImage { self.failed=true }; self.state(); self.setNeedsLayout() }
        drag=UKSurfaceDragRecognizer(target:nil,action:nil); drag.delegate=self; drag.onStart={ [weak self] in self?.begin($0) }; drag.onChange={ [weak self] in self?.change($0) }; drag.onEnd={ [weak self] in self?.end() }; drag.onCancel={ [weak self] in self?.cancel() }; addGestureRecognizer(drag)
        pinch=UIPinchGestureRecognizer(target:self,action:#selector(pinched)); pinch.delegate=self; addGestureRecognizer(pinch)
        tap=UKSurfaceTapRecognizer(target:nil,action:nil); (tap as? UKSurfaceTapRecognizer)?.onRecognize={ [weak self] point in self?.tapAt(point) }; tap.delegate=self; addGestureRecognizer(tap)
        doubleTap=UITapGestureRecognizer(target:self,action:#selector(reset)); doubleTap.numberOfTapsRequired=2; doubleTap.delegate=self; addGestureRecognizer(doubleTap)
    }
    @available(*, unavailable) required init?(coder:NSCoder) { fatalError() }
    func configure(_ value:ServerUIPictureSurface,page:UKServerUIPage) { self.page=page; configure(value,reader:page.renderer?.reader(),controls:true) }
    func configure(_ value:ServerUIPictureSurface,reader:(any ServerUIReading)?=nil,controls useControls:Bool=false) {
        self.value=value; self.reader=reader; geometry.orientation=value.orientation; let minScale=value.panZoom?.minScale ?? 1; if minimumScale != minScale { geometry.scale=minScale; geometry.pan = .init(0,0); minimumScale=minScale }; layer.cornerRadius=value.corner == .card ? 22 : 0; accessibilityIdentifier=value.node.id
        let dark=traitCollection.userInterfaceStyle == .dark; backgroundColor=value.background.map { color($0,dark,reader) } ?? (dark ? UIColor(red:38/255,green:38/255,blue:40/255,alpha:1) : UKInk.moduleThin)
        if let operand=value.contentAspect { let raw=reader.flatMap { operand.evaluate($0).json }; aspectValid=raw?.number.map { $0.isFinite && $0>=0.05 && $0<=20 } ?? false; aspectLoading = reader.flatMap { if case .loading = operand.evaluate($0) { return true }; return false } ?? false; if let n=raw?.number, aspectValid { geometry.aspect=n } } else { aspectValid=true; if let n=naturalAspect { geometry.aspect=max(0.05,min(20,n)) } }
        if let source=value.image, let reader {
            switch source {
            case .entity(let source,let entity,let revision,let refresh):
                let id=source.flatMap { page?.renderer?.bindings.entityID(for:$0,reader:reader as? UKServerUIReader).value } ?? entity?.evaluate(reader).json?.string
                let attr=id.flatMap { page?.context.store.entity($0).state?.attributes["entity_picture"]?.string }; let url=id.flatMap { id in page?.context.connection.flatMap { $0.server }.flatMap { ServerUIEntityPictureURL.make(server:$0,entity:id,attribute:attr) } }; if image.url != url { failed=false; naturalAspect=nil }; image.url=url; image.revision=revision.flatMap { revisionValue($0.evaluate(reader).json) }; image.refreshInterval=refresh.map(TimeInterval.init)
            case .http(let ref,let refresh):
                let values=ref.params.mapValues { $0.evaluate(reader).json }; let params=values.compactMapValues { $0 }; let url=params.count==values.count ? page?.context.connection.flatMap { $0.server }.flatMap { ServerUIHttpImageURL.make(server:$0,requestId:ref.requestId,params:params) } : nil; if image.url != url { failed=false; naturalAspect=nil }; image.url=url; image.refreshInterval=refresh.map(TimeInterval.init)
            }
        } else if value.image==nil { image.url=nil; failed=false }
        if let selection=value.selection { frameId=reader.flatMap { selection.frameId?.evaluate($0).json?.string }; if frameId != activeFrame { cancel(); activeFrame=frameId }; zones=reader?.localState(selection.stateId)?.array ?? [] }
        if useControls,let page { mapControls=UKServerUIMapControls(page:page,owner:value.node.id,onSurfaceCommand:{ [weak self] in self?.command($0) },surfaceCommandState:{ [weak self] in self?.commandState($0) ?? (false,false,false) }); mapControls?.sender=self; controls.onPress={ [weak self] id in guard let self,let b=self.value?.controls.flatMap(\.buttons).first(where:{ $0.id==id }) else { return }; self.mapControls?.press(b) }; refreshControls() }
        state(); renderLayers(); setNeedsLayout(); invalidateIntrinsicContentSize()
    }
    var imageIsLoaded: Bool { image.hasImage }
    func setImageSource(_ url:URL,pipeline:ImagePipeline) { image.pipeline=pipeline; image.url=url }
    func setImage(_ image:UIImage) { self.image.setDecoded(image); naturalAspect=image.size.width/image.size.height; failed=false; state(); setNeedsLayout() }
    func setRecords(_ id:String,_ records:[JSONValue]) { overrides[id]=records; renderLayers(); position() }
    private var overrides:[String:[JSONValue]]=[:]
    private func state() {
        let ready=self.ready, dimmed=reader.flatMap { value?.dimmedWhen?.evaluate($0) == .yes } ?? false
        fallback.isHidden=ready
        if unavailable { fallback.text=value?.unavailableText }
        else if value?.image != nil && !image.hasImage { fallback.text=failed ? value?.unavailableText : value?.loadingText }
        else if value?.contentAspect != nil && !aspectValid { fallback.text=aspectLoading ? value?.loadingText : value?.unavailableText }
        else { fallback.text=nil }
        stage.isHidden = !ready; overlay.isHidden = !ready; badges.isHidden = !ready; stage.alpha=dimmed ? 0.72 : 1; overlay.opacity=dimmed ? 0.72 : 1; badges.alpha=dimmed ? 0.72 : 1; scrim.isHidden = !dimmed || !ready
        drag.isEnabled=ready && (value?.panZoom != nil || editable); pinch.isEnabled=ready && value?.panZoom != nil; doubleTap.isEnabled=pinch.isEnabled; tap.isEnabled=ready && value?.layers.contains { $0.onRegionTap != nil } == true
        refreshControls(); accessibilityElements=nil
    }
    private func refreshControls() { guard let value else { return }; if let mapControls { controls.apply(value.controls.map { .init(corner:$0.corner,axis:$0.axis,items:$0.buttons.compactMap { mapControls.item($0) }) }); controls.layoutIfNeeded(); return }; controls.onPress={ [weak self] id in guard let self,let button=self.value?.controls.flatMap(\.buttons).first(where:{ $0.id==id }),case .surface(let command)=button.action else { return }; self.command(command) }; controls.apply(value.controls.map { .init(corner:$0.corner,axis:$0.axis,items:$0.buttons.map { .init(id:$0.id,symbol:$0.look.icon.name,label:$0.look.label,hint:$0.hint,value:nil,identifier:$0.identifier,isEnabled:commandStateForButton($0),selected:commandSelectedForButton($0)) }) }); controls.layoutIfNeeded() }
    private func commandSelectedForButton(_ b:ServerUIMapControlButton)->Bool { if case .surface(let c)=b.action { return commandState(c).selected }; return false }
    private func commandStateForButton(_ b:ServerUIMapControlButton)->Bool { if case .surface(let c)=b.action { return commandState(c).enabled }; return true }
    func gridHeight(forWidth width:CGFloat)->CGFloat { switch value?.size { case .height(let h)?: return h; case .ratio(let r)?: return width/r; default:return 220 } }
    override var intrinsicContentSize:CGSize { CGSize(width:UIView.noIntrinsicMetric,height:bounds.width>0 ? gridHeight(forWidth:bounds.width) : UIView.noIntrinsicMetric) }
    override func layoutSubviews() { super.layoutSubviews(); geometry.width=bounds.width; geometry.height=bounds.height; let w=1000*geometry.aspect; stage.bounds=CGRect(x:0,y:0,width:w,height:1000); image.frame=stage.bounds; vectors.frame=stage.bounds; overlay.frame=bounds; scrim.frame=bounds; badges.frame=bounds; controls.frame=bounds; fallback.frame=bounds.insetBy(dx:20,dy:20); position() }
    private func color(_ ink:ServerUIRuledInk,_ dark:Bool,_ reader:(any ServerUIReading)?=nil)->UIColor { color(reader.map { ink.resolve($0) } ?? ink.ink,dark) }
    private func revisionValue(_ raw:JSONValue?)->String? { guard let raw else { return nil }; switch raw { case .string(let value): return value; case .bool(let value): return value ? "true" : "false"; case .number(let value): guard value.isFinite else { return nil }; if value.rounded(.towardZero)==value,abs(value)<1e15 { return String(format:"%.0f",value) }; return String(value); default:return nil } }
    private func color(_ ink:ServerUIInk,_ dark:Bool)->UIColor { let c=ink.color(isDark:dark); return UIColor(red:CGFloat(c.rgb.red)/255,green:CGFloat(c.rgb.green)/255,blue:CGFloat(c.rgb.blue)/255,alpha:c.alpha) }
    private func point(_ raw:JSONValue?)->SurfacePoint? { guard let a=raw?.array,a.count==2,let x=a[0].number,let y=a[1].number,x.isFinite,y.isFinite else { return nil }; return .init(x,y) }
    private func rect(_ raw:JSONValue?)->SurfaceRect? { guard let a=raw?.array,a.count==4 else { return nil }; let v=a.compactMap(\.number); guard v.count==4,v.allSatisfy(\.isFinite),v[0]<v[2],v[1]<v[3] else { return nil }; return .init(v) }
    private func ring(_ raw:JSONValue)->[SurfacePoint]? { guard let a=raw.array,a.count>=3 else { return nil }; let p=a.compactMap { point($0) }; return p.count==a.count ? p : nil }
    private func layerVisible(_ layer:ServerUIPictureSurface.Layer)->Bool { guard let visibility=layer.visibility, let reader else { return true }; let shown=visibility.isShown(reader,previous:visibleLayers[layer.id]); visibleLayers[layer.id]=shown; return shown }
    private func records(_ layer:ServerUIPictureSurface.Layer)->[JSONValue] { if let values=overrides[layer.id] { return values }; return reader.flatMap { layer.items.evaluate($0).json?.array } ?? [] }
    private func renderLayers() {
        var regions=Set<String>(),paths=Set<String>(),pins=Set<String>(),badgesSeen=Set<String>(),labelsSeen=Set<String>(),hatchesSeen=Set<String>(); hitRegions=[]; pinRecords=[]
        for (layerIndex,layer) in (value?.layers ?? []).enumerated() where layerVisible(layer) {
            var seen=Set<String>(), points=0, count=0, pinCount=0; let cap=layer.kind == .regions ? 128 : layer.kind == .paths ? 32 : 64
            for raw in records(layer) {
                guard count<cap,raw.isObject else { continue }; let id=raw["id"]?.string
                if layer.kind != .paths && id==nil { continue }; if let id,seen.contains(id) { continue }; let key="\(layer.id):\(id ?? String(count))"
                if layer.kind == .regions {
                    guard let ringsRaw=raw["polygons"]?.array else { continue }; let rings=ringsRaw.prefix(64).compactMap(ring); guard !rings.isEmpty else { continue }; let cost=rings.reduce(0) { $0+$1.count }; if points+cost>8192 { continue }; points+=cost; if let id { seen.insert(id) }; regions.insert(key)
                    let shape=regionLayers[key] ?? CAShapeLayer(); shape.zPosition=CGFloat(layerIndex)*1000.0+CGFloat(count); count+=1; if regionLayers[key]==nil { regionLayers[key]=shape; vectors.addSublayer(shape) }; let geometryKey=rings.flatMap { $0.flatMap(\.array) }
                    if regionKeys[key] != geometryKey { regionKeys[key]=geometryKey; debugPathBuildCount+=1; let path=UIBezierPath(); for ring in rings { let p=ring.map { CGPoint(x:$0.x*1000*geometry.aspect,y:$0.y*1000) }; path.move(to:p[0]); for v in p.dropFirst() { path.addLine(to:v) }; path.close() }; shape.path=path.cgPath }
                    let dark=traitCollection.userInterfaceStyle == .dark, itemReader=reader?.scoped(item:raw,index:count-1); let selected=layer.selected.flatMap { reader?.evaluate($0) }?.array?.firstIndex(of:.string(id ?? key)); let base=layer.style, selectedStyle=selected != nil ? layer.selectedStyle : nil
                    shape.fillRule = .evenOdd; shape.fillColor=(selectedStyle?.fill ?? base.fill).map { color($0,dark,itemReader).cgColor }; shape.strokeColor=(selectedStyle?.stroke ?? base.stroke).map { color($0,dark,itemReader).cgColor }; shape.lineWidth=((selectedStyle?.strokeWidth ?? base.strokeWidth) ?? 1)/stageUnit; shape.lineDashPattern=(selectedStyle?.dash ?? base.dash).map { $0.map { NSNumber(value:$0/stageUnit) } }; shape.lineCap = .round; shape.lineJoin = .round
                    if let hatch=selectedStyle?.hatch ?? base.hatch {
                        hatchesSeen.insert(key)
                        let h=hatchLayers[key] ?? CAShapeLayer(); h.zPosition=CGFloat(layerIndex)*1000.0+CGFloat(count-1)+0.5
                        if hatchLayers[key]==nil { hatchLayers[key]=h; vectors.addSublayer(h) }
                        h.frame=vectors.bounds; h.anchorPoint = .zero; h.position = .zero
                        let ringHash=rings.flatMap { $0.flatMap(\.array) }.map { String(describing:$0) }.joined(separator:",")
                        let baseUnit=max(0.001,hypot(geometry.matrix.a,geometry.matrix.b)/geometry.scale)
                        let quantized=Int((geometry.scale*10).rounded())
                        let hash="\(hatch.spacing)-\(geometry.hatchMirror)-\(quantized)-\(ringHash)-\(geometry.width)-\(geometry.height)"
                        if hatchKeys[key] != hash {
                            hatchKeys[key]=hash
                            let scale=Double(quantized)/10
                            if hatchPaths[hash] == nil {
                                let maximum=value?.panZoom?.maxScale ?? 10
                                for bucket in 10...Int(maximum*10) {
                                    let q=Double(bucket)/10
                                    let cacheKey="\(hatch.spacing)-\(geometry.hatchMirror)-\(bucket)-\(ringHash)-\(geometry.width)-\(geometry.height)"
                                    if hatchPaths[cacheKey] == nil { hatchPaths[cacheKey]=hatchPath(rings,spacing:hatch.spacing,scale:q,baseUnit:baseUnit,mirror:geometry.hatchMirror); debugPathBuildCount+=1 }
                                }
                            }
                            h.path=hatchPaths[hash] ?? hatchPath(rings,spacing:hatch.spacing,scale:scale,baseUnit:baseUnit,mirror:geometry.hatchMirror)
                        }
                        let mask=CAShapeLayer(); mask.frame=vectors.bounds; mask.anchorPoint = .zero; mask.position = .zero; mask.path=shape.path; mask.fillRule = .evenOdd; mask.fillColor=UIColor.black.cgColor; h.mask=mask
                        h.fillColor=UIColor.clear.cgColor; h.strokeColor=color(hatch.ink,dark,itemReader).cgColor; h.lineWidth=max(0.5,2.0/geometry.scale)/baseUnit
                    }
                    if layer.onRegionTap != nil { hitRegions.append((id ?? key,raw["label"]?.string ?? "",rings,layer,raw)) }
                    let badge: String?; if case .value(let operand)? = layer.badge { badge=reader?.scoped(item:raw,index:count-1).evaluate(operand)?.string } else if layer.badge == .selectionOrder, let selected { badge="\(selected+1)" } else { badge=nil }
                    let first=rings[0], center=point(raw["center"]) ?? .init(first.reduce(0) { $0+$1.x }/Double(first.count),first.reduce(0) { $0+$1.y }/Double(first.count)), p=geometry.project(center)
                    if let badge { let b=badgeViews[key] ?? UILabel(); if badgeViews[key]==nil { badgeViews[key]=b; badges.addSubview(b) }; badgesSeen.insert(key); b.text=badge; b.textAlignment = .center; b.font = .systemFont(ofSize:12,weight:.bold); b.textColor=dark ? .white : UIColor(red:20/255,green:20/255,blue:20/255,alpha:1); b.backgroundColor=dark ? UIColor(red:20/255,green:20/255,blue:20/255,alpha:1) : .white; b.layer.cornerRadius=11; b.clipsToBounds=true; b.isAccessibilityElement=false; b.frame=CGRect(x:p.x-11,y:p.y-11,width:22,height:22) }
                    if layer.showsLabel,let label=raw["label"]?.string,!label.isEmpty { labelsSeen.insert(key); let l=labelViews[key] ?? UILabel(); if labelViews[key]==nil { labelViews[key]=l; badges.addSubview(l) }; l.text=label; l.font = .systemFont(ofSize:11,weight:.semibold); l.textColor = selected != nil ? UIColor(red:20/255,green:20/255,blue:20/255,alpha:1) : .white; l.textAlignment = .center; l.isAccessibilityElement=false; l.frame=CGRect(x:p.x-48,y:p.y+(badge == nil ? -9 : 13),width:96,height:18) }

                } else if layer.kind == .paths {
                    guard let a=raw["points"]?.array,a.count>=2 else { continue }; let p=a.compactMap { point($0) }; guard p.count==a.count,points+p.count<=8192 else { continue }; points+=p.count; if let id { seen.insert(id) }; paths.insert(key); let shape=pathLayers[key] ?? CAShapeLayer(); shape.zPosition=CGFloat(layerIndex)*1000.0+CGFloat(count); count+=1; if pathLayers[key]==nil { pathLayers[key]=shape; vectors.addSublayer(shape) }; let geometryKey=p.flatMap(\.array); if pathKeys[key] != geometryKey { pathKeys[key]=geometryKey; debugPathBuildCount+=1; let path=UIBezierPath(); let pts=p.map { CGPoint(x:$0.x*1000*geometry.aspect,y:$0.y*1000) }; path.move(to:pts[0]); for v in pts.dropFirst() { path.addLine(to:v) }; shape.path=path.cgPath }; shape.fillColor=UIColor.clear.cgColor; shape.strokeColor=layer.style.stroke.map { color($0,traitCollection.userInterfaceStyle == .dark,reader?.scoped(item:raw,index:count-1)).cgColor }; shape.lineWidth=(layer.style.strokeWidth ?? 1)/stageUnit; shape.lineDashPattern=layer.style.dash.map { $0.map { NSNumber(value:$0/stageUnit) } }; shape.opacity=Float(layer.opacity ?? 1); shape.lineCap = .round; shape.lineJoin = .round
                } else if let p=point(raw["at"]),let id { guard seen.insert(id).inserted else { continue }; count+=1; pins.insert(key); pinRecords.append((id,p,raw,layer)); let pin=pinLayers[key] ?? CALayer(); pin.zPosition=CGFloat(layerIndex)*1000.0+CGFloat(pinCount); pinCount+=1; if pinLayers[key]==nil { pinLayers[key]=pin; overlay.addSublayer(pin) }; let size=layer.size ?? 12; let v=geometry.project(p); pin.frame=CGRect(x:v.x-size/2,y:v.y-size/2,width:size,height:size); pin.cornerRadius=size/2; pin.backgroundColor=layer.disc.map { color($0,traitCollection.userInterfaceStyle == .dark,reader?.scoped(item:raw,index:count-1)).cgColor }; pin.borderColor=layer.halo.map { color($0,traitCollection.userInterfaceStyle == .dark,reader?.scoped(item:raw,index:count-1)).cgColor }; pin.borderWidth=layer.halo == nil ? 0 : 2
                    pin.sublayers?.forEach { $0.removeFromSuperlayer() }; let symbol=layer.symbol?.resolve(reader?.scoped(item:raw,index:count-1)) ?? raw["symbol"]?.string; if let symbol,let img=UIImage(systemName:symbol) { let tint=layer.tint.map { color($0,traitCollection.userInterfaceStyle == .dark,reader?.scoped(item:raw,index:count-1)) } ?? .white; let key="\(symbol):\(UIScreen.main.scale):\(tint.cgColor.components?.map { String(describing:$0) }.joined(separator:",") ?? "")"; if pinBitmaps[key]==nil { let format=UIGraphicsImageRendererFormat(); format.scale=UIScreen.main.scale; let bitmap=UIGraphicsImageRenderer(size:img.size,format:format).image { _ in tint.setFill(); img.withTintColor(tint,renderingMode:.alwaysOriginal).draw(in:CGRect(origin:.zero,size:img.size)) }; pinBitmaps[key]=bitmap.cgImage }; let l=CALayer(); l.frame=pin.bounds.insetBy(dx:3,dy:3); l.contents=pinBitmaps[key]; pin.addSublayer(l) }; if let angle=raw["angle"]?.number,angle.isFinite { let arrow=CAShapeLayer(),path=UIBezierPath(); path.move(to:CGPoint(x:size/2,y:0)); path.addLine(to:CGPoint(x:size/2-3,y:7)); path.addLine(to:CGPoint(x:size/2+3,y:7)); path.close(); arrow.path=path.cgPath; arrow.fillColor=layer.tint.map { color($0,traitCollection.userInterfaceStyle == .dark,reader?.scoped(item:raw,index:count-1)).cgColor }; arrow.position=CGPoint(x:size/2,y:size/2); arrow.bounds=CGRect(x:0,y:0,width:size,height:size); arrow.transform=CATransform3DMakeRotation(geometry.pinAngle(angle) * .pi / 180,0,0,1); pin.addSublayer(arrow) }
                }
            }
        }
        for (k,l) in hatchLayers where !hatchesSeen.contains(k) { l.removeFromSuperlayer(); hatchContainers[k]?.removeFromSuperlayer(); hatchContainers.removeValue(forKey:k); hatchLayers.removeValue(forKey:k); hatchKeys.removeValue(forKey:k) }
        for (k,l) in regionLayers where !regions.contains(k) { l.removeFromSuperlayer(); regionLayers.removeValue(forKey:k); regionKeys.removeValue(forKey:k) }
        for (k,l) in pathLayers where !paths.contains(k) { l.removeFromSuperlayer(); pathLayers.removeValue(forKey:k); pathKeys.removeValue(forKey:k) }
        for (k,l) in pinLayers where !pins.contains(k) { l.removeFromSuperlayer(); pinLayers.removeValue(forKey:k) }
        for (k,l) in badgeViews where !badgesSeen.contains(k) { l.removeFromSuperview(); badgeViews.removeValue(forKey:k) }
        for (k,l) in labelViews where !labelsSeen.contains(k) { l.removeFromSuperview(); labelViews.removeValue(forKey:k) }
    }
    private func hatchPath(_ rings:[[SurfacePoint]],spacing:Double,scale:Double,baseUnit:Double,mirror:Bool)->CGPath {
        let path=UIBezierPath(), outer=rings[0]
        let minX=outer.map(\.x).min()!*1000*geometry.aspect, maxX=outer.map(\.x).max()!*1000*geometry.aspect
        let minY=outer.map(\.y).min()!*1000, maxY=outer.map(\.y).max()!*1000
        let step=spacing/max(0.001,scale*baseUnit), span=maxY-minY
        var x=minX-span
        while x<maxX+span { let y=mirror ? maxY : minY, slope=mirror ? -1.0 : 1.0; path.move(to:CGPoint(x:x,y:y)); path.addLine(to:CGPoint(x:x+span,y:y+slope*span)); x+=step }
        return path.cgPath
    }
    private func position() {
        CATransaction.begin(); CATransaction.setDisableActions(true); let m=geometry.matrix; stage.layer.setAffineTransform(CGAffineTransform(a:m.a,b:m.b,c:m.c,d:m.d,tx:m.e,ty:m.f))
        if renderedAspect != geometry.aspect { renderedAspect=geometry.aspect; regionKeys.removeAll(); pathKeys.removeAll(); hatchKeys.removeAll() }
        if let reader { _=reader; renderLayers() }
        zoneLayers.forEach { $0.removeFromSuperlayer() }; zoneLayers=[]
        let list=live.map { ($0.2,$0.1) } + (draft.map { [($0,JSONValue.null)] } ?? []); for (zoneIndex,(r,raw)) in list.enumerated() { let scoped=reader?.scoped(item:raw,index:0), dark=traitCollection.userInterfaceStyle == .dark, style=value?.selection?.style; let corners=r.corners.map { geometry.project($0) }; let path=UIBezierPath(); path.move(to:CGPoint(x:corners[0].x,y:corners[0].y)); for p in corners.dropFirst() { path.addLine(to:CGPoint(x:p.x,y:p.y)) }; path.close(); let shape=CAShapeLayer(); shape.zPosition=20_000+CGFloat(zoneIndex)*10; shape.path=path.cgPath; shape.fillColor=style?.fill.map { color($0,dark,scoped).cgColor } ?? UIColor.systemBlue.withAlphaComponent(0.18).cgColor; shape.strokeColor=style?.stroke.map { color($0,dark,scoped).cgColor } ?? UIColor.systemBlue.cgColor; shape.lineWidth=style?.strokeWidth ?? 2.5; if value?.selection?.mode == .none { shape.lineDashPattern=[7,5] }; overlay.addSublayer(shape); zoneLayers.append(shape); if editable && !draw { for (handleIndex,p) in corners.enumerated() { let h=CALayer(); h.zPosition=20_000+CGFloat(zoneIndex)*10+CGFloat(handleIndex)+1; h.frame=CGRect(x:p.x-8,y:p.y-8,width:16,height:16); h.cornerRadius=8; h.backgroundColor=UIColor.white.cgColor; h.borderWidth=2; h.borderColor=shape.strokeColor; overlay.addSublayer(h); zoneLayers.append(h) } } }
        CATransaction.commit()
    }
    private func commandState(_ c:ServerUIPictureSurface.SurfaceCommand)->(visible:Bool,enabled:Bool,selected:Bool) { guard ready else { return (true,false,c == .toggleDraw && draw) }; switch c { case .resetView:return (true,geometry.scale != (value?.panZoom?.minScale ?? 1) || geometry.pan != .init(0,0),false); case .zoomIn:return (true,geometry.scale<(value?.panZoom?.maxScale ?? 1),false); case .zoomOut:return (true,geometry.scale>(value?.panZoom?.minScale ?? 1),false); case .toggleDraw:return (true,editable,draw); case .clearZones:return (true,!live.isEmpty,false) } }
    func command(_ c:ServerUIPictureSurface.SurfaceCommand) { guard commandState(c).enabled else { return }; switch c { case .resetView:reset(); case .zoomIn:geometry=geometry.zoomAt(geometry.scale*1.5,anchor:.init(bounds.midX,bounds.midY),min:value?.panZoom?.minScale ?? 1,max:value?.panZoom?.maxScale ?? 10); case .zoomOut:geometry=geometry.zoomAt(geometry.scale/1.5,anchor:.init(bounds.midX,bounds.midY),min:value?.panZoom?.minScale ?? 1,max:value?.panZoom?.maxScale ?? 10); case .toggleDraw:draw.toggle(); case .clearZones:write([],"clear",-1,[]) }; position(); refreshControls() }
    @objc private func reset() { geometry.scale=value?.panZoom?.minScale ?? 1; geometry.pan = .init(0,0); position(); refreshControls() }
    private func acquireScrollGate(_ token:String) {
        if activeScrollGates.isEmpty { var parent=superview; while let next=parent { if let found=next as? UIScrollView { scroll=found; savedScrollEnabled=found.isScrollEnabled; found.isScrollEnabled=false; break }; parent=next.superview } }
        activeScrollGates.insert(token)
    }
    private func releaseScrollGate(_ token:String) {
        activeScrollGates.remove(token)
        if activeScrollGates.isEmpty,let scroll,let savedScrollEnabled { scroll.isScrollEnabled=savedScrollEnabled; self.scroll=nil; self.savedScrollEnabled=nil }
    }

    private func begin(_ p:CGPoint) { guard ready,!controls.point(inside:p,with:nil) else { return }; acquireScrollGate("drag"); panStart = .init(p.x,p.y); panOrigin=geometry.pan; let canDraw=draw && editable && (value?.selection?.mode == .multi ? (value?.selection?.maxItems.map { live.count < $0 } ?? true) : true); gesture=SurfaceAreaEdit.begin(geometry.unproject(panStart),live.map(\.2),draw:canDraw,geometry,pan:value?.panZoom != nil,editable:boundsRect,minimum:minimum) }
    private func change(_ p:CGPoint) { let point=SurfacePoint(p.x,p.y); if case .pan=gesture { geometry.pan=geometry.clampPan(.init(panOrigin.x+point.x-panStart.x,panOrigin.y+point.y-panStart.y)) } else { draft=SurfaceAreaEdit.update(gesture,geometry.unproject(point),editable:boundsRect,minimum:minimum) }; position() }
    private func end() { if let draft { let r=SurfaceAreaEdit.commit(draft,editable:boundsRect,minimum:minimum); var next=live.map(\.1); var index=next.count; var change="draw"; switch gesture { case .move(let i,_,_),.resize(let i,_,_): if next.indices.contains(i) { index=i; next[i]=zone(r); change="edit" }; default: if value?.selection?.mode == .single { next=[zone(r)]; index=0 } else { next.append(zone(r)) } }; write(next,change,index,r.array) }; draft=nil; gesture = .none; releaseScrollGate("drag"); position() }
    private func cancel() { draft=nil; gesture = .none; releaseScrollGate("drag"); position() }
    private func zone(_ r:SurfaceRect)->JSONValue { .object(["rect":.array(r.array.map(JSONValue.number)),"frameId":.string(frameId ?? "")]) }
    private func write(_ next:[JSONValue],_ change:String,_ index:Int,_ rect:[Double]) { guard let selection=value?.selection,frameAvailable else { return }; if let page,let renderer=page.renderer { do { try renderer.localState.set(.list(next),for:selection.stateId) } catch { return } }; zones=next; debugEntityWriteCount+=1; onCommit?(change,index,rect); onCommitPayload?(.object(["change":.string(change),"index":.number(Double(index)),"rect":.array(rect.map(JSONValue.number)),"frameId":.string(frameId ?? ""),"count":.number(Double(next.count))])); if let action=selection.onZonesChange,let page,let renderer=page.renderer { let item=JSONValue.object(["change":.string(change),"index":.number(Double(index)),"rect":.array(rect.map(JSONValue.number)),"frameId":.string(frameId ?? ""),"count":.number(Double(next.count))]); renderer.activate(action,from:page,source:self,gestureScope:(item,index)) }; position() }
    @objc private func pinched(_ r:UIPinchGestureRecognizer) { guard ready else { return }; let p=r.location(in:self); switch r.state { case .began:acquireScrollGate("pinch"); pinchAnchor = .init(p.x,p.y); pinchScale=geometry.scale; gesture = .none; draft=nil; case .changed:geometry=geometry.zoomAt(pinchScale*r.scale,anchor:pinchAnchor,min:value?.panZoom?.minScale ?? 1,max:value?.panZoom?.maxScale ?? 10); position(); case .ended,.cancelled,.failed:releaseScrollGate("pinch"); default:break } }
    @objc private func tapped(_ r:UITapGestureRecognizer) { tapAt(r.location(in:self)) }
    private func tapAt(_ point:CGPoint) { if let p=hit(point) { onRegion?(p.1["id"]?.string ?? "",p.1["label"]?.string ?? ""); onRegionPayload?(p.1); if let page,let renderer=page.renderer { renderer.activate(p.0,from:page,source:self,gestureScope:(p.1,p.2)) } } }
    func hit(_ p:CGPoint)->(ServerUICompositionDocument.Action,JSONValue,Int)? { guard ready else { return nil }; let q=geometry.unproject(.init(p.x,p.y)); for (id,label,rings,layer,raw) in hitRegions.reversed() where layerVisible(layer) { if SurfaceGeometry.inRegion(q,rings) { if let predicate=layer.tapEnabledWhen { guard let reader,predicate.evaluate(reader.scoped(item:raw,index:0)) == .yes else { continue } }; return (layer.onRegionTap!,.object(["id":.string(id),"label":.string(label)]),0) } }; return nil }
    func panZoom(_ scale:Double,_ x:Double,_ y:Double) { geometry.scale=scale; geometry.pan=geometry.clampPan(.init(x,y)); position() }
    func testDrag(_ start:CGPoint,_ end:CGPoint) { begin(start); change(end); self.end() }
    func testArmDraw(_ armed:Bool=true) { draw=armed }
    var testZoom:Double { geometry.scale }
    func testVectorLayer(_ layer:String,_ id:String)->CALayer? { regionLayers["\(layer):\(id)"] ?? pathLayers["\(layer):\(id)"] }
    func testPinLayer(_ layer:String,_ id:String)->CALayer? { pinLayers["\(layer):\(id)"] }
    func testZoneLayer()->CALayer? { zoneLayers.first }
    func testHatchLayer(_ layer:String,_ id:String)->CALayer? { hatchLayers["\(layer):\(id)"] }
    func testRegionFill(_ layer:String,_ id:String)->CGColor? { regionLayers["\(layer):\(id)"]?.fillColor }
    func testZoneStyle()->(CGColor?,CGColor?,CGFloat)? { guard let shape=zoneLayers.first as? CAShapeLayer else { return nil }; return (shape.fillColor,shape.strokeColor,shape.lineWidth) }
    func testScrollGate(_ token:String,acquire:Bool) { if acquire { acquireScrollGate(token) } else { releaseScrollGate(token) } }
    func testTap(_ p:CGPoint) { if let hit=hit(p) { onRegion?(hit.1["id"]?.string ?? "",hit.1["label"]?.string ?? ""); onRegionPayload?(hit.1) } }
    func testSetZones(_ values:[JSONValue]) { zones=values; position() }
    override var accessibilityElements:[Any]? { get { var elements:[Any]=[]; if ready { let surface=SurfaceElement(self,label:value?.label.literal ?? "Picture surface"); elements.append(surface); for (id,label,rings,layer,_) in hitRegions { let e=RegionElement(self,layerId:layer.id,id:id,label:label,rings:rings); elements.append(e) }; for (i,entry) in live.enumerated() { elements.append(ZoneElement(self,index:i,rect:entry.2)) } }; if let buttons=controls.accessibilityElements { elements+=buttons }; return elements } set {} }
    private final class SurfaceElement:UIAccessibilityElement { weak var view:UKServerUIPictureSurfaceView?; init(_ v:UKServerUIPictureSurfaceView,label:String) { view=v; super.init(accessibilityContainer:v); accessibilityLabel=label; accessibilityTraits = .none; accessibilityFrameInContainerSpace=v.bounds; var actions:[UIAccessibilityCustomAction]=[]; if v.value?.panZoom != nil { for (name,c) in [("Zoom In",ServerUIPictureSurface.SurfaceCommand.zoomIn),("Zoom Out",.zoomOut),("Reset Zoom",.resetView)] { actions.append(UIAccessibilityCustomAction(name:name,actionHandler:{ _ in v.command(c); return true })) } }; accessibilityCustomActions=actions } }
    private final class RegionElement:UIAccessibilityElement { weak var view:UKServerUIPictureSurfaceView?; let id:String; let layerId:String; init(_ v:UKServerUIPictureSurfaceView,layerId:String,id:String,label:String,rings:[[SurfacePoint]]) { self.id=id; self.layerId=layerId; view=v; super.init(accessibilityContainer:v); accessibilityLabel=label.isEmpty ? id : label; accessibilityTraits = .button; let points=rings.flatMap { $0 }.map { v.geometry.project($0) }; if let minX=points.map(\.x).min(),let maxX=points.map(\.x).max(),let minY=points.map(\.y).min(),let maxY=points.map(\.y).max() { accessibilityFrameInContainerSpace=CGRect(x:minX,y:minY,width:maxX-minX,height:maxY-minY) }; if let order=v.value?.layers.compactMap({ $0.selected }).first.flatMap({ v.reader?.evaluate($0) })?.array?.firstIndex(of:.string(id)) { accessibilityTraits.insert(.selected); accessibilityValue="Order \(order+1)" } }
        override func accessibilityActivate()->Bool { guard let view,let region=view.hitRegions.first(where:{ $0.0==id && $0.3.id==layerId }),let action=region.3.onRegionTap else { return false }; if let predicate=region.3.tapEnabledWhen { guard let reader=view.reader,predicate.evaluate(reader.scoped(item:region.4,index:0)) == .yes else { return false } }; view.onRegion?(id,region.1); view.onRegionPayload?(.object(["id":.string(id),"label":.string(region.1)])); if let page=view.page,let renderer=page.renderer { renderer.activate(action,from:page,source:view,gestureScope:(.object(["id":.string(id),"label":.string(region.1)]),0)) }; return true } }
    private final class ZoneElement:UIAccessibilityElement { weak var view:UKServerUIPictureSurfaceView?; let index:Int; init(_ v:UKServerUIPictureSurfaceView,index:Int,rect:SurfaceRect) { view=v; self.index=index; super.init(accessibilityContainer:v); accessibilityLabel="Area \(index+1)"; let a=v.geometry.project(.init(rect.x1,rect.y1)),b=v.geometry.project(.init(rect.x2,rect.y2)); accessibilityFrameInContainerSpace=CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x),height:abs(b.y-a.y)); var actions:[UIAccessibilityCustomAction]=[]; for (name,d) in [("Move Left",SurfacePoint(-1,0)),("Move Right",.init(1,0)),("Move Up",.init(0,-1)),("Move Down",.init(0,1))] { actions.append(UIAccessibilityCustomAction(name:name,actionHandler:{ _ in v.nudge(index,d); return true })) }; for (name,d) in [("Make Larger",1.0),("Make Smaller",-1.0)] { actions.append(UIAccessibilityCustomAction(name:name,actionHandler:{ _ in v.resize(index,d); return true })) }; actions.append(UIAccessibilityCustomAction(name:"Delete",actionHandler:{ _ in v.remove(index); return true })); accessibilityCustomActions=actions } }
    private func nudge(_ index:Int,_ direction:SurfacePoint) { guard live.indices.contains(index) else { return }; let r=SurfaceAreaEdit.nudge(live[index].2,direction,geometry,minimum,boundsRect); edit(index,r) }
    private func resize(_ index:Int,_ direction:Double) { guard live.indices.contains(index) else { return }; let r=live[index].2; let d=direction*max(0.02,min(minimum.x,minimum.y)/2); edit(index,SurfaceAreaEdit.commit(.init(r.x1,r.y1,r.x2+d,r.y2+d),editable:boundsRect,minimum:minimum)) }
    private func edit(_ index:Int,_ rect:SurfaceRect) { var next=live.map(\.1); next[index]=zone(rect); write(next,"edit",index,rect.array) }
    private func remove(_ index:Int) { var next=live.map(\.1); guard next.indices.contains(index) else { return }; next.remove(at:index); write(next,"remove",index,[]) }
    override func willMove(toWindow newWindow:UIWindow?) { if newWindow==nil { cancel() }; super.willMove(toWindow:newWindow) }
    func gestureRecognizer(_ g:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool { !controls.point(inside:touch.location(in:controls),with:nil) }
    func gestureRecognizer(_ g:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer)->Bool { (g===drag && other===pinch)||(g===pinch && other===drag) }
}
private extension JSONValue { var isObject: Bool { if case .object = self { return true }; return false } }
private extension ServerUIReading { func evaluate(_ operand:ServerUIOperand)->JSONValue? { operand.evaluate(self).json } }
private extension ServerUICompositionDocument.StringValue { var literal:String? { if case .literal(let value)=self { return value }; return nil } }
#endif
