import Foundation

extension ServerUICompositionShape {
    static var repeatCollectionProps: [String: Shape] {
        let integer = { (minimum: Int, maximum: Int) in Shape.number(Double(minimum), Double(maximum), integer: true) }
        let sort = object(["value": .operand, "kind": .choice(["text", "number", "date"]), "direction": .choice(["ascending", "descending"])])
        let control = object(["stateId": id, "label": title])
        let scalar = Shape.collectionScalar
        let action = Shape.repeatCollectionAction
        let swipe = object(["id": id, "label": title, "symbol": symbol, "tone": .choice(["neutral", "accent", "positive", "caution", "destructive"]), "when": .optional(.predicate), "action": action])
        let side = object(["fullSwipe": .optional(.bool), "actions": array(swipe, 3, minimum: 1)])
        return [
            "layout": .optional(.choice(["list", "grid", "horizontal-carousel"])),
            "key": .optional(array(.text(64, blank: false), 8, minimum: 1)),
            "list": .optional(object(["style": .choice(["plain", "inset-grouped", "cards"]), "separators": .optional(.bool)])),
            "grid": .optional(object(["minItemWidth": integer(80, 600), "minColumns": .optional(integer(1, 4)), "maxColumns": integer(1, 8), "itemAspectRatio": .optional(.number(0.25, 4, integer: false))])),
            "carousel": .optional(object(["minItemWidth": integer(80, 600), "maxItemWidth": integer(80, 600), "rows": .optional(integer(1, 3)), "regularRows": .optional(integer(1, 3)), "snap": .choice(["item", "page"]), "peek": .optional(integer(0, 64)), "indicator": .optional(.choice(["none", "dots", "pill-dots"])), "buttons": .optional(.choice(["never", "regular-width"])), "label": .optional(title), "previousLabel": .optional(title), "nextLabel": .optional(title)])),
            "where": .optional(.predicate), "order": .optional(array(sort, 4, minimum: 1)),
            "sections": .optional(object(["by": .operand, "order": .variant("type", ["first-seen": object(["type": fixed("first-seen")]), "declared": object(["type": fixed("declared")]), "key": object(["type": fixed("key"), "kind": .choice(["text", "number", "date"]), "direction": .choice(["ascending", "descending"])])]), "values": .optional(array(object(["key": scalar, "title": title]), 32, minimum: 1)), "showEmpty": .optional(.trueOnly), "label": .optional(.operand), "noneText": .optional(title), "showCount": .optional(.bool), "header": .optional(.trueOnly)])),
            "search": .optional(object(["stateId": id, "placeholder": title, "clearLabel": .optional(title)])),
            "filters": .optional(array(control, 4, minimum: 1)),
            "sort": .optional(object(["stateId": id, "label": title, "orders": .optional(array(object(["option": id, "keys": array(sort, 4, minimum: 1)]), 12)), "reverse": .optional(control)])),
            "noMatchText": .optional(title), "resetLabel": .optional(title),
            "swipeActions": .optional(object(["leading": .optional(side), "trailing": .optional(side)])),
            "checkable": .optional(object(["checked": .predicate, "label": .operand, "action": action, "uncheck": .optional(action), "enabledWhen": .optional(.predicate)])),
            "pullToRefresh": .optional(.trueOnly)
        ]
    }
    static var repeatCollectionAction: Shape { .repeatCollectionAction }
}
