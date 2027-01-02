import Foundation

extension ServerUICompositionShape {
    static var carouselPresentation: [String: Shape] {
        let integer = { (minimum: Int, maximum: Int) in Shape.number(Double(minimum), Double(maximum), integer: true) }
        return [
            "sizing": .variant("type", [
                "page": object(["type": fixed("page")]),
                "count": object(["type": fixed("count"), "compact": integer(1, 12), "regular": integer(1, 12),
                    "minimum": .optional(integer(1, 12)), "scaleByTextSize": .optional(array(.number(Double.leastNonzeroMagnitude, 1, integer: false), 4, minimum: 4))]),
                "width": object(["type": fixed("width"), "minItemWidth": integer(44, 600), "maxItemWidth": integer(44, 600)])
            ]),
            "rows": .optional(integer(1, 3)), "regularRows": .optional(integer(1, 3)), "snap": .choice(["item", "page"]),
            "peek": .optional(integer(0, 64)), "indicator": .optional(.choice(["none", "dots", "pill-dots"])),
            "buttons": .optional(.choice(["never", "regular-width"])), "buttonPlacement": .optional(.choice(["footer", "edges"])),
            "label": .optional(title), "previousLabel": .optional(title), "nextLabel": .optional(title)
        ]
    }
}

extension ServerUICompositionCompiler {
    mutating func carouselPresentation(_ cursor: Cursor, repeating: Bool) throws -> ServerUICarouselPresentation {
        let sizing = try cursor.field("sizing")
        let kind = try sizing.s("type")
        let value: ServerUICarouselPresentation.Sizing
        switch kind {
        case "page":
            if repeating { add(.invalidCombination, sizing.path("type")) }
            value = .page
        case "count":
            let minimum = try sizing.value["minimum"] == nil ? nil : sizing.i("minimum")
            let compact = try sizing.i("compact"), regular = try sizing.i("regular")
            let scale = try sizing.value["scaleByTextSize"] == nil ? nil : sizing.field("scaleByTextSize").array().map { item -> Double in
                guard case .number(let value) = item.value else { throw Issue(.invalidValue, item.pointer) }
                return value
            }
            if let minimum, minimum > compact || minimum > regular { add(.invalidValue, sizing.path("minimum")) }
            if let scale, scale.indices.contains(where: { $0 > 0 && scale[$0] > scale[$0 - 1] }) { add(.invalidValue, sizing.path("scaleByTextSize")) }
            value = .count(compact: compact, regular: regular, minimum: minimum, scaleByTextSize: scale)
        default:
            let minimum = try sizing.i("minItemWidth"), maximum = try sizing.i("maxItemWidth")
            if minimum > maximum { add(.invalidValue, sizing.path("minItemWidth")) }
            value = .width(minItemWidth: minimum, maxItemWidth: maximum)
        }
        let snap: ServerUICarouselPresentation.Snap = try cursor.e("snap")
        let buttons: ServerUICarouselPresentation.Buttons = try cursor.value["buttons"] == nil ? .never : cursor.e("buttons")
        if kind == "page" {
            if snap != .page { add(.invalidCombination, cursor.path("snap")) }
            for key in ["rows", "regularRows"] where cursor.value[key] != nil { add(.invalidCombination, cursor.path(key)) }
        }
        if snap == .item {
            for key in ["rows", "regularRows"] where (cursor.value[key]?.number ?? 1) > 1 { add(.invalidCombination, cursor.path(key)) }
        }
        if buttons != .regularWidth {
            for key in ["buttonPlacement", "previousLabel", "nextLabel"] where cursor.value[key] != nil { add(.invalidCombination, cursor.path(key)) }
        }
        return .init(sizing: value, rows: try cursor.value["rows"] == nil ? nil : cursor.i("rows"),
            regularRows: try cursor.value["regularRows"] == nil ? nil : cursor.i("regularRows"), snap: snap,
            peek: try cursor.value["peek"] == nil ? 0 : cursor.i("peek"),
            indicator: try cursor.value["indicator"] == nil ? .none : cursor.e("indicator"), buttons: buttons,
            buttonPlacement: try cursor.value["buttonPlacement"] == nil ? .footer : cursor.e("buttonPlacement"),
            label: try cursor.optionalString("label"), previousLabel: try cursor.optionalString("previousLabel"), nextLabel: try cursor.optionalString("nextLabel"))
    }

    mutating func carouselComponent(_ c: Cursor, node: D.Node, props: Cursor, depth: Int) throws -> D.Component {
        require("carousel")
        let presentation = try carouselPresentation(props, repeating: false)
        let children = try components(c.field("children"), depth: depth + 1, gridChild: false)
        return .carousel(.init(node: node, presentation: presentation, spacing: try space(props.field("spacing")), children: children))
    }
}

/// The authored tree is walked before expansion so library references retain their own diagnostic pointer.
enum ServerUICarouselCheck {
    static func issues(in json: JSONValue) -> [ServerUICompositionError] {
        guard let document = json["document"] else { return [] }
        let library = Dictionary((document["componentLibrary"]?.array ?? []).compactMap { entry -> (String, JSONValue)? in
            guard let id = entry["id"]?.string, let node = entry["node"] else { return nil }; return (id, node)
        }, uniquingKeysWith: { first, _ in first })
        var found: [ServerUICompositionError] = []
        func forbidden(_ node: JSONValue, _ pointer: String, carousel: Bool, repeating: Bool, ref: Bool) -> Bool {
            let type = node["type"]?.string
            if carousel && (type == "carousel" || type == "status-rail" || (type == "repeat" && node["props"]?["axis"]?.string == "horizontal")) ||
                repeating && type == "carousel" {
                found.append(.init(.invalidCombination, ref ? pointer + "/componentId" : pointer + "/type")); return true
            }
            return false
        }
        func walk(_ node: JSONValue, _ pointer: String, carousel: Bool = false, repeating: Bool = false, reference: String? = nil) {
            let type = node["type"]?.string
            if forbidden(node, reference ?? pointer, carousel: carousel, repeating: repeating, ref: reference != nil) { return }
            if type == "component-ref", let id = node["componentId"]?.string, let body = library[id] {
                if forbidden(body, pointer, carousel: carousel, repeating: repeating, ref: true) { return }
                walk(body, pointer, carousel: carousel, repeating: repeating, reference: reference ?? pointer); return
            }
            let innerCarousel = carousel || type == "carousel", innerRepeat = repeating || type == "repeat"
            if type == "local-tabs" {
                for key in ["tabs", "blocks"] {
                    for (i, entry) in (node[key]?.array ?? []).enumerated() {
                        for (j, child) in (entry["children"]?.array ?? []).enumerated() { walk(child, "\(pointer)/\(key)/\(i)/children/\(j)", carousel: innerCarousel, repeating: innerRepeat, reference: reference) }
                    }
                }
            } else {
                for (i, child) in (node["children"]?.array ?? []).enumerated() { walk(child, "\(pointer)/children/\(i)", carousel: innerCarousel, repeating: innerRepeat, reference: reference) }
            }
        }
        for key in ["pages", "modals", "levels"] {
            for (i, surface) in (document[key]?.array ?? []).enumerated() {
                for (j, node) in (surface["components"]?.array ?? []).enumerated() { walk(node, "/document/\(key)/\(i)/components/\(j)") }
            }
        }
        for (i, entry) in (document["componentLibrary"]?.array ?? []).enumerated() {
            if let node = entry["node"] { walk(node, "/document/componentLibrary/\(i)/node") }
        }
        return found
    }
}
