import Foundation

extension ServerUICompositionCompiler {
    mutating func repeatCollection(_ props: Cursor, node: JSONValue, shape: ServerUIFlowShape?) throws -> ServerUIRepeatCollection? {
        let raw = props.value
        guard let layout = raw["layout"]?.string.flatMap(ServerUIRepeatCollection.Layout.init(rawValue:)) else {
            for key in ServerUICompositionShape.repeatCollectionProps.keys where key != "layout" && raw[key] != nil { add(.invalidCombination, props.path(key)) }
            return nil
        }
        require("repeat-collection")
        var value = ServerUIRepeatCollection(layout: layout)
        value.raw = raw
        func readsIndex(_ value: JSONValue) -> Bool {
            if value["type"] == .string("index") { return true }
            if case .array(let items) = value { return items.contains(where: readsIndex) }
            if case .object(let fields) = value { return fields.values.contains(where: readsIndex) }
            return false
        }
        value.readsIndex = node["children"]?.array?.first.map(readsIndex) ?? false
        value.host = .resolve(raw, node: node, siblings: repeatSiblings)
        if raw["recordSet"] != nil { add(.invalidCombination, props.path("recordSet")) }
        if raw["paging"] != nil { add(.invalidCombination, props.path("paging")) }
        if (layout == .horizontalCarousel) != (raw["axis"] == .string("horizontal")) { add(.invalidCombination, props.path("axis")) }
        for (key, matches) in [("list", layout == .list), ("grid", layout == .grid), ("carousel", layout == .horizontalCarousel)] {
            if raw[key] != nil && !matches { add(.invalidCombination, props.path(key)) }
            if raw[key] == nil && matches && key != "list" { add(.missingRequired, props.path(key)) }
        }
        if let list = raw["list"] {
            value.listStyle = list["style"]?.string ?? "plain"
            value.separators = list["separators"]?.bool ?? true
            if value.listStyle == "cards" && list["separators"] != nil { add(.invalidCombination, props.path("list") + "/separators") }
        }
        if let grid = raw["grid"] {
            value.minItemWidth = grid["minItemWidth"]?.number.map(Int.init) ?? 160
            value.minColumns = grid["minColumns"]?.number.map(Int.init) ?? 1
            value.maxColumns = grid["maxColumns"]?.number.map(Int.init) ?? 8
            value.itemAspectRatio = grid["itemAspectRatio"]?.number
            if value.minColumns > value.maxColumns { add(.invalidValue, props.path("grid") + "/minColumns") }
        }
        if let carousel = raw["carousel"] {
            value.minItemWidth = carousel["minItemWidth"]?.number.map(Int.init) ?? 160
            value.maxItemWidth = carousel["maxItemWidth"]?.number.map(Int.init) ?? 600
            value.rows = carousel["rows"]?.number.map(Int.init) ?? 1
            value.regularRows = carousel["regularRows"]?.number.map(Int.init)
            value.snap = carousel["snap"]?.string ?? "item"; value.peek = carousel["peek"]?.number.map(Int.init) ?? 0
            value.indicator = carousel["indicator"]?.string ?? "none"; value.buttons = carousel["buttons"]?.string ?? "never"
            value.label = carousel["label"]?.string; value.previousLabel = carousel["previousLabel"]?.string; value.nextLabel = carousel["nextLabel"]?.string
            if value.minItemWidth > value.maxItemWidth { add(.invalidValue, props.path("carousel") + "/minItemWidth") }
            for key in ["rows", "regularRows"] where (carousel[key]?.number ?? 1) > 1 && value.snap == "item" { add(.invalidCombination, props.path("carousel") + "/" + key) }
            for key in ["previousLabel", "nextLabel"] where carousel[key] != nil && value.buttons != "regular-width" { add(.invalidCombination, props.path("carousel") + "/" + key) }
        }
        if let key = raw["key"]?.array {
            value.key = key.compactMap(\.string)
            if let shape, shape != .any, let field = shape.shape(at: value.key ?? []) {
                let kinds = field.withoutNull.kinds
                if !kinds.isSubset(of: [.string, .number, .boolean]) || kinds.isEmpty { add(.bindingType, props.path("key")) }
            } else if let shape, shape != .any { add(.invalidReference, props.path("key")) }
            if let flow = rawSources[raw["providerId"]?.string ?? ""]?["inputs"].flatMap({ ServerUIFlowDecoder.decode($0, at: "").flow }),
               let identity = flow.paging?.identity, identity != value.key { add(.invalidCombination, props.path("key")) }
        } else if ["checkable", "swipeActions", "sections", "loadMore"].contains(where: { raw[$0] != nil }) || (raw["limit"]?.number ?? 0) > 100 {
            add(.missingRequired, props.path("key"))
        }
        if layout == .horizontalCarousel {
            for key in ["sections", "checkable", "swipeActions", "pullToRefresh", "loadMore"] where raw[key] != nil { add(.invalidCombination, props.path(key)) }
        }
        if layout == .grid && raw["swipeActions"] != nil { add(.invalidCombination, props.path("swipeActions")) }
        if let limit = raw["limit"]?.number, limit > 100 && value.host == .inline { add(.limitExceeded, props.path("limit")) }
        if let limit = raw["limit"]?.number, limit > 100 && layout == .horizontalCarousel && value.key == nil { add(.limitExceeded, props.path("limit")) }
        if let limit = raw["limit"]?.number, limit > 500 { add(.limitExceeded, props.path("limit")) }
        let outer = repeatScope
        defer { repeatScope = outer }
        repeatScope = .cell(shape ?? .any, placeholder: false)
        if raw["where"] != nil { value.where = try predicate(props.field("where")) }
        func sort(_ cursor: Cursor) throws -> ServerUIRepeatCollection.SortKey {
            let operand = try operand(cursor.field("value"))
            if operand.staticKind == .structure { add(.bindingType, cursor.path("value")) }
            return .init(value: operand, kind: try cursor.s("kind"), direction: try cursor.s("direction"))
        }
        if raw["order"] != nil { value.order = try props.field("order").array().map(sort) }
        if let section = raw["sections"] {
            let c = try props.field("sections")
            let by = try operand(c.field("by"))
            if by.staticKind == .structure { add(.bindingType, c.path("by")) }
            var label: ServerUIOperand?
            if section["label"] != nil {
                repeatScope = .section
                label = try operand(c.field("label"))
                repeatScope = .cell(shape ?? .any, placeholder: false)
                if label?.staticKind == .structure { add(.bindingType, c.path("label")) }
            }
            let order = section["order"]?["type"]?.string ?? "first-seen"
            if (order == "declared" || section["showEmpty"] != nil) && section["values"] == nil { add(.missingRequired, c.path("values")) }
            if section["header"] == .bool(true) && (section["label"] != nil || section["showCount"] != nil) { add(.invalidCombination, c.path(section["label"] != nil ? "label" : "showCount")) }
            let values = try c.value["values"] == nil ? [] : c.field("values").array().map { item -> ServerUIRepeatCollection.Sections.Value in
                .init(key: try item.field("key").value, title: try item.s("title"))
            }
            var seen = Set<String>()
            for (index, item) in values.enumerated() where !seen.insert(ServerUIRepeatCollection.rowKey(item.key) ?? "").inserted { add(.invalidValue, c.path("values") + "/\(index)/key") }
            value.sections = .init(by: by, order: order, kind: section["order"]?["kind"]?.string, direction: section["order"]?["direction"]?.string, values: values, showEmpty: section["showEmpty"]?.bool ?? false, label: label, noneText: section["noneText"]?.string, showCount: section["showCount"]?.bool ?? false, header: section["header"]?.bool ?? false)
        }
        if let search = raw["search"] { value.search = .init(stateId: search["stateId"]?.string ?? "", placeholder: search["placeholder"]?.string ?? "", clearLabel: search["clearLabel"]?.string) }
        if raw["filters"] != nil { value.filters = try props.field("filters").array().map { .init(stateId: try $0.s("stateId"), label: try $0.s("label")) } }
        if raw["sort"] != nil {
            let c = try props.field("sort")
            let orders = try c.value["orders"] == nil ? [] : c.field("orders").array().map { item -> ServerUIRepeatCollection.Sort.Order in
                .init(option: try item.s("option"), keys: try item.field("keys").array().map(sort))
            }
            let reverse = c.value["reverse"] == nil ? nil : try c.field("reverse")
            if reverse != nil && c.value["orders"] == nil { add(.invalidCombination, c.path("reverse")) }
            value.sort = .init(stateId: try c.s("stateId"), label: try c.s("label"), orders: orders, reverse: try reverse.map { .init(stateId: try $0.s("stateId"), label: try $0.s("label")) })
        }
        value.noMatchText = raw["noMatchText"]?.string; value.resetLabel = raw["resetLabel"]?.string
        if (value.search != nil || !value.filters.isEmpty || value.sort != nil) && value.noMatchText == nil { add(.missingRequired, props.path("noMatchText")) }
        if value.search == nil && value.filters.isEmpty && value.sort == nil && (value.noMatchText != nil || value.resetLabel != nil) { add(.invalidCombination, props.path(value.noMatchText != nil ? "noMatchText" : "resetLabel")) }
        var controls = [String]()
        func control(_ id: String, _ kind: String, _ at: String) {
            if controls.contains(id) { add(.invalidCombination, at) } else { controls.append(id) }
            guard let field = collectionLocalField(id) else { add(.invalidReference, at); return }
            let matches: Bool
            switch (kind, field.rule) { case ("string", .string), ("boolean", .boolean), ("choice", .choice), ("filter", .choice), ("filter", .boolean): matches = true; default: matches = false }
            if !matches { add(.bindingType, at) }
        }
        if let search = value.search { control(search.stateId, "string", props.path("search") + "/stateId") }
        for (index, filter) in value.filters.enumerated() { control(filter.stateId, "filter", props.path("filters") + "/\(index)/stateId") }
        if let sort = value.sort {
            control(sort.stateId, "choice", props.path("sort") + "/stateId")
            if let reverse = sort.reverse { control(reverse.stateId, "boolean", props.path("sort") + "/reverse/stateId") }
            let options: [String] = collectionLocalField(sort.stateId).flatMap { if case .choice(let options) = $0.rule { options.map(\.id) } else { nil } } ?? []
            var seen = Set<String>()
            for (index, order) in sort.orders.enumerated() {
                if !options.contains(order.option) { add(.invalidReference, props.path("sort") + "/orders/\(index)/option") }
                if !seen.insert(order.option).inserted { add(.invalidValue, props.path("sort") + "/orders/\(index)/option") }
            }
        }
        if raw["swipeActions"] != nil {
            let c = try props.field("swipeActions")
            if c.value["leading"] == nil && c.value["trailing"] == nil { add(.missingRequired, c.pointer) }
            var ids = Set<String>()
            func side(_ key: String) throws -> ServerUIRepeatCollection.Swipe.Side? {
                guard c.value[key] != nil else { return nil }
                let field = try c.field(key)
                let actions = try field.field("actions").array().map { action -> ServerUIRepeatCollection.Swipe in
                    let id = try action.s("id")
                    if !ids.insert(id).inserted { add(.duplicateID, action.path("id")) }
                    return .init(id: id, label: try action.s("label"), symbol: try symbol(action.field("symbol")), tone: try action.s("tone"), when: action.value["when"] == nil ? nil : try predicate(action.field("when")), action: try self.action(action.field("action")))
                }
                return .init(fullSwipe: field.value["fullSwipe"]?.bool ?? false, actions: actions)
            }
            value.leading = try side("leading"); value.trailing = try side("trailing")
        }
        if raw["checkable"] != nil {
            let c = try props.field("checkable")
            value.checkable = .init(checked: try predicate(c.field("checked")), label: try operand(c.field("label")), action: try action(c.field("action")), uncheck: c.value["uncheck"] == nil ? nil : try action(c.field("uncheck")), enabledWhen: c.value["enabledWhen"] == nil ? nil : try predicate(c.field("enabledWhen")))
        }
        value.pullToRefresh = raw["pullToRefresh"]?.bool ?? false
        if value.pullToRefresh, let id = raw["providerId"]?.string, let flow = rawSources[id]?["inputs"].flatMap({ ServerUIFlowDecoder.decode($0, at: "").flow }), flow.refresh?.on.contains(.manual) != true { add(.invalidCombination, props.path("pullToRefresh")) }
        return value
    }
    func collectionLocalField(_ id: String) -> D.LocalField? {
        guard let fields = collectionLocalFields else { return nil }
        return fields.first { $0.id == id }
    }
}
