import Foundation

extension ServerUICompositionShape {
    static let pictureSurface: Shape = {
        let width = Shape.number(0.5, 12, integer: false)
        let dash = Shape.array(.number(1, 64, integer: false), 2, 2)
        let style = object(["fill": .optional(ruledInk), "stroke": .optional(ruledInk), "strokeWidth": .optional(width), "dash": .optional(dash),
                            "hatch": .optional(object(["ink": ruledInk, "spacing": .number(3, 32, integer: false)]))])
        let base: [String: Shape] = ["id": id, "items": .operand, "visibleWhen": .optional(predicate), "whenUnknown": .optional(whenUnknown)]
        let layer = Shape.variant("kind", [
            "regions": object(base.merging(["kind": fixed("regions"), "style": style, "selected": .optional(.operand), "selectedStyle": .optional(style),
                "badge": .optional(.variant("type", ["selection-order": object(["type": fixed("selection-order")]), "value": object(["type": fixed("value"), "value": .operand])])),
                "showsLabel": .optional(.bool), "tapEnabledWhen": .optional(predicate), "onRegionTap": .optional(ruledAction)]) { _, b in b }),
            "paths": object(base.merging(["kind": fixed("paths"), "style": object(["stroke": ruledInk, "strokeWidth": width, "dash": .optional(dash), "opacity": .optional(.number(0, 1, integer: false))])]) { _, b in b }),
            "pins": object(base.merging(["kind": fixed("pins"), "style": object(["symbol": .optional(symbolSlot), "tint": ruledInk, "disc": .optional(ruledInk), "halo": .optional(ruledInk), "size": .number(8, 64, integer: false)])]) { _, b in b })
        ])
        return object([
            "size": .variant("type", ["height": object(["type": fixed("height"), "points": .number(120, 900, integer: true)]), "ratio": object(["type": fixed("ratio"), "value": .number(0.25, 4, integer: false)])]),
            "label": textValue(.text(240, blank: false)),
            "image": .optional(.variant("type", [
                "entity-picture": object(["type": fixed("entity-picture"), "sourceId": .optional(id), "entity": .optional(.operand), "revision": .optional(.operand), "refreshSeconds": .optional(.number(2, 3600, integer: true))]),
                "http-request": object(["type": fixed("http-request"), "requestId": httpID, "params": httpParams, "refreshSeconds": .optional(.number(2, 3600, integer: true))])
            ])),
            "contentAspect": .optional(.operand), "background": .optional(ruledInk), "corner": .optional(.choice(["card", "none"])), "orientation": .optional(surfaceOrientation),
            "panZoom": .optional(object(["minScale": .number(1, 10, integer: false), "maxScale": .number(1, 10, integer: false)])),
            "layers": array(layer, 8), "selection": .optional(object(["mode": .choice(["none", "single", "multi"]), "stateId": id, "editable": .optional(.operand), "minimumSize": .optional(.operand), "frameId": .optional(.operand), "style": .optional(object(["fill": .optional(ruledInk), "stroke": .optional(ruledInk), "strokeWidth": .optional(width)])), "onZonesChange": .optional(ruledAction)])),
            "controls": .optional(mapControls), "loadingText": .text(240, blank: false), "unavailableText": .text(240, blank: false),
            "unavailableWhen": .optional(predicate), "dimmedWhen": .optional(predicate)
        ])
    }()
}
