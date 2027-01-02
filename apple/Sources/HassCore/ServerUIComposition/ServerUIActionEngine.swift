import Foundation
import Observation

public enum ServerUIActionState: String, Equatable, Sendable { case idle, running, succeeded, failed, skipped, cancelled, ignored, superseded }

public enum ServerUIActionFailure: String, Error, Sendable { case notSent = "not-sent", timeout, transport, rejected, response }

public struct ServerUINormalizedCall: Sendable {
    public let id: String
    public let domain: String
    public let service: String
    public var target: JSONValue?
    public var data: JSONValue = .object([:])
    public var http: ServerUIHttpRequest?
    public var upload: ServerUIUploadPayload?
    public var response = false
    public var timeoutMs: Int?
    public var retrySafe = false
    public var retry: (attempts: Int, delayMs: Int)?
    public var idempotencyKey: String?
    public var optimistic: [JSONValue] = []
    public var failureText: String?
    public var accept: (@MainActor (JSONValue) -> Bool)?
    public var failureMessage: (@MainActor (JSONValue?) -> String)?
    public var started: (@MainActor (ServerUINormalizedCall) -> Void)?
    public var succeeded: (@MainActor (JSONValue) -> Void)?
    public var failed: (@MainActor (JSONValue?) -> Void)?
    public var fingerprintInput: (@MainActor (JSONValue?, JSONValue) async -> String)?
    public var countBytes: (@MainActor (JSONValue) async -> Int)?
    public var fingerprint: String?
    public var policy: ServerUIActionEngine.DuplicatePolicy = .ignore
    public init(id: String, domain: String, service: String) { self.id = id; self.domain = domain; self.service = service }
}

public struct ServerUIActionOutcome: Equatable, Sendable {
    public let state: ServerUIActionState
    public var result: JSONValue?
    public var message: String?
    public init(_ state: ServerUIActionState, result: JSONValue? = nil, message: String? = nil) { self.state = state; self.result = result; self.message = message }
}

/// Transport and scene operations supplied by the owning UIKit scene, not by a view controller.
@MainActor
public struct ServerUIActionHost {
    public var call: @MainActor (ServerUINormalizedCall) async throws -> JSONValue
    public var player: @MainActor (String, String, ObjectIdentifier?) async -> ServerUIActionState = { _, _, _ in .ignored }
    public var http: @MainActor (ServerUINormalizedCall) async throws -> JSONValue = { _ in throw ServerUIActionFailure.transport }
    public var sleep: @MainActor (Int) async -> Void = { try? await Task.sleep(for: .milliseconds($0)) }
    public var later: @MainActor (Int, @escaping @MainActor () -> Void) -> any ScheduledWork = { ms, work in
        TaskRevertScheduler().schedule(after: .milliseconds(ms), work)
    }
    public var uuid: @MainActor () -> String = { UUID().uuidString.lowercased() }
    public var revision: @MainActor () -> Int = { 0 }
    public var environment: @MainActor () -> (any ServerUIReading)? = { nil }
    public var liveEnvironment: @MainActor () -> (any ServerUIReading)? = { nil }
    public var localValue: @MainActor (String) -> JSONValue? = { _ in nil }
    public var setLocal: @MainActor (String, JSONValue) -> Bool = { _, _ in false }
    public var target: @MainActor (String) -> String? = { _ in nil }
    public var pipelineKey: @MainActor (String) -> String = { $0 }
    public var confirm: @MainActor (JSONValue, String) async -> Bool = { _, _ in false }
    public var choose: @MainActor (JSONValue, String) async -> String? = { _, _ in nil }
    public var navigate: @MainActor (JSONValue) -> Void = { _ in }
    public var refresh: @MainActor (JSONValue) async throws -> Void = { _ in }
    public var failure: @MainActor (String) -> Void = { _ in }
    public var notify: @MainActor () -> Void = {}
    public init(call: @escaping @MainActor (ServerUINormalizedCall) async throws -> JSONValue) { self.call = call }
}

@MainActor @Observable
public final class ServerUIActionEngine {
    public struct Origin: @unchecked Sendable {
        public let pipelineKey: @MainActor (String) -> String
        public let refresh: @MainActor (JSONValue) async throws -> Void
        public init(pipelineKey: @escaping @MainActor (String) -> String, refresh: @escaping @MainActor (JSONValue) async throws -> Void) { self.pipelineKey = pipelineKey; self.refresh = refresh }
    }
    @TaskLocal public static var origin: Origin?
    public enum DuplicatePolicy: Sendable { case ignore, latest, reuse, replace }
    private struct Attempt { let generation: Int; let fingerprint: String; let ticket: Int?; let task: Task<ServerUIActionOutcome, Never> }
    private struct Race { let continuation: CheckedContinuation<ServerUIActionOutcome, Never>; let generation: Int }
    @ObservationIgnored private var host: ServerUIActionHost
    @ObservationIgnored public let store: GenericOptimisticStore
    @ObservationIgnored private var generations: [String: Int] = [:]
    @ObservationIgnored private var inFlight: [String: Attempt] = [:]
    @ObservationIgnored private var activeSequences = Set<String>()
    @ObservationIgnored private var awaitingPrompt = Set<String>()
    @ObservationIgnored private var sequenceTokens: [String: UUID] = [:]
    @ObservationIgnored private var successes: [String: String] = [:]
    @ObservationIgnored private var idempotency: [String: (String, String)] = [:]
    @ObservationIgnored private var releaseTimers: [String: any ScheduledWork] = [:]
    @ObservationIgnored private var active = 0
    @ObservationIgnored private var reservations: [Int] = []
    @ObservationIgnored private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private var nextTicket = 0
    @ObservationIgnored private var cancelledTickets = Set<Int>()
    @ObservationIgnored private var acquiredTickets = Set<Int>()
    @ObservationIgnored private var dispatchBusy = false
    @ObservationIgnored private var dispatches: [Int] = []
    @ObservationIgnored private var dispatchWaiters: [Int: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private var dispatchNext: Int?
    private var states: [String: ServerUIActionState] = [:]
    private var failures: [String: String] = [:]

    public init(host: ServerUIActionHost, store: GenericOptimisticStore = GenericOptimisticStore()) {
        self.host = host; self.store = store
        if store.localValue == nil { store.localValue = { host.localValue($0) } }
        if store.setLocal == nil { store.setLocal = { _ = host.setLocal($0, $1) } }
        if store.rows == nil { store.rows = { _ in [] } }
    }
    func replaceHost(_ host: ServerUIActionHost) { self.host = host }
    public func state(_ key: String) -> ServerUIActionState { states[key] ?? .idle }
    public func failure(_ key: String) -> String? { failures[key] }
    public func isSending(_ key: String) -> Bool { inFlight[key] != nil && !activeSequences.contains(key) && !awaitingPrompt.contains(key) }
    public func isSending(node: String) -> Bool {
        if isSending(node) || isSending(node + "#") { return true }
        return inFlight.keys.contains { $0.hasPrefix(node + "/") && isSending($0) }
    }
    public func nextGeneration(_ key: String) -> Int { (generations[key] ?? 0) + 1 }
    public func isPending(_ site: String, stateOnly: Bool = false) -> Bool { store.isPending(site, stateOnly: stateOnly) }
    public func prepare(_ call: ServerUINormalizedCall, controlKey: String, visualSite: String, generation: Int, environment: (any ServerUIReading)? = nil) {
        generations[controlKey] = generation
        states[controlKey] = .running
        for entry in call.optimistic { commit(entry, owner: .init(visualSite, controlKey, generation), environment: environment) }
    }
    public func idempotent(_ id: String, key: String, data: JSONValue, fingerprint: String) -> JSONValue {
        guard case .object(var values) = data else { return data }
        let old = idempotency[id]
        let value = old?.0 == fingerprint ? old!.1 : host.uuid()
        idempotency[id] = (fingerprint, value); values[key] = .string(value)
        return .object(values)
    }
    public func idempotencyValue(_ id: String) -> String? { idempotency[id]?.1 }
    public func isFailed(_ site: String) -> Bool { store.isFailed(site) }
    public func clear() {
        for timer in releaseTimers.values { timer.cancel() }; releaseTimers.removeAll()
        for item in inFlight.values { item.task.cancel() }; inFlight.removeAll()
        activeSequences.removeAll(); awaitingPrompt.removeAll(); sequenceTokens.removeAll()
        cancelledTickets.formUnion(reservations)
        for waiter in waiters.values { waiter.resume() }; waiters.removeAll(); reservations.removeAll(); active = 0
        acquiredTickets.removeAll(); cancelledTickets.removeAll()
        for waiter in dispatchWaiters.values { waiter.resume() }; dispatchWaiters.removeAll(); dispatches.removeAll(); dispatchBusy = false
        dispatchNext = nil
        generations.removeAll(); successes.removeAll(); idempotency.removeAll(); states.removeAll(); failures.removeAll(); host.notify()
    }
    public func reserve() -> Int { nextTicket += 1; reservations.append(nextTicket); if dispatchNext == nil { dispatchNext = nextTicket }; return nextTicket }
    public func releaseReservation(_ ticket: Int) {
        if reservations.contains(ticket) { cancelledTickets.insert(ticket) }
        reservations.removeAll { $0 == ticket }
        waiters.removeValue(forKey: ticket)?.resume()
        dispatches.removeAll { $0 == ticket }; dispatchWaiters.removeValue(forKey: ticket)?.resume()
        if dispatchNext == ticket { dispatchNext = reservations.min() }
        wake()
        startDispatch()
    }
    public func cancel(_ key: String) {
        generations[key, default: 0] += 1; releaseTimers[key]?.cancel(); releaseTimers[key] = nil
        activeSequences.remove(key); awaitingPrompt.remove(key); sequenceTokens.removeValue(forKey: key)
        for child in activeSequences.filter({ $0.hasPrefix(key + "/") }) { activeSequences.remove(child); awaitingPrompt.remove(child); sequenceTokens.removeValue(forKey: child) }
        let attempt = inFlight.removeValue(forKey: key)
        if let ticket = attempt?.ticket { releaseReservation(ticket); releaseTicket(ticket) }
        attempt?.task.cancel(); states[key] = .idle; failures[key] = nil; host.notify()
    }
    public func skip(_ key: String) { cancel(key); states[key] = .skipped; host.notify() }
    public func rejectUnresolved(_ key: String, message: String) {
        cancel(key); states[key] = .failed; failures[key] = message; host.notify()
    }
    public func call(_ call: ServerUINormalizedCall, controlKey: String? = nil, visualSite: String? = nil,
                     policy: DuplicatePolicy? = nil, queue: Bool = false, generation supplied: Int? = nil, queueTicket: Int? = nil,
                     environment: (any ServerUIReading)? = nil) async -> ServerUIActionOutcome {
        let key = controlKey ?? call.id, site = visualSite ?? key, policy = policy ?? call.policy
        let fingerprint = call.fingerprint ?? Self.fingerprint(target: call.target, data: call.data, body: call.http?.body, upload: call.upload)
        if let current = inFlight[key] {
            if policy == .ignore { return .init(.ignored) }
            if policy == .reuse && current.fingerprint == fingerprint && generations[key] == current.generation && states[key] == .running { return await current.task.value }
        }
        if policy == .reuse, successes[key] == fingerprint { states[key] = .succeeded; failures[key] = nil; host.notify(); return .init(.succeeded) }
        if let supplied, let current = generations[key], supplied < current { return .init(.superseded) }
        let generation = supplied ?? (generations[key] ?? 0) + 1
        generations[key] = generation; states[key] = .running; failures[key] = nil
        let owner = ServerUIOptimisticOwner(site, key, generation)
        store.clearFailure(site)
        if let current = inFlight[key] {
            store.supersede(owner); store.reject(.init(site, key, current.generation))
            if let ticket = current.ticket { releaseReservation(ticket); releaseTicket(ticket) }
        }
        let ticket = queue ? (queueTicket ?? reserve()) : nil
        let task = Task { @MainActor in await self.perform(call, key: key, owner: owner, fingerprint: fingerprint, queued: queue, ticket: ticket, environment: environment) }
        inFlight[key] = Attempt(generation: generation, fingerprint: fingerprint, ticket: ticket, task: task)
        host.notify()
        // The attempt is unstructured so callers can share it; cancelling its initiating caller must still release it.
        return await withTaskCancellationHandler {
            if Task.isCancelled, inFlight[key]?.generation == generation { cancel(key) }
            return await task.value
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.inFlight[key]?.generation == generation else { return }
                self.cancel(key)
            }
        }
    }

    private func perform(_ call: ServerUINormalizedCall, key: String, owner: ServerUIOptimisticOwner, fingerprint: String, queued: Bool, ticket: Int?, environment: (any ServerUIReading)?) async -> ServerUIActionOutcome {
        func settle(_ state: ServerUIActionState, _ result: JSONValue? = nil, _ message: String? = nil) -> ServerUIActionOutcome {
            if inFlight[key]?.generation == owner.generation { inFlight[key] = nil; releaseTimers[key]?.cancel(); releaseTimers[key] = nil }
            guard generations[key] == owner.generation else { store.reject(owner); return .init(.superseded) }
            if state == .succeeded { successes[key] = fingerprint; idempotency[key] = nil; store.accepted(owner); if let result { call.succeeded?(result) } }
            else {
                store.reject(owner); let failure = call.failureMessage?(result) ?? message ?? call.failureText ?? ""
                failures[key] = failure; call.failed?(result)
            }
            states[key] = state; host.notify(); return .init(state, result: result, message: message)
        }
        var actualFingerprint = call.fingerprint ?? fingerprint
        if call.fingerprint == nil, let fingerprintInput = call.fingerprintInput { actualFingerprint = await fingerprintInput(call.target, call.data) }
        guard generations[key] == owner.generation else { if let ticket { releaseReservation(ticket) }; return settle(.superseded) }
        guard let data = prepared(call, key: key, fingerprint: actualFingerprint) else { if let ticket { releaseReservation(ticket) }; return settle(.failed, nil, "Request is too large.") }
        if let count = call.countBytes {
            let size = await count(data)
            if size > 2097152 { if let ticket { releaseReservation(ticket) }; return settle(.failed, nil, "Request is too large.") }
        }
        guard generations[key] == owner.generation else { if let ticket { releaseReservation(ticket) }; return settle(.superseded) }
        var sent = call; sent.data = data
        call.started?(sent)
        for entry in call.optimistic { commit(entry, owner: owner, environment: environment) }
        if call.timeoutMs == nil {
            let ms = max(15000, call.optimistic.compactMap(Self.revertMs).max() ?? 0)
            releaseTimers[key] = host.later(ms) { [weak self] in
                if self?.inFlight[key]?.generation == owner.generation {
                    self?.inFlight[key] = nil
                    self?.host.notify()
                }
            }
        }
        let retry = call.retry ?? (call.retrySafe ? (1, 500) : nil)
        let attempts = retry?.attempts ?? 0
        for attempt in 0...attempts {
            if generations[key] != owner.generation { return settle(.failed) }
            let currentTicket = queued ? (attempt == 0 ? ticket : reserve()) : nil
            if let currentTicket, !(await acquire(ticket: currentTicket)) { return settle(.failed) }
            if generations[key] != owner.generation { if let currentTicket { releaseTicket(currentTicket) }; return settle(.failed) }
            let result: JSONValue
            do { result = try await send(sent, dispatch: queued ? (attempt == 0 ? ticket : nil) : nil) }
            catch {
                if let currentTicket { releaseTicket(currentTicket) }
                let kind = (error as? ServerUIActionFailure) ?? .transport
                if let retry, attempt < attempts && (kind == .notSent || call.retrySafe && (kind == .timeout || kind == .transport)) {
                    await host.sleep(retry.delayMs * (attempt + 1)); continue
                }
                return settle(.failed, nil, call.failureText)
            }
            if let currentTicket { releaseTicket(currentTicket) }
            if generations[key] != owner.generation { return settle(.failed) }
            let size: Int
            if let count = call.countBytes { size = await count(result) }
            else { size = ServerUICompositionJSON.canonical(result).utf8.count }
            guard generations[key] == owner.generation else { return settle(.superseded) }
            guard size <= 262144 else { return settle(.failed, nil, call.failureText) }
            if call.accept?(result) == false { return settle(.failed, result, call.failureText) }
            return settle(.succeeded, result)
        }
        return settle(.failed)
    }
    private func acquire(ticket: Int? = nil) async -> Bool {
        let ticket = ticket ?? reserve()
        if reservations.first == ticket, active < 4 { reservations.removeFirst(); acquiredTickets.insert(ticket); active += 1; scheduleWake(); return true }
        await withCheckedContinuation { waiters[ticket] = $0; wake() }
        if cancelledTickets.remove(ticket) != nil { return false }
        scheduleWake()
        return true
    }
    private func scheduleWake() {
        Task { @MainActor [weak self] in await Task.yield(); self?.wake() }
    }
    private func wake() {
        if active < 4, let head = reservations.first, let waiter = waiters.removeValue(forKey: head) {
            reservations.removeFirst(); acquiredTickets.insert(head); active += 1; waiter.resume()
        }
    }
    private func release() { active = max(0, active - 1); wake() }
    private func releaseTicket(_ ticket: Int) { if acquiredTickets.remove(ticket) != nil { release() } }
    private static func fingerprint(target: JSONValue?, data: JSONValue, body: JSONValue? = nil, upload: ServerUIUploadPayload? = nil) -> String {
        var value = ["data": data]
        if let target { value["target"] = target }
        if let body { value["body"] = body }
        if let upload { value["upload"] = .object(["identity": .string(upload.identity), "contentType": .string(upload.contentType), "filename": .string(upload.filename)]) }
        return ServerUICompositionJSON.canonical(.object(value))
    }
    private func dispatch(_ ticket: Int?) async {
        guard let ticket else { return }
        dispatches.append(ticket)
        if !dispatchBusy, dispatchNext == ticket { dispatches.removeAll { $0 == ticket }; dispatchBusy = true; dispatchNext = ticket + 1; return }
        await withCheckedContinuation { dispatchWaiters[ticket] = $0; startDispatch() }
    }
    private func startDispatch() {
        guard !dispatchBusy, let head = dispatchNext, let waiter = dispatchWaiters.removeValue(forKey: head) else { return }
        dispatches.removeAll { $0 == head }; dispatchBusy = true; dispatchNext = head + 1; waiter.resume()
    }
    private func releaseDispatch(_ ticket: Int?) {
        guard ticket != nil else { return }
        dispatchBusy = false; startDispatch()
    }
    private func send(_ call: ServerUINormalizedCall, dispatch ticket: Int? = nil) async throws -> JSONValue {
        let send: @MainActor () async throws -> JSONValue = { call.http == nil ? try await self.host.call(call) : try await self.host.http(call) }
        guard let ms = call.timeoutMs else { return try await send() }
        let cancellation = ActionCancellation<JSONValue>()
        // A checked continuation does not observe cancellation itself; release both the transport and timeout when the attempt ends.
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let race = ActionRace(continuation)
                race.work = Task { @MainActor in
                    await self.dispatch(ticket)
                    self.releaseDispatch(ticket)
                    do { race.finish(.success(try await send())) } catch { race.finish(.failure(error)) }
                }
                let timer = Task { @MainActor in await self.host.sleep(ms); race.finish(.failure(ServerUIActionFailure.timeout)) }
                race.timer = { timer.cancel() }
                cancellation.install(race)
            }
        } onCancel: { Task { @MainActor in cancellation.cancel() } }
    }

    @MainActor private final class ActionCancellation<Value: Sendable> {
        private var race: ActionRace<Value>?
        private var cancelled = false
        func install(_ race: ActionRace<Value>) {
            self.race = race
            if cancelled || Task.isCancelled { cancel() }
        }
        func cancel() {
            cancelled = true
            race?.finish(.failure(CancellationError()))
        }
    }

    @MainActor private final class ActionRace<Value: Sendable> {
        let continuation: CheckedContinuation<Value, any Error>
        var work: Task<Void, Never>?
        var timer: (() -> Void)?
        var done = false
        init(_ continuation: CheckedContinuation<Value, any Error>) { self.continuation = continuation }
        func finish(_ result: Result<Value, any Error>) { guard !done else { return }; done = true; work?.cancel(); timer?(); continuation.resume(with: result) }
    }

    private func refresh(_ target: JSONValue, timeout: Int) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let race = ActionRace<Void>(continuation)
            race.work = Task { @MainActor in
                do { if let origin = Self.origin { try await origin.refresh(target) } else { try await self.host.refresh(target) }; race.finish(.success(())) } catch { race.finish(.failure(error)) }
            }
            let timer = host.later(timeout) { race.finish(.failure(ServerUIActionFailure.timeout)) }
            race.timer = { timer.cancel() }
        }
    }
    private func prepared(_ call: ServerUINormalizedCall, key: String, fingerprint: String) -> JSONValue? {
        guard ServerUICompositionJSON.canonical(call.data).utf8.count <= 2097152 else { return nil }
        guard let dataKey = call.idempotencyKey, case .object(var values) = call.data else { return call.data }
        if case .string = values[dataKey] { return call.data }
        let old = idempotency[key]
        let value = old?.0 == fingerprint ? old!.1 : host.uuid()
        idempotency[key] = (fingerprint, value); values[dataKey] = .string(value)
        let data = JSONValue.object(values)
        return ServerUICompositionJSON.canonical(data).utf8.count <= 2097152 ? data : nil
    }
    nonisolated public static func revertMs(_ entry: JSONValue) -> Int? {
        if let value = entry["revertMs"]?.number { return Int(value) }
        if let value = entry["revertAfterSeconds"]?.number { return Int(value * 1000) }
        return nil
    }
    private func commit(_ entry: JSONValue, owner: ServerUIOptimisticOwner, environment: (any ServerUIReading)? = nil) {
        if let source = entry["sourceId"]?.string, let entity = host.target(source), let value = entry["value"]?.string {
            let live = host.liveEnvironment().map { $0.read(sourceId: source, path: ["state"]).json } ?? nil
            store.commit(.init(target: .entity(entity, ["state"]), owner: owner, value: .string(value), failsOnTimeout: entry["failsOnTimeout"]?.bool ?? false, revertMs: Self.revertMs(entry), holdMs: 1000), live: live)
            return
        }
        guard let type = entry["target"]?["type"]?.string else { return }
        switch type {
        case "ha-entity":
            guard let source = entry["target"]?["sourceId"]?.string, let entity = host.target(source), let path = entry["target"]?["path"]?.array?.compactMap(\.string), let value = entry["value"].flatMap({ evaluated($0, environment: environment) }) else { return }
            let live = host.liveEnvironment().map { $0.read(sourceId: source, path: path).json } ?? nil
            store.commit(.init(target: .entity(entity, path), owner: owner, value: value, clearOn: entry["clearOn"]?.string == "confirmation" ? .confirmation : .liveChange, failsOnTimeout: entry["failsOnTimeout"]?.bool ?? false, revertMs: Self.revertMs(entry), holdMs: entry["holdMs"]?.number.map(Int.init)), live: live)
        case "local-state":
            guard let id = entry["target"]?["stateId"]?.string, let value = entry["value"].flatMap({ evaluated($0, environment: environment) }) else { return }
            store.commit(.init(target: .local(id), owner: owner, value: value), live: host.localValue(id))
        case "pipeline-item":
            guard let source = entry["target"]?["sourceId"]?.string, let field = entry["target"]?["key"]?["field"]?.string, let key = entry["target"]?["key"]?["value"].flatMap({ evaluated($0, environment: environment) }), let op = entry["op"]?.string else { return }
            let value: JSONValue
            if op == "patch" { var fields: [String: JSONValue] = [:]; for (name, operand) in entry["fields"]?.object ?? [:] { if let val = evaluated(operand, environment: environment) { fields[name] = val } }; value = .object(fields) }
            else if op == "insert", let val = entry["item"].flatMap({ evaluated($0, environment: environment) }) { value = val }
            else if op == "remove" { value = .null } else { return }
            let scoped = Self.origin?.pipelineKey(source) ?? host.pipelineKey(source)
            store.commit(.init(target: .pipeline(scoped, field, key), owner: owner, value: value, op: op, at: entry["at"]?.string, clearOn: entry["clearOn"]?.string == "confirmation" ? .confirmation : .liveChange, failsOnTimeout: entry["failsOnTimeout"]?.bool ?? false, revertMs: Self.revertMs(entry)), live: nil)
        default: break
        }
    }
    private func evaluated(_ raw: JSONValue, environment: (any ServerUIReading)? = nil, live: Bool = false) -> JSONValue? {
        if let type = raw["type"]?.string, ["string", "number", "boolean"].contains(type) { return raw["value"] }
        var parser = ServerUIExpressionParser(formFlow: true, formFlowStructureOnly: true, evaluationOnly: true)
        guard let operand = parser.operand(raw, at: "") else { return nil }
        let reader = environment ?? (live ? host.liveEnvironment() : host.environment()) ?? ActionReading(base: nil, results: { [:] }, states: { [:] })
        return operand.evaluate(reader).json
    }
    private func predicate(_ raw: JSONValue?, environment: (any ServerUIReading)?) -> Bool {
        guard let raw else { return true }
        var parser = ServerUIExpressionParser(formFlow: true, formFlowStructureOnly: true, evaluationOnly: true)
        guard let predicate = parser.predicate(raw, at: "") else { return false }
        let reader = environment ?? host.environment() ?? ActionReading(base: nil, results: { [:] }, states: { [:] })
        return predicate.evaluate(reader) == .yes
    }
    public func http(_ action: ServerUIHttpAction, reader: some ServerUIReading, controlKey: String, visualSite: String? = nil) async -> ServerUIActionOutcome {
        var call = ServerUINormalizedCall(id: controlKey, domain: "", service: "")
        call.http = .init(requestId: action.reference.requestId, params: action.reference.params.compactMapValues { $0.evaluate(reader).json },
                          body: action.body?.evaluate(reader).json)
        call.data = .object(call.http?.params ?? [:])
        call.fingerprint = Self.httpFingerprint(call.http!)
        return await self.call(call, controlKey: controlKey, visualSite: visualSite, policy: .ignore)
    }
    private static func httpFingerprint(_ request: ServerUIHttpRequest) -> String {
        var values: [String: JSONValue] = ["requestId": .string(request.requestId), "params": .object(request.params)]
        if let body = request.body { values["body"] = body }
        return ServerUICompositionJSON.canonical(.object(values))
    }
    public func sequence(_ sequence: ServerUIActionSequence, controlKey: String, visualSite: String? = nil,
                         toast: (@MainActor (String, String, Int, @escaping @MainActor () async -> Void) -> Void)? = nil,
                         confirm: (@MainActor (JSONValue, String) async -> Bool)? = nil,
                         choose: (@MainActor (JSONValue, String) async -> String?)? = nil,
                         results priorResults: [String: JSONValue] = [:],
                         states priorStates: [String: ServerUIFormFlow.Operation.State] = [:],
                         reader: (any ServerUIReading)? = nil,
                         surfaceOwner: ObjectIdentifier? = nil) async -> ServerUIActionOutcome {
        let site = visualSite ?? controlKey
        if activeSequences.contains(controlKey) || isSending(controlKey) { return .init(.ignored) }
        let token = UUID(); sequenceTokens[controlKey] = token; activeSequences.insert(controlKey)
        func ownsSequence() -> Bool { sequenceTokens[controlKey] == token }
        let generation = (generations[controlKey] ?? 0) + 1
        generations[controlKey] = generation; states[controlKey] = .running
        let revision = host.revision()
        var results = priorResults, operationStates = priorStates
        let owner = ServerUIOptimisticOwner(site, controlKey, generation)
        var owners = [owner]
        var shown = false
        let reading = ActionReading(base: reader ?? host.environment(), results: { results }, states: { operationStates })
        func resolvable(_ raw: JSONValue) -> Bool {
            if case .array(let values) = raw { return values.allSatisfy(resolvable) }
            guard case .object(let values) = raw else { return true }
            if values["type"] == .string("read"), let from = values["from"], from["type"] == .string("result") {
                if evaluated(raw, environment: reading) == nil { return false }
            }
            return values.values.allSatisfy(resolvable)
        }
        func prompt(_ step: JSONValue, message: String) async -> ServerUIActionState? {
            if let viewer = reading.viewer?.userId, step["exemptUserIds"]?.array?.contains(.string(viewer)) == true { return nil }
            guard ownsSequence() else { return .cancelled }
            awaitingPrompt.insert(controlKey); host.notify()
            let confirmed = await (confirm ?? host.confirm)(step, message)
            if ownsSequence() { awaitingPrompt.remove(controlKey); host.notify() } else { return .cancelled }
            if !confirmed { return .cancelled }
            return host.revision() == revision ? nil : .superseded
        }
        func run(_ steps: [JSONValue], depth: Int) async -> ServerUIActionOutcome {
            for (index, step) in steps.enumerated() {
                guard ownsSequence() else { return .init(.cancelled) }
                let type = step["type"]?.string ?? "", id = step["id"]?.string ?? "\(depth):\(index)"
                if type == "call-service" || type == "http-request" {
                    let child = "\(controlKey)/\(id)"
                    owners.append(.init(site, child, nextGeneration(child)))
                }
                if !predicate(step["when"], environment: reading) { operationStates[id] = .skipped; continue }
                switch type {
                case "http-request":
                    guard let requestId = step["requestId"]?.string, let rawParams = step["params"]?.object else { return failure(step) }
                    if let confirmation = step["confirmation"] {
                        var parser = ServerUIExpressionParser(formFlow: true, formFlowStructureOnly: true, evaluationOnly: true)
                        let when = confirmation["when"].flatMap { parser.predicate($0, at: "") }
                        if ServerUIControlRules.asksFirst(when, in: reading) {
                            let message = confirmation["message"]?.string ?? ""
                            var promptStep = confirmation.object ?? [:]
                            promptStep["type"] = .string("confirm"); promptStep["id"] = .string(id)
                            if let value = confirmation["message"] { promptStep["message"] = .object(["type": .string("literal"), "value": value]) }
                            if let state = await prompt(.object(promptStep), message: message) {
                                if state == .cancelled { operationStates[id] = .skipped }
                                return .init(state)
                            }
                        }
                    }
                    var params: [String: JSONValue] = [:]
                    for (key, raw) in rawParams {
                        guard let value = evaluated(raw, environment: reading) else { return failure(step) }
                        params[key] = value
                    }
                    let body = step["body"].flatMap { evaluated($0, environment: reading) }
                    var call = ServerUINormalizedCall(id: id, domain: "", service: "")
                    call.http = .init(requestId: requestId, params: params, body: body)
                    call.data = .object(params)
                    call.fingerprint = Self.httpFingerprint(call.http!)
                    call.timeoutMs = Int(step["timeoutSeconds"]?.number ?? 10) * 1000
                    call.failureText = step["failureText"].flatMap { evaluated($0, environment: reading)?.string }
                    operationStates[id] = .running
                    let outcome = await self.call(call, controlKey: "\(controlKey)/\(id)", visualSite: site, policy: .replace, environment: reading)
                    if let result = outcome.result { results[id] = result }
                    if outcome.state == .failed, let branch = step["onError"]?["steps"]?.array {
                        operationStates[id] = .failed
                        let next = await run(branch, depth: depth + 1)
                        if next.state != .succeeded { return next }
                        if step["onError"]?["then"]?.string == "halt" { return failure(step) }
                        continue
                    }
                    if outcome.state != .succeeded { return failure(step) }
                    operationStates[id] = .succeeded
                    for target in step["refresh"]?.array ?? [] where target.string != nil {
                        try? await refresh(.object(["sourceId": target]), timeout: 10000)
                    }
                    if let branch = step["onSuccess"]?.array { let next = await run(branch, depth: depth + 1); if next.state != .succeeded { return next } }
                case "player":
                    if let source = step["sourceId"]?.string, let command = step["command"]?.string { let result = await host.player(source, command, surfaceOwner); if result == .failed || result == .cancelled { return .init(result) } }
                case "call-service":
                    operationStates[id] = .running
                    guard let domain = step["domain"]?.string, let service = step["service"]?.string else { return failure(step) }
                    if let confirmation = step["confirmation"], confirmation["type"] == .string("additional") {
                        var parser = ServerUIExpressionParser(formFlow: true, formFlowStructureOnly: true, evaluationOnly: true)
                        let when = confirmation["when"].flatMap { parser.predicate($0, at: "") }
                        if ServerUIControlRules.asksFirst(when, in: reading) {
                            var promptStep = confirmation.object ?? [:]
                            promptStep["type"] = .string("confirm"); promptStep["id"] = .string(id)
                            let message = confirmation["message"]?.string ?? ""
                            if let value = confirmation["message"] { promptStep["message"] = .object(["type": .string("literal"), "value": value]) }
                            if let state = await prompt(.object(promptStep), message: message) {
                                if state == .cancelled { operationStates[id] = .skipped }
                                return .init(state)
                            }
                        }
                    }
                    var call = ServerUINormalizedCall(id: id, domain: domain, service: service)
                    if let data = step["data"] { guard let value = evaluated(data, environment: reading) else { return failure(step) }; call.data = value }
                    if let target = step["target"]?.object {
                        var values: [String: JSONValue] = [:]
                        for (key, operand) in target { guard let value = evaluated(operand, environment: reading) else { return failure(step) }; values[key] = value }
                        call.target = .object(values)
                    }
                    call.response = step["returnResponse"] == .bool(true); call.timeoutMs = Int(step["timeoutSeconds"]?.number ?? (call.response ? 15 : 10)) * 1000
                    call.retrySafe = step["retrySafe"] == .bool(true); call.idempotencyKey = step["idempotencyKey"]?.string
                    if let attempts = step["retry"]?["attempts"]?.number { call.retry = (Int(attempts), Int(step["retry"]?["delayMs"]?.number ?? 0)) }
                    call.optimistic = step["optimistic"]?.array ?? []
                    call.failureText = step["failureText"].flatMap { evaluated($0, environment: reading)?.string }
                    if call.response, step["failWhen"] != nil || step["okWhen"] != nil {
                        call.accept = { response in
                            results[id] = response
                            if let condition = step["failWhen"], self.predicate(condition, environment: reading) { return false }
                            if let condition = step["okWhen"], !self.predicate(condition, environment: reading) { return false }
                            return true
                        }
                    }
                    let outcome = await self.call(call, controlKey: "\(controlKey)/\(id)", visualSite: site, policy: .replace, environment: reading)
                    if let result = outcome.result { results[id] = result }
                    if outcome.state == .failed, let branch = step["onError"]?["steps"]?.array {
                        operationStates[id] = .failed
                        let next = await run(branch, depth: depth + 1)
                        if next.state != .succeeded { return next }
                        if step["onError"]?["then"]?.string == "halt" { return failure(step) }
                        continue
                    }
                    if outcome.state != .succeeded { return failure(step) }
                    operationStates[id] = .succeeded
                    if let assignments = step["assign"]?.array { for assignment in assignments where self.predicate(assignment["when"], environment: reading) {
                        if let state = assignment["stateId"]?.string, let value = assignment["value"].flatMap({ self.evaluated($0, environment: reading) }) { _ = host.setLocal(state, value) }
                    } }
                    if let branch = step["onSuccess"]?.array { let next = await run(branch, depth: depth + 1); if next.state != .succeeded { return next } }
                case "set-local":
                    guard let id = step["stateId"]?.string, let value = step["value"].flatMap({ self.evaluated($0, environment: reading) }) else { return failure(step) }
                    let before = host.localValue(id); if !host.setLocal(id, value) { return failure(step) }
                    if sequence.undo != nil, let before, before.string != nil || before.number != nil || before.bool != nil || before.array != nil { store.snapshot(owner, state: id, before: before, after: value) }
                    operationStates[id] = .succeeded
                case "show":
                    for entry in step["optimistic"]?.array ?? [] where entry["target"]?["type"]?.string != "ha-entity" { commit(entry, owner: owner, environment: reading) }
                    shown = true
                    operationStates[id] = .succeeded
                case "capture":
                    var fields: [String: JSONValue] = [:]
                    for (key, value) in step["value"]?["fields"]?.object ?? [:] { fields[key] = evaluated(value, live: true) ?? .null }
                    results[id] = .object(fields); operationStates[id] = .succeeded
                case "refresh":
                    guard let target = step["target"] else { return failure(step) }
                    let timeout = Int(step["timeoutSeconds"]?.number ?? 10) * 1000
                    do { try await refresh(target, timeout: timeout) } catch { if step["required"] == .bool(true) { return failure(step) } }
                    operationStates[id] = .succeeded
                case "navigate": if let action = step["action"] { host.navigate(action) }; operationStates[id] = .succeeded
                case "confirm", "choose-sheet":
                    let message = step["message"].flatMap { self.evaluated($0, environment: reading)?.string } ?? ""
                    if type == "confirm" {
                        if let state = await prompt(step, message: message) { return .init(state) }
                    } else {
                        guard ownsSequence() else { return .init(.cancelled) }
                        awaitingPrompt.insert(controlKey); host.notify()
                        let answer = await (choose ?? host.choose)(step, message)
                        if ownsSequence() { awaitingPrompt.remove(controlKey); host.notify() } else { return .init(.cancelled) }
                        guard let answer else { return .init(.cancelled) }
                        results[id] = .object(["value": .string(answer)])
                        if let option = step["options"]?.array?.first(where: { $0["id"]?.string == answer }), let branch = option["steps"]?.array { let next = await run(branch, depth: depth + 1); if next.state != .succeeded { return next } }
                    }
                    if host.revision() != revision { return .init(.superseded) }
                    operationStates[id] = .succeeded
                default: return failure(step)
                }
            }
            return .init(.succeeded)
        }
        func failure(_ step: JSONValue) -> ServerUIActionOutcome {
            .init(.failed, message: step["failureText"].flatMap { evaluated($0, environment: reading)?.string } ?? sequence.failureText?.evaluate(reading).json?.string ?? "Couldn't complete the action.")
        }
        let marker = Task { @MainActor in ServerUIActionOutcome(.running) }
        inFlight[controlKey] = Attempt(generation: generation, fingerprint: "", ticket: nil, task: marker)
        let outcome = await run(sequence.steps, depth: 0)
        guard ownsSequence() else { return .init(.cancelled) }
        if inFlight[controlKey]?.generation == generation { inFlight[controlKey] = nil }
        activeSequences.remove(controlKey); awaitingPrompt.remove(controlKey); sequenceTokens.removeValue(forKey: controlKey)
        states[controlKey] = outcome.state; host.notify()
        if outcome.state == .succeeded, shown { store.accepted(owner) }
        if outcome.state == .failed { store.releaseGroup(owners); store.reject(owner) }
        if outcome.state == .cancelled { store.releaseGroup(owners); store.drop(owner) }
        if outcome.state == .failed { host.failure(outcome.message ?? "Couldn't complete the action.") }
        if outcome.state == .succeeded, let undo = sequence.undo, resolvable(undo), let message = undo["message"].flatMap({ evaluated($0, environment: reading)?.string }), !message.isEmpty, message.count <= 80 {
            let label = undo["label"]?.string ?? "Undo", duration = Int(undo["durationMs"]?.number ?? 5000)
            if undo["action"] != nil { store.retain(owners) }
            toast?(message, label, duration) { @MainActor in
                if undo["rollback"] == .bool(true) { self.store.rollback(owner) }
                else if let steps = undo["action"]?["steps"]?.array {
                    self.store.beginUndo(owners)
                    let value = ServerUIActionSequence(evaluating: .object(["type": .string("sequence"), "steps": .array(steps)]))
                    let result = await self.sequence(value, controlKey: "\(controlKey)#undo", visualSite: site, results: results, states: operationStates)
                    self.store.endUndo(owners, succeeded: result.state == .succeeded)
                    if result.state == .failed || result.state == .cancelled { self.host.failure("Couldn't undo.") }
                }
            }
            _ = host.later(duration + 30000) { [weak self] in self?.store.releaseGroup(owners) }
        } else if outcome.state == .succeeded {
            store.releaseGroup(owners)
        }
        return outcome
    }
}

private extension JSONValue {
    var object: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }
}

struct ActionReading: ServerUIReading, @unchecked Sendable {
    let base: (any ServerUIReading)?
    let results: () -> [String: JSONValue]
    let states: () -> [String: ServerUIFormFlow.Operation.State]
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { base?.read(sourceId: sourceId, path: path) ?? .unavailable }
    func read(sourceId: String, path: [String], key: String?) -> ServerUIReadResult { base?.read(sourceId: sourceId, path: path, key: key) ?? .unavailable }
    var viewer: ServerUIViewer? { base?.viewer }
    func viewerPersonState() -> ServerUIReadResult { base?.viewerPersonState() ?? .unavailable }
    var controlValue: JSONValue? { base?.controlValue }
    var controlValues: [String: JSONValue] { base?.controlValues ?? [:] }
    var item: JSONValue? { base?.item }
    var index: Int? { base?.index }
    var formFlow: (any ServerUIFormFlowReading)? { self }
}

extension ActionReading: ServerUIFormFlowReading {
    func draft(_ key: String) -> ServerUIReadResult { .unavailable }
    func result(operation: String, path: [String]) -> ServerUIReadResult {
        guard var value = results()[operation] else { return .unavailable }
        for key in path { guard let next = value[key] else { return .unavailable }; value = next }
        return .value(value)
    }
    func touched(_ key: String) -> Bool { false }
    func state(_ operation: String) -> ServerUIFormFlow.Operation.State? { states()[operation] }
    var step: Int { 0 }
    var stepId: String? { nil }
    var stepCount: Int { 0 }
    var input: JSONValue? { nil }
}
