import Foundation

public struct ServerUIRepeatCollection: Equatable, Sendable {
    public enum Layout: String, Sendable { case list, grid, horizontalCarousel = "horizontal-carousel" }
    public struct SortKey: Equatable, Sendable {
        public var value: ServerUIOperand
        public var kind: String
        public var direction: String
        public init(value: ServerUIOperand, kind: String, direction: String) { self.value = value; self.kind = kind; self.direction = direction }
    }
    public struct Control: Equatable, Sendable { public var stateId: String; public var label: String
        public init(stateId: String, label: String) { self.stateId = stateId; self.label = label }
    }
    public struct Search: Equatable, Sendable { public var stateId: String; public var placeholder: String; public var clearLabel: String?
        public init(stateId: String, placeholder: String, clearLabel: String? = nil) { self.stateId = stateId; self.placeholder = placeholder; self.clearLabel = clearLabel }
    }
    public struct Sort: Equatable, Sendable {
        public struct Order: Equatable, Sendable { public var option: String; public var keys: [SortKey] }
        public var stateId: String; public var label: String; public var orders: [Order]; public var reverse: Control?
        public init(stateId: String, label: String, orders: [Order], reverse: Control? = nil) { self.stateId = stateId; self.label = label; self.orders = orders; self.reverse = reverse }
    }
    public struct Sections: Equatable, Sendable {
        public struct Value: Equatable, Sendable { public var key: JSONValue; public var title: String }
        public var by: ServerUIOperand; public var order: String; public var kind: String?; public var direction: String?
        public var values: [Value]; public var showEmpty: Bool; public var label: ServerUIOperand?; public var noneText: String?
        public var showCount: Bool; public var header: Bool
    }
    public struct Swipe: Equatable, Sendable {
        public struct Side: Equatable, Sendable {
            public var fullSwipe: Bool
            public var actions: [Swipe]
            public init(fullSwipe: Bool = false, actions: [Swipe]) { self.fullSwipe = fullSwipe; self.actions = actions }
        }
        public var id: String; public var label: String; public var symbol: ServerUICompositionDocument.Symbol
        public var tone: String; public var when: ServerUIPredicate?; public var action: ServerUICompositionDocument.Action
        public init(id: String, label: String, symbol: ServerUICompositionDocument.Symbol, tone: String, when: ServerUIPredicate? = nil, action: ServerUICompositionDocument.Action) { self.id = id; self.label = label; self.symbol = symbol; self.tone = tone; self.when = when; self.action = action }
    }
    public struct Check: Equatable, Sendable {
        public var checked: ServerUIPredicate; public var label: ServerUIOperand
        public var action: ServerUICompositionDocument.Action; public var uncheck: ServerUICompositionDocument.Action?
        public var enabledWhen: ServerUIPredicate?
        public init(checked: ServerUIPredicate, label: ServerUIOperand, action: ServerUICompositionDocument.Action, uncheck: ServerUICompositionDocument.Action? = nil, enabledWhen: ServerUIPredicate? = nil) { self.checked = checked; self.label = label; self.action = action; self.uncheck = uncheck; self.enabledWhen = enabledWhen }
    }
    public var layout: Layout
    public var key: [String]?
    public var listStyle = "plain"
    public var separators = true
    public var minItemWidth = 160
    public var maxItemWidth = 600
    public var minColumns = 1
    public var maxColumns = 8
    public var itemAspectRatio: Double?
    public var rows = 1
    public var regularRows: Int?
    public var snap = "item"
    public var peek = 0
    public var indicator = "none"
    public var buttons = "never"
    public var label: String?
    public var previousLabel: String?
    public var nextLabel: String?
    public var `where`: ServerUIPredicate?
    public var order: [SortKey] = []
    public var sections: Sections?
    public var search: Search?
    public var filters: [Control] = []
    public var sort: Sort?
    public var noMatchText: String?
    public var resetLabel: String?
    public var leading: Swipe.Side?
    public var trailing: Swipe.Side?
    public var checkable: Check?
    public var pullToRefresh = false
    public var readsIndex = false
    public var host: ServerUIRepeatHost = .inline
    public var raw: JSONValue = .null
    public init(layout: Layout) { self.layout = layout }
    public static func rowKey(_ value: JSONValue) -> String? {
        switch value {
        case .string(let value): return "s:" + value.precomposedStringWithCanonicalMapping
        case .number(let value) where value.isFinite: return ServerUIFlowText.scalarText(.number(value)).map { "n:" + $0 }
        case .bool(let value): return "b:" + String(value)
        default: return nil
        }
    }
}

public enum ServerUIRepeatHost: String, Sendable { case page, inline, strip }
