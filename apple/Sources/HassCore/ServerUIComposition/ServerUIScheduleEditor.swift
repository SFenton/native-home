import Foundation

public typealias ServerUISymbol = ServerUICompositionDocument.Symbol

/// A generic, Studio-authored editor for a Home Assistant schedule helper.
public struct ServerUIScheduleEditor: Equatable, Sendable {
    public let node: ServerUICompositionDocument.Node
    public let scheduleId: String
    public let scheduleEntityId: String
    public let enabledEntityId: String?
    public let vacationEntityId: String?
    public let itemIcon: ServerUISymbol?
    public let labels: Labels
    public let defaults: Defaults
    public let fields: [Field]
    public let summary: [SummaryRule]

    public struct Labels: Equatable, Sendable {
        public var add, empty, loading, readOnly, activeSuffix, newTitle, editTitle, deleteConfirm, nameLabel: String
    }
    public struct Defaults: Equatable, Sendable {
        public var label: String
        public var days: [Weekday]
        public var start: String
        public var end: String
    }
    public struct Field: Equatable, Sendable {
        public var key: String
        public var label: String
        public var kind: FieldKind
        public var visibleWhen: Condition?
        public var valueWhenHidden: ScalarValue?
    }
    public enum FieldKind: Equatable, Sendable {
        case choice(style: ChoiceStyle, options: [ChoiceOption], defaultValue: ScalarValue)
        case number(style: NumberStyle, min: Double, max: Double, step: Double, unit: String?, color: String?, trails: [Trail]?, defaultValue: Double)
        case boolean(icon: ServerUISymbol?, defaultValue: Bool)
        case text(placeholder: String?, maxLength: Int?, defaultValue: String)

        public var defaultValue: ScalarValue {
            switch self {
            case .choice(_, _, let value): value
            case .number(_, _, _, _, _, _, _, let value): .number(value)
            case .boolean(_, let value): .bool(value)
            case .text(_, _, let value): .string(value)
            }
        }
        public var isDial: Bool { if case .number(.dial, _, _, _, _, _, _, _) = self { true } else { false } }
    }
    public enum ChoiceStyle: String, Sendable { case menu, grid }
    public enum NumberStyle: String, Sendable { case dial, stepper }
    public struct ChoiceOption: Equatable, Sendable {
        public var value: ScalarValue
        public var label: String
        public var icon: ServerUISymbol?
    }
    public struct Trail: Equatable, Sendable {
        public var from: Double
        public var to: Double
        public var color: String
    }
    public struct Condition: Equatable, Sendable {
        public var field: String
        public var equals: ScalarValue?
        public var notEquals: ScalarValue?
        public func matches(_ values: [String: JSONValue]) -> Bool {
            if let equals { return values[field] == equals.json }
            if let notEquals { return values[field] != notEquals.json }
            return false
        }
    }
    public struct SummaryRule: Equatable, Sendable {
        public var when: Condition?
        public var template: String
    }
    public enum ScalarValue: Equatable, Sendable, Hashable {
        case string(String), number(Double), bool(Bool)
        public var json: JSONValue {
            switch self { case .string(let value): .string(value); case .number(let value): .number(value); case .bool(let value): .bool(value) }
        }
        public init?(_ value: JSONValue) {
            switch value {
            case .string(let value): self = .string(value)
            case .number(let value) where value.isFinite: self = .number(value)
            case .bool(let value): self = .bool(value)
            default: return nil
            }
        }
        public var string: String? { if case .string(let value) = self { value } else { nil } }
        public var number: Double? { if case .number(let value) = self { value } else { nil } }
        public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    }

    public static let reservedKeys: Set<String> = ["rule_id", "label", "rule_days", "start_time", "end_time"]
    public static let fieldPattern = "^[a-z][a-z0-9_]{0,63}$"
    public static let schedulePattern = "^schedule\\.[a-z0-9_]+$"
    public static let entityPattern = "^[a-z0-9_]+\\.[a-z0-9_]+$"
    public static let timePattern = "^([01][0-9]|2[0-3]):[0-5][0-9]$"
    public static let weekdays = Weekday.allCases.map(\.rawValue)

    public init(node: ServerUICompositionDocument.Node, scheduleId: String, scheduleEntityId: String, enabledEntityId: String? = nil,
                vacationEntityId: String? = nil, itemIcon: ServerUISymbol? = nil, labels: Labels, defaults: Defaults,
                fields: [Field] = [], summary: [SummaryRule] = []) {
        self.node = node; self.scheduleId = scheduleId; self.scheduleEntityId = scheduleEntityId
        self.enabledEntityId = enabledEntityId; self.vacationEntityId = vacationEntityId; self.itemIcon = itemIcon
        self.labels = labels; self.defaults = defaults; self.fields = fields; self.summary = summary
    }
}

extension ServerUIScheduleEditor {
    static func decode(_ c: Cursor, node: ServerUICompositionDocument.Node, symbol: (Cursor) throws -> ServerUISymbol) throws -> Self {
        func text(_ key: String) throws -> String { try c.s(key) }
        func optionalSymbol(_ c: Cursor, _ key: String) throws -> ServerUISymbol? {
            guard c.value[key] != nil else { return nil }; return try symbol(c.field(key))
        }
        func condition(_ c: Cursor) throws -> Condition {
            let equals = c.value["equals"].flatMap(ScalarValue.init)
            let not = c.value["notEquals"].flatMap(ScalarValue.init)
            return try .init(field: c.s("field"), equals: equals, notEquals: not)
        }
        let l = try c.field("labels"), d = try c.field("defaults")
        let labels = try Labels(add: l.s("add"), empty: l.s("empty"), loading: l.s("loading"), readOnly: l.s("readOnly"),
            activeSuffix: l.s("activeSuffix"), newTitle: l.s("newTitle"), editTitle: l.s("editTitle"),
            deleteConfirm: l.s("deleteConfirm"), nameLabel: l.s("nameLabel"))
        let defaults = try Defaults(label: d.s("label"), days: d.field("days").array().map { try $0.enumeration() },
            start: d.s("start"), end: d.s("end"))
        let fields = try c.field("fields").array().map { f -> Field in
            let key = try f.s("key"), label = try f.s("label"), kind = try f.s("kind")
            let visible = f.value["visibleWhen"] == nil ? nil : try condition(f.field("visibleWhen"))
            let hidden = f.value["valueWhenHidden"].flatMap(ScalarValue.init)
            let parsed: FieldKind
            switch kind {
            case "choice":
                let options = try f.field("options").array().map { o in
                    try ChoiceOption(value: ScalarValue(o.field("value").value)!, label: o.s("label"), icon: optionalSymbol(o, "icon"))
                }
                parsed = try .choice(style: f.value["style"] == nil ? .menu : f.e("style"), options: options,
                                      defaultValue: ScalarValue(f.field("defaultValue").value)!)
            case "number":
                let trails = try f.value["trails"] == nil ? nil : f.field("trails").array().map {
                    try Trail(from: $0.n("from"), to: $0.n("to"), color: $0.s("color"))
                }
                parsed = try .number(style: f.value["style"] == nil ? .stepper : f.e("style"), min: f.n("min"), max: f.n("max"),
                    step: f.n("step"), unit: f.optionalString("unit"), color: f.optionalString("color"), trails: trails, defaultValue: f.n("defaultValue"))
            case "boolean": parsed = try .boolean(icon: optionalSymbol(f, "icon"), defaultValue: f.b("defaultValue"))
            case "text": parsed = try .text(placeholder: f.optionalString("placeholder"),
                maxLength: f.value["maxLength"] == nil ? nil : f.i("maxLength"), defaultValue: f.s("defaultValue"))
            default: throw ServerUICompositionError(.unknownVariant, f.path("kind"))
            }
            return Field(key: key, label: label, kind: parsed, visibleWhen: visible, valueWhenHidden: hidden)
        }
        let summary = try c.field("summary").array().map { rule in
            try SummaryRule(when: rule.value["when"] == nil ? nil : condition(rule.field("when")), template: rule.s("template"))
        }
        return try Self(node: node, scheduleId: text("scheduleId"), scheduleEntityId: text("scheduleEntityId"),
            enabledEntityId: c.optionalString("enabledEntityId"), vacationEntityId: c.optionalString("vacationEntityId"),
            itemIcon: optionalSymbol(c, "itemIcon"), labels: labels, defaults: defaults, fields: fields, summary: summary)
    }

    static func validate(_ c: Cursor) -> [ServerUICompositionError] {
        var issues: [ServerUICompositionError] = []
        func add(_ code: ServerUICompositionError.Code, _ path: String) { issues.append(.init(code, path)) }
        func invalid(_ path: String) { add(.invalidValue, path) }
        let fields = (try? c.field("fields").array()) ?? []
        var keys = Set<String>()
        for f in fields {
            if let key = try? f.s("key") {
                if Self.reservedKeys.contains(key) { invalid(f.path("key")) }
                if !keys.insert(key).inserted { add(.duplicateID, f.path("key")) }
            }
        }
        if let days = try? c.field("defaults").field("days").array(), Set(days.compactMap { try? $0.string() }).count != days.count {
            add(.duplicateID, c.path("defaults") + "/days")
        }
        func condition(_ value: Cursor, field: String?) {
            guard let ref = try? value.s("field") else { return }
            if ref == field { add(.invalidCombination, value.path("field")) }
            else if !keys.contains(ref) { add(.unknownReference, value.path("field")) }
            let equals = value.value["equals"] != nil, not = value.value["notEquals"] != nil
            if equals == not { add(.invalidCombination, value.pointer) }
        }
        for f in fields {
            let key = try? f.s("key")
            if f.value["visibleWhen"] != nil { condition(try! f.field("visibleWhen"), field: key) }
            guard let kind = try? f.s("kind") else { continue }
            if let hidden = f.value["valueWhenHidden"] {
                let scalar = ScalarValue(hidden)
                let matches = switch kind {
                case "choice": scalar?.string != nil || scalar?.number != nil
                case "number": scalar?.number != nil
                case "boolean": scalar?.bool != nil
                case "text": scalar?.string != nil
                default: false
                }
                if !matches { invalid(f.path("valueWhenHidden")) }
            }
            if kind == "choice" {
                let options = (try? f.field("options").array()) ?? []
                var values = Set<ScalarValue>()
                for option in options {
                    if let value = option.value["value"].flatMap(ScalarValue.init), !values.insert(value).inserted {
                        add(.duplicateID, option.path("value"))
                    }
                }
                if let value = f.value["defaultValue"].flatMap(ScalarValue.init), !values.contains(value) {
                    invalid(f.path("defaultValue"))
                }
            } else if kind == "number" {
                if let min = try? f.n("min"), let max = try? f.n("max"), min >= max { invalid(f.path("max")) }
                if let step = try? f.n("step"), step <= 0 { invalid(f.path("step")) }
                if let min = try? f.n("min"), let max = try? f.n("max"), let value = try? f.n("defaultValue"), value < min || value > max {
                    invalid(f.path("defaultValue"))
                }
                if let trails = try? f.field("trails").array() {
                    for trail in trails {
                        if let from = try? trail.n("from"), let to = try? trail.n("to"),
                           let min = try? f.n("min"), let max = try? f.n("max"), from >= to || from < min || to > max {
                            invalid(trail.pointer)
                        }
                    }
                }
            } else if kind == "text", let value = try? f.s("defaultValue") {
                let max = (try? f.i("maxLength")) ?? 200
                if value.utf16.count > max { add(.limitExceeded, f.path("defaultValue")) }
            }
        }
        if let rules = try? c.field("summary").array() {
            for rule in rules {
                if rule.value["when"] != nil { condition(try! rule.field("when"), field: nil) }
                if let template = try? rule.s("template"), let regex = try? NSRegularExpression(pattern: #"\{([a-z][a-z0-9_]*)(?::label)?\}"#) {
                    for match in regex.matches(in: template, range: NSRange(template.startIndex..., in: template)) {
                        guard let range = Range(match.range(at: 1), in: template) else { continue }
                        if !keys.contains(String(template[range])) { add(.unknownReference, rule.path("template")) }
                    }
                }
            }
        }
        return issues
    }
}
