import Foundation

public typealias ServerUISymbol = ServerUICompositionDocument.Symbol

/// A generic, Studio-authored editor for a Home Assistant schedule helper.
public struct ServerUIScheduleEditor: Equatable, Sendable {
    public let node: ServerUICompositionDocument.Node
    public let scheduleId: String
    public let scheduleEntityId: String
    public var storage = "ha-schedule"
    public var json: JSONStorage?
    public var timeMode = "range"
    public var overlap = "reject"
    public var grouping = "rules"
    public var entryNames = true
    public var entryEnabled: EntryEnabled?
    public var copyToDays: CopyToDays?
    public var maxEntries: Int?
    public var maxEntriesPerDay: Int?
    public var autoEnableBlocker: String? { autoEnableBlockedByEntityId ?? vacationEntityId }
    public var autoEnableBlockedByEntityId: String?
    /// The legacy vacationEntityId remains accepted only in HA mode.
    public static let legacyBlockerKey = "vacationEntityId"
    public struct JSONStorage: Equatable, Sendable {
        public let value: ServerUIStructuredRead
        public let format: String
        public let saveAction: ServerUIAction
        public init(value: ServerUIStructuredRead, format: String = "object", saveAction: ServerUIAction) { self.value = value; self.format = format; self.saveAction = saveAction }
    }
    public enum ServerUIAction: Equatable, Sendable { case service(ServerUICallService), http(ServerUIHttpAction) }
    public struct EntryEnabled: Equatable, Sendable { public let label: String; public let defaultValue: Bool; public init(label: String, defaultValue: Bool) { self.label = label; self.defaultValue = defaultValue } }
    public struct CopyToDays: Equatable, Sendable { public let label: String; public let existing: String; public init(label: String, existing: String) { self.label = label; self.existing = existing } }
    public let enabledEntityId: String?
    public let vacationEntityId: String?
    public let itemIcon: ServerUISymbol?
    public let labels: Labels
    public let defaults: Defaults
    public let fields: [Field]
    public let summary: [SummaryRule]

    public struct Labels: Equatable, Sendable {
        public var add, empty, loading, readOnly, activeSuffix, newTitle, editTitle, deleteConfirm, nameLabel: String
        public var copyToDays: String?; public var copyConfirm: String?; public var overlapError: String?
        public var nameRequiredError: String?; public var daysRequiredError: String?; public var staleError: String?
        public init(add: String, empty: String, loading: String, readOnly: String, activeSuffix: String, newTitle: String, editTitle: String, deleteConfirm: String, nameLabel: String) {
            self.add = add; self.empty = empty; self.loading = loading; self.readOnly = readOnly; self.activeSuffix = activeSuffix; self.newTitle = newTitle; self.editTitle = editTitle; self.deleteConfirm = deleteConfirm; self.nameLabel = nameLabel
        }
    }
    public struct Defaults: Equatable, Sendable {
        public var label: String
        public var days: [Weekday]
        public var start: String
        public var end: String
        public var time: String?
        public init(label: String, days: [Weekday], start: String = "", end: String = "", time: String? = nil) {
            self.label = label; self.days = days; self.start = start; self.end = end; self.time = time
        }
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
        var labels = try Labels(add: l.s("add"), empty: l.s("empty"), loading: l.s("loading"), readOnly: l.s("readOnly"),
            activeSuffix: l.s("activeSuffix"), newTitle: l.s("newTitle"), editTitle: l.s("editTitle"),
            deleteConfirm: l.s("deleteConfirm"), nameLabel: l.s("nameLabel"))
        labels.copyToDays = try l.optionalString("copyToDays"); labels.copyConfirm = try l.optionalString("copyConfirm")
        labels.overlapError = try l.optionalString("overlapError"); labels.nameRequiredError = try l.optionalString("nameRequiredError")
        labels.daysRequiredError = try l.optionalString("daysRequiredError"); labels.staleError = try l.optionalString("staleError")
        let defaults = try Defaults(label: d.s("label"), days: d.field("days").array().map { try $0.enumeration() },
            start: d.optionalString("start") ?? "", end: d.optionalString("end") ?? "", time: d.optionalString("time"))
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
        var editor = try Self(node: node, scheduleId: c.optionalString("scheduleId") ?? "", scheduleEntityId: c.optionalString("scheduleEntityId") ?? "",
            enabledEntityId: c.optionalString("enabledEntityId"), vacationEntityId: c.optionalString(Self.legacyBlockerKey),
            itemIcon: optionalSymbol(c, "itemIcon"), labels: labels, defaults: defaults, fields: fields, summary: summary)
        editor.storage = try c.optionalString("storage") ?? "ha-schedule"; editor.timeMode = try c.optionalString("timeMode") ?? "range"
        editor.overlap = try c.optionalString("overlap") ?? "reject"; editor.grouping = try c.optionalString("grouping") ?? "rules"
        editor.entryNames = c.value["entryNames"] != .bool(false)
        editor.maxEntries = try c.value["maxEntries"].map { _ in try c.i("maxEntries") }
        editor.maxEntriesPerDay = try c.value["maxEntriesPerDay"].map { _ in try c.i("maxEntriesPerDay") }
        editor.autoEnableBlockedByEntityId = try c.optionalString("autoEnableBlockedByEntityId")
        if c.value["entryEnabled"] != nil { let x = try c.field("entryEnabled"); editor.entryEnabled = try .init(label: x.s("label"), defaultValue: x.b("defaultValue")) }
        if c.value["copyToDays"] != nil { let x = try c.field("copyToDays"); editor.copyToDays = try .init(label: x.s("label"), existing: x.s("existing")) }
        return editor
    }

    static func validate(_ c: Cursor) -> [ServerUICompositionError] {
        var issues: [ServerUICompositionError] = []
        func add(_ code: ServerUICompositionError.Code, _ path: String) { issues.append(.init(code, path)) }
        func invalid(_ path: String) { add(.invalidValue, path) }
        let fields = (try? c.field("fields").array()) ?? []
        let json = c.value["storage"] == .string("json")
        if json {
            if c.value["json"] == nil { add(.missingRequired, c.path("json")) }
            for key in ["scheduleId", "scheduleEntityId", "enabledEntityId", Self.legacyBlockerKey, "autoEnableBlockedByEntityId"] where c.value[key] != nil { add(.invalidCombination, c.path(key)) }
        } else {
            for key in ["scheduleId", "scheduleEntityId"] where c.value[key] == nil { add(.missingRequired, c.path(key)) }
            for key in ["json", "entryEnabled"] where c.value[key] != nil { add(.invalidCombination, c.path(key)) }
            if c.value["timeMode"] != nil && c.value["timeMode"] != .string("range") { add(.invalidCombination, c.path("timeMode")) }
            if c.value["overlap"] == .string("allow") { add(.invalidCombination, c.path("overlap")) }
        }
        if c.value[Self.legacyBlockerKey] != nil, c.value["autoEnableBlockedByEntityId"] != nil { add(.invalidCombination, c.path("autoEnableBlockedByEntityId")) }
        let mode = c.value["timeMode"]?.string ?? "range", d = (try? c.field("defaults"))
        if let d {
            for key in ["start", "end", "time"] {
                let needed = mode == "range" && key != "time" || mode == "point" && key == "time"
                if needed && d.value[key] == nil { add(.missingRequired, d.path(key)) }
                if !needed && d.value[key] != nil { add(.invalidCombination, d.path(key)) }
            }
        }
        var keys = Set<String>()
        for f in fields {
            if let key = try? f.s("key") {
                if Self.reservedKeys.contains(key) || json && ["id", "days", "time", "start", "end", "enabled", "values"].contains(key) { invalid(f.path("key")) }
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
