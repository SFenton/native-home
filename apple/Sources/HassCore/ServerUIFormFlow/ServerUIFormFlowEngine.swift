import Foundation
import Observation
import os

// MARK: - Snapshot model

/// Feedback emitted after a form-flow operation succeeds or fails.
public struct ServerUIFormFlowStatus: Equatable, Sendable, Codable {
    /// The message presented to the user.
    public let text: String
    /// The emphasis of the message.
    public let severity: ServerUIFormFlow.Severity

    /// Creates a status.
    public init(text: String, severity: ServerUIFormFlow.Severity) {
        self.text = text
        self.severity = severity
    }
}

/// A call emitted since the previous snapshot, with idempotency values masked for deterministic evaluation.
public struct ServerUIFormFlowCallSnapshot: Equatable, Sendable, Codable {
    /// The authored operation id.
    public let id: String
    /// The fully qualified service name.
    public let service: String
    /// The evaluated target, when authored.
    public let target: JSONValue?
    /// The evaluated service data.
    public let data: JSONValue

    /// Creates a call snapshot.
    public init(id: String, service: String, target: JSONValue?, data: JSONValue) {
        self.id = id
        self.service = service
        self.target = target
        self.data = data
    }
}

/// One exact, portable observation of a form-flow session.
public struct ServerUIFormFlowSnapshot: Equatable, Sendable, Codable {
    /// The active step id.
    public let step: String
    /// The current scalar draft.
    public let draft: [String: JSONValue]
    /// User-touched draft keys, sorted by key.
    public let touched: [String]
    /// Every operation's state.
    public let ops: [String: ServerUIFormFlow.Operation.State]
    /// Calls emitted since the previous snapshot.
    public let calls: [ServerUIFormFlowCallSnapshot]
    /// The current status line, if any.
    public let status: ServerUIFormFlowStatus?
    /// The current operation or validation error, if any.
    public let error: String?
    /// Whether a blocking operation is running.
    public let busy: Bool
    /// Whether no blocking operation or submit blocker currently prevents submission.
    public let canSubmit: Bool
    /// The visible field identities on the active step, in authored order.
    public let visibleFields: [String]
    /// Whether a submit has completed.
    public let done: Bool

    /// Creates a snapshot.
    public init(step: String, draft: [String: JSONValue], touched: [String],
                ops: [String: ServerUIFormFlow.Operation.State], calls: [ServerUIFormFlowCallSnapshot],
                status: ServerUIFormFlowStatus?, error: String?, busy: Bool, canSubmit: Bool,
                visibleFields: [String], done: Bool) {
        self.step = step
        self.draft = draft
        self.touched = touched
        self.ops = ops
        self.calls = calls
        self.status = status
        self.error = error
        self.busy = busy
        self.canSubmit = canSubmit
        self.visibleFields = visibleFields
        self.done = done
    }
}

/// The host's decision for an attempted form exit.
public enum ServerUIFormFlowExitDecision: Equatable, Sendable, Codable {
    /// Close the form now.
    case close
    /// Confirm cancellation of a blocking operation.
    case confirm(title: String, message: String, confirmLabel: String)
    /// Confirm discarding a changed draft.
    case confirmDiscard

    private enum CodingKeys: String, CodingKey { case action, reason, title, message, confirmLabel }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .action) {
        case "close": self = .close
        case "confirm":
            if try container.decodeIfPresent(String.self, forKey: .reason) == "discard" {
                self = .confirmDiscard
            } else {
                self = .confirm(title: try container.decode(String.self, forKey: .title),
                                message: try container.decode(String.self, forKey: .message),
                                confirmLabel: try container.decode(String.self, forKey: .confirmLabel))
            }
        default: throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath, debugDescription: "Unknown exit decision"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .close:
            try container.encode("close", forKey: .action)
        case .confirm(let title, let message, let confirmLabel):
            try container.encode("confirm", forKey: .action)
            try container.encode(title, forKey: .title)
            try container.encode(message, forKey: .message)
            try container.encode(confirmLabel, forKey: .confirmLabel)
        case .confirmDiscard:
            try container.encode("confirm", forKey: .action)
            try container.encode("discard", forKey: .reason)
        }
    }
}

// MARK: - Engine

/// The pure, main-actor state machine for an authored Home Assistant form flow.
@MainActor
@Observable
public final class ServerUIFormFlowEngine {
    // MARK: State

    /// The authored flow.
    public let flow: ServerUIFormFlow
    /// The current draft values, keyed by authored draft id.
    public private(set) var draft: [String: JSONValue] = [:]
    /// The draft ids the viewer has edited or cleared.
    public private(set) var touched: Set<String> = []
    /// The current state of every authored operation.
    public var states: [String: ServerUIFormFlow.Operation.State] {
        if closed { return closedStates }
        return Dictionary(uniqueKeysWithValues: flow.operations.map { ($0.id, operationState($0.id)) })
    }
    /// The current status message, if any.
    public private(set) var status: ServerUIFormFlowStatus?
    /// The current blocking error text, if any.
    public private(set) var error: String?
    /// Whether submission completed successfully.
    public private(set) var done = false
    /// Whether this engine has been closed.
    public private(set) var closed = false
    public var blockingFailureMessage: String? { blockedOperation().map { failureMessage($0.id) ?? text($0.failureText) } }
    public var hasUnrecoverableSubmitBlock: Bool {
        flow.operations.contains { $0.blocksSubmit && states[$0.id] == .failed && !flow.submit.ensure.contains($0.id) }
    }

    /// The active step id.
    public var stepID: String { flow.steps[stepIndex].id }
    /// Whether a blocking operation is running.
    public var isBusy: Bool { blockingBusy() }
    /// Whether no blocking operation or submit blocker prevents submission.
    public var canSubmit: Bool { submitReady() }
    /// The visible field identities on the active step, in authored order.
    public var visibleFieldIDs: [String] { calculateVisibleFields() }

    @ObservationIgnored private let reader: any ServerUIReading
    @ObservationIgnored private let host: any ServerUIFormFlowHost
    @ObservationIgnored private let draftDefinitions: [String: ServerUIFormFlow.DraftKey]
    @ObservationIgnored private let operationDefinitions: [String: ServerUIFormFlow.Operation]
    @ObservationIgnored private var results: [String: JSONValue] = [:]
    @ObservationIgnored private var closedStates: [String: ServerUIFormFlow.Operation.State] = [:]
    @ObservationIgnored private var closedFailures: [String: String] = [:]
    @ObservationIgnored private var uuidNumbers: [String: Int] = [:]
    @ObservationIgnored private var pendingCalls: [ServerUIFormFlowCallSnapshot] = []
    @ObservationIgnored private var history: [Int] = []
    @ObservationIgnored private var visitedSteps: Set<Int> = [0]
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var openStarted = false
    @ObservationIgnored private var openWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private let fingerprintInput: Fingerprinter
    @ObservationIgnored private let countBytes: ByteCounter
    @ObservationIgnored private let actionEngine: ServerUIActionEngine
    private var stepIndex = 0
    @ObservationIgnored private var lastDetectedAt = Date.distantPast
    @ObservationIgnored private var pendingInitial = Set<String>()
    @ObservationIgnored private var assigned = Set<String>()
    @ObservationIgnored private var choices: [String: [ServerUIFormFlow.Option]] = [:]
    @ObservationIgnored private var choiceStates: [String: String] = [:]
    @ObservationIgnored private var bufferedChoices: [String: (JSONValue, Bool)] = [:]
    @ObservationIgnored private var invalidChoices = Set<String>()
    @ObservationIgnored private var rowNumbers: [String: Int] = [:]
    @ObservationIgnored private var attachmentFiles: [String: [ServerUIUploadPayload]] = [:]
    @ObservationIgnored private var uploadResults: [String: [String: JSONValue]] = [:]
    @ObservationIgnored private var uploadFailures: [String: String] = [:]
    @ObservationIgnored private var attachmentDirty = false
    private var attachmentsRevision = 0
    public private(set) var rowError: (key: String, row: String, field: String, message: String)?

    private static let logger = Logger(subsystem: "com.sfenton.home", category: "form-flow")

    typealias Fingerprinter = @MainActor (JSONValue?, JSONValue) async -> String
    typealias ByteCounter = @MainActor (JSONValue) async -> Int

    @MainActor
    private final class VoidRace {
        var finished = false
        var workTask: Task<Void, Never>?
        var timeoutTask: Task<Void, Never>?
        let continuation: CheckedContinuation<Void, Never>

        init(continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }

        func finish() {
            guard !finished else { return }
            finished = true
            workTask?.cancel()
            timeoutTask?.cancel()
            continuation.resume()
        }
    }

    /// Creates an engine, evaluates initial draft values, and enters step one.
    public convenience init(flow: ServerUIFormFlow, reader: any ServerUIReading, host: any ServerUIFormFlowHost) {
        self.init(
            flow: flow, reader: reader, host: host,
            fingerprintInput: { target, data in
                await ServerUIFormFlowData.fingerprint(target: target, data: data)
            },
            countBytes: { await ServerUIFormFlowData.byteCount($0) }
        )
    }

    init(flow: ServerUIFormFlow, reader: any ServerUIReading, host: any ServerUIFormFlowHost,
         fingerprintInput: @escaping Fingerprinter, countBytes: @escaping ByteCounter) {
        self.flow = flow
        self.reader = reader
        self.host = host
        self.fingerprintInput = fingerprintInput
        self.countBytes = countBytes
        var actionHost = ServerUIActionHost { call in
            let request = ServerUIFormFlowCallRequest(id: call.id, service: call.http == nil ? "\(call.domain).\(call.service)" : "",
                target: call.target, data: call.data, timeout: .milliseconds(call.timeoutMs ?? 15000), response: call.response,
                http: flow.operations.first(where: { $0.id == call.id || call.id.hasPrefix($0.id + "#") })?.http, upload: call.upload, body: call.http?.body)
            do { return try await host.call(request) }
            catch let error as ServerUIFormFlowHostError where error == .timeout { throw ServerUIActionFailure.timeout }
        }
        actionHost.http = actionHost.call
        actionHost.uuid = { host.uuid() }
        actionHost.sleep = { try? await host.sleep(.milliseconds($0)) }
        actionEngine = ServerUIActionEngine(host: actionHost)
        draftDefinitions = Dictionary(uniqueKeysWithValues: flow.draft.map { ($0.key, $0) })
        operationDefinitions = Dictionary(flow.operations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for definition in flow.draft {
            if let initial = flow.initialValues[definition.key] {
                let result: ServerUIReadResult
                switch initial {
                case .operand(let operand): result = operand.evaluate(reader)
                case .structured(let read): result = read.value(in: reader)
                }
                switch result {
                case .value(.null): continue
                case .value(let value):
                    if assignDraft(definition.key, value: value, byUser: false) { continue }
                    if definition.kind == .choice && definition.optionsFrom != nil { invalidChoices.insert(definition.key); continue }
                case .loading: pendingInitial.insert(definition.key)
                case .unavailable: break
                }
            }
            guard let initial = definition.initial,
                  let value = initial.evaluate(reading(input: nil)).json else { continue }
            _ = assignDraft(definition.key, value: value, byUser: false)
        }
        for definition in flow.draft where definition.kind == .records {
            if draft[definition.key] == nil, (definition.minItems ?? 0) > 0 {
                draft[definition.key] = .array((0..<(definition.minItems ?? 0)).map { _ in newRow(definition.key) })
            }
        }
        reconcile()
        let onEnter = flow.steps[0].onEnter
        var asyncIndex = 0
        while asyncIndex < onEnter.count,
              applySynchronousAction(onEnter[asyncIndex], byUser: false, input: nil) {
            asyncIndex += 1
        }
        let remaining = Array(onEnter.dropFirst(asyncIndex))
        if remaining.isEmpty {
            releaseOpen()
        } else {
            openTask = Task { @MainActor [weak self] in
                await self?.runActions(remaining, byUser: false, opening: true)
            }
        }
    }

    // MARK: Public API

    /// A draining, deterministic engine snapshot.
    public func snapshot() -> ServerUIFormFlowSnapshot {
        let calls = pendingCalls.map(maskIdempotency)
        pendingCalls.removeAll(keepingCapacity: true)
        return ServerUIFormFlowSnapshot(
            step: flow.steps[stepIndex].id,
            draft: draft,
            touched: touched.sorted(),
            ops: operationState(),
            calls: calls,
            status: status,
            error: error,
            busy: blockingBusy(),
            canSubmit: submitReady(),
            visibleFields: calculateVisibleFields(),
            done: done
        )
    }

    /// Sets a scalar draft value from a user edit.
    public func set(_ key: String, _ value: JSONValue) {
        guard !closed else { return }
        _ = assignDraft(key, value: value, byUser: true)
        status = nil
        error = nil
    }

    /// Clears a scalar draft value while marking that the user touched the key.
    public func clear(_ key: String) {
        guard !closed else { return }
        draft[key] = nil
        touched.insert(key)
        invalidChoices.remove(key)
        bufferedChoices[key] = nil
        status = nil
        error = nil
    }

    /// Runs the active primary or secondary action, a field button, a preset, or Back.
    public func press(_ target: String) async {
        guard !closed else { return }
        await awaitOpen()
        if target == "__flow-back__" {
            await runActions([.back], byUser: true)
        } else if target == "primary" {
            await runActions(flow.steps[stepIndex].primary.actions, byUser: true)
        } else if target == "secondary" {
            if let actions = flow.steps[stepIndex].secondary?.actions {
                await runActions(actions, byUser: true)
            }
        } else if let (field, presetIndex) = fieldAndPreset(target),
                  case .datePresets(let presets, let also) = field.control,
                  let key = field.key {
            let index = presetIndex ?? 0
            guard presets.indices.contains(index) else { return }
            setValue(.set(key: key, value: .operand(.literal(.string(dateValue(for: presets[index].add))))), byUser: true)
            await runActions(also, byUser: true)
        } else if let field = field(identity: target), case .button(let actions, _) = field.control {
            await runActions(actions, byUser: true)
        }
    }

    /// Accepts a value the camera read when the active camera is armed.
    public func detect(_ value: String) async {
        await awaitOpen()
        let field = flow.steps[stepIndex].groups.flatMap(\.fields).lazy.compactMap { field -> (String, ServerUIFormFlow.Detect)? in
            if let key = field.key, case let .camera(.detect(detect)) = field.control { (key, detect) } else { nil }
        }.first
        guard !closed, let (key, detect) = field,
              !ServerUIFormFlowData.present(draft[key] ?? .null),
              host.now().timeIntervalSince(lastDetectedAt) >= Double(detect.cooldownMilliseconds) / 1_000,
              detect.armedWhen.map({ $0.evaluate(reading(input: nil)) == .yes }) ?? true else { return }
        lastDetectedAt = host.now()
        _ = assignDraft(key, value: .string(value), byUser: true)
        status = nil
        error = nil
        await runActions(detect.onValue, byUser: true)
    }

    /// Supplies a photo data URL to the active camera's actions.
    public func capture(_ dataURL: String) async {
        await awaitOpen()
        let photo = flow.steps[stepIndex].groups.flatMap(\.fields).lazy.compactMap { field -> ServerUIFormFlow.Photo? in
            if case let .camera(.photo(photo)) = field.control { photo } else { nil }
        }.first
        guard !closed, let photo else { return }
        let raw = dataURL.split(separator: ",", maxSplits: 1).last.flatMap { Data(base64Encoded: String($0)) }
        var upload: ServerUIUploadPayload?
        if let raw { upload = await ServerUIUploadPayload.make(id: UUID().uuidString, data: raw, contentType: "image/jpeg", filename: "capture.jpg") }
        await runActions(photo.onCapture, byUser: true, input: .string(dataURL), upload: upload)
    }

    /// Supplies raw camera bytes; only legacy service operations encode them as a data URL.
    public func capture(_ data: Data) async {
        await awaitOpen()
        let photo = flow.steps[stepIndex].groups.flatMap(\.fields).lazy.compactMap { field -> ServerUIFormFlow.Photo? in
            if case let .camera(.photo(photo)) = field.control { photo } else { nil }
        }.first
        guard !closed, let photo else { return }
        let legacy = photo.onCapture.contains { if case .run(let id) = $0 { operationDefinitions[id]?.http == nil } else { false } }
        let input = legacy ? "data:image/jpeg;base64," + data.base64EncodedString() : ""
        let upload = await ServerUIUploadPayload.make(id: UUID().uuidString, data: data, contentType: "image/jpeg", filename: "capture.jpg")
        await runActions(photo.onCapture, byUser: true, input: .string(input), upload: upload)
    }

    /// Whether the active navigation has a previous visit.
    public func canGoBack() -> Bool { !history.isEmpty }

    /// Whether the active date is the selected preset.
    public func presetSelected(fieldId: String, presetIndex: Int) -> Bool {
        guard let field = field(identity: fieldId), let key = field.key,
              case let .datePresets(presets, _) = field.control, presets.indices.contains(presetIndex) else { return false }
        return draft[key] == .string(dateValue(for: presets[presetIndex].add))
    }

    /// Evaluates an authored operand against the live flow state.
    public func evaluate(_ operand: ServerUIOperand) -> JSONValue? { operand.evaluate(reading(input: nil)).json }

    /// Evaluates an authored predicate against the live flow state.
    public func evaluate(_ predicate: ServerUIPredicate) -> Bool { predicate.evaluate(reading(input: nil)) == .yes }

    /// Returns the authored unavailable copy when the submit service is missing.
    public func checkAvailability() async throws -> String? {
        guard let operation = operationDefinitions[flow.submit.operation] else { return nil }
        if operation.http != nil { return nil }
        let services = try await host.serviceNames()
        guard !services.contains(operation.service) else { return nil }
        return flow.unavailableText ?? "This form isn't available right now."
    }

    /// Ends the session and abandons every running generation.
    public func close() {
        guard !closed else { return }
        closedStates = operationState()
        for operation in flow.operations where closedStates[operation.id] == .running { closedStates[operation.id] = .idle }
        closedFailures = Dictionary(uniqueKeysWithValues: flow.operations.compactMap { operation in actionEngine.failure(operation.id).map { (operation.id, $0) } })
        actionEngine.clear()
        attachmentFiles.removeAll(); uploadResults.removeAll(); uploadFailures.removeAll()
        attachmentsRevision &+= 1
        closed = true
    }

    /// Applies the exit policy, closing only when confirmed or no prompt is required.
    public func exit(confirmed: Bool = false) -> ServerUIFormFlowExitDecision {
        if closed { return .close }
        if confirmed {
            close()
            return .close
        }
        if let running = flow.operations.first(where: {
            $0.mode == .blocking && states[$0.id] == .running
        }) {
            let policy = running.exitWhileBusy ?? flow.exit?.whileBusy
            if policy == .confirm, let confirmation = flow.exit?.confirmation {
                return .confirm(title: confirmation.title, message: confirmation.message, confirmLabel: confirmation.confirmLabel)
            }
            close()
            return .close
        }
        if flow.exit?.withChanges == .confirm, !touched.isEmpty || hasAttachmentChanges { return .confirmDiscard }
        close()
        return .close
    }

    // MARK: Actions and navigation

    private func awaitOpen() async {
        guard !openStarted else { return }
        await withCheckedContinuation { openWaiters.append($0) }
    }

    private func releaseOpen() {
        guard !openStarted else { return }
        openStarted = true
        let waiters = openWaiters
        openWaiters.removeAll(keepingCapacity: true)
        for waiter in waiters { waiter.resume() }
    }

    private func applySynchronousAction(_ action: ServerUIFormFlow.Action, byUser: Bool, input: JSONValue?) -> Bool {
        switch action {
        case let .set(key, value):
            setValue(.set(key: key, value: value), byUser: byUser)
            return true
        case .cancel(let id):
            cancel(id)
            return true
        default:
            return false
        }
    }

    private func runActions(_ actions: [ServerUIFormFlow.Action], byUser: Bool, input: JSONValue? = nil,
                            opening: Bool = false, upload: ServerUIUploadPayload? = nil) async {
        if opening { releaseOpen() }
        for action in actions {
            if closed { return }
            switch action {
            case let .set(key, value):
                setValue(.set(key: key, value: value), byUser: byUser)
            case .run(let id):
                let operation = operationDefinitions[id]
                await startOperation(id, input: input, waitForCompletion: operation?.mode == .blocking, upload: upload)
            case .cancel(let id):
                cancel(id)
            case .next:
                if stepIndex < flow.steps.count - 1 {
                    history.append(stepIndex)
                    await enterStep(stepIndex + 1)
                }
            case let .goto(step):
                if let target = flow.steps.firstIndex(where: { $0.id == step }) {
                    history.append(stepIndex)
                    await enterStep(target)
                }
            case .back:
                if let previous = history.popLast() { await enterStep(previous) }
            case .submit:
                await submit()
            }
        }
    }

    private func enterStep(_ index: Int) async {
        stepIndex = index
        visitedSteps.insert(index)
        status = nil
        error = nil
        await runActions(flow.steps[index].onEnter, byUser: false)
    }

    private func cancel(_ id: String) {
        guard operationDefinitions[id] != nil else { return }
        actionEngine.cancel(id)
    }

    // MARK: Draft and evaluation

    private func choiceResolved(_ key: String) -> Bool { choiceStates[key] == "ready" || choiceStates[key] == "empty" }

    private func assignDraft(_ key: String, value: JSONValue, byUser: Bool) -> Bool {
        guard let definition = draftDefinitions[key] else { return false }
        if definition.kind == .choice, definition.optionsFrom != nil, !choiceResolved(key) {
            if case .string = value { bufferedChoices[key] = (value, byUser) }
            else if case .number(let number) = value, number.isFinite { bufferedChoices[key] = (value, byUser) }
            if byUser { touched.insert(key); invalidChoices.remove(key) }
            return true
        }
        guard let coerced = coerce(value, for: definition) else {
            if definition.kind == .choice && definition.optionsFrom != nil && choiceResolved(key) { invalidChoices.insert(key) }
            return false
        }
        if definition.kind == .choice { bufferedChoices[key] = nil; invalidChoices.remove(key) }
        draft[key] = coerced
        if byUser { touched.insert(key) }
        if !byUser { assigned.insert(key) }
        return true
    }

    private func clearDraft(_ key: String, byUser: Bool) {
        draft[key] = nil
        bufferedChoices[key] = nil
        invalidChoices.remove(key)
        if byUser { touched.remove(key) }
    }

    private func setValue(_ action: ServerUIFormFlow.Action, byUser: Bool) {
        guard case let .set(key, value) = action else { return }
        switch value {
        case .clear:
            clearDraft(key, byUser: byUser)
        case .operand(let operand):
            if let evaluated = evaluate(operand, input: nil) { _ = assignDraft(key, value: evaluated, byUser: byUser) }
        case .today(let offset):
            let today = ServerUIZonedTime.calendarDate(host.now(), timeZone: host.timeZone)
            let value = offset.map { offset in dateValue(for: offset, today: today) } ?? today
            _ = assignDraft(key, value: .string(value), byUser: byUser)
        }
        status = nil
        error = nil
    }

    private func coerce(_ value: JSONValue, for definition: ServerUIFormFlow.DraftKey) -> JSONValue? {
        switch definition.kind {
        case .text:
            guard case let .string(text) = value,
                  definition.maxLength.map({ text.utf16.count <= $0 }) ?? true else { return nil }
            return value
        case .number:
            guard case let .number(number) = value, number.isFinite else { return nil }
            if let bounds = definition.bounds, !(bounds.min...bounds.max).contains(number) { return nil }
            return value
        case .boolean:
            guard case .bool = value else { return nil }
            return value
        case .date:
            guard case let .string(date) = value,
                  date.isEmpty || date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
            return value
        case .time:
            guard case .string(let time) = value else { return nil }
            if time.isEmpty { return value }
            if time.range(of: #"^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$"#, options: .regularExpression) == nil { return nil }
            return .string(String(time.prefix(5)))
        case .stringList:
            guard case .array(let items) = value else { return nil }
            let strings = items.compactMap { item -> String? in
                guard case .string(let text) = item else { return nil }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            guard strings.count == items.filter({ $0.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }).count,
                  strings.count <= (definition.maxItems ?? 20), strings.count >= (definition.minItems ?? 0),
                  strings.allSatisfy({ $0.utf16.count <= (definition.itemMaxLength ?? 200) }) else { return nil }
            return .array(strings.map(JSONValue.string))
        case .weekdays:
            guard case .array(let items) = value else { return nil }
            let days = Set(items.compactMap(\.string))
            guard days.count == items.count, days.isSubset(of: Set(Weekday.allCases.map(\.rawValue))), days.count >= (definition.minItems ?? 0) else { return nil }
            return .array(Weekday.allCases.map(\.rawValue).filter { days.contains($0) }.map(JSONValue.string))
        case .records:
            guard case .array(let items) = value, items.count <= (definition.maxItems ?? 50), items.count >= (definition.minItems ?? 0) else { return nil }
            var rows: [JSONValue] = []
            for item in items {
                guard case .object(let object) = item, case .string = object["id"], case .object(let values) = object["values"] else { return nil }
                var result: [String: JSONValue] = [:]
                for (key, value) in values {
                    guard let field = definition.fields?.first(where: { $0.key == key }), let coerced = coerce(value, for: field) else { return nil }
                    result[key] = coerced
                }
                rows.append(.object(["id": object["id"]!, "values": .object(result)]))
            }
            return .array(rows)
        case .choice:
            let choice: String
            switch value {
            case .string(let text): choice = text
            case .number(let number) where number.isFinite: choice = ServerUIOperand.scalarText(value) ?? ""
            default: return nil
            }
            guard (choices[definition.key] ?? definition.options)?.contains(where: { $0.value == choice }) == true else { return nil }
            return .string(choice)
        }
    }

    private func defExists(_ key: String) -> Bool { draftDefinitions[key] != nil }
    private func newRow(_ key: String) -> JSONValue {
        rowNumbers[key, default: 0] += 1
        var values: [String: JSONValue] = [:]
        if let fields = draftDefinitions[key]?.fields {
            for field in fields {
                if let initial = field.initial, let value = initial.evaluate(reading(input: nil)).json, let coerced = coerce(value, for: field) { values[field.key] = coerced }
            }
        }
        return .object(["id": .string("r\(rowNumbers[key]!)"), "values": .object(values)])
    }
    public func rows(_ key: String) -> [JSONValue] { draft[key]?.array ?? [] }
    public func rowVisible(_ key: String, row: JSONValue, index: Int, predicate: ServerUIPredicate?) -> Bool {
        guard let predicate else { return true }
        var values: [String: JSONValue]
        if case .object(let object)? = row["values"] { values = object } else { values = [:] }
        if let fields = draftDefinitions[key]?.fields {
            for field in fields where field.kind == .weekdays { values[field.key] = .number(Double(values[field.key]?.array?.count ?? 0)) }
        }
        return predicate.evaluate(EngineReading(base: reader, flow: FlowReading(draft: draft, touched: touched, results: results, states: operationState(), step: stepIndex, stepId: stepID, stepCount: flow.steps.count, input: nil), rowItem: .object(values), rowIndex: index)) == .yes
    }
    public func addRow(_ key: String) {
        guard let definition = draftDefinitions[key], definition.kind == .records, rows(key).count < (definition.maxItems ?? 50) else { return }
        draft[key] = .array(rows(key) + [newRow(key)]); touched.insert(key)
    }
    public func removeRow(_ key: String, rowId: String) {
        guard let definition = draftDefinitions[key], rows(key).count > (definition.minItems ?? 0) else { return }
        draft[key] = .array(rows(key).filter { $0["id"]?.string != rowId }); touched.insert(key)
    }
    public func moveRow(_ key: String, rowId: String, toIndex: Int) {
        var values = rows(key)
        guard let index = values.firstIndex(where: { $0["id"]?.string == rowId }), (0..<values.count).contains(toIndex) else { return }
        values.insert(values.remove(at: index), at: toIndex); draft[key] = .array(values); touched.insert(key)
    }
    public func setRow(_ key: String, rowId: String, subKey: String, value: JSONValue) {
        guard let field = draftDefinitions[key]?.fields?.first(where: { $0.key == subKey }), let coerced = coerce(value, for: field) else { return }
        editRow(key, rowId: rowId, subKey: subKey, value: coerced)
    }
    public func clearRow(_ key: String, rowId: String, subKey: String) { editRow(key, rowId: rowId, subKey: subKey, value: nil) }
    private func editRow(_ key: String, rowId: String, subKey: String, value: JSONValue?) {
        var values = rows(key)
        guard let index = values.firstIndex(where: { $0["id"]?.string == rowId }), case .object(var row) = values[index], case .object(var fields) = row["values"] else { return }
        fields[subKey] = value; row["values"] = .object(fields); values[index] = .object(row); draft[key] = .array(values); touched.insert(key)
    }
    public func options(_ key: String) -> [ServerUIFormFlow.Option] { choices[key] ?? draftDefinitions[key]?.options ?? [] }
    public func choiceState(_ key: String) -> String { choiceStates[key] ?? "ready" }
    public func choiceInvalid(_ key: String) -> Bool { invalidChoices.contains(key) }
    public func reconcile() {
        for key in pendingInitial {
            guard !touched.contains(key), !assigned.contains(key), let initial = flow.initialValues[key] else { continue }
            let result: ServerUIReadResult
            switch initial { case .operand(let operand): result = operand.evaluate(reader); case .structured(let read): result = read.value(in: reader) }
            if case .loading = result { continue }
            pendingInitial.remove(key)
            if case .value(.null) = result { continue }
            if case .value(let value) = result {
                if assignDraft(key, value: value, byUser: false) { continue }
                if draftDefinitions[key]?.kind == .choice && draftDefinitions[key]?.optionsFrom != nil { invalidChoices.insert(key); continue }
            }
            if let definition = draftDefinitions[key], let initial = definition.initial, let value = initial.evaluate(reading(input: nil)).json { _ = assignDraft(key, value: value, byUser: false) }
        }
        for definition in flow.draft where definition.optionsFrom != nil {
            guard let config = definition.optionsFrom else { continue }
            let state: String; let values: [JSONValue]
            switch config.from {
            case .records(let id):
                let read = reader.readRecords(providerId: id); state = read.state; values = read.records
            case .source(let read):
                switch read.value(in: reader) {
                case .loading: state = "loading"; values = []
                case .unavailable: state = "error"; values = []
                case .value(.array(let items)): state = items.isEmpty ? "empty" : "ready"; values = items
                default: state = "error"; values = []
                }
            }
            if state == "error" || state == "unavailable", choiceResolved(definition.key) { continue }
            choiceStates[definition.key] = state
            if state == "loading" || state == "error" || state == "unavailable" {
                if choices[definition.key] == nil, let options = definition.options { choices[definition.key] = options }
                continue
            }
            if state == "empty" || (state == "ready" && values.isEmpty) {
                choiceStates[definition.key] = "empty"; choices[definition.key] = definition.options ?? []
                if let (buffered, byUser) = bufferedChoices.removeValue(forKey: definition.key) {
                    if let value = coerce(buffered, for: definition) { draft[definition.key] = value; if byUser { touched.insert(definition.key) } else { assigned.insert(definition.key) }; invalidChoices.remove(definition.key) }
                    else { invalidChoices.insert(definition.key) }
                }
                continue
            }
            var options: [ServerUIFormFlow.Option] = []; var seen = Set<String>()
            for item in values.prefix(100) {
                let raw = config.valuePath.map { Self.path(item, $0) } ?? item
                let value: String?
                if case .string(let text) = raw { value = text } else if case .number(let number) = raw, number.isFinite { value = ServerUIOperand.scalarText(.number(number)) } else { value = nil }
                guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, seen.insert(value).inserted else { continue }
                let label = (config.labelPath.map { Self.path(item, $0) } ?? raw)?.string ?? value
                options.append(.init(value: value, label: label))
            }
            let dynamic = options
            options = (definition.options ?? []) + dynamic.filter { option in !(definition.options ?? []).contains { $0.value == option.value } }
            choices[definition.key] = options
            if let (buffered, byUser) = bufferedChoices.removeValue(forKey: definition.key) {
                if let value = coerce(buffered, for: definition) { draft[definition.key] = value; if byUser { touched.insert(definition.key) } else { assigned.insert(definition.key) }; invalidChoices.remove(definition.key) }
                else { invalidChoices.insert(definition.key) }
            }
            if let current = draft[definition.key]?.string, !options.contains(where: { $0.value == current }) { draft[definition.key] = nil; invalidChoices.insert(definition.key) }
        }
    }
    private static func path(_ value: JSONValue, _ path: [String]) -> JSONValue { path.reduce(value) { $0[$1] ?? .null } }
    public func attach(_ field: String, _ upload: ServerUIUploadPayload) -> Bool {
        guard attachmentError(field, upload) == nil else { return false }
        attachmentFiles[field, default: []].append(upload); attachmentDirty = true; attachmentsRevision &+= 1; return true
    }
    public func attachmentError(_ field: String, _ upload: ServerUIUploadPayload) -> String? {
        guard let config = flow.steps.flatMap(\.groups).flatMap(\.fields).first(where: { $0.identity == field }),
              case .attachments(let config) = config.control else { return "This attachment field is unavailable." }
        let current = attachmentFiles[field] ?? []
        if current.contains(where: { $0.id == upload.id }) { return "This attachment has already been added." }
        if current.count >= config.maxFiles { return "You can add up to \(config.maxFiles) attachments." }
        if upload.data.count > config.maxFileBytes { return "This file is too large." }
        if attachmentFiles.values.flatMap({ $0 }).reduce(upload.data.count, { $0 + $1.data.count }) > 30 * 1024 * 1024 { return "Attachments exceed the 30 MB limit." }
        if !config.accept.contains(where: { $0 == upload.contentType || $0.hasSuffix("/*") && upload.contentType.hasPrefix(String($0.dropLast())) }) { return "This file type is not supported." }
        return nil
    }
    public func detach(_ field: String, id: String) {
        attachmentFiles[field]?.removeAll { $0.id == id }; uploadResults[field]?[id] = nil
        if uploadFailures[field] == id { uploadFailures[field] = nil }
        attachmentDirty = true; attachmentsRevision &+= 1
    }
    public func attachments(_ field: String) -> [ServerUIUploadPayload] { _ = attachmentsRevision; return attachmentFiles[field] ?? [] }
    public func failedAttachment(_ field: String) -> String? { _ = attachmentsRevision; return uploadFailures[field] }
    public var hasAttachmentChanges: Bool { _ = attachmentsRevision; return attachmentDirty }
    public var hasDraftChanges: Bool {
        _ = attachmentsRevision
        if !touched.isEmpty || attachmentDirty { return true }
        return flow.draft.contains { definition in
            guard let initial = definition.initial, let value = initial.evaluate(reading(input: nil)).json else { return false }
            return draft[definition.key] != value
        }
    }
    public func retry(_ field: String, id: String) async { await upload(field, id: id) }
    private func upload(_ field: String, id: String) async {
        guard let config = flow.steps.flatMap(\.groups).flatMap(\.fields).first(where: { $0.identity == field }),
              case .attachments(let settings) = config.control, let file = attachmentFiles[field]?.first(where: { $0.id == id }),
              let operation = operationDefinitions[settings.operation] else { return }
        attachmentsRevision &+= 1
        await startOperation(operation.id, waitForCompletion: true, upload: file)
        guard attachmentFiles[field]?.contains(where: { $0.id == id }) == true else { return }
        if states[operation.id] == .succeeded {
            let response = results[operation.id] ?? .null
            let paths = operationDefinitions[flow.submit.operation]?.data.compactMap { entry -> [String]? in
                if case .uploads(_, field, let path, _) = entry { return path }; return nil
            } ?? []
            if paths.contains(where: { path in path.reduce(response) { $0[$1] ?? .null } == .null }) {
                uploadFailures[field] = id; attachmentsRevision &+= 1
                let message = text(operation.failureText); error = message; status = .init(text: message, severity: .error); return
            }
            uploadResults[field, default: [:]][id] = response; uploadFailures[field] = nil; attachmentsRevision &+= 1
        }
        else { uploadFailures[field] = id; attachmentsRevision &+= 1 }
    }

    private func dateValue(for offset: ServerUIFormFlow.DateOffset, today: String? = nil) -> String {
        let today = today ?? ServerUIZonedTime.calendarDate(host.now(), timeZone: host.timeZone)
        switch offset {
        case .days(let days): return ServerUIZonedTime.addCalendarDays(today, days)
        case .months(let months): return ServerUIZonedTime.addCalendarMonths(today, months)
        }
    }

    private func evaluate(_ operand: ServerUIOperand, input: JSONValue?,
                          current: (id: String, response: JSONValue)? = nil) -> JSONValue? {
        operand.evaluate(reading(input: input, current: current)).json
    }

    private func condition(_ predicate: ServerUIPredicate?, input: JSONValue? = nil,
                           current: (id: String, response: JSONValue)? = nil) -> Bool {
        predicate == nil || predicate?.evaluate(reading(input: input, current: current)) == .yes
    }

    private func text(_ operand: ServerUIOperand,
                      current: (id: String, response: JSONValue)? = nil) -> String {
        guard let value = evaluate(operand, input: nil, current: current) else { return "" }
        if value == .null { return "" }
        return ServerUIOperand.scalarText(value) ?? String(describing: value)
    }

    private func reading(input: JSONValue?,
                         current: (id: String, response: JSONValue)? = nil,
                         draftOverride: [String: JSONValue]? = nil) -> EngineReading {
        _ = attachmentsRevision
        var operationStates = operationState()
        var operationResults = results
        if let current {
            operationStates[current.id] = .succeeded
            operationResults[current.id] = current.response
        }
        var values = draftOverride ?? draft
        for definition in flow.draft where definition.kind == .records {
            guard let config = flow.steps.flatMap(\.groups).flatMap(\.fields).compactMap({ if case .repeatingGroup(let value) = $0.control, $0.key == definition.key { value } else { nil } }).first else { continue }
            let filtered = rows(definition.key).enumerated().map { index, row -> JSONValue in
                guard case .object(var object) = row, case .object(var fields) = object["values"] else { return row }
                for field in config.fields where !rowVisible(definition.key, row: row, index: index, predicate: field.visibleWhen) { fields[field.key] = nil }
                object["values"] = .object(fields); return .object(object)
            }
            values["$rows:\(definition.key)"] = .array(filtered)
        }
        for (key, result) in uploadResults {
            let field = flow.steps.flatMap(\.groups).flatMap(\.fields).first { $0.identity == key }
            let shown = field.map { $0.visibleWhen?.evaluate(baseReading(input: input, current: current, draftOverride: draftOverride)) != .no } ?? true
            values["$uploads:\(key)"] = .array(shown ? (attachmentFiles[key] ?? []).compactMap { result[$0.id] } : [])
        }
        return EngineReading(
            base: reader,
            flow: FlowReading(draft: values, touched: touched,
                              results: operationResults, states: operationStates,
                              step: stepIndex, stepId: flow.steps[stepIndex].id,
                              stepCount: flow.steps.count, input: input)
        )
    }

    private func baseReading(input: JSONValue?, current: (id: String, response: JSONValue)? = nil,
                             draftOverride: [String: JSONValue]? = nil) -> EngineReading {
        var states = operationState(), responses = results
        if let current { states[current.id] = .succeeded; responses[current.id] = current.response }
        return EngineReading(base: reader, flow: FlowReading(draft: draftOverride ?? draft, touched: touched, results: responses, states: states,
            step: stepIndex, stepId: flow.steps[stepIndex].id, stepCount: flow.steps.count, input: input))
    }

    // MARK: Operations and scheduler

    private func startOperation(_ id: String, input: JSONValue? = nil,
                                sameInput: Bool = false, clearStatus: Bool = true,
                                waitForCompletion: Bool = true, upload: ServerUIUploadPayload? = nil) async {
        guard !closed, let operation = operationDefinitions[id] else { return }
        if operation.when.map({ condition($0) }) == false {
            actionEngine.skip(id)
            return
        }
        if clearStatus {
            status = nil
            error = nil
        }

        let evaluated: ServerUIFormFlowOperationInput
        do {
            evaluated = try ServerUIFormFlowData.operationInput(for: operation, reading: reading(input: input))
        } catch {
            actionEngine.rejectUnresolved(id, message: text(operation.failureText))
            fail(operation, cause: error)
            return
        }

        let parts = operation.service.split(separator: ".", maxSplits: 1).map(String.init)
        guard operation.http != nil || parts.count == 2 else { actionEngine.rejectUnresolved(id, message: text(operation.failureText)); fail(operation); return }
        var request = ServerUINormalizedCall(id: id, domain: parts.first ?? "", service: parts.count == 2 ? parts[1] : "")
        request.target = evaluated.target
        request.data = evaluated.data
        if let http = operation.http {
            let params: [String: JSONValue] = if case .object(let value) = evaluated.data { value } else { [:] }
            request.http = .init(requestId: http.requestId, params: params, body: http.body.flatMap { evaluate($0, input: input) })
            request.upload = http.upload ? upload : nil
        }
        request.timeoutMs = Int(operation.timeoutSeconds) * 1000
        request.response = operation.kind == .response
        request.idempotencyKey = operation.idempotencyKey
        request.policy = sameInput || operation.reuse ? .reuse : .replace
        request.fingerprintInput = fingerprintInput
        request.countBytes = countBytes
        request.failureMessage = { [weak self] response in
            guard let self else { return "" }
            return self.text(operation.failureText, current: response.map { (id, $0) })
        }
        request.started = { [weak self] call in
            guard let self else { return }
            if let key = operation.idempotencyKey, let value = call.data[key]?.string, self.uuidNumbers[value] == nil {
                self.uuidNumbers[value] = self.uuidNumbers.count + 1
            }
            self.pendingCalls.append(ServerUIFormFlowCallSnapshot(id: id, service: operation.service, target: call.target, data: call.data))
        }
        request.accept = { [weak self] response in
            guard let self else { return false }
            guard let failWhen = operation.failWhen else { return true }
            return !self.condition(failWhen, current: (id, response))
        }
        request.succeeded = { [weak self] response in self?.succeeded(operation, response: response, captureInput: input, upload: upload) }
        request.failed = { [weak self] response in
            self?.fail(operation, response: response, cause: response == nil ? ServerUIActionFailure.transport : nil)
        }
        if waitForCompletion { _ = await actionEngine.call(request, controlKey: id, visualSite: id, queue: true) }
        else { Task { @MainActor [weak self] in _ = await self?.actionEngine.call(request, controlKey: id, visualSite: id, queue: true) } }
    }

    private func succeeded(_ operation: ServerUIFormFlow.Operation, response: JSONValue, captureInput: JSONValue?, upload: ServerUIUploadPayload?) {
        guard !closed else { return }
        let current = (id: operation.id, response: response)
        results[operation.id] = response
        for assignment in operation.assign {
            if let when = assignment.when, !condition(when, current: current) { continue }
            if assignment.policy == .untouched, touched.contains(assignment.key) { continue }
            if let value = evaluate(assignment.value, input: captureInput, current: current) { _ = assignDraft(assignment.key, value: value, byUser: false) }
        }
        if let matched = operation.status.first(where: { condition($0.when, current: current) }) {
            status = ServerUIFormFlowStatus(text: text(matched.text, current: current), severity: matched.severity)
        }
        if !operation.then.isEmpty {
            Task { @MainActor [weak self] in await self?.follow(operation, input: captureInput, upload: upload) }
        }
    }

    private func follow(_ operation: ServerUIFormFlow.Operation, input: JSONValue?, upload: ServerUIUploadPayload?) async {
        for next in operation.then {
            await startOperation(next, input: input, sameInput: false, clearStatus: false,
                                 waitForCompletion: false, upload: upload)
        }
    }

    private func fail(_ operation: ServerUIFormFlow.Operation, response: JSONValue? = nil, cause: (any Error)? = nil) {
        guard !closed else { return }
        let message = text(operation.failureText, current: response.map { (operation.id, $0) })
        if !message.isEmpty {
            error = message
            status = ServerUIFormFlowStatus(text: message, severity: .error)
        }
        if let cause {
            Self.logger.error("Form flow operation \(operation.id, privacy: .private) failed: \(String(describing: cause), privacy: .private)")
        }
    }

    // MARK: Submit and presentation predicates

    private func submit() async {
        if let requires = flow.submit.requires, !requiresSatisfied(requires) {
            error = flow.submit.requiresText.map { text($0) } ?? ""
            status = error.map { ServerUIFormFlowStatus(text: $0, severity: .error) }
            if error?.isEmpty == true { status = nil }
            return
        }
        if let field = missingRequiredField() {
            let message = rowError?.message ?? "\(field.label) is required."
            error = message
            status = ServerUIFormFlowStatus(text: message, severity: .error)
            return
        }
        if let rowError { error = rowError.message; status = .init(text: rowError.message, severity: .error); return }
        for id in flow.submit.ensure { await startOperation(id, sameInput: true) }
        for field in flow.steps.flatMap(\.groups).flatMap(\.fields) {
            guard case .attachments = field.control, let id = field.identity, condition(field.visibleWhen) else { continue }
            for file in attachmentFiles[id] ?? [] where uploadResults[id]?[file.id] == nil {
                await upload(id, id: file.id)
                if uploadFailures[id] != nil { return }
            }
        }
        if let blocked = blockedOperation() {
            let message = failureMessage(blocked.id) ?? text(blocked.failureText)
            error = message
            status = message.isEmpty ? nil : ServerUIFormFlowStatus(text: message, severity: .error)
            return
        }
        let submittedFrom = stepIndex
        await startOperation(flow.submit.operation)
        guard states[flow.submit.operation] == .succeeded else {
            stepIndex = submittedFrom
            return
        }
        let tasks: [Task<Void, Never>] = flow.submit.refresh.map { target in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.refresh(target)
            }
        }
        for task in tasks { await task.value }
        done = true
        if flow.submit.done.mode == .dismiss { close() }
    }

    private func refresh(_ target: ServerUIFormFlow.Refresh) async {
        await withCheckedContinuation { continuation in
            let race = VoidRace(continuation: continuation)
            race.workTask = Task { @MainActor [weak self] in
                guard let self else { race.finish(); return }
                do { try await self.host.refresh(target) } catch {}
                race.finish()
            }
            race.timeoutTask = Task { @MainActor [weak self] in
                guard let self else { race.finish(); return }
                do {
                    try await self.host.sleep(.seconds(10))
                    race.finish()
                } catch {}
            }
        }
    }

    private func requiresSatisfied(_ predicate: ServerUIPredicate) -> Bool {
        let values = draft.filter { _, value in
            guard case let .string(string) = value else { return true }
            return !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return predicate.evaluate(reading(input: nil, draftOverride: values)) == .yes
    }

    private func missingRequiredField() -> ServerUIFormFlow.Field? {
        for (index, step) in flow.steps.enumerated() {
            guard visitedSteps.contains(index) else { continue }
            for group in step.groups {
                guard condition(group.visibleWhen) else { continue }
                for field in group.fields {
                    if case .repeatingGroup(let config) = field.control, let key = field.key, condition(field.visibleWhen) {
                        for (index, row) in rows(key).enumerated() {
                            guard let id = row["id"]?.string else { continue }
                            for rowField in config.fields where rowField.required && rowVisible(key, row: row, index: index, predicate: rowField.visibleWhen) {
                                if !ServerUIFormFlowData.requiredPresent(row["values"]?[rowField.key]) {
                                    rowError = (key, id, rowField.key, "\(config.itemTitle.replacingOccurrences(of: "{n}", with: "\(index + 1)")): \(rowField.label) is required.")
                                    return field
                                }
                            }
                        }
                    }
                    guard field.required, let key = field.key, condition(field.visibleWhen),
                          !ServerUIFormFlowData.requiredPresent(draft[key]) else { continue }
                    return field
                }
            }
        }
        return nil
    }

    private func blockingBusy() -> Bool {
        flow.operations.contains { $0.mode == .blocking && states[$0.id] == .running }
    }

    private func blockedOperation() -> ServerUIFormFlow.Operation? {
        flow.operations.first { $0.blocksSubmit && states[$0.id] == .failed }
    }

    private func submitReady() -> Bool { !blockingBusy() && !hasUnrecoverableSubmitBlock && invalidChoices.isEmpty }

    private func operationState() -> [String: ServerUIFormFlow.Operation.State] {
        states
    }

    private func operationState(_ id: String) -> ServerUIFormFlow.Operation.State {
        switch actionEngine.state(id) {
        case .idle, .cancelled, .ignored, .superseded: .idle
        case .running: .running
        case .succeeded: .succeeded
        case .failed: .failed
        case .skipped: .skipped
        }
    }

    private func failureMessage(_ id: String) -> String? { closed ? closedFailures[id] : actionEngine.failure(id) }

    // MARK: Fields and calls

    private func fieldAndPreset(_ target: String) -> (ServerUIFormFlow.Field, Int?)? {
        if let field = field(identity: target) { return (field, nil) }
        let parts = target.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let index = Int(parts[1]), let field = field(identity: parts[0]) else { return nil }
        return (field, index)
    }

    private func field(identity: String) -> ServerUIFormFlow.Field? {
        flow.steps[stepIndex].groups.flatMap(\.fields).first { $0.identity == identity }
    }

    private func calculateVisibleFields() -> [String] {
        flow.steps[stepIndex].groups.flatMap { group -> [String] in
            guard condition(group.visibleWhen) else { return [] }
            return group.fields.compactMap { field in
                guard condition(field.visibleWhen) else { return nil }
                return field.identity
            }
        }
    }

    private func maskIdempotency(_ call: ServerUIFormFlowCallSnapshot) -> ServerUIFormFlowCallSnapshot {
        guard case let .object(object) = call.data else { return call }
        let values = object.mapValues { value -> JSONValue in
            guard case let .string(string) = value,
                  let number = uuidNumbers[string] else { return value }
            return .string("<uuid:\(number)>")
        }
        return ServerUIFormFlowCallSnapshot(id: call.id, service: call.service, target: call.target, data: .object(values))
    }
}

// MARK: - Snapshot readers

struct FlowReading: ServerUIFormFlowReading, Sendable {
    let draft: [String: JSONValue]
    let touchedKeys: Set<String>
    let results: [String: JSONValue]
    let states: [String: ServerUIFormFlow.Operation.State]
    let step: Int
    let stepId: String?
    let stepCount: Int
    let input: JSONValue?

    init(draft: [String: JSONValue], touched: Set<String>, results: [String: JSONValue],
         states: [String: ServerUIFormFlow.Operation.State], step: Int, stepId: String?, stepCount: Int,
         input: JSONValue?) {
        self.draft = draft
        touchedKeys = touched
        self.results = results
        self.states = states
        self.step = step
        self.stepId = stepId
        self.stepCount = stepCount
        self.input = input
    }

    func draft(_ key: String) -> ServerUIReadResult { self.draft[key].map { .value($0) } ?? .unavailable }

    func result(operation: String, path: [String]) -> ServerUIReadResult {
        guard states[operation] == .succeeded, var value = results[operation] else { return .unavailable }
        for segment in path {
            guard case let .object(object) = value, let next = object[segment] else { return .unavailable }
            value = next
        }
        return .value(value)
    }

    func touched(_ key: String) -> Bool { touchedKeys.contains(key) }
    func state(_ operation: String) -> ServerUIFormFlow.Operation.State? { states[operation] }
}

struct EngineReading: ServerUIReading {
    let base: any ServerUIReading
    let flow: FlowReading
    var rowItem: JSONValue? = nil
    var rowIndex: Int? = nil

    func read(sourceId: String, path: [String]) -> ServerUIReadResult { base.read(sourceId: sourceId, path: path) }
    func read(sourceId: String, path: [String], key: String?) -> ServerUIReadResult { base.read(sourceId: sourceId, path: path, key: key) }
    func readStateText(sourceId: String, path: [String]) -> ServerUIReadResult { base.readStateText(sourceId: sourceId, path: path) }
    func readRaw(sourceId: String) -> ServerUIReadResult { base.readRaw(sourceId: sourceId) }
    func readChanged(sourceId: String) -> ServerUIReadResult { base.readChanged(sourceId: sourceId) }
    func readRecords(providerId: String) -> (state: String, records: [JSONValue]) { base.readRecords(providerId: providerId) }
    func viewerPersonState() -> ServerUIReadResult { base.viewerPersonState() }
    var viewer: ServerUIViewer? { base.viewer }
    var controlValue: JSONValue? { base.controlValue }
    var controlValues: [String: JSONValue] { base.controlValues }
    var clock: ServerUIClock? { base.clock }
    var secondClock: ServerUIClock? { base.secondClock }
    var item: JSONValue? { rowItem ?? base.item }
    var index: Int? { rowIndex ?? base.index }
    func parameter(_ name: String) -> JSONValue? { base.parameter(name) }
    var formFlow: (any ServerUIFormFlowReading)? { flow }
    var isFlow: Bool { true }
    var locale: Locale? { base.locale }
    func drawsSymbol(_ name: String) -> Bool { base.drawsSymbol(name) }
    func spend() { base.spend() }
}
