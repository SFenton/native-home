import Foundation

extension ServerUICompositionCompiler {
    private static let zoneShape = ServerUIFlowShape.record(["rect": .array(.float), "frameId": .text])
    private static func kind(_ value: ServerUIOperand) -> String? {
        switch value {
        case .literal(let raw): switch raw { case .string: return "string"; case .number: return "number"; case .bool: return "boolean"; case .array, .object: return "structure"; default: return nil }
        case .read(_, _, let kind), .localState(_, let kind): return kind == .list ? "structure" : kind.rawValue
        case .list, .object: return "structure"
        case .format, .text, .clock: return "string"
        case .math: return "number"
        default: return nil
        }
    }
    private mutating func surfaceOperand(_ c: Cursor, _ key: String, _ expected: String, scalar: Bool = false) throws -> ServerUIOperand? {
        guard c.value[key] != nil else { return nil }
        let raw = try c.field(key), value = try operand(raw), found = Self.kind(value)
        if let found, scalar ? found == "structure" : found != expected { add(.bindingType, raw.pointer) }
        return value
    }
    private mutating func surfaceInk(_ c: Cursor, _ key: String) throws -> ServerUIRuledInk? {
        guard c.value[key] != nil else { return nil }
        let raw = try c.field(key)
        let pair = try ruledInk(raw); return .init(pair.ink,rule:pair.rule)
    }
    private mutating func surfaceStyle(_ c: Cursor) throws -> ServerUIPictureSurface.Style {
        var style = ServerUIPictureSurface.Style()
        style.fill = try surfaceInk(c,"fill"); style.stroke = try surfaceInk(c,"stroke")
        if c.value["strokeWidth"] != nil { style.strokeWidth = try c.n("strokeWidth") }
        if c.value["dash"] != nil { style.dash = try c.field("dash").array().map { guard let value = $0.value.number else { throw Issue(.invalidValue,$0.pointer) }; return value } }
        if c.value["hatch"] != nil {
            let h = try c.field("hatch"); style.hatch = try .init(ink: surfaceInk(h,"ink")!, spacing: h.n("spacing"))
        }
        return style
    }
    mutating func pictureSurface(_ c: Cursor, node: D.Node, props p: Cursor) throws -> ServerUIPictureSurface {
        require("picture-surface")
        if repeatScope != nil { add(.invalidCombination, c.path("type")) }
        if p.value["image"] == nil && p.value["contentAspect"] == nil { add(.missingRequired,p.path("contentAspect")) }
        if p.value["image"] == nil && (p.value["layers"]?.array ?? []).isEmpty && p.value["selection"] == nil { add(.missingRequired,p.path("layers")) }
        let size = try p.field("size")
        let sizing: ServerUIPictureSurface.Size = try size.s("type") == "height" ? .height(size.n("points")) : .ratio(size.n("value"))
        var image: ServerUIPictureSurface.Image?
        if p.value["image"] != nil {
            let raw = try p.field("image"), refresh = raw.value["refreshSeconds"] == nil ? nil : try raw.i("refreshSeconds")
            if try raw.s("type") == "entity-picture" {
                let source = try raw.optionalString("sourceId"), entity = try surfaceOperand(raw,"entity","string")
                if source != nil && entity != nil { add(.invalidCombination,raw.path("entity")) }
                if source == nil && entity == nil { add(.missingRequired,raw.path("sourceId")) }
                if let source { if rawSources[source]?["kind"] != .string("ha-entity") { add(.bindingType,raw.path("sourceId")) } }
                let revision = try surfaceOperand(raw,"revision","string",scalar:true)
                image = .entity(sourceId:source,entity:entity,revision:revision,refresh:refresh)
            } else {
                var parser = ServerUIExpressionParser(scope: repeatScope)
                if let ref = ServerUIHttpComposition.reference(raw.value,at:raw.pointer,parser:&parser) { image = .http(ref,refresh) }
                try absorb(parser); require("http-request")
            }
            if refresh != nil { require("image-refresh") }
        }
        let aspect = try surfaceOperand(p,"contentAspect","number")
        var orientation = ServerUIPictureSurface.Orientation()
        if p.value["orientation"] != nil {
            require("surface-orientation"); let raw = try p.field("orientation"); let degrees = try raw.i("rotationDegrees")
            if ![0,90,180,270].contains(degrees) { add(.unknownVariant,raw.path("rotationDegrees")) }
            orientation = try .init(rotationDegrees:degrees,flipHorizontal:raw.b("flipHorizontal"),flipVertical:raw.b("flipVertical"))
        }
        var pan: ServerUIPictureSurface.PanZoom?
        if p.value["panZoom"] != nil { let raw = try p.field("panZoom"); let min = try raw.n("minScale"), max = try raw.n("maxScale"); if min >= max { add(.invalidValue,raw.path("maxScale")) }; pan = .init(minScale:min,maxScale:max) }
        var ids = Set<String>(), layers: [ServerUIPictureSurface.Layer] = []
        for raw in try p.field("layers").array() {
            let id = try raw.s("id"); if !ids.insert(id).inserted { add(.duplicateID,raw.path("id")) }
            let kind = try raw.s("kind"), items = try surfaceOperand(raw,"items","structure")!
            let outer=repeatScope; repeatScope = .cell(.any,placeholder:false); defer { repeatScope=outer }
            let style = try surfaceStyle(raw.field("style"))
            var layer = ServerUIPictureSurface.Layer(id:id,kind:kind == "regions" ? .regions : kind == "paths" ? .paths : .pins,items:items,style:style)
            layer.visibility = try visibility(raw)
            if kind == "regions" {
                layer.selected = try surfaceOperand(raw,"selected","structure")
                if raw.value["selectedStyle"] != nil { layer.selectedStyle = try surfaceStyle(raw.field("selectedStyle")); if layer.selected == nil { add(.invalidCombination,raw.path("selectedStyle")) } }
                if raw.value["badge"] != nil {
                    let badge = try raw.field("badge")
                    if try badge.s("type") == "selection-order" { layer.badge = .selectionOrder; if layer.selected == nil { add(.invalidCombination,raw.path("badge")) } }
                    else { layer.badge = try .value(operand(badge.field("value"))) }
                }
                if raw.value["showsLabel"] != nil { layer.showsLabel = try raw.b("showsLabel") }
                if raw.value["tapEnabledWhen"] != nil { layer.tapEnabledWhen = try predicate(raw.field("tapEnabledWhen")); if raw.value["onRegionTap"] == nil { add(.invalidCombination,raw.path("tapEnabledWhen")) } }
                if raw.value["onRegionTap"] != nil {
                    let outer = repeatScope; repeatScope = .cell(.record(["id": .text,"label": .text]), placeholder: false); defer { repeatScope = outer }
                    layer.onRegionTap = try action(raw.field("onRegionTap"))
                }
                let merged = layer.selectedStyle ?? style
                if (merged.dash ?? style.dash) != nil && (merged.stroke ?? style.stroke) == nil { add(.invalidCombination,raw.path(layer.selectedStyle?.dash != nil ? "selectedStyle/dash" : "style/dash")) }
            } else if kind == "paths" {
                if raw.value["style"]?["opacity"] != nil { layer.opacity = try raw.field("style").n("opacity") }
            } else {
                let s = try raw.field("style"); layer.tint = try surfaceInk(s,"tint"); layer.disc = try surfaceInk(s,"disc"); layer.halo = try surfaceInk(s,"halo"); layer.size = try s.n("size")
                if let raw=s.value["symbol"] { var decoder=ServerUIRuleDecoder(scope:repeatScope); let symbol=decoder.symbol(raw,at:s.path("symbol")); try absorb(decoder); guard let symbol else { throw Issue(.invalidValue,s.path("symbol")) }; layer.symbol = .init(symbol.0,rule:symbol.1) }
            }
            layers.append(layer)
        }
        var selection: ServerUIPictureSurface.Selection?
        if p.value["selection"] != nil {
            let raw = try p.field("selection"), state = try raw.s("stateId"), mode: ServerUIPictureSurface.Selection.Mode = try raw.e("mode")
            let field = collectionLocalFields?.first { $0.id == state }
            if field == nil { add(.invalidReference,raw.path("stateId")) }
            else if case .list(let item, let maximum)? = field?.rule {
                if !item.isAssignable(to:Self.zoneShape) { add(.bindingType,raw.path("stateId")) }
                if mode == .single && maximum != 1 { add(.invalidCombination,raw.path("mode")) }
            } else { add(.bindingType,raw.path("stateId")) }
            selection = try .init(mode:mode,stateId:state,editable:surfaceOperand(raw,"editable","structure"),minimumSize:surfaceOperand(raw,"minimumSize","structure"),frameId:surfaceOperand(raw,"frameId","string",scalar:true))
            if case .list(_, let maximum)? = field?.rule { selection?.maxItems = maximum }
            if raw.value["style"] != nil { let outer=repeatScope; repeatScope = .cell(.any,placeholder:false); defer { repeatScope=outer }; selection?.style = try surfaceStyle(raw.field("style")) }
            if raw.value["onZonesChange"] != nil {
                if mode == .none { add(.invalidCombination,raw.path("onZonesChange")) }
                let outer = repeatScope; repeatScope = .cell(.record(["change": .string(format:nil,values:["draw","edit","remove","clear"]),"index": .integer,"rect": .array(.float),"frameId": .text,"count": .integer]), placeholder: false); defer { repeatScope = outer }
                selection?.onZonesChange = try action(raw.field("onZonesChange"))
            }
        }
        let controls = try surfaceControls(p,panZoomEnabled:pan != nil,zonesEnabled:selection.map { $0.mode != .none } ?? false)
        return try .init(node:node,size:sizing,label:stringValue(p.field("label")),image:image,contentAspect:aspect,background:surfaceInk(p,"background"),corner:p.value["corner"] == nil ? .card : p.e("corner"),orientation:orientation,panZoom:pan,layers:layers,selection:selection,controls:controls,loadingText:p.s("loadingText"),unavailableText:p.s("unavailableText"),unavailableWhen:p.value["unavailableWhen"] == nil ? nil : predicate(p.field("unavailableWhen")),dimmedWhen:p.value["dimmedWhen"] == nil ? nil : predicate(p.field("dimmedWhen")))
    }
}
