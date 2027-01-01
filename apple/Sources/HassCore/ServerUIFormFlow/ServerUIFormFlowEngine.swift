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
    public private(set) var states: [String: ServerUIFormFlow.Operation.State] = [:]
    /// The current status message, if any.
    public private(set) var status: ServerUIFormFlowStatus?
    /// The current blocking error text, if any.
    public private(set) var error: String?
    /// Whether submission completed successfully.
    public private(set) var done = false
    /// Whether this engine has been closed.
    public private(set) var closed = false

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
    @ObservationIgnored private var generations: [String: Int] = [:]
    @ObservationIgnored private var results: [String: JSONValue] = [:]
    @ObservationIgnored private var lastSuccess: [String: ServerUIFormFlowOperationInput] = [:]
    @ObservationIgnored private var failureMessages: [String: String] = [:]
    @ObservationIgnored private var inFlight: [String: InFlight] = [:]
    @ObservationIgnored private var idempotency: [String: (fingerprint: String, value: String)] = [:]
    @ObservationIgnored private var uuidNumbers: [String: Int] = [:]
    @ObservationIgnored private var pendingCalls: [ServerUIFormFlowCallSnapshot] = []
    @ObservationIgnored private var abandonWaiters: [String: (generation: Int, abandon: () -> Void)] = [:]
    @ObservationIgnored private var history: [Int] = []
    @ObservationIgnored private var visitedSteps: Set<Int> = [0]
    @ObservationIgnored private var activeJobs: [OperationJob] = []
    @ObservationIgnored private var queuedJobs: [OperationJob] = []
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var openStarted = false
    @ObservationIgnored private var openWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private let fingerprintInput: Fingerprinter
    @ObservationIgnored private let countBytes: ByteCounter
    private var stepIndex = 0
    @ObservationIgnored private var lastDetectedAt = Date.distantPast
    @ObservationIgnored private var captureBytes: Data?

    private static let logger = Logger(subsystem: "com.sfenton.home", category: "form-flow")

    typealias Fingerprinter = @MainActor (JSONValue?, JSONValue) async -> String
    typealias ByteCounter = @MainActor (JSONValue) async -> Int

    private struct InFlight {
        let input: ServerUIFormFlowOperationInput
        let generation: Int
        let task: Task<Void, Never>
    }

    @MainActor
    private final class OperationJob {
        let id: String
        let generation: Int
        var work: (() async -> Void)?
        private var completed = false
        private var continuation: CheckedContinuation<Void, Never>?

        init(id: String, generation: Int) {
            self.id = id
            self.generation = generation
        }

        func wait() async {
            guard !completed else { return }
            await withCheckedContinuation { continuation in
                if completed {
                    continuation.resume()
                } else {
                    self.continuation = continuation
                }
            }
        }

        func complete() {
            guard !completed else { return }
            completed = true
            let continuation = self.continuation
            self.continuation = nil
            continuation?.resume()
        }
    }

    @MainActor
    private final class CallRace {
        var finished = false
        var callTask: Task<Void, Never>?
        var timeoutTask: Task<Void, Never>?
        let continuation: CheckedContinuation<CallResult, Never>
        let removeAbandonment: () -> Void

        init(continuation: CheckedContinuation<CallResult, Never>, removeAbandonment: @escaping () -> Void) {
            self.continuation = continuation
            self.removeAbandonment = removeAbandonment
        }

        func finish(_ result: CallResult) {
            guard !finished else { return }
            finished = true
            removeAbandonment()
            callTask?.cancel()
            timeoutTask?.cancel()
            continuation.resume(returning: result)
        }
    }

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

    private enum CallFailure: Error {
        case transport(any Error)
        case timeout
        case abandoned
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
        draftDefinitions = Dictionary(uniqueKeysWithValues: flow.draft.map { ($0.key, $0) })
        operationDefinitions = Dictionary(uniqueKeysWithValues: flow.operations.map { ($0.id, $0) })
        for operation in flow.operations {
            states[operation.id] = .idle
            generations[operation.id] = 0
        }
        for definition in flow.draft {
            guard let initial = definition.initial,
                  let value = initial.evaluate(reading(input: nil)).json else { continue }
            _ = assignDraft(definition.key, value: value, byUser: false)
        }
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
        captureBytes = nil
        await awaitOpen()
        let photo = flow.steps[stepIndex].groups.flatMap(\.fields).lazy.compactMap { field -> ServerUIFormFlow.Photo? in
            if case let .camera(.photo(photo)) = field.control { photo } else { nil }
        }.first
        guard !closed, let photo else { return }
        await runActions(photo.onCapture, byUser: true, input: .string(dataURL))
    }

    /// Supplies raw camera bytes; only legacy service operations encode them as a data URL.
    public func capture(_ data: Data) async {
        captureBytes = data
        await awaitOpen()
        let photo = flow.steps[stepIndex].groups.flatMap(\.fields).lazy.compactMap { field -> ServerUIFormFlow.Photo? in
            if case let .camera(.photo(photo)) = field.control { photo } else { nil }
        }.first
        guard !closed, let photo else { return }
        let legacy = photo.onCapture.contains { if case .run(let id) = $0 { operationDefinitions[id]?.http == nil } else { false } }
        let input = legacy ? "data:image/jpeg;base64," + data.base64EncodedString() : ""
        await runActions(photo.onCapture, byUser: true, input: .string(input))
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
        for operation in flow.operations where states[operation.id] == .running {
            abandon(operation.id)
            generations[operation.id, default: 0] += 1
            states[operation.id] = .idle
            inFlight[operation.id] = nil
            failureMessages[operation.id] = nil
        }
        closed = true
        pump()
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
        if flow.exit?.withChanges == .confirm, !touched.isEmpty { return .confirmDiscard }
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
                            opening: Bool = false) async {
        if opening { releaseOpen() }
        for action in actions {
            if closed { return }
            switch action {
            case let .set(key, value):
                setValue(.set(key: key, value: value), byUser: byUser)
            case .run(let id):
                let operation = operationDefinitions[id]
                await startOperation(id, input: input, waitForCompletion: operation?.mode == .blocking)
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
        abandon(id)
        generations[id, default: 0] += 1
        states[id] = .idle
        inFlight[id] = nil
        failureMessages[id] = nil
        pump()
    }

    private func abandon(_ id: String) {
        guard let waiter = abandonWaiters[id] else { return }
        abandonWaiters[id] = nil
        waiter.abandon()
    }

    // MARK: Draft and evaluation

    private func assignDraft(_ key: String, value: JSONValue, byUser: Bool) -> Bool {
        guard let definition = draftDefinitions[key], let coerced = coerce(value, for: definition) else { return false }
        draft[key] = coerced
        if byUser { touched.insert(key) }
        return true
    }

    private func clearDraft(_ key: String, byUser: Bool) {
        draft[key] = nil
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
            let today = ServerUIFormFlowDates.clockToday(now: host.now(), timeZone: host.timeZone)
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
        case .choice:
            guard case let .string(choice) = value,
                  definition.options?.contains(where: { $0.value == choice }) == true else { return nil }
            return value
        }
    }

    private func dateValue(for offset: ServerUIFormFlow.DateOffset, today: String? = nil) -> String {
        let today = today ?? ServerUIFormFlowDates.clockToday(now: host.now(), timeZone: host.timeZone)
        switch offset {
        case .days(let days): return ServerUIFormFlowDates.addDays(today, days)
        case .months(let months): return ServerUIFormFlowDates.addCalendarMonths(today, months)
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
        var operationStates = operationState()
        var operationResults = results
        if let current {
            operationStates[current.id] = .succeeded
            operationResults[current.id] = current.response
        }
        return EngineReading(
            base: reader,
            flow: FlowReading(draft: draftOverride ?? draft, touched: touched,
                              results: operationResults, states: operationStates,
                              step: stepIndex, stepId: flow.steps[stepIndex].id,
                              stepCount: flow.steps.count, input: input)
        )
    }

    // MARK: Operations and scheduler

    private func startOperation(_ id: String, input: JSONValue? = nil,
                                sameInput: Bool = false, clearStatus: Bool = true,
                                waitForCompletion: Bool = true) async {
        guard !closed, let operation = operationDefinitions[id] else { return }
        if operation.when.map({ condition($0) }) == false {
            abandon(id)
            generations[id, default: 0] += 1
            states[id] = .skipped
            inFlight[id] = nil
            failureMessages[id] = nil
            pump()
            return
        }
        if clearStatus {
            status = nil
            error = nil
        }
        failureMessages[id] = nil

        let evaluated: ServerUIFormFlowOperationInput
        do {
            evaluated = try ServerUIFormFlowData.operationInput(for: operation, reading: reading(input: input))
        } catch {
            let generation = (generations[id] ?? 0) + 1
            generations[id] = generation
            states[id] = .running
            fail(operation, generation: generation, cause: error)
            return
        }

        let reusesInput = sameInput || operation.reuse
        if reusesInput, let existing = inFlight[id], inputsMatch(evaluated, existing.input) {
            if waitForCompletion { await existing.task.value }
            return
        }
        if reusesInput, let lastSuccess = lastSuccess[id], inputsMatch(evaluated, lastSuccess) {
            states[id] = .succeeded
            return
        }

        abandon(id)
        let generation = (generations[id] ?? 0) + 1
        generations[id] = generation
        states[id] = .running
        let job = OperationJob(id: id, generation: generation)
        queuedJobs.append(job)
        pump()
        let task: Task<Void, Never> = Task { @MainActor [weak self] in
            guard let self else { job.complete(); return }
            let fingerprint = await self.fingerprintInput(evaluated.target, evaluated.data)
            guard !self.closed, generation == self.generations[id], self.states[id] == .running else {
                self.drop(job)
                return
            }
            let prepared = ServerUIFormFlowOperationInput(
                target: evaluated.target, data: evaluated.data, fingerprint: fingerprint
            )
            let callInput = self.withIdempotency(operation: operation, target: evaluated.target,
                                                 data: evaluated.data, fingerprint: fingerprint)
            let requestBytes = await self.countBytes(callInput.data)
            guard !self.closed, generation == self.generations[id], self.states[id] == .running else {
                self.drop(job)
                return
            }
            guard requestBytes <= ServerUIFormFlowData.maximumRequestBytes else {
                self.drop(job)
                self.fail(operation, generation: generation,
                          cause: ServerUIFormFlowData.EvaluationError.requestPayloadTooLarge)
                return
            }
            job.work = { [weak self] in
                await self?.run(operation, id: id, generation: generation, callInput: callInput,
                                input: prepared, captureInput: input)
            }
            self.pump()
            await job.wait()
        }
        inFlight[id] = InFlight(input: evaluated, generation: generation, task: task)
        if waitForCompletion {
            await task.value
            if inFlight[id]?.generation == generation { inFlight[id] = nil }
        } else {
            Task { @MainActor [weak self] in
                await task.value
                if self?.inFlight[id]?.generation == generation { self?.inFlight[id] = nil }
            }
        }
    }

    private func inputsMatch(_ lhs: ServerUIFormFlowOperationInput,
                              _ rhs: ServerUIFormFlowOperationInput) -> Bool {
        lhs.target == rhs.target && lhs.data == rhs.data
    }

    private func run(_ operation: ServerUIFormFlow.Operation, id: String, generation: Int,
                     callInput: (target: JSONValue?, data: JSONValue), input: ServerUIFormFlowOperationInput,
                     captureInput: JSONValue?) async {
        guard !closed, generation == generations[id], states[id] == .running else { return }
        pendingCalls.append(ServerUIFormFlowCallSnapshot(id: id, service: operation.service,
                                                         target: callInput.target, data: callInput.data))
        let request = ServerUIFormFlowCallRequest(id: id, service: operation.service, target: callInput.target,
                                                  data: callInput.data, timeout: .seconds(operation.timeoutSeconds),
                                                  response: operation.kind == .response, http: operation.http, uploadData: operation.http?.upload == true ? captureBytes : nil,
                                                  body: operation.http?.body.flatMap { evaluate($0, input: captureInput) })
        let response: JSONValue
        switch await call(request, generation: generation) {
        case .success(let value): response = value
        case .failure(let failure):
            fail(operation, generation: generation, cause: failure)
            return
        case .abandoned:
            return
        }
        guard !closed, generation == generations[id], states[id] == .running else { return }
        guard await countBytes(response) <= ServerUIFormFlowData.maximumResponseBytes else {
            guard !closed, generation == generations[id], states[id] == .running else { return }
            fail(operation, generation: generation,
                 cause: ServerUIFormFlowData.EvaluationError.responsePayloadTooLarge)
            return
        }
        guard !closed, generation == generations[id], states[id] == .running else { return }
        let current = (id: id, response: response)
        if let failWhen = operation.failWhen, condition(failWhen, current: current) {
            fail(operation, generation: generation, response: response)
            return
        }
        results[id] = response
        states[id] = .succeeded
        lastSuccess[id] = input
        for assignment in operation.assign {
            guard generation == generations[id] else { return }
            if let when = assignment.when, !condition(when, current: current) { continue }
            if assignment.policy == .untouched, touched.contains(assignment.key) { continue }
            if let value = evaluate(assignment.value, input: captureInput, current: current) {
                _ = assignDraft(assignment.key, value: value, byUser: false)
            }
        }
        if let matched = operation.status.first(where: { condition($0.when, current: current) }) {
            status = ServerUIFormFlowStatus(text: text(matched.text, current: current), severity: matched.severity)
        }
        for next in operation.then {
            await startOperation(next, input: captureInput, sameInput: false, clearStatus: false,
                                 waitForCompletion: false)
        }
    }

    private enum CallResult {
        case success(JSONValue)
        case failure(CallFailure)
        case abandoned
    }

    private func call(_ request: ServerUIFormFlowCallRequest, generation: Int) async -> CallResult {
        await withCheckedContinuation { continuation in
            let race = CallRace(continuation: continuation) { [weak self] in
                if self?.abandonWaiters[request.id]?.generation == generation {
                    self?.abandonWaiters[request.id] = nil
                }
            }
            abandonWaiters[request.id] = (generation, { race.finish(.abandoned) })
            race.callTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do { race.finish(.success(try await self.host.call(request))) }
                catch is CancellationError {}
                catch let error as ServerUIFormFlowHostError where error == .timeout { race.finish(.failure(.timeout)) }
                catch { race.finish(.failure(.transport(error))) }
            }
            race.timeoutTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await self.host.sleep(request.timeout)
                    race.finish(.failure(.timeout))
                } catch {}
            }
        }
    }

    private func withIdempotency(operation: ServerUIFormFlow.Operation,
                                 target: JSONValue?, data: JSONValue,
                                 fingerprint: String) -> (target: JSONValue?, data: JSONValue) {
        guard let key = operation.idempotencyKey else { return (target, data) }
        let prior = idempotency[operation.id]
        let value = prior?.fingerprint == fingerprint ? prior?.value : host.uuid()
        guard let value else { return (target, data) }
        idempotency[operation.id] = (fingerprint, value)
        guard case let .object(object) = data else { return (target, data) }
        var values = object
        values[key] = .string(value)
        return (target, .object(values))
    }

    private func fail(_ operation: ServerUIFormFlow.Operation, generation: Int,
                      response: JSONValue? = nil, cause: (any Error)? = nil) {
        guard generation == generations[operation.id] else { return }
        states[operation.id] = .failed
        let message = text(operation.failureText, current: response.map { (operation.id, $0) })
        failureMessages[operation.id] = message
        if !message.isEmpty {
            error = message
            status = ServerUIFormFlowStatus(text: message, severity: .error)
        }
        if let cause {
            Self.logger.error("Form flow operation \(operation.id, privacy: .private) generation \(generation, privacy: .public) failed: \(String(describing: cause), privacy: .private)")
        }
    }

    private func drop(_ job: OperationJob) {
        queuedJobs.removeAll { $0 === job }
        job.complete()
        pump()
    }

    private func pump() {
        while activeJobs.count < 4, let head = queuedJobs.first {
            if closed || head.generation != generations[head.id] || states[head.id] != .running {
                queuedJobs.removeFirst()
                head.complete()
                continue
            }
            guard let work = head.work else { break }
            queuedJobs.removeFirst()
            activeJobs.append(head)
            Task { @MainActor [weak self] in
                await work()
                self?.finish(head)
            }
        }
    }

    private func finish(_ job: OperationJob) {
        activeJobs.removeAll { $0 === job }
        job.complete()
        pump()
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
            let message = "\(field.label) is required."
            error = message
            status = ServerUIFormFlowStatus(text: message, severity: .error)
            return
        }
        for id in flow.submit.ensure { await startOperation(id, sameInput: true) }
        if let blocked = blockedOperation() {
            let message = failureMessages[blocked.id] ?? text(blocked.failureText)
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

    private func submitReady() -> Bool { !blockingBusy() && blockedOperation() == nil }

    private func operationState() -> [String: ServerUIFormFlow.Operation.State] {
        Dictionary(uniqueKeysWithValues: flow.operations.map { ($0.id, states[$0.id] ?? .idle) })
    }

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
                  idempotency.values.contains(where: { $0.value == string }) else { return value }
            let number = uuidNumbers[string] ?? uuidNumbers.count + 1
            uuidNumbers[string] = number
            return .string("<uuid:\(number)>")
        }
        return ServerUIFormFlowCallSnapshot(id: call.id, service: call.service, target: call.target, data: .object(values))
    }
}

// MARK: - Snapshot readers

private struct FlowReading: ServerUIFormFlowReading, Sendable {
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

private struct EngineReading: ServerUIReading {
    let base: any ServerUIReading
    let flow: FlowReading

    func read(sourceId: String, path: [String]) -> ServerUIReadResult { base.read(sourceId: sourceId, path: path) }
    func readStateText(sourceId: String, path: [String]) -> ServerUIReadResult { base.readStateText(sourceId: sourceId, path: path) }
    func readRaw(sourceId: String) -> ServerUIReadResult { base.readRaw(sourceId: sourceId) }
    func readChanged(sourceId: String) -> ServerUIReadResult { base.readChanged(sourceId: sourceId) }
    func viewerPersonState() -> ServerUIReadResult { base.viewerPersonState() }
    var viewer: ServerUIViewer? { base.viewer }
    var controlValue: JSONValue? { base.controlValue }
    var controlValues: [String: JSONValue] { base.controlValues }
    var clock: ServerUIClock? { base.clock }
    var secondClock: ServerUIClock? { base.secondClock }
    var item: JSONValue? { base.item }
    var index: Int? { base.index }
    func parameter(_ name: String) -> JSONValue? { base.parameter(name) }
    var formFlow: (any ServerUIFormFlowReading)? { flow }
    var isFlow: Bool { true }
    var locale: Locale? { base.locale }
    func drawsSymbol(_ name: String) -> Bool { base.drawsSymbol(name) }
    func spend() { base.spend() }
}
