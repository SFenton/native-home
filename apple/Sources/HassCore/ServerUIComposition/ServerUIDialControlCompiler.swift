import Foundation

// MARK: - Dial control compilation

extension ServerUICompositionCompiler {
    /// Compiles the closed humidifier number projection onto the existing room-device atom contract.
    mutating func dialHumidifierNumber(_ c: Cursor, node: D.Node) throws -> ServerUIDialHumidifierNumber {
        require("dial-control")
        require("dial-humidifier-number")
        require("bindings")
        require("humidifier")
        let binding = try c.field("binding")
        let command: ServerUIDialHumidifierNumber.Command = try binding.e("command")
        let props = try c.field("props")
        let labels = try props.field("labels")
        let faultFeedback: ServerUIRoomDeviceControl.FaultFeedback? =
            try props.value["faultFeedback"] == nil ? nil : props.e("faultFeedback")
        if faultFeedback != nil { require("humidifier-fault-notice") }
        if faultFeedback == nil {
            for field in ["tankFault", "waterFault"] where labels.value[field] == nil {
                add(.missingRequired, labels.path(field))
            }
        }
        let presentation: ServerUIRoomDeviceControl.Presentation?
        if props.value["presentation"] != nil {
            require("room-device-presentation")
            let field = try props.field("presentation")
            let value: ServerUIRoomDeviceControl.Presentation = try field.e("type")
            if command != .targetHumidity || value != .sectionHeading {
                add(.invalidCombination, field.path("type"))
            }
            presentation = value
        } else {
            presentation = nil
        }
        let control = try ServerUIDialHumidifierNumber(
            node: node,
            sourceId: binding.s("sourceId"),
            command: command,
            labels: .init(
                action: labels.s("action"),
                loading: labels.s("loading"),
                unavailable: labels.s("unavailable"),
                failed: labels.s("failed"),
                footnote: labels.optionalString("footnote"),
                off: command == .mist ? labels.s("off") : nil,
                sleep: command == .mist ? labels.s("sleep") : nil,
                invalidTarget: command == .targetHumidity ? labels.s("invalidTarget") : nil,
                highTarget: command == .targetHumidity ? labels.s("highTarget") : nil,
                tankFault: labels.optionalString("tankFault"),
                waterFault: labels.optionalString("waterFault")),
            presentation: presentation,
            faultFeedback: faultFeedback)
        addDeviceReference(control.roomDeviceControl, at: c.pointer)
        return control
    }

    /// Compiles the closed bed-side projection without admitting the generic dial's authored arithmetic or actions.
    mutating func dialBedSideTarget(_ c: Cursor, node: D.Node, props: Cursor) throws -> ServerUIDialBedSideTarget {
        require("dial-control")
        require("dial-bed-side-target")
        require("bindings")
        let binding = try c.field("binding")
        let sourceId = try binding.s("sourceId")
        addBedroomReference(sourceId, provider: .bed, at: binding.path("sourceId"))
        let failureText = try props.s("failureText")
        if let problem = tokenProblem(failureText) { add(problem, props.path("failureText")) }
        let stoppers = try props.field("stoppers").array().map {
            try ServerUIDialBedSideTarget.Stopper(id: $0.s("id"), label: $0.field("label").s("value"))
        }
        return try .init(
            node: node, sourceId: sourceId, size: props.e("size"), stoppers: stoppers,
            scope: bedScope(props.field("scope")), unavailableText: props.s("unavailableText"),
            failureText: failureText, accessibilityLabel: c.field("a11y").field("label").s("value"))
    }

    /// Compiles the generic dial after shape validation has preserved every field.
    mutating func dialControl(_ c: Cursor, node: D.Node, props: Cursor) throws -> ServerUIDialControl {
        require("dial-control")
        let range = try props.field("range")
        let authoredStoppers = try props.field("stoppers").array()
        let ids = try authoredStoppers.map { try $0.s("id") }
        var stoppers: [ServerUIDialControl.Stopper] = []
        var seen = Set<String>()
        for (index, item) in authoredStoppers.enumerated() {
            let id = try item.s("id")
            if id == "reading" { add(.invalidValue, item.path("id")) }
            if !seen.insert(id).inserted { add(.duplicateID, item.path("id")) }
            var stopper = try ServerUIDialControl.Stopper(
                id: id, value: dialNumber(item.field("value")),
                label: stringValue(item.field("label")),
                spokenValue: item.optionalString("spokenValue"),
                ink: dialInk(item.field("ink"))
            )
            if let trail = item.value["trail"]?.string { stopper.trail = .init(rawValue: trail) ?? .none }
            if item.value["trailInk"] != nil {
                if stopper.trail == .none { add(.invalidCombination, item.path("trailInk")) }
                stopper.trailInk = try dialInk(item.field("trailInk"))
            }
            if item.value["limit"] != nil {
                let limit = try item.field("limit")
                if limit.value["min"] == nil, limit.value["max"] == nil { add(.invalidValue, limit.pointer) }
                stopper.limit = try .init(
                    min: limit.value["min"] == nil ? nil : dialNumber(limit.field("min")),
                    max: limit.value["max"] == nil ? nil : dialNumber(limit.field("max"))
                )
                if let low = literalNumber(stopper.limit?.min), let high = literalNumber(stopper.limit?.max), low >= high {
                    add(.invalidValue, limit.path("max"))
                }
            }
            if item.value["action"] != nil {
                stopper.action = try dialCall(item.field("action"), stoppers: nil)
                if stopper.action?.usesControl != true { add(.invalidCombination, item.path("action")) }
            }
            if let text = stopper.spokenValue, tokenProblem(text) != nil { add(tokenProblem(text)!, item.path("spokenValue")) }
            stoppers.append(stopper)
            _ = index
        }

        let lower = try range.n("min"), upper = try range.n("max"), step = try range.n("step")
        let policy = try continuousPolicy(props)
        if case .live(_, let every, _) = policy, every == .detent { add(.invalidCombination, props.path("commit") + "/every") }
        checkContinuousPolicy(policy, at: props.path("commit"), range: (lower, upper, step), dial: false)
        if upper <= lower { add(.invalidValue, range.path("max")) }
        else if (upper - lower) / step > Double(DialControlMathConstants.maximumSteps) + 1e-9 {
            add(.limitExceeded, range.path("step"))
        }

        var between: ServerUIDialControl.Between?
        if props.value["between"] != nil {
            let item = try props.field("between")
            between = try .init(rule: item.e("rule"), gap: item.value["gap"] == nil ? nil : dialNumber(item.field("gap")))
            if stoppers.count != 2 { add(.invalidCombination, props.path("between")) }
            if between?.gap != nil, between?.rule != .stop { add(.invalidCombination, item.path("gap")) }
            if let gap = between?.gap.flatMap(literalNumber), gap < 0 || gap >= upper - lower {
                add(.invalidValue, item.path("gap"))
            }
        } else if stoppers.count == 2 {
            add(.missingRequired, props.path("between"))
        }

        let ownAction = c.value["action"] != nil
        let given = stoppers.filter { $0.action != nil }.count
        let temperatureCommand: ServerUIDialControl.TemperatureCommand? = try props.value["temperatureCommand"].map { _ in
            try .init(sourceId: props.field("temperatureCommand").s("sourceId"))
        }
        if temperatureCommand != nil && policy != .release { add(.invalidCombination, props.path("commit")) }
        let drag = try continuousSlot(c, key: "onDragChange", policy: policy, range: (lower, upper, step), dial: true, stoppers: ids)
        let release = try continuousSlot(c, key: "onRelease", policy: policy, range: (lower, upper, step), dial: true, stoppers: ids)
        var action: ServerUICallService?
        if let temperatureCommand {
            require("dial-temperature-command")
            if ownAction { add(.invalidCombination, c.path("action")) }
            for (index, stopper) in stoppers.enumerated() {
                let path = props.path("stoppers") + "/\(index)"
                if stopper.action != nil { add(.invalidCombination, path + "/action") }
                let field = index == 0 ? "dialSetpoint" : "dialHigh"
                if stopper.value != .read(sourceId: temperatureCommand.sourceId, path: [field], as: .number) {
                    add(.invalidCombination, path + "/value")
                }
            }
            if stoppers.count == 2, let between, between.rule != .stop {
                add(.invalidCombination, props.path("between") + "/rule")
            }
        } else if ownAction {
            action = try dialCall(c.field("action"), stoppers: ids)
            if policy != .release, let action, case .additional = action.confirmation { add(.invalidCombination, c.path("action") + "/confirmation") }
            if action?.usesControl != true { add(.invalidCombination, c.path("action")) }
            for (index, stopper) in stoppers.enumerated() where stopper.action != nil {
                add(.invalidCombination, props.path("stoppers") + "/\(index)/action")
            }
            if policy != .release {
                for (index, stopper) in stoppers.enumerated() {
                    if let action = stopper.action, case .additional = action.confirmation {
                        add(.invalidCombination, props.path("stoppers") + "/\(index)/action/confirmation")
                    }
                }
            }
        } else if given == 0 {
            add(.missingRequired, c.path("action"))
        } else {
            for (index, stopper) in stoppers.enumerated() where stopper.action == nil {
                add(.missingRequired, props.path("stoppers") + "/\(index)/action")
            }
        }

        var ticks: Double?
        if props.value["ticks"] != nil {
            ticks = try props.field("ticks").n("every")
            if floor((upper - lower) / (ticks ?? 1) + 1e-9) + 1 > Double(DialControlMathConstants.maximumTicks) {
                add(.limitExceeded, props.path("ticks") + "/every")
            }
        }

        var bands: [ServerUIDialControl.Band] = []
        if props.value["bands"] != nil {
            for (index, item) in try props.field("bands").array().enumerated() {
                let from = try item.n("from"), to = try item.n("to")
                if from >= to { add(.invalidValue, item.path("to")) }
                if from < lower { add(.invalidValue, item.path("from")) }
                if to > upper { add(.invalidValue, item.path("to")) }
                bands.append(.init(from: from, to: to, ink: try ink(item.field("ink"))))
                _ = index
            }
        }

        var reading: ServerUIDialControl.Reading?
        if props.value["reading"] != nil {
            let item = try props.field("reading")
            reading = try .init(value: dialNumber(item.field("value")), ink: dialInk(item.field("ink")))
        }
        let centerCursor = try props.field("center"), centerValue = try centerCursor.field("value")
        let shows = try centerValue.s("shows")
        let unit = try centerValue.s("unit")
        if temperatureCommand != nil, unit != "°F", unit != "°C" {
            add(.invalidCombination, centerValue.path("unit"))
        }
        if shows == "reading" {
            if reading == nil { add(.invalidCombination, centerValue.path("shows")) }
        } else if !ids.contains(shows) {
            add(.invalidReference, centerValue.path("shows"))
        }
        let a11y = try c.field("a11y")
        var center = try ServerUIDialControl.Center(
            top: centerCursor.value["top"] == nil ? nil : stringValue(centerCursor.field("top")),
            value: .init(shows: shows, fractionDigits: centerValue.i("fractionDigits"), unit: unit),
            caption: nil
        )
        if centerCursor.value["caption"] != nil {
            let caption = try centerCursor.field("caption")
            if caption.value.string == "stoppers" {
                center.caption = .stoppers
            } else if caption.value["type"]?.string == "stopper-values" {
                require("dial-caption-context")
                let icon = try caption.value["icon"].map { _ in try symbol(caption.field("icon")) }
                let context: ServerUIDialControl.Center.StopperCaption.Context? = try caption.value["context"].map { _ in
                    let context = try caption.field("context")
                    for key in ["current", "setpoints"] {
                        let parts = try context.s(key).components(separatedBy: "{value}")
                        if parts.contains(where: { $0.contains("{") || $0.contains("}") }) {
                            add(.invalidReference, context.path(key))
                        } else if parts.count != 2 {
                            add(.invalidValue, context.path(key))
                        }
                    }
                    if a11y.value["value"] != nil { add(.invalidCombination, a11y.path("value")) }
                    return try .init(current: context.s("current"), unknownCurrent: context.s("unknownCurrent"),
                                     setpoints: context.s("setpoints"))
                }
                center.caption = .stopperValues(.init(icon: icon, context: context))
            } else {
                center.caption = try .text(stringValue(caption))
            }
        }

        let failure = try props.s("failureText")
        if tokenProblem(failure) != nil { add(tokenProblem(failure)!, props.path("failureText")) }
        var value = try ServerUIDialControl(
            node: node, range: .init(min: lower, max: upper, step: step), size: props.e("size"),
            stoppers: stoppers, between: between, reading: reading, bands: bands, ticksEvery: ticks, center: center,
            dimmedWhen: props.value["dimmedWhen"] == nil ? nil : predicate(props.field("dimmedWhen")),
            unavailableText: props.s("unavailableText"), failureText: failure,
            mirrors: props.value["mirrors"] == nil ? false : props.b("mirrors"), action: action, temperatureCommand: temperatureCommand,
            accessibility: .init(label: stringValue(a11y.field("label")),
                                  value: a11y.value["value"] == nil ? nil : stringValue(a11y.field("value")))
        )
        value.commit = policy
        value.onDragChange = drag
        value.onRelease = release
        return value
    }

    private mutating func dialNumber(_ c: Cursor) throws -> ServerUIOperand {
        let value = try operand(c)
        if let kind = value.staticKind, kind != .number { add(.bindingType, c.pointer) }
        return value
    }

    private mutating func dialInk(_ c: Cursor) throws -> ServerUIDialControl.InkSlot {
        if try c.s("type") != "conditional" { return try .init(value: dialInkValue(c)) }
        require("rules")
        let cases = try c.field("cases").array().map {
            try ServerUIConditional<ServerUIDialControl.Ink>.Case(
                when: predicate($0.field("when")), then: dialInkValue($0.field("then")))
        }
        return try .init(value: dialInkValue(c.field("otherwise")), cases: cases)
    }

    private func dialInkValue(_ c: Cursor) throws -> ServerUIDialControl.Ink {
        if try c.s("type") == "system-ink" {
            let role = try c.s("role")
            guard let parsed = ServerUIDialControl.SystemInkRole(rawValue: role) else {
                throw Issue(.invalidValue, c.path("role"))
            }
            return .system(parsed)
        }
        return try .exact(ink(c))
    }

    private mutating func dialCall(_ c: Cursor, stoppers: [String]?) throws -> ServerUICallService {
        let oldContext = controlContext, oldStoppers = controlStoppers
        controlContext = true
        controlStoppers = stoppers
        defer { controlContext = oldContext; controlStoppers = oldStoppers }
        return try callService(c)
    }

    private func literalNumber(_ value: ServerUIOperand?) -> Double? {
        guard case let .literal(.number(number))? = value else { return nil }
        return number
    }

    private func tokenProblem(_ value: String) -> Issue.Code? {
        var rest = value[...]
        while let open = rest.firstIndex(of: "{") {
            guard let close = rest[open...].firstIndex(of: "}") else { return .invalidValue }
            if rest[rest.index(after: open)..<close] != "value" { return .invalidReference }
            rest = rest[rest.index(after: close)...]
        }
        return rest.contains("}") ? .invalidValue : nil
    }
}

private enum DialControlMathConstants {
    static let maximumSteps = 2_000
    static let maximumTicks = 60
}
