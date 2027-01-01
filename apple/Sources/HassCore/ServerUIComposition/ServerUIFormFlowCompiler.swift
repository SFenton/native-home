import Foundation

// MARK: - Form-flow compilation

extension ServerUICompositionCompiler {
    /// Compiles the `props.flow` form variant and checks all references and semantic combinations.
    /// Evaluation-only decoding tolerates corpus subjects that Studio's runner never submits to publication validation.
    mutating func formFlow(_ c: Cursor, evaluationOnly: Bool = false) throws -> ServerUIFormFlow {
        formFlowEvaluationOnly = evaluationOnly
        defer { formFlowEvaluationOnly = false }
        let draftCursors = try c.field("draft").array()
        let stepCursors = try c.field("steps").array()
        let operationCursors = try c.value["operations"].map { try Cursor($0, c.path("operations")).array() } ?? []
        var captureOps: Set<String> = []
        for step in stepCursors {
            let groups = try step.field("groups").array()
            for group in groups {
                for field in try group.field("fields").array() {
                    guard case .array(let actions)? = field.value["camera"]?["onCapture"] else { continue }
                    for action in actions where action["type"] == .string("run") {
                        if let operation = action["operation"]?.string { captureOps.insert(operation) }
                    }
                }
            }
        }
        for operation in operationCursors {
            if let id = try? operation.s("id"), operation.value["http"]?["upload"] == .bool(true) {
                if operation.value["data"]?["input"] != nil { add(.invalidCombination, operation.path("data")) }
            }
        }
        let byOperation = Dictionary(operationCursors.compactMap { c -> (String, Cursor)? in (try? c.s("id")).map { ($0, c) } }, uniquingKeysWith: { first, _ in first })
        var queue = Array(captureOps)
        while !queue.isEmpty {
            let id = queue.removeFirst()
            guard let next = try? byOperation[id]?.field("then").array() else { continue }
            for item in next {
                if let next = try? item.string(), captureOps.insert(next).inserted { queue.append(next) }
            }
        }

        var draft: [ServerUIFormFlow.DraftKey] = []
        for (index, item) in draftCursors.enumerated() {
            let path = c.path("draft") + "/\(index)"
            let kind: ServerUIFormFlow.DraftKind = try item.e("kind")
            let initial = try formFlowOptionalOperand(item, "initial", at: path, initial: true)
            var bounds: ServerUIFormFlow.Bounds?
            if item.value["bounds"] != nil {
                let field = try item.field("bounds")
                bounds = try .init(min: field.n("min"), max: field.n("max"),
                                    step: field.value["step"].map { _ in try field.n("step") })
                if let bounds, bounds.min > bounds.max { add(.invalidValue, field.pointer) }
            }
            let options = try item.value["options"].map { _ in
                try item.field("options").array().map { option in
                    try ServerUIFormFlow.Option(value: option.s("value"), label: option.s("label"))
                }
            }
            let key = try item.s("key")
            let dynamic = try item.value["optionsFrom"].map { _ in try formFlowOptions(item.field("optionsFrom")) }
            if kind == .choice, options == nil, dynamic == nil { add(.missingRequired, item.path("options")) }
            if kind != .choice, options != nil { add(.invalidCombination, item.path("options")) }
            if kind != .choice, dynamic != nil { add(.invalidCombination, item.path("optionsFrom")) }
            if kind != .text, item.value["maxLength"] != nil { add(.invalidCombination, item.path("maxLength")) }
            if kind != .number, bounds != nil { add(.invalidCombination, item.path("bounds")) }
            if kind == .records, item.value["maxItems"] == nil { add(.missingRequired, item.path("maxItems")) }
            if kind == .records, item.value["fields"] == nil { add(.missingRequired, item.path("fields")) }
            if kind == .records, let max = try? item.i("maxItems"), max > 50 { add(.limitExceeded, item.path("maxItems")) }
            if kind == .records, let fields = try? item.field("fields").array(), let max = try? item.i("maxItems"), fields.count * max > 400 { add(.limitExceeded, item.path("key")) }
            if ![ServerUIFormFlow.DraftKind.stringList, .weekdays, .records].contains(kind), item.value["minItems"] != nil { add(.invalidCombination, item.path("minItems")) }
            if kind != .stringList, item.value["itemMaxLength"] != nil { add(.invalidCombination, item.path("itemMaxLength")) }
            if kind != .records, item.value["fields"] != nil { add(.invalidCombination, item.path("fields")) }
            if kind == .weekdays, let min = try? item.i("minItems"), min > 7 { add(.invalidValue, item.path("minItems")) }
            let maxLength: Int? = try item.value["maxLength"].map { _ in try item.i("maxLength") }
            let fields = try item.value["fields"].map { _ in try item.field("fields").array().map { field in
                let rowKind: ServerUIFormFlow.DraftKind = try field.e("kind")
                if rowKind == .records || rowKind == .stringList { add(.invalidCombination, field.path("kind")) }
                return try ServerUIFormFlow.DraftKey(key: field.s("key"), kind: rowKind,
                    initial: formFlowOptionalOperand(field, "initial", at: field.pointer, initial: true),
                    maxLength: field.value["maxLength"].map { _ in try field.i("maxLength") },
                    bounds: field.value["bounds"].map { _ in let b = try field.field("bounds"); return try .init(min: b.n("min"), max: b.n("max"), step: b.value["step"].map { _ in try b.n("step") }) },
                    options: field.value["options"].map { _ in try field.field("options").array().map { try .init(value: $0.s("value"), label: $0.s("label")) } },
                    minItems: field.value["minItems"].map { _ in try field.i("minItems") })
            } }
            if let fields { addDuplicatePointers(fields.map(\.key), at: item.path("fields"), suffix: "key") }
            draft.append(.init(key: key, kind: kind, initial: initial, maxLength: maxLength, bounds: bounds, options: options,
                optionsFrom: dynamic, minItems: try item.value["minItems"].map { _ in try item.i("minItems") },
                maxItems: try item.value["maxItems"].map { _ in try item.i("maxItems") },
                itemMaxLength: try item.value["itemMaxLength"].map { _ in try item.i("itemMaxLength") }, fields: fields))
        }
        addDuplicatePointers(try draftCursors.map { try $0.s("key") }, at: c.path("draft"), suffix: "key")

        var operations: [ServerUIFormFlow.Operation] = []
        for (index, item) in operationCursors.enumerated() {
            let path = c.path("operations") + "/\(index)"
            let id = try item.s("id")
            let capture = captureOps.contains(id)
            let target = try formFlowOptionalOperand(item, "target", at: path)
            let http: ServerUIFormFlow.Operation.HTTP?
            if item.value["http"] != nil {
                require("http-request")
                let value = try item.field("http")
                http = .init(requestId: try value.s("requestId"),
                             body: try formFlowOptionalOperand(value, "body", at: value.pointer),
                             upload: value.value["upload"] == .bool(true))
            } else { http = nil }
            let busyText = try formFlowOptionalOperand(item, "busyText", at: path)
            let when = try formFlowOptionalPredicate(item, "when", at: path)
            let failWhen = try formFlowOptionalPredicate(item, "failWhen", at: path)
            let failureText = try formFlowOperand(item.field("failureText"))
            var data: [ServerUIFormFlow.DataEntry] = []
            for entry in try item.field("data").array() {
                if entry.value["key"] != nil {
                    let condition = try formFlowOptionalPredicate(entry, "when", at: entry.pointer, capture: capture)
                    if entry.value["draft"] != nil {
                        require("form-flow-fields")
                        data.append(try .draft(key: entry.s("key"), source: entry.s("draft"), encoding: entry.optionalString("as"), pluck: entry.optionalString("pluck"), when: condition))
                    } else if entry.value["uploads"] != nil {
                        require("form-attachments"); require("http-request")
                        data.append(try .uploads(key: entry.s("key"), field: entry.s("uploads"), path: entry.value["path"].map { _ in try entry.field("path").array().map { try $0.string() } }, when: condition))
                    } else {
                        let value = try formFlowOperand(entry.field("value"), capture: capture)
                        data.append(.value(key: try entry.s("key"), value: value, when: condition))
                    }
                } else {
                    let reference = try formFlowResultReference(entry.field("from"))
                    data.append(.pick(try entry.field("pick").array().map { try $0.string() }, from: reference))
                }
            }
            var assignments: [ServerUIFormFlow.Assignment] = []
            if item.value["assign"] != nil {
                for entry in try item.field("assign").array() {
                    assignments.append(.init(key: try entry.s("key"),
                                             value: try formFlowOperand(entry.field("value")),
                                             policy: try entry.e("policy"),
                                             when: try formFlowOptionalPredicate(entry, "when", at: entry.pointer)))
                }
            }
            var statuses: [ServerUIFormFlow.Status] = []
            if item.value["status"] != nil {
                for entry in try item.field("status").array() {
                    statuses.append(.init(when: try formFlowOptionalPredicate(entry, "when", at: entry.pointer),
                                          text: try formFlowOperand(entry.field("text")),
                                          severity: try entry.e("severity")))
                }
            }
            let kind: ServerUIFormFlow.Operation.Kind = try item.e("kind")
            if kind == .fire, item.value["assign"] != nil { add(.invalidCombination, item.path("assign")) }
            let mode: ServerUIFormFlow.Operation.Mode = try item.e("mode")
            if item.value["exitWhileBusy"] != nil, mode != .blocking { add(.invalidCombination, item.path("exitWhileBusy")) }
            let idempotencyKey = try item.optionalString("idempotencyKey")
            if let idempotencyKey, data.contains(where: {
                switch $0 {
                case .value(let key, _, _): key == idempotencyKey
                case .pick(let keys, _): keys.contains(idempotencyKey)
                case .draft(let key, _, _, _, _), .uploads(let key, _, _, _): key == idempotencyKey
                }
            }) { add(.invalidCombination, item.path("idempotencyKey")) }
            operations.append(.init(id: id, kind: kind, service: try item.optionalString("service") ?? "", target: target, data: data,
                                    timeoutSeconds: try item.i("timeoutSeconds"), mode: mode, busyText: busyText,
                                    when: when, reuse: item.value["reuse"] != nil,
                                    idempotencyKey: idempotencyKey, failWhen: failWhen, failureText: failureText,
                                    blocksSubmit: item.value["blocksSubmit"] == .bool(true), assign: assignments,
                                    then: try item.value["then"].map { _ in try item.field("then").array().map { try $0.string() } } ?? [],
                                    status: statuses,
                                    exitWhileBusy: try item.value["exitWhileBusy"].map { _ in try item.e("exitWhileBusy") }, http: http))
        }
        addDuplicatePointers(try operationCursors.map { try $0.s("id") }, at: c.path("operations"), suffix: "id")

        var steps: [ServerUIFormFlow.Step] = []
        var allFields: [ServerUIFormFlow.Field] = []
        for (stepIndex, item) in stepCursors.enumerated() {
            let stepBase = c.path("steps") + "/\(stepIndex)"
            let instructions = try item.value["instructions"].map { _ in
                try item.field("instructions").array().map { try formFlowOperand($0) }
            } ?? []
            var groups: [ServerUIFormFlow.Group] = []
            for (groupIndex, rawGroup) in (try item.field("groups").array()).enumerated() {
                let groupPath = stepBase + "/groups/\(groupIndex)"
                var fields: [ServerUIFormFlow.Field] = []
                for (fieldIndex, rawField) in (try rawGroup.field("fields").array()).enumerated() {
                    let fieldPath = groupPath + "/fields/\(fieldIndex)"
                    fields.append(try formFlowField(rawField, at: fieldPath))
                }
                groups.append(.init(id: try rawGroup.s("id"),
                                    title: try formFlowOptionalOperand(rawGroup, "title", at: groupPath),
                                    footer: try formFlowOptionalOperand(rawGroup, "footer", at: groupPath),
                                    visibleWhen: try formFlowOptionalPredicate(rawGroup, "visibleWhen", at: groupPath),
                                    fields: fields))
                allFields.append(contentsOf: fields)
            }
            let primary = try formFlowStepAction(item.field("primary"))
            let secondary = try item.value["secondary"].map { _ in try formFlowStepAction(item.field("secondary")) }
            let onEnter = try item.value["onEnter"].map { _ in try formFlowActions(item.field("onEnter")) } ?? []
            steps.append(.init(id: try item.s("id"), title: try item.optionalString("title"), instructions: instructions,
                               groups: groups, primary: primary, secondary: secondary, onEnter: onEnter))
        }
        addDuplicatePointers(try stepCursors.map { try $0.s("id") }, at: c.path("steps"), suffix: "id")
        if allFields.count > ServerUIFormFlow.Limits.fields { add(.limitExceeded, c.path("steps")) }

        let submitCursor = try c.field("submit")
        let submit = try ServerUIFormFlow.Submit(
            operation: submitCursor.s("operation"),
            ensure: submitCursor.value["ensure"].map { _ in try submitCursor.field("ensure").array().map { try $0.string() } } ?? [],
            requires: formFlowOptionalPredicate(submitCursor, "requires", at: submitCursor.pointer),
            requiresText: formFlowOptionalOperand(submitCursor, "requiresText", at: submitCursor.pointer),
            done: formFlowDone(submitCursor.field("done")),
            refresh: submitCursor.value["refresh"].map { _ in try formFlowRefreshes(submitCursor.field("refresh")) } ?? []
        )
        if submit.requires != nil, submit.requiresText == nil { add(.missingRequired, submitCursor.path("requiresText")) }

        var exit: ServerUIFormFlow.Exit?
        if c.value["exit"] != nil {
            let raw = try c.field("exit")
            var confirmation: ServerUIFormFlow.Confirmation?
            if raw.value["confirm"] != nil {
                let copy = try raw.field("confirm")
                confirmation = try .init(title: copy.s("title"), message: copy.s("message"), confirmLabel: copy.s("confirmLabel"))
            }
            exit = try .init(whileBusy: raw.e("whileBusy"), confirmation: confirmation,
                             withChanges: raw.value["withChanges"].map { _ in try raw.e("withChanges") })
        }
        if exit?.whileBusy == .confirm, exit?.confirmation == nil { add(.missingRequired, c.path("exit") + "/confirm") }
        if exit?.confirmation == nil, operations.contains(where: { $0.mode == .blocking && ($0.exitWhileBusy ?? exit?.whileBusy) == .confirm }) {
            add(.missingRequired, c.path("exit") + "/confirm")
        }

        var flow = ServerUIFormFlow(title: try c.optionalString("title"),
                                    subtitle: try formFlowOptionalOperand(c, "subtitle", at: c.pointer),
                                    draft: draft, steps: steps, operations: operations, submit: submit, exit: exit,
                                    unavailableText: try c.optionalString("unavailableText"))
        if case .object(let initial) = c.value["initialValues"] {
            require("form-flow-fields")
            if initial.isEmpty { add(.invalidValue, c.path("initialValues")) }
            for key in initial.keys.sorted() {
                let cursor = try c.field("initialValues").field(key)
                if !draft.contains(where: { $0.key == key }) { add(.invalidReference, cursor.pointer) }
                if cursor.value["type"] == .string("source") {
                    if let read = structuredRead(cursor) { flow.initialValues[key] = .structured(read) }
                } else { flow.initialValues[key] = try .operand(formFlowOperand(cursor, initial: true)) }
            }
        }
        try checkFormFlow(flow, at: c.pointer)
        return flow
    }

    mutating func structuredRead(_ c: Cursor) -> ServerUIStructuredRead? {
        guard let read = ServerUIStructuredRead.decode(c.value, at: c.pointer, issues: &issues) else { return nil }
        if read.path == ["state"] || read.path.first == "attributes" {
            expressionRefs.append(.init(sourceId: read.sourceId, path: read.path, pointer: c.pointer, kind: .string))
        } else { add(.invalidReference, c.path("path")) }
        return read
    }

    private mutating func formFlowOptions(_ c: Cursor) throws -> ServerUIFormFlow.OptionsFrom {
        require("form-flow-fields")
        let from = try c.field("from")
        let source: ServerUIFormFlow.OptionsFrom.From
        if from.value["type"] == .string("records") {
            let id = try from.s("providerId")
            source = .records(id)
            providerRefs.append(.init(id: id, isCollection: false, template: nil, refreshable: false, pointer: from.path("providerId")))
            if c.value["valuePath"] == nil { add(.missingRequired, c.path("valuePath")) }
        } else { source = .source(structuredRead(from)!) }
        if c.value["labels"] != nil, c.value["labelPath"] != nil { add(.invalidCombination, c.path("labels")) }
        func path(_ key: String) throws -> [String]? { try c.value[key].map { _ in try c.field(key).array().map { try $0.string() } } }
        return try .init(from: source, valuePath: path("valuePath"), labelPath: path("labelPath"), labels: c.optionalString("labels"),
            loadingText: c.s("loadingText"), emptyText: c.s("emptyText"), errorText: c.s("errorText"))
    }

    private mutating func formFlowOperand(_ c: Cursor, initial: Bool = false, capture: Bool = false) throws -> ServerUIOperand {
        var parser = ServerUIExpressionParser(formFlow: true, formFlowInitial: initial, formFlowCapture: capture,
                                              evaluationOnly: formFlowEvaluationOnly)
        let value = parser.operand(c.value, at: c.pointer)
        expressionRefs += parser.references
        if parser.usedOperands { require("operands") }
        for need in parser.needs { require(need) }
        if !parser.references.isEmpty { require("bindings") }
        issues += parser.issues
        if let value { return value }
        guard parser.issues.isEmpty else { return .literal(.string("")) }
        throw Issue(.invalidValue, c.pointer)
    }

    private mutating func formFlowPredicate(_ c: Cursor, capture: Bool = false) throws -> ServerUIPredicate {
        var parser = ServerUIExpressionParser(formFlow: true, formFlowCapture: capture,
                                              evaluationOnly: formFlowEvaluationOnly)
        let value = parser.predicate(c.value, at: c.pointer)
        expressionRefs += parser.references
        for need in parser.needs { require(need) }
        if !parser.references.isEmpty { require("bindings") }
        issues += parser.issues
        if let value { return value }
        guard parser.issues.isEmpty else { return .viewer(isAdmin: true, userIds: nil) }
        throw Issue(.invalidValue, c.pointer)
    }

    private mutating func formFlowOptionalOperand(_ c: Cursor, _ key: String, at: String,
                                                   initial: Bool = false) throws -> ServerUIOperand? {
        guard c.value[key] != nil else { return nil }
        return try formFlowOperand(c.field(key), initial: initial)
    }

    private mutating func formFlowOptionalPredicate(_ c: Cursor, _ key: String, at: String,
                                                     capture: Bool = false) throws -> ServerUIPredicate? {
        guard c.value[key] != nil else { return nil }
        return try formFlowPredicate(c.field(key), capture: capture)
    }

    private mutating func formFlowResultReference(_ c: Cursor) throws -> ServerUIFormFlow.ResultReference {
        let path = try c.field("path").array().map { try $0.string() }
        for (index, segment) in path.enumerated() {
            if segment.utf8.count > 160 || !ServerUICompositionShape.matches(segment, "^[A-Za-z0-9_-]+$")
                || segment.allSatisfy(\.isNumber) || ["__proto__", "prototype", "constructor"].contains(segment) {
                add(.invalidValue, c.path("path") + "/\(index)")
            }
        }
        return try .init(operation: c.s("operation"), path: path)
    }

    private mutating func formFlowActions(_ c: Cursor) throws -> [ServerUIFormFlow.Action] {
        try c.array().map { try formFlowAction($0) }
    }

    private mutating func formFlowAction(_ c: Cursor) throws -> ServerUIFormFlow.Action {
        switch try c.s("type") {
        case "set":
            let raw = try c.field("value")
            let value: ServerUIFormFlow.SetValue
            switch try raw.s("type") {
            case "clear": value = .clear
            case "operand": value = try .operand(formFlowOperand(raw.field("value")))
            case "today":
                if raw.value["add"] != nil {
                    let add = try raw.field("add")
                    value = .today(add: try formFlowDateOffset(add))
                } else { value = .today(add: nil) }
            default: throw Issue(.unknownVariant, raw.path("type"))
            }
            return try .set(key: c.s("key"), value: value)
        case "run": return try .run(operation: c.s("operation"))
        case "cancel": return try .cancel(operation: c.s("operation"))
        case "next": return .next
        case "goto": return try .goto(step: c.s("step"))
        case "back": return .back
        case "submit": return .submit
        default: throw Issue(.unknownVariant, c.path("type"))
        }
    }

    private mutating func formFlowDateOffset(_ c: Cursor) throws -> ServerUIFormFlow.DateOffset {
        if c.value["days"] != nil { return try .days(c.i("days")) }
        return try .months(c.i("months"))
    }

    private mutating func formFlowStepAction(_ c: Cursor) throws -> ServerUIFormFlow.StepAction {
        try .init(label: formFlowOperand(c.field("label")), actions: formFlowActions(c.field("do")),
                  enabledWhen: formFlowOptionalPredicate(c, "enabledWhen", at: c.pointer))
    }

    private mutating func formFlowCamera(_ c: Cursor) throws -> ServerUIFormFlow.Camera {
        switch try c.s("type") {
        case "detect":
            try .detect(.init(formats: c.field("formats").array().map { try $0.string() },
                              cooldownMilliseconds: c.i("cooldownMs"),
                              activityText: c.optionalString("activityText"),
                              armedWhen: formFlowOptionalPredicate(c, "armedWhen", at: c.pointer),
                              onValue: formFlowActions(c.field("onValue"))))
        case "photo":
            try .photo(.init(maxSide: c.i("maxSide"), quality: c.n("quality"), shutterLabel: c.s("shutterLabel"),
                             onCapture: formFlowActions(c.field("onCapture"))))
        default: throw Issue(.unknownVariant, c.path("type"))
        }
    }

    private mutating func formFlowField(_ c: Cursor, at: String) throws -> ServerUIFormFlow.Field {
        let controlName = try c.s("control")
        if controlName != "date-presets", c.value["presets"] != nil { add(.invalidCombination, c.path("presets")) }
        else if controlName != "date-presets", c.value["also"] != nil { add(.invalidCombination, c.path("also")) }
        if controlName != "button", c.value["do"] != nil { add(.invalidCombination, c.path("do")) }
        else if controlName != "button", c.value["role"] != nil { add(.invalidCombination, c.path("role")) }
        if controlName != "note", c.value["value"] != nil { add(.invalidCombination, c.path("value")) }
        if controlName != "camera", c.value["camera"] != nil { add(.invalidCombination, c.path("camera")) }
        if controlName == "date-presets", c.value["presets"] == nil { add(.missingRequired, c.path("presets")) }
        if controlName == "button", c.value["do"] == nil { add(.missingRequired, c.path("do")) }
        if controlName == "note", c.value["value"] == nil { add(.missingRequired, c.path("value")) }
        for (name, key) in [("string-list", "list"), ("repeating-group", "repeat"), ("attachments", "attachments")] {
            if controlName == name, c.value[key] == nil { add(.missingRequired, c.path(key)) }
            if controlName != name, c.value[key] != nil { add(.invalidCombination, c.path(key)) }
        }
        let control: ServerUIFormFlow.Control
        switch controlName {
        case "text": control = .text
        case "multiline": control = .multiline
        case "number": control = .number
        case "toggle": control = .toggle
        case "choice": control = .choice
        case "date": control = .date
        case "time": control = .time
        case "percent": control = .percent
        case "segmented": control = .segmented
        case "weekday-select": control = .weekdaySelect
        case "string-list":
            let list = try c.field("list")
            control = try .stringList(.init(addLabel: list.s("addLabel"), placeholder: list.optionalString("placeholder"), emptyText: list.optionalString("emptyText")))
        case "repeating-group":
            let repeatConfig = try c.field("repeat")
            let fields = try repeatConfig.field("fields").array().map { row in
                func predicate(_ key: String) throws -> ServerUIPredicate? {
                    guard row.value[key] != nil else { return nil }
                    let raw = try row.field(key)
                    var parser = ServerUIExpressionParser(scope: .cell(.record([:]), placeholder: false))
                    let value = parser.predicate(raw.value, at: raw.pointer)
                    issues += parser.issues; expressionRefs += parser.references
                    for need in parser.needs { require(need) }
                    return value
                }
                return try ServerUIFormFlow.RowField(key: row.s("key"), label: row.s("label"), control: row.s("control"), placeholder: row.optionalString("placeholder"),
                    required: row.value["required"] == .bool(true), visibleWhen: predicate("visibleWhen"), enabledWhen: predicate("enabledWhen"))
            }
            control = try .repeatingGroup(.init(itemTitle: repeatConfig.s("itemTitle"), addLabel: repeatConfig.s("addLabel"), removeLabel: repeatConfig.s("removeLabel"),
                emptyText: repeatConfig.optionalString("emptyText"), reorder: repeatConfig.value["reorder"] == .bool(true), fields: fields))
        case "attachments":
            let a = try c.field("attachments")
            require("form-attachments"); require("http-request")
            control = try .attachments(.init(sources: a.field("sources").array().map { try $0.string() }, accept: a.field("accept").array().map { try $0.string() },
                maxFiles: a.i("maxFiles"), maxFileBytes: a.i("maxFileBytes"), addLabel: a.s("addLabel"), operation: a.s("operation")))
        case "date-presets":
            let presets = try c.value["presets"].map { _ in
                try c.field("presets").array().map { preset in
                    try ServerUIFormFlow.Preset(label: preset.s("label"), add: formFlowDateOffset(preset.field("add")))
                }
            } ?? []
            let also = try c.value["also"].map { _ in try formFlowActions(c.field("also")) } ?? []
            control = .datePresets(presets, also: also)
        case "button":
            let actions = try c.value["do"].map { _ in try formFlowActions(c.field("do")) } ?? []
            control = try .button(actions, role: c.value["role"].map { _ in try c.e("role") } ?? .default)
        case "note":
            control = try .note(c.value["value"].map { _ in try formFlowOperand(c.field("value")) } ?? .literal(.string("")))
        case "camera":
            if c.value["camera"] == nil { add(.missingRequired, c.path("camera")) }
            control = try .camera(c.value["camera"].map { _ in try formFlowCamera(c.field("camera")) }
                ?? .detect(.init(formats: [], cooldownMilliseconds: 800, onValue: [])))
        default: throw Issue(.unknownVariant, c.path("control"))
        }
        return try .init(id: c.optionalString("id"), key: c.optionalString("key"), label: c.s("label"),
                         control: control, placeholder: c.optionalString("placeholder"),
                         required: c.value["required"] == .bool(true),
                         visibleWhen: formFlowOptionalPredicate(c, "visibleWhen", at: c.pointer),
                         enabledWhen: formFlowOptionalPredicate(c, "enabledWhen", at: c.pointer))
    }

    private mutating func formFlowDone(_ c: Cursor) throws -> ServerUIFormFlow.Done {
        try .init(mode: c.e("mode"), title: formFlowOperand(c.field("title")),
                  message: formFlowOptionalOperand(c, "message", at: c.pointer))
    }

    private mutating func formFlowRefreshes(_ c: Cursor) throws -> [ServerUIFormFlow.Refresh] {
        var result: [ServerUIFormFlow.Refresh] = []
        for item in try c.array() {
            if item.value["providerId"] != nil {
                let id = try item.s("providerId")
                formFlowRefreshRefs.append((id: id, pointer: item.path("providerId"), isSource: false))
                result.append(.provider(id))
            } else {
                let id = try item.s("sourceId")
                formFlowRefreshRefs.append((id: id, pointer: item.path("sourceId"), isSource: true))
                result.append(.source(id))
            }
        }
        return result
    }

    // MARK: - Semantic checks

    private mutating func checkFormFlow(_ flow: ServerUIFormFlow, at: String) throws {
        let drafts = Dictionary(grouping: flow.draft, by: \.key).mapValues { $0[$0.count - 1] }
        let operations = Dictionary(grouping: flow.operations, by: \.id).mapValues { $0[$0.count - 1] }
        let steps = Dictionary(grouping: flow.steps, by: \.id).mapValues { $0[$0.count - 1] }

        for (index, draft) in flow.draft.enumerated() {
            if let initial = draft.initial {
                inspectFormFlowOperand(initial, at: at + "/draft/\(index)/initial", drafts: drafts, operations: operations)
            }
        }
        for key in flow.initialValues.keys.sorted() {
            if case .operand(let operand) = flow.initialValues[key] { inspectFormFlowOperand(operand, at: at + "/initialValues/" + key, drafts: drafts, operations: operations) }
        }
        if let subtitle = flow.subtitle { inspectFormFlowOperand(subtitle, at: at + "/subtitle", drafts: drafts, operations: operations) }

        for (index, operation) in flow.operations.enumerated() {
            let base = at + "/operations/\(index)"
            if operation.http?.upload == true {
                let captures = flow.steps.flatMap(\.groups).flatMap(\.fields).compactMap { field -> [String]? in
                    guard case .camera(.photo(let photo)) = field.control else { return nil }
                    return photo.onCapture.compactMap { if case .run(let id) = $0 { id } else { nil } }
                }.flatMap { $0 }
                let attachments = flow.steps.flatMap(\.groups).flatMap(\.fields).compactMap { field -> String? in
                    if case .attachments(let config) = field.control { config.operation } else { nil }
                }
                func reachable(_ id: String, _ seen: inout Set<String>) -> Bool {
                    if id == operation.id { return true }
                    guard seen.insert(id).inserted, let op = operations[id] else { return false }
                    return op.then.contains { reachable($0, &seen) }
                }
                var seen = Set<String>()
                if !attachments.contains(operation.id), !captures.contains(where: { reachable($0, &seen) }) { add(.invalidCombination, base + "/http/upload") }
                if attachments.contains(operation.id), operation.kind != .response || operation.mode != .blocking || operation.id == flow.submit.operation ||
                    !operation.assign.isEmpty || !operation.then.isEmpty || !operation.status.isEmpty { add(.invalidCombination, base) }
            }
            if let target = operation.target { inspectFormFlowOperand(target, at: base + "/target", drafts: drafts, operations: operations) }
            if let busyText = operation.busyText { inspectFormFlowOperand(busyText, at: base + "/busyText", drafts: drafts, operations: operations) }
            if let when = operation.when { inspectFormFlowPredicate(when, at: base + "/when", drafts: drafts, operations: operations) }
            if let failWhen = operation.failWhen { inspectFormFlowPredicate(failWhen, at: base + "/failWhen", drafts: drafts, operations: operations) }
            inspectFormFlowOperand(operation.failureText, at: base + "/failureText", drafts: drafts, operations: operations)
            for (offset, entry) in operation.data.enumerated() {
                switch entry {
                case .value(_, let value, let when):
                    if let when { inspectFormFlowPredicate(when, at: base + "/data/\(offset)/when", drafts: drafts, operations: operations) }
                    inspectFormFlowOperand(value, at: base + "/data/\(offset)/value", drafts: drafts, operations: operations)
                case .pick(_, let reference):
                    if !operations.keys.contains(reference.operation) {
                        add(.invalidReference, base + "/data/\(offset)/from/operation")
                    }
                case .draft(_, let key, let encoding, let pluck, let when):
                    if let when { inspectFormFlowPredicate(when, at: base + "/data/\(offset)/when", drafts: drafts, operations: operations) }
                    guard let draft = drafts[key] else { add(.invalidReference, base + "/data/\(offset)/draft"); continue }
                    if encoding == "csv", ![.stringList, .weekdays].contains(draft.kind) { add(.invalidCombination, base + "/data/\(offset)/as") }
                    if let pluck, draft.kind != .records || draft.fields?.contains(where: { $0.key == pluck }) != true { add(.invalidReference, base + "/data/\(offset)/pluck") }
                    if pluck != nil, encoding == "csv" { add(.invalidCombination, base + "/data/\(offset)/pluck") }
                case .uploads(_, let field, _, let when):
                    if let when { inspectFormFlowPredicate(when, at: base + "/data/\(offset)/when", drafts: drafts, operations: operations) }
                    if operation.id != flow.submit.operation { add(.invalidCombination, base + "/data/\(offset)/uploads") }
                    if !flow.steps.flatMap(\.groups).flatMap(\.fields).contains(where: { $0.identity == field && { if case .attachments = $0.control { true } else { false } }($0) }) {
                        add(.invalidReference, base + "/data/\(offset)/uploads")
                    }
                }
            }
            for (offset, assignment) in operation.assign.enumerated() {
                let path = base + "/assign/\(offset)"
                if drafts[assignment.key] == nil { add(.invalidReference, path + "/key") }
                if let when = assignment.when { inspectFormFlowPredicate(when, at: path + "/when", drafts: drafts, operations: operations) }
                inspectFormFlowOperand(assignment.value, at: path + "/value", drafts: drafts, operations: operations)
            }
            for (offset, next) in operation.then.enumerated() where operations[next] == nil {
                add(.invalidReference, base + "/then/\(offset)")
            }
            for (offset, status) in operation.status.enumerated() {
                if let when = status.when { inspectFormFlowPredicate(when, at: base + "/status/\(offset)/when", drafts: drafts, operations: operations) }
                inspectFormFlowOperand(status.text, at: base + "/status/\(offset)/text", drafts: drafts, operations: operations)
            }
            var operandNodes = operation.target.map(formFlowOperandNodeCount) ?? 0
            var predicateNodes = operation.when.map(formFlowPredicateNodeCount) ?? 0
            predicateNodes += operation.failWhen.map(formFlowPredicateNodeCount) ?? 0
            for entry in operation.data {
                if case .value(_, let value, let condition) = entry {
                    operandNodes += formFlowOperandNodeCount(value)
                    predicateNodes += condition.map(formFlowPredicateNodeCount) ?? 0
                }
            }
            if operandNodes + predicateNodes > ServerUIFormFlow.Limits.operationOperandNodes {
                add(.limitExceeded, base)
            }
        }

        var reachable: [Int: [Int]] = [:]
        var submitSteps: Set<Int> = []
        for (stepIndex, step) in flow.steps.enumerated() {
            let base = at + "/steps/\(stepIndex)"
            for (offset, instruction) in step.instructions.enumerated() {
                inspectFormFlowOperand(instruction, at: base + "/instructions/\(offset)", drafts: drafts, operations: operations)
            }
            var terminals: [(action: ServerUIFormFlow.Action, index: Int)] = []
            func checkActions(_ actions: [ServerUIFormFlow.Action], _ path: String) {
                for (offset, action) in actions.enumerated() {
                    checkFormFlowAction(action, at: path + "/\(offset)", drafts: drafts, steps: steps, operations: operations,
                                        stepIndex: stepIndex, stepCount: flow.steps.count)
                }
                for (offset, action) in actions.enumerated() where action.isTerminal { terminals.append((action, offset)) }
            }
            func checkStepAction(_ action: ServerUIFormFlow.StepAction, _ path: String) {
                let before = terminals.count
                checkActions(action.actions, path + "/do")
                let found = terminals[before...].map { $0 }
                if found.isEmpty { add(.invalidValue, path + "/do") }
                else if found.count > 1 || found[0].index != action.actions.count - 1 {
                    let blamed = found.count > 1 ? found[1].index : found[0].index
                    add(.invalidValue, path + "/do/\(blamed)")
                }
                if let enabled = action.enabledWhen {
                    inspectFormFlowPredicate(enabled, at: path + "/enabledWhen", drafts: drafts, operations: operations)
                }
                inspectFormFlowOperand(action.label, at: path + "/label", drafts: drafts, operations: operations)
            }
            checkStepAction(step.primary, base + "/primary")
            if let secondary = step.secondary { checkStepAction(secondary, base + "/secondary") }
            checkActions(step.onEnter, base + "/onEnter")

            var fieldIDs: Set<String> = []
            for (groupIndex, group) in step.groups.enumerated() {
                let groupPath = base + "/groups/\(groupIndex)"
                if let title = group.title { inspectFormFlowOperand(title, at: groupPath + "/title", drafts: drafts, operations: operations) }
                if let footer = group.footer { inspectFormFlowOperand(footer, at: groupPath + "/footer", drafts: drafts, operations: operations) }
                if let visible = group.visibleWhen { inspectFormFlowPredicate(visible, at: groupPath + "/visibleWhen", drafts: drafts, operations: operations) }
                for (fieldIndex, field) in group.fields.enumerated() {
                    let fieldPath = groupPath + "/fields/\(fieldIndex)"
                    if let identity = field.identity {
                        if !fieldIDs.insert(identity).inserted { add(.duplicateID, fieldPath + "/id") }
                    } else { add(.missingRequired, fieldPath + "/id") }
                    if let visible = field.visibleWhen { inspectFormFlowPredicate(visible, at: fieldPath + "/visibleWhen", drafts: drafts, operations: operations) }
                    if let enabled = field.enabledWhen { inspectFormFlowPredicate(enabled, at: fieldPath + "/enabledWhen", drafts: drafts, operations: operations) }
                    switch field.control {
                    case .datePresets(_, let actions): checkActions(actions, fieldPath + "/also")
                    case .button(let actions, _): checkActions(actions, fieldPath + "/do")
                    case .camera(.detect(let detect)): checkActions(detect.onValue, fieldPath + "/camera/onValue")
                    case .camera(.photo(let photo)): checkActions(photo.onCapture, fieldPath + "/camera/onCapture")
                    default: break
                    }
                    checkFormFlowField(field, at: fieldPath, drafts: drafts, operations: operations)
                }
            }
            var targets: Set<Int> = []
            for terminal in terminals {
                switch terminal.action {
                case .next where stepIndex + 1 < flow.steps.count: targets.insert(stepIndex + 1)
                case .goto(let id):
                    if let target = flow.steps.lastIndex(where: { $0.id == id }) { targets.insert(target) }
                case .submit: submitSteps.insert(stepIndex)
                default: break
                }
            }
            reachable[stepIndex] = Array(targets)
        }
        var reached: Set<Int> = [0]
        var queue = [0]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            for target in reachable[current] ?? [] where !reached.contains(target) {
                reached.insert(target)
                queue.append(target)
            }
        }
        for index in flow.steps.indices where !reached.contains(index) { add(.invalidReference, at + "/steps/\(index)/id") }
        if submitSteps.isDisjoint(with: reached) { add(.invalidReference, at + "/submit") }

        if let operation = operations[flow.submit.operation] {
            if operation.mode != .blocking { add(.invalidCombination, at + "/submit/operation") }
        } else { add(.invalidReference, at + "/submit/operation") }
        for (index, id) in flow.submit.ensure.enumerated() where operations[id] == nil {
            add(.invalidReference, at + "/submit/ensure/\(index)")
        }
        if let requires = flow.submit.requires { inspectFormFlowPredicate(requires, at: at + "/submit/requires", drafts: drafts, operations: operations) }
        if let text = flow.submit.requiresText { inspectFormFlowOperand(text, at: at + "/submit/requiresText", drafts: drafts, operations: operations) }
        inspectFormFlowOperand(flow.submit.done.title, at: at + "/submit/done/title", drafts: drafts, operations: operations)
        if let message = flow.submit.done.message { inspectFormFlowOperand(message, at: at + "/submit/done/message", drafts: drafts, operations: operations) }
        checkFormFlowThenGraph(flow.operations, at: at)
    }

    private mutating func addDuplicatePointers(_ values: [String], at: String, suffix: String) {
        var seen: Set<String> = []
        for (index, value) in values.enumerated() where !seen.insert(value).inserted {
            add(.duplicateID, at + "/\(index)/\(suffix)")
        }
    }

    private mutating func checkFormFlowAction(_ action: ServerUIFormFlow.Action, at: String,
                                     drafts: [String: ServerUIFormFlow.DraftKey],
                                     steps: [String: ServerUIFormFlow.Step],
                                     operations: [String: ServerUIFormFlow.Operation],
                                     stepIndex: Int, stepCount: Int) {
        switch action {
        case .set(let key, let value):
            if drafts[key] == nil { add(.invalidReference, at + "/key") }
            if case .operand(let operand) = value { inspectFormFlowOperand(operand, at: at + "/value/value", drafts: drafts, operations: operations) }
        case .run(let id), .cancel(let id):
            if operations[id] == nil { add(.invalidReference, at + "/operation") }
        case .next where stepIndex == stepCount - 1:
            add(.invalidReference, at)
        case .goto(let id):
            if steps[id] == nil { add(.invalidReference, at + "/step") }
        default: break
        }
    }

    private mutating func checkFormFlowField(_ field: ServerUIFormFlow.Field, at: String,
                                             drafts: [String: ServerUIFormFlow.DraftKey],
                                             operations: [String: ServerUIFormFlow.Operation]) {
        let needsKey: Bool
        let expected: ServerUIFormFlow.DraftKind
        switch field.control {
        case .text, .multiline: needsKey = true; expected = .text
        case .number, .percent: needsKey = true; expected = .number
        case .toggle: needsKey = true; expected = .boolean
        case .choice, .segmented: needsKey = true; expected = .choice
        case .date, .datePresets(_, _): needsKey = true; expected = .date
        case .time: needsKey = true; expected = .time
        case .stringList: needsKey = true; expected = .stringList
        case .weekdaySelect: needsKey = true; expected = .weekdays
        case .repeatingGroup: needsKey = true; expected = .records
        case .attachments: needsKey = false; expected = .text
        case .camera(.detect): needsKey = true; expected = .text
        case .button, .note, .camera(.photo): needsKey = false; expected = .text
        }
        let draft = field.key.flatMap { drafts[$0] }
        if needsKey, draft == nil { add(field.key == nil ? .missingRequired : .invalidReference, at + "/key") }
        if !needsKey, field.key != nil { add(.invalidCombination, at + "/key") }
        if needsKey, let draft, draft.kind != expected { add(.bindingType, at + "/control") }

        switch field.control {
        case .datePresets(let presets, _):
            if presets.isEmpty { add(.missingRequired, at + "/presets") }
        case .button(let actions, _):
            if actions.isEmpty { add(.missingRequired, at + "/do") }
        case .note(let value):
            inspectFormFlowOperand(value, at: at + "/value", drafts: drafts, operations: operations)
        case .camera(.detect(let detect)):
            if let armed = detect.armedWhen { inspectFormFlowPredicate(armed, at: at + "/camera/armedWhen", drafts: drafts, operations: operations) }
        case .camera(.photo(let photo)):
            let runs = photo.onCapture.compactMap { action -> String? in
                if case .run(let id) = action { id } else { nil }
            }
            let carriesInput = runs.contains { id in
                if operations[id]?.http?.upload == true { return true }
                return operations[id]?.data.contains(where: { entry in
                    if case .value(_, let value, let condition) = entry {
                        return formFlowOperandReadsInput(value) || condition.map(formFlowPredicateReadsInput) == true
                    }
                    return false
                }) == true
            }
            if runs.isEmpty || !carriesInput { add(.invalidValue, at + "/camera/onCapture") }
        default: break
        }
    }

    private mutating func inspectFormFlowOperand(_ operand: ServerUIOperand, at: String,
                                        drafts: [String: ServerUIFormFlow.DraftKey],
                                        operations: [String: ServerUIFormFlow.Operation]) {
        switch operand {
        case .draft(let key, let kind):
            guard let draft = drafts[key] else { add(.invalidReference, at + "/from/key"); return }
            let actual: ServerUICompositionDocument.ScalarKind = draft.kind == .boolean ? .boolean : [.number, .stringList, .weekdays, .records].contains(draft.kind) ? .number : .string
            if kind != actual { add(.bindingType, at + "/as") }
        case .result(let id, _, _):
            if operations[id] == nil { add(.invalidReference, at + "/from/operation") }
        case .format(_, let args, _):
            for key in args.keys.sorted() {
                if let value = args[key] { inspectFormFlowOperand(value, at: at + "/args/" + key, drafts: drafts, operations: operations) }
            }
        case .map(let subject, let cases, let otherwise):
            inspectFormFlowOperand(subject, at: at + "/of", drafts: drafts, operations: operations)
            for (index, branch) in cases.enumerated() { inspectFormFlowOperand(branch.then, at: at + "/cases/\(index)/then", drafts: drafts, operations: operations) }
            inspectFormFlowOperand(otherwise, at: at + "/otherwise", drafts: drafts, operations: operations)
        case .math(_, let args):
            for (index, arg) in args.enumerated() { inspectFormFlowOperand(arg, at: at + "/args/\(index)", drafts: drafts, operations: operations) }
        case .list(let items):
            for (index, item) in items.enumerated() { inspectFormFlowOperand(item, at: at + "/items/\(index)", drafts: drafts, operations: operations) }
        case .object(let fields):
            for key in fields.keys.sorted() {
                if let value = fields[key] { inspectFormFlowOperand(value, at: at + "/fields/" + key, drafts: drafts, operations: operations) }
            }
        case .date(let from, let to), .progress(let from, let to), .secondsBetween(let from, let to):
            inspectFormFlowOperand(from, at: at + "/from", drafts: drafts, operations: operations)
            inspectFormFlowOperand(to, at: at + "/to", drafts: drafts, operations: operations)
        case .listIncludes(_, _, let value):
            inspectFormFlowOperand(value, at: at + "/value", drafts: drafts, operations: operations)
        case .choose(let cases, let otherwise):
            for (index, branch) in cases.enumerated() {
                inspectFormFlowPredicate(branch.when, at: at + "/cases/\(index)/when", drafts: drafts, operations: operations)
                inspectFormFlowOperand(branch.then, at: at + "/cases/\(index)/then", drafts: drafts, operations: operations)
            }
            inspectFormFlowOperand(otherwise, at: at + "/otherwise", drafts: drafts, operations: operations)
        case .count(let entries):
            for (index, entry) in entries.enumerated() { inspectFormFlowPredicate(entry.test, at: at + "/of/\(index)/test", drafts: drafts, operations: operations) }
        default: break
        }
    }

    private mutating func inspectFormFlowPredicate(_ predicate: ServerUIPredicate, at: String,
                                          drafts: [String: ServerUIFormFlow.DraftKey],
                                          operations: [String: ServerUIFormFlow.Operation]) {
        switch predicate {
        case .touched(let key): if drafts[key] == nil { add(.invalidReference, at + "/key") }
        case .operation(let id, _): if operations[id] == nil { add(.invalidReference, at + "/id") }
        case .numeric(_, _, let above, let below):
            if let above { inspectFormFlowOperand(above, at: at + "/above", drafts: drafts, operations: operations) }
            if let below { inspectFormFlowOperand(below, at: at + "/below", drafts: drafts, operations: operations) }
        case .all(let values), .any(let values):
            for (index, value) in values.enumerated() { inspectFormFlowPredicate(value, at: at + "/of/\(index)", drafts: drafts, operations: operations) }
        case .not(let value): inspectFormFlowPredicate(value, at: at + "/of", drafts: drafts, operations: operations)
        case .compare(_, let left, let right):
            inspectFormFlowOperand(left, at: at + "/left", drafts: drafts, operations: operations)
            inspectFormFlowOperand(right, at: at + "/right", drafts: drafts, operations: operations)
        case .in(let value, let options):
            inspectFormFlowOperand(value, at: at + "/value", drafts: drafts, operations: operations)
            for (index, option) in options.enumerated() { inspectFormFlowOperand(option, at: at + "/in/\(index)", drafts: drafts, operations: operations) }
        case .exists(let value): inspectFormFlowOperand(value, at: at + "/value", drafts: drafts, operations: operations)
        default: break
        }
    }

    private func formFlowOperandNodeCount(_ operand: ServerUIOperand) -> Int {
        switch operand {
        case .format(_, let args, _): return 1 + args.values.reduce(0) { $0 + formFlowOperandNodeCount($1) }
        case .map(let value, let cases, let otherwise):
            return 1 + formFlowOperandNodeCount(value) + cases.reduce(0) { $0 + formFlowOperandNodeCount($1.then) } + formFlowOperandNodeCount(otherwise)
        case .math(_, let args), .list(let args): return 1 + args.reduce(0) { $0 + formFlowOperandNodeCount($1) }
        case .object(let fields): return 1 + fields.values.reduce(0) { $0 + formFlowOperandNodeCount($1) }
        case .date(let from, let to), .progress(let from, let to), .secondsBetween(let from, let to):
            return 1 + formFlowOperandNodeCount(from) + formFlowOperandNodeCount(to)
        case .listIncludes(_, _, let value): return 1 + formFlowOperandNodeCount(value)
        case .choose(let cases, let otherwise):
            return 1 + cases.reduce(0) { $0 + formFlowPredicateNodeCount($1.when) + formFlowOperandNodeCount($1.then) } + formFlowOperandNodeCount(otherwise)
        case .count(let entries): return 1 + entries.reduce(0) { $0 + formFlowPredicateNodeCount($1.test) }
        default: return 1
        }
    }

    private func formFlowPredicateNodeCount(_ predicate: ServerUIPredicate) -> Int {
        switch predicate {
        case .numeric(_, _, let above, let below): return 1 + (above.map(formFlowOperandNodeCount) ?? 0) + (below.map(formFlowOperandNodeCount) ?? 0)
        case .all(let values), .any(let values): return 1 + values.reduce(0) { $0 + formFlowPredicateNodeCount($1) }
        case .not(let value): return 1 + formFlowPredicateNodeCount(value)
        case .compare(_, let left, let right): return 1 + formFlowOperandNodeCount(left) + formFlowOperandNodeCount(right)
        case .in(let value, let options): return 1 + formFlowOperandNodeCount(value) + options.reduce(0) { $0 + formFlowOperandNodeCount($1) }
        case .exists(let value): return 1 + formFlowOperandNodeCount(value)
        default: return 1
        }
    }

    private func formFlowOperandReadsInput(_ operand: ServerUIOperand) -> Bool {
        switch operand {
        case .input: true
        case .format(_, let args, _): args.values.contains(where: formFlowOperandReadsInput)
        case .map(let of, let cases, let otherwise): formFlowOperandReadsInput(of) || cases.contains { formFlowOperandReadsInput($0.then) } || formFlowOperandReadsInput(otherwise)
        case .math(_, let args), .list(let args): args.contains(where: formFlowOperandReadsInput)
        case .object(let fields): fields.values.contains(where: formFlowOperandReadsInput)
        case .date(let from, let to), .progress(let from, let to), .secondsBetween(let from, let to): formFlowOperandReadsInput(from) || formFlowOperandReadsInput(to)
        case .listIncludes(_, _, let value): formFlowOperandReadsInput(value)
        case .choose(let cases, let otherwise): cases.contains { formFlowPredicateReadsInput($0.when) || formFlowOperandReadsInput($0.then) } || formFlowOperandReadsInput(otherwise)
        case .count(let entries): entries.contains { formFlowPredicateReadsInput($0.test) }
        default: false
        }
    }

    private func formFlowPredicateReadsInput(_ predicate: ServerUIPredicate) -> Bool {
        switch predicate {
        case .numeric(_, _, let above, let below): (above.map(formFlowOperandReadsInput) ?? false) || (below.map(formFlowOperandReadsInput) ?? false)
        case .all(let values), .any(let values): values.contains(where: formFlowPredicateReadsInput)
        case .not(let value): formFlowPredicateReadsInput(value)
        case .compare(_, let left, let right): formFlowOperandReadsInput(left) || formFlowOperandReadsInput(right)
        case .in(let value, let options): formFlowOperandReadsInput(value) || options.contains(where: formFlowOperandReadsInput)
        case .exists(let value): formFlowOperandReadsInput(value)
        default: false
        }
    }

    private mutating func checkFormFlowThenGraph(_ operations: [ServerUIFormFlow.Operation], at: String) {
        var byID: [String: Int] = [:]
        for (index, operation) in operations.enumerated() { byID[operation.id] = index }
        var visiting: Set<String> = [], visited: Set<String> = []
        var cyclic = false
        func visit(_ id: String, edge: String? = nil) {
            if visiting.contains(id) {
                cyclic = true
                if let edge { add(.invalidReference, edge) }
                return
            }
            if visited.contains(id) { return }
            visiting.insert(id)
            if let index = byID[id] {
                for (offset, next) in operations[index].then.enumerated() where byID[next] != nil {
                    visit(next, edge: at + "/operations/\(index)/then/\(offset)")
                }
            }
            visiting.remove(id)
            visited.insert(id)
        }
        for operation in operations { visit(operation.id) }
        guard !cyclic else { return }
        var longest: [String: Int] = [:]
        func length(_ id: String) -> Int {
            if let value = longest[id] { return value }
            let value = byID[id].flatMap { operations[$0].then.compactMap { byID[$0] != nil ? 1 + length($0) : nil }.max() } ?? 0
            longest[id] = value
            return value
        }
        for operation in operations { _ = length(operation.id) }
        var reported: Set<String> = []
        func depth(_ id: String, _ amount: Int, edge: String? = nil) {
            if amount > ServerUIFormFlow.Limits.thenDepth + 1 {
                if let edge, reported.insert(edge).inserted { add(.limitExceeded, edge) }
                return
            }
            if amount - 1 + (longest[id] ?? 0) <= ServerUIFormFlow.Limits.thenDepth { return }
            guard let index = byID[id] else { return }
            for (offset, next) in operations[index].then.enumerated() where byID[next] != nil {
                depth(next, amount + 1, edge: at + "/operations/\(index)/then/\(offset)")
            }
        }
        for operation in operations { depth(operation.id, 1) }
    }

}

private extension ServerUIFormFlow.Action {
    var isTerminal: Bool {
        switch self { case .next, .goto, .submit: true; default: false }
    }
}
