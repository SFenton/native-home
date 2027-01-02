import Foundation
import Observation

// MARK: - What a session needs from the app

/// What a ``ServerUIFlowSession`` reads and calls. The app builds one over its connection and entity store; a test builds one by hand.
@MainActor
public struct ServerUIFlowHost {
    public var http: (any ServerUIHttpPerforming)?
    /// The live feed, for a `ha-subscription` request.
    public var feed: (any ServerUIFlowFeed)?
    /// Calls a service with `return_response` and gives its response. `timeout` is the flow's own `timeoutSeconds`; the session ends the wait
    /// at that time whether or not the call has answered, so a call may use it to release what it holds.
    public var call: (_ domain: String, _ service: String, _ target: [String: JSONValue], _ data: [String: JSONValue], _ timeout: Duration) async throws -> JSONValue
    /// What the app holds about an entity. Read inside an observation, so a change to the entity runs the flow again.
    public var held: (_ entityId: String) -> ServerUIFlowSources.HeldEntity?
    /// The value of a declared source's field (a parameter's `read`), as the app's operand evaluator reads it.
    public var read: (_ sourceId: String, _ path: [String]) -> JSONValue?
    public var localState: (String) -> JSONValue?
    public var presentArg: (String) -> JSONValue?
    /// Whether the app has received its first entity states. Until it has, a flow over held entities waits instead of drawing them unavailable.
    public var statesReady: () -> Bool
    /// The viewer and the locale. Read inside an observation.
    public var environment: () -> (viewer: ServerUIViewer?, locale: Locale?)
    /// The app's ticking clock. Read only by a flow that reads `clock`, inside an observation of its own, so a minute that passes runs the flow
    /// again on the answer it already has. Reading it is what keeps the app's tick alive.
    public var clock: () -> ServerUIClock?
    public var registry: () -> HassRegistryStore?
    public var entityIds: () -> [String]
    public var membershipRevision: () -> Int
    public var homeZone: () -> HassRegistryStore.HomeZone
    public var serviceResponse: (String, String) async throws -> String
    public var foreground: () -> Bool
    public var debounceSleep: @MainActor (Duration) async throws -> Void
    /// Waits for `duration`; the session's timeout for a service call. A test passes one it finishes by hand.
    public var sleep: @MainActor (Duration) async throws -> Void

    /// Creates a host.
    public init(feed: (any ServerUIFlowFeed)? = nil, http: (any ServerUIHttpPerforming)? = nil,
                call: @escaping (String, String, [String: JSONValue], [String: JSONValue], Duration) async throws -> JSONValue = { _, _, _, _, _ in .null },
                held: @escaping (String) -> ServerUIFlowSources.HeldEntity? = { _ in nil },
                read: @escaping (String, [String]) -> JSONValue? = { _, _ in nil },
                localState: @escaping (String) -> JSONValue? = { _ in nil },
                presentArg: @escaping (String) -> JSONValue? = { _ in nil },
                statesReady: @escaping () -> Bool = { true },
                environment: @escaping () -> (viewer: ServerUIViewer?, locale: Locale?) = { (nil, nil) },
                clock: @escaping () -> ServerUIClock? = { nil },
                registry: @escaping () -> HassRegistryStore? = { nil },
                entityIds: @escaping () -> [String] = { [] },
                membershipRevision: @escaping () -> Int = { 0 },
                homeZone: @escaping () -> HassRegistryStore.HomeZone = { .pending },
                serviceResponse: @escaping (String, String) async throws -> String = { _, _ in "unknown" },
                foreground: @escaping () -> Bool = { true },
                debounceSleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.feed = feed
        self.http = http
        self.call = call
        self.held = held
        self.read = read
        self.localState = localState
        self.presentArg = presentArg
        self.statesReady = statesReady
        self.environment = environment
        self.clock = clock
        self.registry = registry
        self.entityIds = entityIds
        self.membershipRevision = membershipRevision
        self.homeZone = homeZone
        self.serviceResponse = serviceResponse
        self.foreground = foreground
        self.debounceSleep = debounceSleep
        self.sleep = sleep
    }
}

// MARK: - Running off the main thread

/// Evaluates flows away from the main thread. One run at a time; the evaluator is pure and total, so the session decides which run is current.
public actor ServerUIFlowRunner {
    /// Creates a runner.
    public init() {}

    /// Runs `flow` on `response`.
    public func run(_ flow: ServerUIFlow, response: JSONValue, context: ServerUIFlowContext) -> ServerUIFlowRun {
        ServerUIFlowEvaluator.run(flow, response: response, context: context)
    }
}

extension ServerUIOperand {
    var localStateReads: Set<String> {
        switch self {
        case .localState(let id, _): [id]
        case .text(_, let of, let args), .calendar(_, let of, let args, _): of.localStateReads.union(args.values.reduce(into: Set<String>()) { $0.formUnion($1.localStateReads) })
        case .collection(_, let args, let condition, _, let lists): args.values.reduce(into: condition?.localStateReads ?? []) { $0.formUnion($1.localStateReads) }.union((lists ?? []).reduce(into: Set<String>()) { $0.formUnion($1.localStateReads) })
        case .choose(let cases, let otherwise): cases.reduce(otherwise.localStateReads) { $0.union($1.when.localStateReads).union($1.then.localStateReads) }
        case .format(_, let args, _), .object(let args): args.values.reduce(into: Set<String>()) { $0.formUnion($1.localStateReads) }
        case .map(let of, let cases, let otherwise): cases.reduce(of.localStateReads.union(otherwise.localStateReads)) { $0.union($1.then.localStateReads) }
        case .math(_, let args), .list(let args): args.reduce(into: Set<String>()) { $0.formUnion($1.localStateReads) }
        case .date(let from, let to), .progress(let from, let to), .secondsBetween(let from, let to): from.localStateReads.union(to.localStateReads)
        case .count(let entries): entries.reduce(into: Set<String>()) { $0.formUnion($1.test.localStateReads) }
        case .listIncludes(_, _, let value): value.localStateReads
        case .literal, .read, .keyedRead, .control, .controlStopper, .viewer, .item, .index, .section, .param, .clock, .rawState, .lastChanged, .listCount, .draft, .result, .input, .step, .presentArg: []
        }
    }
    var presentArgReads: Set<String> {
        switch self {
        case .presentArg(let name, _): [name]
        case .text(_, let of, let args), .calendar(_, let of, let args, _): of.presentArgReads.union(args.values.reduce(into: Set<String>()) { $0.formUnion($1.presentArgReads) })
        case .collection(_, let args, let condition, _, let lists): args.values.reduce(into: condition?.presentArgReads ?? []) { $0.formUnion($1.presentArgReads) }.union((lists ?? []).reduce(into: Set<String>()) { $0.formUnion($1.presentArgReads) })
        case .choose(let cases, let otherwise): cases.reduce(otherwise.presentArgReads) { $0.union($1.when.presentArgReads).union($1.then.presentArgReads) }
        case .format(_, let args, _), .object(let args): args.values.reduce(into: Set<String>()) { $0.formUnion($1.presentArgReads) }
        case .map(let of, let cases, let otherwise): cases.reduce(of.presentArgReads.union(otherwise.presentArgReads)) { $0.union($1.then.presentArgReads) }
        case .math(_, let args), .list(let args): args.reduce(into: Set<String>()) { $0.formUnion($1.presentArgReads) }
        case .date(let from, let to), .progress(let from, let to), .secondsBetween(let from, let to): from.presentArgReads.union(to.presentArgReads)
        case .count(let entries): entries.reduce(into: Set<String>()) { $0.formUnion($1.test.presentArgReads) }
        case .listIncludes(_, _, let value): value.presentArgReads
        case .literal, .read, .keyedRead, .control, .controlStopper, .viewer, .item, .index, .section, .param, .clock, .rawState, .lastChanged, .listCount, .draft, .result, .input, .step, .localState: []
        }
    }
    /// The `(source, path)` reads a flow parameter makes. A flow reads only through a parameter (the typing refuses any other), so only
    /// `read` and the operands that hold one are walked.
    var flowReads: [ServerUIFlowSession.ReadKey] {
        switch self {
        case .text(_, let of, let args), .calendar(_, let of, let args, _): of.flowReads + args.values.flatMap(\.flowReads)
        case .collection(_, let args, let condition, _, let lists): args.values.flatMap(\.flowReads) + (condition?.flowReads ?? []) + (lists ?? []).flatMap(\.flowReads)
        case .presentArg, .localState: []
        case .read(let id, let path, _): [.init(sourceId: id, path: path)]
        case .keyedRead(let id, let path, _, _): [.init(sourceId: id, path: path)]
        case .format(_, let args, _): args.values.flatMap(\.flowReads)
        case .map(let of, let cases, let otherwise): of.flowReads + cases.flatMap(\.then.flowReads) + otherwise.flowReads
        case .math(_, let args), .list(let args): args.flatMap(\.flowReads)
        case .object(let fields): fields.values.flatMap(\.flowReads)
        case .date(let from, let to), .progress(let from, let to), .secondsBetween(let from, let to): from.flowReads + to.flowReads
        case .choose(let cases, let otherwise): cases.flatMap { $0.when.flowReads + $0.then.flowReads } + otherwise.flowReads
        case .count(let entries): entries.flatMap { $0.test.flowReads }
        case .listIncludes(_, _, let value): value.flowReads
        case .literal, .control, .controlStopper, .viewer, .item, .index, .section, .param, .clock, .rawState, .lastChanged,
             .listCount, .draft, .result, .input, .step: []
        }
    }
}

// MARK: - The session

/// Runs one Data Flow: the rows of a collection, the records a `repeat` draws (`sh.repeat@1`), or the one record or value a `read` names.
///
/// A session asks for its data (a service's response, an entity's attribute, the held entities, or a pushed subscription), evaluates the
/// flow on the runner, and publishes one result to its ``ServerUIRowCollection`` per change. Everything it reads goes through the app's
/// stores inside an observation, so an entity's change runs the flow once more and nothing else does. A failure or a run over budget
/// leaves the last good rows showing (phase `stale`, or `failed` when there never were any); the feed's own resubscribe after a
/// reconnect brings the next push, which is then shown without the list blanking.
@MainActor
public final class ServerUIFlowSession {
    /// A declared source's field a parameter reads.
    struct ReadKey: Hashable, Sendable {
        let sourceId: String
        let path: [String]
    }

    /// The flow this session runs.
    public let flow: ServerUIFlow
    /// The collection it fills.
    public let collection: ServerUIRowCollection
    /// How many runs have been published, for tests.
    public private(set) var publications = 0

    private let host: ServerUIFlowHost
    private let runner = ServerUIFlowRunner()
    private var generation = 0
    private var hasGoodRows = false
    private var lastPush: JSONValue?
    private var cancelFeed: (@Sendable () -> Void)?
    private var feedTask: Task<Void, Never>?
    private var feedEnd: (() -> Void)?
    private var runTask: Task<Void, Never>?
    private var started = false
    /// The last answer of a service call, so a minute that passes runs the flow again without calling the service again.
    private var lastServiceResponse: JSONValue?
    /// Counts the observations taken: only the latest one's change runs the flow. A clock run publishes (``generation``) without taking a new
    /// observation, so it must not end the entity watch.
    private var observation = 0
    /// Set when the last fresh fetch or push failed; a run on data that is not newer (a clock tick) keeps the list `stale` until a fresh answer.
    private var degraded = false
    private var lastContext: ServerUIFlowContext?
    private var inFlight = false
    private var clockWatch = 0
    private var intervalTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var paging = ServerUIFlowPaging()
    private var lastSuccess: ContinuousClock.Instant?
    private var foreground = true
    private var pendingCursor: JSONValue?
    private var feedIdentity: String?
    private var pagingIdentity: String?
    private var subjectIdentity: String?
    private var questionIdentity: String?
    private var replacing = false

    /// Creates a session. Nothing runs until ``start()``.
    public init(flow: ServerUIFlow, collection: ServerUIRowCollection, host: ServerUIFlowHost) {
        self.flow = flow
        self.collection = collection
        self.host = host
        if flow.paging != nil { collection.maximumRecords = flow.paging?.maximumItems ?? 200 }
        collection.refresher = { [weak self] in await self?.refresh() }
    }

    deinit {
        cancelFeed?()
        feedTask?.cancel()
        runTask?.cancel()
        intervalTask?.cancel()
        debounceTask?.cancel()
    }

    // MARK: Lifecycle

    /// Begins: subscribes for a feed, or runs the flow once (`refresh.on` has `open`, and a flow without one runs on open).
    public func start() {
        guard !started else { return }
        started = true
        if let subscription = flow.subscription {
            if flow.dynamicEntities["entityId"] == nil { openFeed(subscription) }
            else { evaluate() }
        } else {
            evaluate()
        }

        watchClock()
        watchInterval()
    }

    private func openFeed(_ subscription: ServerUIFlow.Subscription) {
        guard let feed = host.feed else { fail(); return }
        cancelFeed?()
        feedEnd?()
        feedTask?.cancel()
        let (stream, continuation) = AsyncStream<Result<JSONValue, Error>>.makeStream()
        feedEnd = { continuation.finish() }
        let identity = subscription.entityId
        feedIdentity = identity
        cancelFeed = feed.subscribe(subscription) { continuation.yield($0) }
        feedTask = Task { @MainActor [weak self] in
            for await result in stream {
                guard let self, self.feedIdentity == identity else { return }
                switch result {
                case .success(let push): self.lastPush = push; self.evaluate()
                case .failure: self.fail()
                }
            }
        }
    }

    /// Ends the session: no run publishes after this.
    public func stop() {
        started = false
        generation += 1
        cancelFeed?()
        cancelFeed = nil
        clockWatch += 1
        feedEnd?()
        feedEnd = nil
        feedTask?.cancel()
        runTask?.cancel()
        intervalTask?.cancel()
        debounceTask?.cancel()
    }

    /// Pull to refresh: runs the flow again, and ends when its result is published. A feed has nothing to pull; it already follows.
    public func refresh() async {
        guard started, flow.refreshesManually || flow.refresh == nil else { return }
        if flow.paging != nil { beginReplacement(clearing: false) }
        evaluate()
        await runTask?.value
    }

    private func beginReplacement(clearing: Bool) {
        if clearing { paging = .init(); pendingCursor = nil }
        replacing = true
        collection.beginReplacement(clearing: clearing)
    }

    private func watchInterval() {
        guard let seconds = flow.intervalSeconds, flow.refresh?.on.contains(.interval) == true else { return }
        intervalTask?.cancel()
        intervalTask = Task { @MainActor [weak self] in
            guard let self, case .serviceResponse(let domain, let service, _, _, _, _) = self.flow.request,
                  (try? await self.host.serviceResponse(domain, service)) == "reads" else { return }
            while !Task.isCancelled, self.started {
                let remaining: Duration
                if let last = self.lastSuccess {
                    let elapsed = last.duration(to: .now)
                    remaining = elapsed >= .seconds(seconds) ? .zero : .seconds(seconds) - elapsed
                } else { remaining = .seconds(seconds) }
                do { try await self.host.sleep(remaining) } catch { return }
                guard !Task.isCancelled, self.started, self.foreground, self.host.foreground(), self.paging.pages <= 1 else { return }
                if self.inFlight { continue }
                self.evaluate()
                await self.runTask?.value
            }
        }
    }

    public func setForeground(_ foreground: Bool) {
        self.foreground = foreground
        if foreground { watchInterval() } else { intervalTask?.cancel(); intervalTask = nil }
    }

    // MARK: Running

    /// The rows an `entities` or `entity-attribute` request, or a `none` request, hands the first step, or `nil` when the request needs a call.
    private func localResponse(_ context: ServerUIFlowContext) -> JSONValue? {
        switch flow.request {
        case .entities(let ids, let attributes):
            if let selector = flow.selector {
                guard let registry = host.registry() else { return nil }
                if registry.status == .unavailable { try? collection.apply(nil, phase: .unavailable); return nil }
                if registry.status == .loading { return nil }
                _ = registry.registryRevision
                _ = host.membershipRevision()
                let values = ServerUIFlowEvaluator.selector(selector, flow: flow, context: context)
                let selected = registry.select(domain: values.domain, areaId: values.area, labelId: values.label, includeHidden: selector.includeHidden,
                                               includeDisabled: selector.includeDisabled, limit: selector.limit, entityIds: host.entityIds()).ids
                for id in selected { _ = host.held(id) }
                return ServerUIFlowSources.entityRows(entityIds: selected, attributes: attributes, held: host.held)
            }
            let selected = flow.dynamicEntities.isEmpty ? ids : ids.enumerated().compactMap { index, value in
                if let operand = flow.dynamicEntities["entityIds/\(index)"] { return ServerUIFlowEvaluator.entityId(operand, flow: flow, context: context) }
                return value
            }
            for id in selected { _ = host.held(id) }
            return ServerUIFlowSources.entityRows(entityIds: selected, attributes: attributes, held: host.held)
        case .entityAttribute(let id, let path, _):
            let resolved = flow.dynamicEntities["entityId"].flatMap { ServerUIFlowEvaluator.entityId($0, flow: flow, context: context) } ?? id
            if resolved.range(of: "^[a-z][a-z0-9_]*\\.[a-z0-9_]+$", options: .regularExpression) == nil { return nil }
            guard let entity = host.held(resolved) else { return .null }
            return ServerUIOperand.value(at: path, in: .object(entity.attributes))
        case .none: return .null
        case .subscription: return lastPush
        case .serviceResponse, .httpRequest: return nil
        }
    }

    /// Everything the run reads on the main actor, as plain values. Called inside an observation.
    private func snapshot(clock: ServerUIClock?) -> (context: ServerUIFlowContext, response: JSONValue?, waiting: Bool) {
        let ready = host.statesReady()
        let environment = host.environment()
        var values: [ReadKey: JSONValue] = [:]
        var locals: [String: JSONValue] = [:], presents: [String: JSONValue] = [:]
        for name in flow.parameters.reduce(into: Set<String>()) { $0.formUnion($1.value.localStateReads) } { if let value = host.localState(name) { locals[name] = value } }
        for name in flow.parameters.reduce(into: Set<String>()) { $0.formUnion($1.value.presentArgReads) } { if let value = host.presentArg(name) { presents[name] = value } }
        for key in flow.parameters.flatMap(\.value.flowReads) where values[key] == nil {
            if let value = host.read(key.sourceId, key.path) { values[key] = value }
        }
        let held = values
        let context = ServerUIFlowContext(clock: clock, viewer: environment.viewer, locale: environment.locale, localState: locals, presentArgs: presents) { id, path in
            held[.init(sourceId: id, path: path)]
        }
        let waiting = !ready && flow.readsHeldEntities
        let response = waiting ? nil : localResponse(context)
        if case .serviceResponse = flow.request, flow.refresh?.on.contains(.entityChange) == true {
            for (index, id) in flow.watchedEntityIds.enumerated() {
                let resolved = flow.refreshEntityOperands.indices.contains(index) ? ServerUIFlowEvaluator.entityId(flow.refreshEntityOperands[index], flow: flow, context: context) : id
                if let resolved { _ = host.held(resolved) }
            }
        }
        if case .subscription(let subscription) = flow.request, let operand = flow.dynamicEntities["entityId"] {
            let resolved = ServerUIFlowEvaluator.entityId(operand, flow: flow, context: context)
            if let resolved, resolved.range(of: "^[a-z][a-z0-9_]*\\.[a-z0-9_]+$", options: .regularExpression) != nil,
               resolved.hasPrefix(ServerUIFlowSources.domain(subscription) + ".") {
                if feedIdentity != resolved {
                    cancelFeed?(); feedEnd?(); feedTask?.cancel(); lastPush = nil
                    try? collection.apply(records: [], phase: .loading)
                    let next: ServerUIFlow.Subscription
                    switch subscription {
                    case .todoItems: next = .todoItems(entityId: resolved)
                    case .weatherForecast(_, let type): next = .weatherForecast(entityId: resolved, forecastType: type)
                    }
                    openFeed(next)
                }
            } else if feedIdentity != nil || resolved == nil {
                cancelFeed?(); feedEnd?(); feedTask?.cancel(); feedIdentity = nil; lastPush = nil
                try? collection.apply(nil, phase: .unavailable)
            }
        }
        if case .httpRequest = flow.request, flow.refresh?.on.contains(.entityChange) == true {
            for id in flow.watchedEntityIds { _ = host.held(id) }
        }
        return (context, response, waiting)
    }

    /// Takes the snapshot under an observation that runs the flow again on the next change, then runs it.
    ///
    /// - Parameter clockOnly: The run was started by the clock, on data it already had.
    private func evaluate(clockOnly: Bool = false, page: Bool = false) {
        guard started else { return }
        // A feed's first push has not come: there is nothing to run on yet.
        if flow.subscription != nil, flow.dynamicEntities["entityId"] == nil, lastPush == nil { return }
        generation += 1
        observation += 1
        let mine = generation, watch = observation
        runTask?.cancel()
        // The clock is watched on its own (``watchClock()``): a tick must not call the service again.
        let clock = flow.readsClock ? effectiveClock() : nil
        let taken = withObservationTracking({ snapshot(clock: clock) }, onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.started, self.observation == watch else { return }
                self.generation += 1
                let local = self.flow.parameters.filter { !$0.value.localStateReads.isEmpty }
                let localNames = local.reduce(into: Set<String>()) { $0.formUnion($1.value.localStateReads) }
                let presentNames = self.flow.parameters.reduce(into: Set<String>()) { $0.formUnion($1.value.presentArgReads) }
                let keys = self.flow.parameters.flatMap(\.value.flowReads)
                let changed = localNames.filter { self.lastContext?.localState[$0] != self.host.localState($0) }
                let externalChanged = presentNames.contains { self.lastContext?.presentArgs[$0] != self.host.presentArg($0) }
                    || keys.contains { self.lastContext?.read($0.sourceId, $0.path) != self.host.read($0.sourceId, $0.path) }
                if !changed.isEmpty, !externalChanged {
                    let delay = local.filter { !$0.value.localStateReads.isDisjoint(with: changed) }.map { $0.debounceMs ?? 250 }.max() ?? 250
                    self.debounceTask?.cancel()
                    self.debounceTask = Task { @MainActor [weak self] in
                        guard let self else { return }
                        do { try await self.host.debounceSleep(.milliseconds(delay)) } catch { return }
                        guard !Task.isCancelled, self.started else { return }
                        self.evaluate()
                    }
                    return
                }
                self.debounceTask?.cancel()
                // A feed's data is only as new as its last push: a change to what the flow reads reuses it.
                self.evaluate(clockOnly: self.flow.subscription != nil)
            }
        })
        if flow.paging != nil {
            let identity = ServerUIFlowEvaluator.pagingIdentity(flow, context: taken.context)
            let subject = ServerUICompositionJSON.canonical(.object(taken.context.presentArgs))
            let question = identity
            if subjectIdentity != subject || pagingIdentity != identity {
                let clearing = subjectIdentity != nil && subjectIdentity != subject
                if questionIdentity != question || clearing { beginReplacement(clearing: clearing) }
                subjectIdentity = subject; questionIdentity = question
                pagingIdentity = identity
                if page { return }
            }
        }
        lastContext = taken.context
        inFlight = !taken.waiting
        if flow.readsClock, flow.clockZone == .home, clock == nil {
            if case .refused = host.homeZone() { try? collection.apply(nil, phase: .unavailable) }
            return
        }
        if taken.waiting || (flow.selector != nil && taken.response == nil) || (flow.subscription != nil && lastPush == nil) { return }
        let flow = flow
        runTask = Task { @MainActor [weak self] in
            defer { if let self, self.generation == mine { self.inFlight = false } }
            var response = taken.response
            if response == nil {
                guard let self else { return }
                if case .httpRequest(let reference, _, _) = flow.request {
                    guard let http = host.http else { self.fail(mine); return }
                    do {
                        let params = ServerUIFlowEvaluator.httpParams(reference, flow: flow, context: taken.context)
                        response = try await http.run(.init(requestId: reference.requestId, params: params, purpose: .read)).body
                    } catch { if page { self.pageFailure() } else { self.fail(mine) }; return }
                } else {
                    guard var call = ServerUIFlowEvaluator.serviceCall(flow, context: taken.context), let timeout = flow.timeout else { self.fail(mine); return }
                    if page, let cursor = self.pendingCursor, let paging = flow.paging { call.data[paging.cursorField] = cursor }
                    do {
                        let proof = try await self.host.serviceResponse(call.domain, call.service)
                        guard proof != "changes" else { self.fail(mine); return }
                        response = try await self.callService(call, timeout: timeout)
                    } catch { if page { self.pageFailure() } else { self.fail(mine) }; return }
                }
                guard self.generation == mine, !Task.isCancelled else { return }
                self.lastServiceResponse = response
            }
            guard let self, let response, self.generation == mine, !Task.isCancelled else { return }
            await self.run(response, context: taken.context, mine: mine, fresh: !clockOnly, page: page)
        }
    }

    private func run(_ response: JSONValue, context: ServerUIFlowContext, mine: Int, fresh: Bool, page: Bool = false) async {
        let run = await runner.run(flow, response: response, context: context)
        guard generation == mine, !Task.isCancelled else { return }
        if let paging = flow.paging {
            if run.status != .ok { if page { pageFailure() } else { fail(mine) }; return }
            let incoming = run.held(for: flow.output)
            var next = replacing && !page ? ServerUIFlowPaging() : self.paging
            guard next.merge(incoming, response: response, paging: paging) else { if page { pageFailure() } else { fail(mine) }; return }
            self.paging = next
            collection.change = page ? .append : .replace
            collection.complete = self.paging.next == .end || self.paging.records.count >= paging.maximumItems
            let result = flow.givesRows ? self.paging.records.compactMap { item -> ServerUIRowItem? in
                guard let id = item["id"]?.string, let title = item["title"]?.string else { return nil }
                return .init(id: id, title: title, subtitle: item["subtitle"]?.string, value: item["value"]?.string)
            } : []
            do { if flow.givesRows { try collection.apply(result, phase: .ready) } else { try collection.apply(records: self.paging.records, phase: .ready) } }
            catch { if page { pageFailure() } else { fail(mine) }; return }
            replacing = false
            publications += 1
            hasGoodRows = true
            if fresh { degraded = false; lastSuccess = .now }
            if self.paging.next == .error { pageFailure(); return }
            collection.setPaging(failed: false, loading: false, action: self.paging.next == .ready ? { [weak self] in self?.loadMore() } : nil)
            return
        }
        publish(run, fresh: fresh)
    }

    public func loadMore() {
        guard flow.paging != nil, !inFlight else { return }
        if paging.next == .error { beginReplacement(clearing: false); evaluate(); return }
        guard paging.next == .ready, let cursor = paging.cursor else { return }
        pendingCursor = cursor
        collection.setPaging(failed: false, loading: true, action: nil)
        evaluate(page: true)
    }

    private func pageFailure() {
        collection.setPaging(failed: true, loading: false, action: { [weak self] in self?.loadMore() })
    }

    // MARK: Service calls

    /// Why a service call did not answer in time.
    struct CallTimeout: Error, Equatable {}

    /// Calls the service and gives up after `timeout`: HAKit drops a command that was in flight when the socket closed without answering it,
    /// so a call must never wait for ever (a first open would stay on "Loading", and a pull would never end).
    private func callService(_ call: (domain: String, service: String, target: [String: JSONValue], data: [String: JSONValue]),
                             timeout: Duration) async throws -> JSONValue {
        let host = host
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONValue, Error>) in
            let once = SingleUse()
            let waiter = Task { @MainActor in
                try? await host.sleep(timeout)
                guard !Task.isCancelled, once.claim() else { return }
                continuation.resume(throwing: CallTimeout())
            }
            let calling = Task { @MainActor in
                do {
                    let answer = try await host.call(call.domain, call.service, call.target, call.data, timeout)
                    if once.claim() { waiter.cancel(); continuation.resume(returning: answer) }
                } catch {
                    if once.claim() { waiter.cancel(); continuation.resume(throwing: error) }
                }
            }
            // The wait ends at the timeout, or when the call answers. A stop or a newer run does not end it early: its result is discarded by
            // the generation check, and the timeout is at most 30 s.
            Task { @MainActor in
                _ = await waiter.result
                calling.cancel()
            }
        }
    }

    // MARK: The clock

    private func effectiveClock() -> ServerUIClock? {
        guard let value = host.clock() else { return nil }
        guard flow.clockZone == .home else { return value }
        guard case .resolved(let zone) = host.homeZone(), TimeZone(identifier: zone) != nil else { return nil }
        guard let instant = ServerUIZonedTime.clockInstant(value) else { return nil }
        return ServerUIZonedTime.inZone(value, zone)
    }

    /// Watches the app's clock for a flow that reads it: when the minute moves, the flow runs again on what it last got. Re-armed on each change;
    /// reading the clock here is what keeps the app's tick running.
    private func watchClock() {
        guard flow.readsClock, started else { return }
        let watch = clockWatch
        withObservationTracking({ _ = self.effectiveClock() }, onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.started, self.clockWatch == watch else { return }
                self.clockMoved()
                if self.flow.clockZone == .home { self.evaluate() }
                self.watchClock()
            }
        })
    }

    /// The clock moved: runs the flow again without asking for its data again.
    private func clockMoved() {
        guard case .serviceResponse = flow.request else { evaluate(clockOnly: true); return }
        // A call in flight reads the clock when it runs; with no answer yet there is nothing to run on.
        guard !inFlight, let cached = lastServiceResponse, var context = lastContext else { return }
        context.clock = effectiveClock()
        lastContext = context
        generation += 1
        let mine = generation
        runTask?.cancel()
        runTask = Task { @MainActor [weak self] in await self?.run(cached, context: context, mine: mine, fresh: false) }
    }

    /// Publishes a run. A run on data that is not newer than what failed (`fresh` false, after a refused push or a call that timed out) keeps
    /// the list `stale`: only a real answer clears it.
    private func publish(_ run: ServerUIFlowRun, fresh: Bool) {
        publications += 1
        let phase: ServerUIRowCollection.Phase = !fresh && degraded ? .stale : .ready
        let published: Bool
        if run.status != .ok { published = false }
        else if flow.givesRows { published = (try? collection.apply(run.rows, phase: phase)) != nil }
        else { published = (try? collection.apply(records: run.held(for: flow.output), phase: phase)) != nil }
        if published {
            hasGoodRows = true
            if fresh { degraded = false; lastSuccess = .now }
        } else {
            fail()
        }
    }

    private func fail(_ run: Int? = nil) {
        if let run, run != generation { return }
        degraded = true
        try? collection.apply(nil, phase: hasGoodRows ? .stale : .failed)
    }
}
