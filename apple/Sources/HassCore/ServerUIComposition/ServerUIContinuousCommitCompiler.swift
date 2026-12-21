import Foundation

extension ServerUICompositionCompiler {
    mutating func continuousPolicy(_ props: Cursor) throws -> ServerUICommitPolicy {
        guard props.value["commit"] != nil else { return .release }
        let c = try props.field("commit")
        if c.value == .string("release") { return .release }
        switch try c.s("mode") {
        case "live":
            require("continuous-commit")
            let every = c.value["every"]?.string == "detent" ? ServerUICommitPolicy.Every.detent : .step
            return try .live(intervalMs: c.i("intervalMs"), every: every, minDelta: c.value["minDelta"] == nil ? nil : c.n("minDelta"))
        case "settle":
            require("continuous-commit")
            return try .settle(quietMs: c.i("quietMs"))
        default: throw Issue(.unknownVariant, c.path("mode"))
        }
    }

    mutating func checkContinuousPolicy(_ policy: ServerUICommitPolicy, at: String, range: (Double, Double, Double), dial: Bool) {
        guard case .live(_, let every, let delta) = policy else { return }
        if dial == false && every == .detent { add(.invalidCombination, at + "/every") }
        if let delta, delta < range.2 || delta > range.1 - range.0 { add(.invalidValue, at + "/minDelta") }
    }

    mutating func continuousSlot(_ owner: Cursor, key: String, policy: ServerUICommitPolicy,
                                 range: (Double, Double, Double)?, dial: Bool = false, stoppers: [String]? = nil) throws -> ServerUIContinuousAction? {
        guard owner.value[key] != nil else { return nil }
        require("continuous-commit")
        let c = try owner.field(key)
        let outer = controlContext, old = controlStoppers
        controlContext = true
        controlStoppers = stoppers
        defer { controlContext = outer; controlStoppers = old }
        func leaf(_ c: Cursor) throws -> ServerUIContinuousAction.Leaf {
            if try c.s("type") == "call-service" {
                let call = try callService(c)
                if key == "onDragChange", policy == .release { add(.invalidCombination, c.pointer) }
                if case .additional = call.confirmation { add(.invalidCombination, c.path("confirmation")) }
                if !dial { checkContinuousStoppers(c.value, at: c.pointer, known: nil) }
                return .callService(call)
            }
            require("local-state")
            let id = try c.s("stateId"), value = try c.field("value")
            if try value.s("type") == "control" {
                let stopper = try value.optionalString("stopper")
                if dial {
                    if stopper == nil { add(.invalidCombination, value.pointer) }
                    else if let stopper, stoppers?.contains(stopper) != true { add(.invalidReference, value.path("stopper")) }
                } else if stopper != nil { add(.invalidCombination, value.path("stopper")) }
                continuousLocalRefs.append((id, c.pointer, range))
                return .setLocal(stateId: id, value: .control(stopper: stopper))
            }
            let literal: D.LocalValue
            switch try value.s("type") {
            case "string": literal = try .string(value.s("value"))
            case "boolean": literal = try .boolean(value.b("value"))
            case "number": literal = try .number(value.n("value"))
            default: throw Issue(.unknownVariant, value.path("type"))
            }
            continuousLiteral(id, literal, at: c.pointer)
            return .setLocal(stateId: id, value: .literal(literal))
        }
        if try c.s("type") != "conditional" { return try .leaf(leaf(c)) }
        require("action-rules")
        let cases = try c.field("cases").array().map { item in
            try ServerUIContinuousAction.RuleCase(when: predicate(item.field("when")), then: leaf(item.field("then")))
        }
        let otherwise = try c.field("otherwise")
        return try .conditional(cases: cases, otherwise: otherwise.s("type") == "none" ? nil : leaf(otherwise))
    }

    private mutating func checkContinuousStoppers(_ value: JSONValue, at: String, known: [String]?) {
        switch value {
        case .object(let object):
            if object["type"] == .string("control"), object["stopper"] != nil { add(.invalidCombination, at + "/stopper") }
            for (key, item) in object where key != "confirmation" { checkContinuousStoppers(item, at: at + "/" + key, known: known) }
        case .array(let items):
            for (index, item) in items.enumerated() { checkContinuousStoppers(item, at: at + "/\(index)", known: known) }
        default: break
        }
    }

    private mutating func continuousLiteral(_ id: String, _ value: D.LocalValue, at: String) {
        // The ordinary action's reference pass already validates `accepts(_:)`.
        continuousLiterals.append((id, value, at))
    }
}
