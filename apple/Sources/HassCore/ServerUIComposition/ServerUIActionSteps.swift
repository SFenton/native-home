import Foundation

/// The authored sequence and its branches, retained as a generic, portable action.
public struct ServerUIActionSequence: Equatable, Sendable {
    public let steps: [JSONValue]
    public let failureText: ServerUIOperand?
    public let undo: JSONValue?

    public init(evaluating raw: JSONValue) {
        steps = raw["steps"]?.array ?? []
        undo = raw["undo"]
        var parser = ServerUIExpressionParser(evaluationOnly: true)
        failureText = raw["failureText"].flatMap { parser.operand($0, at: "") }
    }

    init(_ raw: JSONValue, at pointer: String, compiler: inout ServerUICompositionCompiler) throws {
        guard raw["type"] == .string("sequence"), let steps = raw["steps"]?.array, !steps.isEmpty else {
            throw ServerUICompositionError(Self.stepsError(raw), pointer + "/steps")
        }
        if steps.count > 16 { throw ServerUICompositionError(.limitExceeded, pointer + "/steps") }
        for key in (raw.object ?? [:]).keys where !["type", "steps", "failureText", "undo"].contains(key) {
            throw ServerUICompositionError(.unknownField, pointer + "/" + key)
        }
        self.steps = steps
        failureText = try raw["failureText"].map { try compiler.actionOperand($0, at: pointer + "/failureText") }
        undo = raw["undo"]
        if undo != nil { compiler.require("action-undo") }
        var seen = Set<String>()
        var producers = Set<String>()
        var counts = Counts()
        try Self.walk(steps, pointer + "/steps", depth: 0, undo: false, seen: &seen, producers: &producers, counts: &counts, compiler: &compiler)
        if let undo {
            guard let message = undo["message"] else { throw ServerUICompositionError(.missingRequired, pointer + "/undo/message") }
            _ = try compiler.actionOperand(message, at: pointer + "/undo/message")
            if let label = undo["label"]?.string, label.isEmpty || label.utf16.count > 24 { throw ServerUICompositionError(.limitExceeded, pointer + "/undo/label") }
            if let ms = undo["durationMs"]?.number, ms < 3000 || ms > 30000 { throw ServerUICompositionError(.limitExceeded, pointer + "/undo/durationMs") }
            if undo["rollback"] == .bool(true) {
                if counts.calls > 0 { throw ServerUICompositionError(.invalidCombination, pointer + "/undo/rollback") }
            } else if let actions = undo["action"]?["steps"]?.array {
                if actions.isEmpty || actions.count > 8 { throw ServerUICompositionError(.limitExceeded, pointer + "/undo/action/steps") }
                var undoSeen = Set<String>(), undoProducers = producers, undoCounts = Counts()
                try Self.walk(actions, pointer + "/undo/action/steps", depth: 0, undo: true, seen: &undoSeen, producers: &undoProducers, counts: &undoCounts, compiler: &compiler)
                if undoCounts.calls > 4 { throw ServerUICompositionError(.limitExceeded, pointer + "/undo/action/steps") }
            } else { throw ServerUICompositionError(.invalidValue, pointer + "/undo") }
        }
    }

    private static func stepsError(_ raw: JSONValue) -> ServerUICompositionError.Code {
        raw["steps"] == nil ? .missingRequired : .limitExceeded
    }
    private struct Counts { var total = 0; var calls = 0; var prompts = 0 }
    private static let stepFields = ["id", "when", "type", "sourceId", "command", "domain", "service", "requestId", "params", "body", "refresh", "target", "data", "optimistic", "confirmation", "feedback", "returnResponse", "timeoutSeconds", "idempotencyKey", "retrySafe", "retry", "okWhen", "failWhen", "failureText", "assign", "onSuccess", "onError", "stateId", "value", "action", "required", "title", "message", "confirmLabel", "cancelLabel", "destructive", "exemptUserIds", "options", "style", "steps"]

    private static func walk(_ steps: [JSONValue], _ pointer: String, depth: Int, undo: Bool, seen: inout Set<String>, producers: inout Set<String>, counts: inout Counts, compiler: inout ServerUICompositionCompiler) throws {
        if depth > (undo ? 2 : 3) { throw ServerUICompositionError(.limitExceeded, pointer) }
        for (index, step) in steps.enumerated() {
            let at = "\(pointer)/\(index)"
            guard let object = step.object, let type = step["type"]?.string else { throw ServerUICompositionError(.invalidValue, at) }
            for key in object.keys where !stepFields.contains(key) { throw ServerUICompositionError(.unknownField, at + "/" + key) }
            counts.total += 1
            if counts.total > 32 { throw ServerUICompositionError(.limitExceeded, at) }
            if let id = step["id"]?.string {
                if !seen.insert(id).inserted { throw ServerUICompositionError(.duplicateID, at + "/id") }
            }
            if let condition = step["when"] { _ = try compiler.actionPredicate(condition, at: at + "/when", capability: type == "http-request" ? "http-request" : "call-service") }
            if undo && !["call-service", "http-request", "set-local", "refresh", "show", "confirm"].contains(type) { throw ServerUICompositionError(.invalidCombination, at + "/type") }
            if type == "player" {
                for key in object.keys where !["type", "id", "when", "sourceId", "command"].contains(key) { throw ServerUICompositionError(.unknownField, at + "/" + key) }
                guard let source = step["sourceId"]?.string else { throw ServerUICompositionError(.missingRequired, at + "/sourceId") }
                guard let command = step["command"]?.string, ["mute", "unmute", "save-frame", "start-pip", "stop-pip", "retry"].contains(command) else { throw ServerUICompositionError(.invalidValue, at + "/command") }
                compiler.require("player-action"); compiler.streamReference(source, at: at + "/sourceId")
            }
            switch type {
            case "player": break
            case "http-request":
                compiler.require("http-request")
                counts.calls += 1
                if counts.calls > (undo ? 4 : 16) { throw ServerUICompositionError(.limitExceeded, at) }
                guard let requestId = step["requestId"]?.string else { throw ServerUICompositionError(.missingRequired, at + "/requestId") }
                if !ServerUIHttpReference.validID(requestId) { throw ServerUICompositionError(.invalidValue, at + "/requestId") }
                guard let params = step["params"]?.object else { throw ServerUICompositionError(.missingRequired, at + "/params") }
                if params.count > 16 { throw ServerUICompositionError(.limitExceeded, at + "/params") }
                for (key, value) in params {
                    guard key.range(of: "^[a-z][A-Za-z0-9_]{0,63}$", options: .regularExpression) != nil else { throw ServerUICompositionError(.invalidValue, at + "/params/" + key) }
                    if ServerUIHttpComposition.containsURL(value) { throw ServerUICompositionError(.invalidValue, at + "/params/" + key) }
                    _ = try compiler.actionOperand(value, at: at + "/params/" + key, capability: "http-request")
                }
                if let body = step["body"] {
                    if ServerUIHttpComposition.containsURL(body) { throw ServerUICompositionError(.invalidValue, at + "/body") }
                    _ = try compiler.actionOperand(body, at: at + "/body", capability: "http-request")
                }
                if let feedback = step["feedback"], feedback != .string("policy") { throw ServerUICompositionError(.invalidValue, at + "/feedback") }
                if let refresh = step["refresh"]?.array {
                    if refresh.count > 8 { throw ServerUICompositionError(.limitExceeded, at + "/refresh") }
                    for (i, value) in refresh.enumerated() {
                        guard let id = value.string else { throw ServerUICompositionError(.invalidValue, "\(at)/refresh/\(i)") }
                        compiler.formFlowRefreshRefs.append((id, "\(at)/refresh/\(i)", true))
                    }
                }
                if let confirmation = step["confirmation"] {
                    if confirmation["type"] != .string("additional") { throw ServerUICompositionError(.invalidValue, at + "/confirmation/type") }
                    if let when = confirmation["when"] { _ = try compiler.actionPredicate(when, at: at + "/confirmation/when", capability: "http-request") }
                }
                if let id = step["id"]?.string { producers.insert(id) }
                for key in ["onSuccess", "onError"] {
                    if let branch = (key == "onError" ? step[key]?["steps"] : step[key])?.array {
                        if branch.isEmpty || branch.count > 16 { throw ServerUICompositionError(.limitExceeded, at + "/" + key) }
                        var branchProducers = producers
                        try walk(branch, at + "/" + key + (key == "onError" ? "/steps" : ""), depth: depth + 1, undo: undo, seen: &seen, producers: &branchProducers, counts: &counts, compiler: &compiler)
                    }
                }
            case "call-service":
                counts.calls += 1
                if counts.calls > (undo ? 4 : 16) { throw ServerUICompositionError(.limitExceeded, at) }
                if step["okWhen"] != nil && step["failWhen"] != nil { throw ServerUICompositionError(.invalidCombination, at + "/okWhen") }
                if step["returnResponse"] != .bool(true) && (step["okWhen"] != nil || step["failWhen"] != nil) { throw ServerUICompositionError(.invalidCombination, at + (step["okWhen"] != nil ? "/okWhen" : "/failWhen")) }
                if let key = step["idempotencyKey"]?.string, step["data"]?["fields"]?[key] != nil { throw ServerUICompositionError(.invalidCombination, at + "/idempotencyKey") }
                if let assign = step["assign"]?.array, assign.count > 8 { throw ServerUICompositionError(.limitExceeded, at + "/assign") }
                if step["assign"] != nil && step["returnResponse"] != .bool(true) { throw ServerUICompositionError(.invalidCombination, at + "/assign") }
                if let timeout = step["timeoutSeconds"]?.number, !(1...60).contains(timeout) { throw ServerUICompositionError(.limitExceeded, at + "/timeoutSeconds") }
                if let attempts = step["retry"]?["attempts"]?.number, !(1...3).contains(attempts) { throw ServerUICompositionError(.limitExceeded, at + "/retry/attempts") }
                if let delay = step["retry"]?["delayMs"]?.number, !(0...5000).contains(delay) { throw ServerUICompositionError(.limitExceeded, at + "/retry/delayMs") }
                if let domain = step["domain"]?.string, undo && (["lock", "alarm_control_panel", "cover"].contains(domain) || domain == "homeassistant" && step["target"]?["entity_id"]?["type"] != .string("literal")) {
                    let confirmation = step["confirmation"]
                    if confirmation?["type"] != .string("additional") || confirmation?["when"] != nil || confirmation?["exemptUserIds"] != nil { throw ServerUICompositionError(.invalidCombination, at + "/confirmation") }
                }
                compiler.require("call-service")
                if let data = step["data"] { _ = try compiler.actionOperand(data, at: at + "/data") }
                for (key, value) in step["target"]?.object ?? [:] { _ = try compiler.actionOperand(value, at: at + "/target/" + key) }
                for key in ["okWhen", "failWhen"] where step[key] != nil { _ = try compiler.actionPredicate(step[key]!, at: at + "/" + key) }
                if let text = step["failureText"] { _ = try compiler.actionOperand(text, at: at + "/failureText") }
                if let assign = step["assign"]?.array {
                    for (i, assignment) in assign.enumerated() {
                        if let value = assignment["value"] { _ = try compiler.actionOperand(value, at: "\(at)/assign/\(i)/value") }
                        if let id = assignment["stateId"]?.string, let value = assignment["value"] { compiler.actionLocal(id, value, at: "\(at)/assign/\(i)") }
                        if let condition = assignment["when"] { _ = try compiler.actionPredicate(condition, at: "\(at)/assign/\(i)/when") }
                    }
                }
                if let id = step["id"]?.string, step["returnResponse"] == .bool(true) { producers.insert(id) }
                for key in ["onSuccess", "onError"] {
                    if let branch = (key == "onError" ? step[key]?["steps"] : step[key])?.array {
                        if branch.isEmpty || branch.count > 16 { throw ServerUICompositionError(.limitExceeded, at + "/" + key) }
                        var branchProducers = producers
                        try walk(branch, at + "/" + key + (key == "onError" ? "/steps" : ""), depth: depth + 1, undo: undo, seen: &seen, producers: &branchProducers, counts: &counts, compiler: &compiler)
                    }
                }
            case "set-local":
                compiler.require("local-state")
                if let id = step["stateId"]?.string, let value = step["value"] { compiler.actionLocal(id, value, at: at) }
                if let value = step["value"], Self.localOperands.contains(value["type"]?.string ?? "") { _ = try compiler.actionOperand(value, at: at + "/value") }
            case "navigate": if step["action"] == nil { throw ServerUICompositionError(.missingRequired, at + "/action") }
            case "refresh":
                if let target = step["target"] {
                    if let source = target["sourceId"]?.string { compiler.formFlowRefreshRefs.append((source, at + "/target/sourceId", true)) }
                    else if let provider = target["providerId"]?.string { compiler.formFlowRefreshRefs.append((provider, at + "/target/providerId", false)) }
                    else { throw ServerUICompositionError(.invalidValue, at + "/target") }
                } else { throw ServerUICompositionError(.missingRequired, at + "/target") }
            case "capture":
                if step["id"]?.string == nil { throw ServerUICompositionError(.missingRequired, at + "/id") }
                if let id = step["id"]?.string { producers.insert(id) }
                if let value = step["value"] { _ = try compiler.actionOperand(value, at: at + "/value") }
            case "show":
                if step["optimistic"]?.array == nil { throw ServerUICompositionError(.missingRequired, at + "/optimistic") }
                compiler.require("optimistic-targets")
                for (index, entry) in (step["optimistic"]?.array ?? []).enumerated() where entry["target"]?["type"] == .string("ha-entity") {
                    throw ServerUICompositionError(.invalidCombination, "\(at)/optimistic/\(index)/target")
                }
            case "confirm", "choose-sheet":
                counts.prompts += 1
                if counts.prompts > 4 { throw ServerUICompositionError(.limitExceeded, at) }
                if let message = step["message"] { _ = try compiler.actionOperand(message, at: at + "/message") }
                if type == "choose-sheet" {
                    let options = step["options"]?.array ?? []
                    if !(2...12).contains(options.count) { throw ServerUICompositionError(.limitExceeded, at + "/options") }
                    if let id = step["id"]?.string { producers.insert(id) }
                    var optionIDs = Set<String>()
                    for (i, option) in options.enumerated() {
                        if let id = option["id"]?.string, !optionIDs.insert(id).inserted { throw ServerUICompositionError(.duplicateID, "\(at)/options/\(i)/id") }
                        if let branch = option["steps"]?.array {
                            var branchProducers = producers
                            try walk(branch, "\(at)/options/\(i)/steps", depth: depth + 1, undo: undo, seen: &seen, producers: &branchProducers, counts: &counts, compiler: &compiler)
                        }
                    }
                }
            default: throw ServerUICompositionError(.invalidCombination, at + "/type")
            }
            if let optimistic = step["optimistic"]?.array {
                if optimistic.count > 16 { throw ServerUICompositionError(.limitExceeded, at + "/optimistic") }
                for (i, entry) in optimistic.enumerated() { try validateOptimistic(entry, at: "\(at)/optimistic/\(i)", compiler: &compiler) }
            }
            try checkResults(step, at: at, producers: producers)
        }
    }

    private static func checkResults(_ raw: JSONValue, at: String, producers: Set<String>) throws {
        switch raw {
        case .array(let values):
            for (i, value) in values.enumerated() { try checkResults(value, at: "\(at)/\(i)", producers: producers) }
        case .object(let values):
            if values["type"] == .string("result"), let operation = values["operation"]?.string, !producers.contains(operation) {
                let parts = at.components(separatedBy: "/")
                let suffix = parts.firstIndex(where: { ["data", "params", "body"].contains($0) })
                let pointer = suffix.map { index in
                    let end = parts[index] == "params" && index + 1 < parts.count ? index + 2 : index + 1
                    return parts.prefix(end).joined(separator: "/")
                } ?? at
                throw ServerUICompositionError(.invalidReference, pointer)
            }
            for (key, value) in values where !["onSuccess", "onError", "options"].contains(key) { try checkResults(value, at: at + "/" + key, producers: producers) }
        default: break
        }
    }

    private static let localOperands = ["literal", "read", "format", "math", "condition", "choose", "control", "viewer", "object", "list", "map", "count", "list-includes", "list-count", "raw-state", "last-changed", "clock", "date", "index", "item", "param", "step", "section", "collection", "text", "calendar", "present-arg"]

    static func validateOptimistic(_ entry: JSONValue, at: String, compiler: inout ServerUICompositionCompiler) throws {
        if entry["revertMs"] != nil && entry["revertAfterSeconds"] != nil { throw ServerUICompositionError(.invalidValue, at + "/revertAfterSeconds") }
        if entry["target"] == nil { return }
        compiler.require("optimistic-targets")
        guard let type = entry["target"]?["type"]?.string else { throw ServerUICompositionError(.invalidValue, at + "/target") }
        if let ms = entry["revertMs"], type == "ha-entity" || type == "pipeline-item" {
            guard case .number(let number) = ms, number.isFinite, number.rounded() == number else { throw ServerUICompositionError(.invalidValue, at + "/revertMs") }
            if !(100...300_000).contains(number) { throw ServerUICompositionError(.limitExceeded, at + "/revertMs") }
        }
        switch type {
        case "ha-entity":
            guard let path = entry["target"]?["path"]?.array?.compactMap(\.string), path == ["state"] || (path.first == "attributes" && path.count >= 2) else { throw ServerUICompositionError(.invalidValue, at + "/target/sourceId") }
        case "local-state":
            if entry["revertMs"] != nil { throw ServerUICompositionError(.invalidCombination, at) }
            if let id = entry["target"]?["stateId"]?.string, let value = entry["value"] { compiler.actionLocal(id, value, at: at + "/target") }
        case "pipeline-item":
            if entry["target"]?["key"]?["field"]?.string == nil { throw ServerUICompositionError(.invalidValue, at + "/target/key/field") }
        default: throw ServerUICompositionError(.invalidValue, at + "/target/type")
        }
        if let value = entry["value"], Self.localOperands.contains(value["type"]?.string ?? "") { _ = try compiler.actionOperand(value, at: at + "/value") }
        if let key = entry["target"]?["key"]?["value"] { _ = try compiler.actionOperand(key, at: at + "/target/key/value") }
        for (name, value) in entry["fields"]?.object ?? [:] { _ = try compiler.actionOperand(value, at: at + "/fields/" + name) }
        if let source = entry["target"]?["sourceId"]?.string {
            compiler.actionOptimisticTarget(source, kind: type, key: entry["target"]?["key"]?["field"]?.string, at: at + "/target")
        }
    }

    /// Whether any reachable branch leaves the current form.
    public var leavesForm: Bool { Self.leaves(steps) }
    public var navigation: [JSONValue] { Self.navigation(steps) }
    public static func navigation(_ steps: [JSONValue]) -> [JSONValue] {
        steps.flatMap { step -> [JSONValue] in
            var found: [JSONValue] = []
            if step["type"]?.string == "navigate", let action = step["action"] { found.append(action) }
            found += navigation(step["onSuccess"]?.array ?? [])
            found += navigation(step["onError"]?["steps"]?.array ?? [])
            for option in step["options"]?.array ?? [] { found += navigation(option["steps"]?.array ?? []) }
            return found
        }
    }
    public static func leaves(_ steps: [JSONValue]) -> Bool {
        steps.contains { step in
            if step["type"]?.string == "navigate" { return true }
            if let branch = step["onSuccess"]?.array, leaves(branch) { return true }
            if let branch = step["onError"]?["steps"]?.array, leaves(branch) { return true }
            return step["options"]?.array?.contains { leaves($0["steps"]?.array ?? []) } == true
        }
    }
    public var callsService: Bool { Self.calls(steps) }
    public var callsHTTP: Bool { Self.calls(steps, type: "http-request") }
    public static func calls(_ steps: [JSONValue]) -> Bool {
        calls(steps, type: "call-service")
    }
    private static func calls(_ steps: [JSONValue], type: String) -> Bool {
        steps.contains { step in step["type"]?.string == type || calls(step["onSuccess"]?.array ?? [], type: type) || calls(step["onError"]?["steps"]?.array ?? [], type: type) || step["options"]?.array?.contains { calls($0["steps"]?.array ?? [], type: type) } == true }
    }
}

private extension JSONValue {
    var object: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }
}
