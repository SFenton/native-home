import Foundation
@preconcurrency import HAKit
@preconcurrency import HAKit_Mocks
@testable import HassCore
import HassTestSupport
import Observation
import Testing

/// A feed that is driven by hand.
final class FakeFlowFeed: ServerUIFlowFeed, @unchecked Sendable {
    private let state = Locked<(subscriptions: [ServerUIFlow.Subscription], handler: (@Sendable (Result<JSONValue, Error>) -> Void)?, cancelled: Int)>(([], nil, 0))
    var subscriptions: [ServerUIFlow.Subscription] { state.withLock { $0.subscriptions } }
    var cancelled: Int { state.withLock { $0.cancelled } }
    func subscribe(_ subscription: ServerUIFlow.Subscription, handler: @escaping @Sendable (Result<JSONValue, Error>) -> Void) -> @Sendable () -> Void {
        state.withLock { $0.subscriptions.append(subscription); $0.handler = handler }
        return { [weak self] in self?.state.withLock { $0.cancelled += 1 } }
    }
    func send(_ result: Result<JSONValue, Error>) { state.withLock { $0.handler }?(result) }
}

/// The runtime of a Data Flow: a feed, a session and the connection feed over a mock HAKit connection.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ServerUIFlowSessionTests {
    // MARK: Flows

    private static let rowOutput = """
    {"kind": "rows", "max": 20, "row": {"id": {"type": "item", "path": ["id"]}, "title": {"type": "item", "path": ["title"]}}}
    """
    private static let rowSchema = """
    {"kind": "array", "of": {"kind": "object", "fields": {"id": {"shape": {"kind": "string"}}, "title": {"shape": {"kind": "string"}}}}}
    """

    private static func decode(_ json: String) throws -> ServerUIFlow {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let issues = ServerUICompositionShape.issues(of: value, against: ServerUICompositionShape.flowInputs)
        try #require(issues.isEmpty, "structure issues \(issues)")
        let decoded = ServerUIFlowDecoder.decode(value, at: "")
        try #require(decoded.issues.isEmpty, "decode issues \(decoded.issues)")
        return try #require(decoded.flow)
    }

    private static func todoFlow() throws -> ServerUIFlow {
        try decode("""
        {"title": "Chores", "parameters": [],
         "request": {"type": "ha-subscription", "kind": "todo-items", "entityId": {"type": "literal", "value": "todo.demo_chores"}},
         "steps": [{"id": "items", "op": "get", "path": ["items"]},
                   {"id": "shape", "op": "map", "fields": {"id": {"type": "item", "path": ["uid"]}, "title": {"type": "item", "path": ["summary"]}}}],
         "output": \(rowOutput), "schema": \(rowSchema)}
        """)
    }

    private static func lightsFlow() throws -> ServerUIFlow {
        try decode("""
        {"title": "Lights", "parameters": [],
         "request": {"type": "entities", "entityIds": [{"type": "literal", "value": "light.demo_den"}], "attributes": []},
         "steps": [{"id": "shape", "op": "map", "fields": {"id": {"type": "item", "path": ["entityId"]}, "title": {"type": "item", "path": ["state"]}}}],
         "output": \(rowOutput), "schema": \(rowSchema)}
        """)
    }

    private static func serviceFlow() throws -> ServerUIFlow {
        try decode("""
        {"title": "Lists", "parameters": [],
         "request": {"type": "service-response", "domain": "todo", "service": "get_items", "timeoutSeconds": 10,
                     "responseShape": {"kind": "array", "of": {"kind": "object", "fields": {"id": {"shape": {"kind": "string"}}, "title": {"shape": {"kind": "string"}}}}}},
         "steps": [], "output": \(rowOutput), "schema": \(rowSchema), "refresh": {"on": ["open", "manual"], "staleAfterSeconds": 300}}
        """)
    }

    private static func push(_ titles: [String]) -> JSONValue {
        .object(["items": .array(titles.enumerated().map { .object(["uid": .string("u\($0.offset)"), "summary": .string($0.element)]) })])
    }

    struct Boom: Error {}

    @Test func intervalRequiresReadOnlyProofAndStopsInBackground() async throws {
        let flow = try Self.decode("""
        {"title":"Lists","parameters":[],"request":{"type":"service-response","domain":"todo","service":"get_items","timeoutSeconds":10,
        "responseShape":{"kind":"array","of":{"kind":"object","fields":{"id":{"shape":{"kind":"string"}},"title":{"shape":{"kind":"string"}}}}}},
        "steps":[],"output":\(Self.rowOutput),"schema":\(Self.rowSchema),"refresh":{"on":["open","interval"],"intervalSeconds":15,"staleAfterSeconds":300}}
        """)
        let proof = Locked<(calls: Int, sleeps: Int)>((0, 0))
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(call: { _, _, _, _, _ in
            proof.withLock { $0.calls += 1 }
            return .array([])
        }, serviceResponse: { _, _ in "unknown" }, sleep: { duration in
            if duration == .seconds(15) { proof.withLock { $0.sleeps += 1 } }
            try await Task.sleep(for: .milliseconds(20))
        }))
        session.start()
        #expect(await eventually { proof.withLock { $0.calls } == 1 })
        #expect(proof.withLock { $0.sleeps } == 0)
        session.setForeground(false)
        session.stop()
    }

    // MARK: One record or value

    /// A flow over two held lights that counts the ones that are on.
    private static func countFlow(record: Bool) throws -> ServerUIFlow {
        let count = """
        {"id": "count", "op": "\(record ? "map" : "count")"\(record ? #", "fields": {"id": {"type": "item", "path": ["entityId"]}, "state": {"type": "item", "path": ["state"]}}"# : "")}
        """
        return try decode("""
        {"title": "Lit", "parameters": [],
         "request": {"type": "entities", "entityIds": [{"type": "literal", "value": "light.demo_den"}, {"type": "literal", "value": "light.demo_hall"}], "attributes": []},
         "steps": [{"id": "lit", "op": "filter", "where": {"type": "compare", "op": "eq", "left": {"type": "item", "path": ["state"]}, "right": {"type": "literal", "value": "on"}}},
                   \(count)\(record ? #", {"id": "one", "op": "first"}"# : "")],
         "output": {"kind": "\(record ? "record" : "scalar")"},
         "schema": \(record ? #"{"kind": "object", "fields": {"id": {"shape": {"kind": "string"}}, "state": {"shape": {"kind": "string"}}}}"# : #"{"kind": "number"}"#)}
        """)
    }

    @Test func aReadFollowsTheOneValueAFlowGives() async throws {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "light.demo_den", state: "on"), EntityState(entityId: "light.demo_hall", state: "off")])
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: try Self.countFlow(record: false), collection: collection, host: .init(held: { id in
            store.entity(id).state.map { .init(state: $0.state, attributes: $0.attributes) }
        }))
        #expect(collection.read(["value"]) == .loading)
        session.start()
        #expect(await eventually { collection.read(["value"]) == .value(.number(1)) })
        store.apply([EntityState(entityId: "light.demo_hall", state: "on")])
        #expect(await eventually { collection.read(["value"]) == .value(.number(2)) })
        #expect(collection.read(["missing"]) == .unavailable)
    }

    @Test func aRecordIsReadByFieldAndAnAnswerOfNothingIsUnavailable() async throws {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "light.demo_den", state: "on"), EntityState(entityId: "light.demo_hall", state: "off")])
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: try Self.countFlow(record: true), collection: collection, host: .init(held: { id in
            store.entity(id).state.map { .init(state: $0.state, attributes: $0.attributes) }
        }))
        session.start()
        #expect(await eventually { collection.read(["id"]) == .value(.string("light.demo_den")) })
        store.apply([EntityState(entityId: "light.demo_den", state: "off")])
        #expect(await eventually { collection.read(["id"]) == .unavailable })
    }

    // MARK: Subscriptions

    @Test func aPushFillsTheCollectionAndTheNextPushReplacesIt() async throws {
        let feed = FakeFlowFeed()
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: try Self.todoFlow(), collection: collection, host: .init(feed: feed))
        session.start()
        #expect(feed.subscriptions == [.todoItems(entityId: "todo.demo_chores")])
        #expect(collection.phase == .loading)

        feed.send(.success(Self.push(["Bins", "Dishes"])))
        #expect(await eventually { collection.rows.map(\.title) == ["Bins", "Dishes"] })
        #expect(collection.phase == .ready)

        feed.send(.success(Self.push(["Bins"])))
        #expect(await eventually { collection.rows.map(\.title) == ["Bins"] })
        #expect(session.publications == 2)
    }

    @Test func aRefusedSubscriptionKeepsTheLastGoodRowsAndTheNextPushRecovers() async throws {
        let feed = FakeFlowFeed()
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: try Self.todoFlow(), collection: collection, host: .init(feed: feed))
        session.start()
        feed.send(.failure(Boom()))
        #expect(await eventually { collection.phase == .failed })
        #expect(collection.rows.isEmpty)

        feed.send(.success(Self.push(["Bins"])))
        #expect(await eventually { collection.phase == .ready })
        feed.send(.failure(Boom()))
        #expect(await eventually { collection.phase == .stale })
        #expect(collection.rows.map(\.title) == ["Bins"])

        feed.send(.success(Self.push(["Bins", "Dishes"])))
        #expect(await eventually { collection.phase == .ready && collection.rows.count == 2 })
    }

    @Test func stoppingEndsTheFeedAndPublishesNothingMore() async throws {
        let feed = FakeFlowFeed()
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: try Self.todoFlow(), collection: collection, host: .init(feed: feed))
        session.start()
        session.stop()
        #expect(feed.cancelled == 1)
        feed.send(.success(Self.push(["Bins"])))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(collection.rows.isEmpty)
        #expect(session.publications == 0)
    }

    @Test func aSubscriptionWithoutAFeedFails() async throws {
        let collection = ServerUIRowCollection()
        ServerUIFlowSession(flow: try Self.todoFlow(), collection: collection, host: .init()).start()
        #expect(collection.phase == .failed)
    }

    // MARK: Entities

    @Observable final class Light { var state = "on" }
    @Observable final class Values { var edited = "first"; var external = "first" }
    @Observable final class Entity { var id = "todo.demo_a" }
    @Observable final class Edits { var explicit = "a"; var changed = "a" }
    @MainActor final class DebounceScheduler {
        private(set) var requested: Duration?
        private var elapsed = Duration.zero
        private var pending: CheckedContinuation<Void, Error>?
        func sleep(_ duration: Duration) async throws {
            requested = duration
            if duration <= elapsed { return }
            try await withCheckedThrowingContinuation { pending = $0 }
        }
        func advance(to duration: Duration) {
            elapsed = duration
            if let requested, requested <= duration { pending?.resume(); pending = nil }
        }
        func cancel() { pending?.resume(throwing: CancellationError()); pending = nil }
    }

    @Test func aChangeToAHeldEntityRunsTheFlowOnce() async throws {
        let light = Light()
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(held: { _ in .init(state: light.state) })
        let session = ServerUIFlowSession(flow: try Self.lightsFlow(), collection: collection, host: host)
        session.start()
        #expect(await eventually { collection.rows.map(\.title) == ["on"] })
        #expect(session.publications == 1)

        light.state = "off"
        #expect(await eventually { collection.rows.map(\.title) == ["off"] })
        #expect(session.publications == 2)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(session.publications == 2)
    }

    // MARK: Service responses

    @Test func aServiceFlowCallsOnOpenAndAgainOnRefreshAndKeepsRowsWhenTheCallFails() async throws {
        var answers: [Result<JSONValue, Error>] = [
            .success(.array([.object(["id": .string("a"), "title": .string("One")])])),
            .failure(Boom()),
            .success(.array([.object(["id": .string("a"), "title": .string("One")]), .object(["id": .string("b"), "title": .string("Two")])])),
        ]
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(call: { domain, service, _, _, _ in
            #expect(domain == "todo" && service == "get_items")
            return try answers.removeFirst().get()
        })
        let session = ServerUIFlowSession(flow: try Self.serviceFlow(), collection: collection, host: host)
        session.start()
        #expect(await eventually { collection.rows.count == 1 })

        await session.refresh()
        #expect(collection.phase == .stale)
        #expect(collection.rows.map(\.title) == ["One"])

        await session.refresh()
        #expect(collection.phase == .ready)
        #expect(collection.rows.map(\.title) == ["One", "Two"])
    }

    // MARK: A corpus document's own flow

    @Test func theUpcomingChoresFlowOfTheCorpusRunsThroughASession() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "ContractCorpus/accept/list-parts-row-action.json")
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: url))
        var found: ServerUIFlow?
        for case .pipeline("upcoming", let flow) in publication.document.dataSources { found = flow }
        let flow = try #require(found)
        let response: JSONValue = .object(["todo.demo_chores": .object(["items": .array([
            .object(["uid": "a", "summary": "Water", "status": "needs_action", "due": "2026-11-17"]),
        ])])])
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(call: { _, _, _, _, _ in response },
                                    environment: { (ServerUIViewer(userId: "user-2", isAdmin: false, personEntityId: nil), nil) },
                                    clock: { ServerUIClock(now: "2026-11-16T09:00:00", utcOffsetMinutes: 0, timeZone: "UTC") })
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: host)
        session.start()
        #expect(await eventually { collection.phase != .loading })
        #expect(collection.rows.map(\.title) == ["Water"])
        #expect(collection.rows.first?.subtitle == "Due tomorrow")
    }

    // MARK: Parameter reads

    @Test func aParametersReadsAreWalkedForTheSnapshot() {
        let read = ServerUIOperand.read(sourceId: "s", path: ["a", "b"], as: .string)
        #expect(read.flowReads == [.init(sourceId: "s", path: ["a", "b"])])
        let nested = ServerUIOperand.format(pattern: "{x}", args: ["x": read], formats: [:])
        #expect(nested.flowReads.count == 1)
        #expect(ServerUIOperand.literal(.null).flowReads.isEmpty)
    }

    @Test func nestedOperandsTrackSourceLocalAndPresentationReads() {
        let read = ServerUIOperand.read(sourceId: "s", path: ["v"], as: .string)
        let local = ServerUIOperand.localState(stateId: "local", as: .string)
        let present = ServerUIOperand.presentArg(name: "present", path: ["v"])
        let operands: [ServerUIOperand] = [
            .text("trim", read, ["a": local, "b": present]), .calendar("format", read, ["a": local, "b": present], pattern: "YYYY"),
            .collection("concat", ["a": read, "b": local], where_: .exists(present), path: nil, lists: [read]),
            .choose(cases: [.init(when: .exists(present), then: local)], otherwise: read),
            .format(pattern: "{a}", args: ["a": read, "b": local, "c": present], formats: [:]),
            .object(["a": read, "b": local, "c": present]),
            .map(of: read, cases: [.init(equals: .string("a"), then: local)], otherwise: present),
            .math(.add, [read, local, present]), .list([read, local, present]),
            .date(from: read, to: local), .progress(from: read, to: local), .secondsBetween(from: read, to: local),
            .count([.init(test: .exists(read), personEntityIds: nil)]), .listIncludes(sourceId: "s", path: [], value: read),
        ]
        for operand in operands {
            #expect(!operand.flowReads.isEmpty)
        }
        for operand in operands.prefix(9) {
            #expect(operand.localStateReads == ["local"] && operand.presentArgReads == ["present"])
        }
        #expect(ServerUIOperand.literal(.null).localStateReads.isEmpty && ServerUIOperand.literal(.null).presentArgReads.isEmpty)
        #expect(ServerUIOperand.localState(stateId: "l", as: .number).localStateReads == ["l"])
        #expect(ServerUIOperand.presentArg(name: "p", path: []).presentArgReads == ["p"])
    }

    @Test func aLocalEditDebouncesWithoutBlockingAnExternalParameter() async throws {
        let values = Values()
        let flow = try Self.decode("""
        {"title":"Scoped","parameters":[{"name":"local","type":"string","debounceMs":100,"value":{"type":"read","from":{"type":"local-state","stateId":"local"},"as":"string","missing":"unavailable"}},
        {"name":"external","type":"string","value":{"type":"present-arg","name":"external"}}],
        "request":{"type":"none","value":{"type":"format","pattern":"{l}:{e}","args":{"l":{"type":"param","name":"local"},"e":{"type":"param","name":"external"}}}},
        "steps":[],"output":{"kind":"scalar"},"schema":{"kind":"string"}}
        """)
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(localState: { _ in .string(values.edited) }, presentArg: { _ in .string(values.external) }))
        session.start()
        #expect(await eventually { collection.read(["value"]) == .value(.string("first:first")) })
        values.edited = "second"
        #expect(await eventually { collection.read(["value"]) == .value(.string("second:first")) })
        values.external = "second"
        #expect(await eventually { collection.read(["value"]) == .value(.string("second:second")) })
        session.stop()
    }

    @Test func debounceUsesOnlyChangedLocalParametersAndTheirDefault() async throws {
        for explicit in [0, nil] as [Int?] {
            let edits = Edits()
            let parameter = explicit.map { ",\"debounceMs\":\($0)" } ?? ""
            let flow = try Self.decode("""
            {"title":"Debounce","parameters":[{"name":"explicit","type":"string","debounceMs":2000,"value":{"type":"read","from":{"type":"local-state","stateId":"explicit"},"as":"string","missing":"unavailable"}},
            {"name":"changed","type":"string"\(parameter),"value":{"type":"read","from":{"type":"local-state","stateId":"changed"},"as":"string","missing":"unavailable"}}],
            "request":{"type":"service-response","domain":"todo","service":"get_items","timeoutSeconds":10,"responseShape":{"kind":"string"},
            "data":{"type":"object","fields":{"a":{"type":"param","name":"explicit"},"b":{"type":"param","name":"changed"}}}},
            "steps":[],"output":{"kind":"scalar"},"schema":{"kind":"string"}}
            """)
            let collection = ServerUIRowCollection()
            let calls = Locked<Int>(0)
            let scheduler = DebounceScheduler()
            let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(call: { _, _, _, data, _ in
                calls.withLock { $0 += 1 }
                return .string("\(data["a"]?.string ?? ""):\(data["b"]?.string ?? "")")
            }, localState: { $0 == "explicit" ? .string(edits.explicit) : .string(edits.changed) },
                debounceSleep: { try await scheduler.sleep($0) }))
            session.start()
            #expect(await eventually { calls.withLock { $0 } == 1 && collection.read(["value"]) == .value(.string("a:a")) })
            edits.changed = "b"
            #expect(await eventually(timeout: .seconds(2)) { scheduler.requested != nil }, "the edit must schedule a debounce")
            if explicit == nil {
                #expect(scheduler.requested == .milliseconds(250))
                scheduler.advance(to: .milliseconds(249))
                #expect(calls.withLock { $0 } == 1, "the omitted debounce must not send a request at 249ms")
                #expect(collection.read(["value"]) == .value(.string("a:a")))
            } else {
                #expect(scheduler.requested == .zero)
            }
            scheduler.advance(to: explicit == 0 ? .zero : .milliseconds(250))
            #expect(await eventually(timeout: .seconds(2)) { calls.withLock { $0 } == 2 && collection.read(["value"]) == .value(.string("a:b")) },
                    "the request must execute at the edited parameter's deadline, not the unchanged 2,000ms delay")
            scheduler.cancel()
            session.stop()
        }
    }

    @Test func homeClockWaitsForPendingAndRefusedConfigIsUnavailable() async throws {
        let flow = try Self.decode("""
        {"title":"Clock","parameters":[],"request":{"type":"none","value":{"type":"clock","part":"today"}},"steps":[],"output":{"kind":"scalar"},"schema":{"kind":"string"},"clock":{"zone":"home"}}
        """)
        let response = Locked<Bool>(false)
        let store = HassRegistryStore(command: { command in
            if command == "get_config" {
                while !response.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
                throw CancellationError()
            }
            return .array([])
        })
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(clock: { .init(now: "2026-11-01T01:30:00", utcOffsetMinutes: -420, timeZone: "America/Los_Angeles") }, homeZone: { store.loadHomeZone(); return store.homeZone }))
        session.start()
        #expect(collection.phase == .loading)
        #expect(store.homeZone == .pending)
        try await Task.sleep(for: .milliseconds(20))
        #expect(collection.phase == .loading)
        response.withLock { $0 = true }
        #expect(await eventually { store.homeZone == .refused && collection.phase == .unavailable })
        session.stop()
    }

    @Test func aClockOnlyFlowReceivesCoreConfigUpdatesWithoutARegistrySelector() async throws {
        let flow = try Self.decode("""
        {"title":"Clock","parameters":[],"request":{"type":"none","value":{"type":"clock","part":"today"}},"steps":[],"output":{"kind":"scalar"},"schema":{"kind":"string"},"clock":{"zone":"home"}}
        """)
        #expect(flow.selector == nil)
        let zone = Locked<String>("UTC")
        let callbacks = Locked<[String: @Sendable () -> Void]>([:])
        let registry = HassRegistryStore(command: { command in
            command == "get_config" ? .object(["time_zone": .string(zone.withLock { $0 })]) : .array([])
        }, subscribe: { event, callback in callbacks.withLock { $0[event] = callback }; return {} })
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(clock: {
            .init(now: "2026-11-01T23:30:00", utcOffsetMinutes: -420, timeZone: "America/Los_Angeles")
        }, homeZone: { registry.start(); registry.loadHomeZone(); return registry.homeZone }))
        session.start()
        #expect(await eventually { collection.read(["value"]) == .value(.string("2026-11-02")) })
        #expect(callbacks.withLock { $0["core_config_updated"] != nil })
        zone.withLock { $0 = "America/Los_Angeles" }
        callbacks.withLock { $0["core_config_updated"] }?()
        #expect(await eventually { collection.read(["value"]) == .value(.string("2026-11-01")) })
        session.stop()
        registry.stop()
    }

    @Test func selectorsAndServicePagingUseCurrentParameterValues() throws {
        let flow = try Self.decode("""
        {"title":"Scoped","parameters":[{"name":"p","type":"string","value":{"type":"present-arg","name":"p"}}],
        "request":{"type":"service-response","domain":"todo","service":"get_items","target":{"entity_id":{"type":"param","name":"p"}},"data":{"type":"object","fields":{"cursor":{"type":"param","name":"p"}}},"timeoutSeconds":10,"responseShape":{"kind":"object","fields":{}}},
        "steps":[],"output":{"kind":"scalar"},"schema":{"kind":"string"}}
        """)
        let context = ServerUIFlowContext(presentArgs: ["p": .string("light.demo_sample")])
        let call = try #require(ServerUIFlowEvaluator.serviceCall(flow, context: context))
        #expect(call.target["entity_id"] == .string("light.demo_sample") && call.data["cursor"] == .string("light.demo_sample"))
        #expect(ServerUIFlowEvaluator.serviceCall(flow, context: context, budget: 0) == nil)
        #expect(ServerUIFlowEvaluator.pagingIdentity(flow, context: context).contains("light.demo_sample"))
        let selector = ServerUIFlow.Selector(domain: .literal(.array([.string("light")])), areaId: .literal(.string("room")), labelId: nil, includeHidden: false, includeDisabled: false, limit: 10)
        let values = ServerUIFlowEvaluator.selector(selector, flow: flow, context: context)
        #expect(values.domain == ["light"] && values.area == ["room"] && values.label == nil)
    }

    @Test func servicePagingPublishesDeduplicatesAndResetsOnNewParameters() async throws {
        let flow = try Self.decode("""
        {"title":"Paged","parameters":[{"name":"p","type":"string","value":{"type":"present-arg","name":"p"}}],
        "request":{"type":"service-response","domain":"todo","service":"get_items","data":{"type":"object","fields":{"page":{"type":"param","name":"p"}}},"timeoutSeconds":10,"responseShape":{"kind":"object","fields":{}},"paging":{"cursorField":"cursor","nextCursor":["next"],"hasMore":["more"],"identity":["id"]}},
        "steps":[{"id":"items","op":"get","path":["items"]}],"output":{"kind":"rows","max":20,"row":{"id":{"type":"item","path":["id"]},"title":{"type":"item","path":["title"]}}},
        "schema":{"kind":"array","of":{"kind":"object","fields":{"id":{"shape":{"kind":"string"}},"title":{"shape":{"kind":"string"}}}}}}
        """)
        let calls = Locked<Int>(0)
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(call: { _, _, _, data, _ in
            let call = calls.withLock { $0 += 1; return $0 }
            if call == 1 { return .object(["items": .array([.object(["id": .string("a"), "title": .string("A")])]), "next": .string("two"), "more": .bool(true)]) }
            return .object(["items": .array([.object(["id": .string("a"), "title": .string("Updated")]), .object(["id": .string("b"), "title": .string("B")])]), "next": .string("three"), "more": .bool(false)])
        }, presentArg: { _ in .string("value") }))
        session.start()
        #expect(await eventually { collection.rows.map(\.title) == ["A"] })
        session.loadMore()
        #expect(await eventually { collection.rows.map(\.title) == ["Updated", "B"] })
        #expect(calls.withLock { $0 } == 2)
        await session.refresh()
        #expect(collection.rows.map(\.title) == ["Updated", "B"])
        session.stop()
    }

    @Test func servicePagingRefusesBadRowsAndRecoversAfterPageFailure() async throws {
        let flow = try Self.decode("""
        {"title":"Paged","parameters":[],"request":{"type":"service-response","domain":"todo","service":"get_items","timeoutSeconds":10,"responseShape":{"kind":"object","fields":{}},"paging":{"cursorField":"cursor","nextCursor":["next"],"hasMore":["more"],"identity":["id"]}},
        "steps":[{"id":"items","op":"get","path":["items"]}],"output":{"kind":"records","max":20},"schema":{"kind":"array","of":{"kind":"object","fields":{"id":{"shape":{"kind":"string"}},"title":{"shape":{"kind":"string"}}}}}}
        """)
        let calls = Locked<Int>(0)
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(call: { _, _, _, _, _ in
            let call = calls.withLock { $0 += 1; return $0 }
            if call == 1 { return .object(["items": .array([.object(["id": .string("a"), "title": .string("A")])]), "next": .string("two"), "more": .bool(true)]) }
            if call == 2 { return .object(["items": .array([.object(["title": .string("missing")])]), "next": .string("three"), "more": .bool(true)]) }
            if call == 3 { throw Boom() }
            return .object(["items": .array([.object(["id": .string("b"), "title": .string("B")])]), "next": .null, "more": .bool(false)])
        }))
        session.start()
        #expect(await eventually { collection.records.first?["title"]?.string == "A" && collection.nextPage != nil })
        session.loadMore()
        #expect(await eventually { collection.nextPageFailed })
        session.loadMore()
        #expect(await eventually { calls.withLock { $0 } == 3 && collection.nextPageFailed })
        session.loadMore()
        #expect(await eventually { collection.records.compactMap { $0["title"]?.string } == ["A", "B"] && !collection.nextPageFailed })
        session.stop()
    }

    @Test func pagingPublishesRawRecordsAndRefusesAChangesService() async throws {
        let flow = try Self.decode("""
        {"title":"Paged","parameters":[],"request":{"type":"service-response","domain":"todo","service":"get_items","timeoutSeconds":10,"responseShape":{"kind":"object","fields":{}},"paging":{"cursorField":"cursor","nextCursor":["next"],"hasMore":["more"],"identity":["id"]}},
        "steps":[{"id":"items","op":"get","path":["items"]}],"output":{"kind":"records","max":20},"schema":{"kind":"array","of":{"kind":"object","fields":{"id":{"shape":{"kind":"string"}},"title":{"shape":{"kind":"string"}}}}}}
        """)
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(call: { _, _, _, _, _ in
            .object(["items": .array([.object(["id": .string("a"), "title": .string("A")])]), "next": .null, "more": .bool(false)])
        }))
        session.start()
        #expect(await eventually { collection.records == [.object(["id": .string("a"), "title": .string("A")])] })
        session.stop()
        let refused = ServerUIRowCollection()
        let denied = ServerUIFlowSession(flow: flow, collection: refused, host: .init(serviceResponse: { _, _ in "changes" }))
        denied.start()
        #expect(await eventually { refused.phase == .failed })
        denied.stop()
    }

    @Test func dynamicEntityListsAndAttributesResolveOnlyValidScopedIDs() async throws {
        let list = try Self.decode("""
        {"title":"Dynamic","parameters":[{"name":"id","type":"entity-id","value":{"type":"present-arg","name":"id"}}],
        "request":{"type":"entities","entityIds":[{"type":"param","name":"id"}],"attributes":[]},"steps":[],"output":{"kind":"records","max":20},
        "schema":{"kind":"array","of":{"kind":"object","fields":{"entityId":{"shape":{"kind":"string"}}}}}}
        """)
        let value = Entity()
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: list, collection: collection, host: .init(held: { _ in .init(state: "on") }, presentArg: { _ in .string(value.id) }))
        session.start()
        #expect(await eventually { collection.records.first?["entityId"]?.string == "todo.demo_a" })
        value.id = "sensor.demo_b"
        #expect(await eventually { collection.records.first?["entityId"]?.string == "sensor.demo_b" })
        session.stop()
        let attribute = try Self.decode("""
        {"title":"Attribute","parameters":[{"name":"id","type":"entity-id","value":{"type":"present-arg","name":"id"}}],
        "request":{"type":"entity-attribute","entityId":{"type":"param","name":"id"},"path":["value"],"responseShape":{"kind":"string"}},
        "steps":[],"output":{"kind":"scalar"},"schema":{"kind":"string"}}
        """)
        let scalar = ServerUIRowCollection()
        let attr = ServerUIFlowSession(flow: attribute, collection: scalar, host: .init(held: { _ in .init(state: "on", attributes: ["value": .string("held")]) }, presentArg: { _ in .string("sensor.demo_b") }))
        attr.start()
        #expect(await eventually { scalar.read(["value"]) == .value(.string("held")) })
        attr.stop()
    }

    @Test func missingRegistryAndHeldEntitiesKeepFlowsWaitingOrUnavailable() async throws {
        let selector = try Self.decode("""
        {"title":"Registry","parameters":[],"request":{"type":"entities","selector":{"domain":{"type":"literal","value":"sensor"}},"attributes":[]},"steps":[],"output":{"kind":"records","max":20},"schema":{"kind":"array","of":{"kind":"object","fields":{}}}}
        """)
        let waiting = ServerUIRowCollection()
        let registry = ServerUIFlowSession(flow: selector, collection: waiting, host: .init())
        registry.start()
        try await Task.sleep(for: .milliseconds(30))
        #expect(waiting.phase == .loading)
        registry.stop()
        let entity = try Self.decode("""
        {"title":"Entity","parameters":[],"request":{"type":"entity-attribute","entityId":{"type":"literal","value":"sensor.demo_b"},"path":["value"],"responseShape":{"kind":"string"}},"steps":[],"output":{"kind":"scalar"},"schema":{"kind":"string"}}
        """)
        let unavailable = ServerUIRowCollection()
        let held = ServerUIFlowSession(flow: entity, collection: unavailable, host: .init())
        held.start()
        #expect(await eventually { unavailable.phase == .ready && unavailable.read(["value"]) == .unavailable })
        held.stop()
    }

    @Test func dynamicEntitiesAndSubscriptionsFollowTheirResolvedEntity() async throws {
        let entity = Entity()
        let feed = FakeFlowFeed()
        let flow = try Self.decode("""
        {"title":"Dynamic","parameters":[{"name":"p","type":"string","value":{"type":"present-arg","name":"id"}}],
        "request":{"type":"ha-subscription","kind":"todo-items","entityId":{"type":"param","name":"p"}},
        "steps":[{"id":"items","op":"get","path":["items"]},{"id":"shape","op":"map","fields":{"id":{"type":"item","path":["uid"]},"title":{"type":"item","path":["summary"]}}}],
        "output":\(Self.rowOutput),"schema":\(Self.rowSchema)}
        """)
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(feed: feed, presentArg: { _ in .string(entity.id) }))
        session.start()
        #expect(feed.subscriptions == [.todoItems(entityId: "todo.demo_a")])
        feed.send(.success(Self.push(["A"])))
        #expect(await eventually { collection.rows.map(\.title) == ["A"] })
        entity.id = "todo.demo_b"
        #expect(await eventually { feed.subscriptions == [.todoItems(entityId: "todo.demo_a"), .todoItems(entityId: "todo.demo_b")] })
        feed.send(.success(Self.push(["B"])))
        #expect(await eventually { collection.rows.map(\.title) == ["B"] })
        entity.id = "invalid"
        #expect(await eventually { collection.phase == .unavailable })
        session.stop()
    }

    @Test func aRegistrySelectorWaitsThenUsesTheHeldEntities() async throws {
        let flow = try Self.decode("""
        {"title":"Registry","parameters":[],"request":{"type":"entities","selector":{"domain":{"type":"literal","value":"light"},"areaId":{"type":"literal","value":"room"},"labelId":{"type":"literal","value":"own"}},"attributes":[]},
        "steps":[{"id":"count","op":"count"}],"output":{"kind":"scalar"},"schema":{"kind":"number"}}
        """)
        let registry = HassRegistryStore(command: { command in
            switch command {
            case "config/area_registry/list": return .array([.object(["area_id": .string("room"), "name": .string("Room")])])
            case "config/entity_registry/list": return .array([.object(["entity_id": .string("light.demo_a"), "area_id": .string("room"), "labels": .array([.string("own")])])])
            default: return .array([])
            }
        })
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(held: { _ in .init(state: "on") }, registry: { registry }, entityIds: { ["light.demo_a", "light.demo_b"] }))
        session.start()
        #expect(collection.phase == .loading)
        registry.reload()
        #expect(await eventually { collection.read(["value"]) == .value(.number(1)) })
        session.stop()
    }

    @Test func anIntervalRunsAfterReadOnlyProofAndItsDeadline() async throws {
        let flow = try Self.decode("""
        {"title":"Interval","parameters":[],"request":{"type":"service-response","domain":"todo","service":"get_items","timeoutSeconds":10,"responseShape":{"kind":"array","of":{"kind":"object","fields":{}}}},
        "steps":[],"output":{"kind":"records","max":20},"schema":{"kind":"array","of":{"kind":"object","fields":{}}},"refresh":{"on":["open","interval"],"intervalSeconds":15,"staleAfterSeconds":300}}
        """)
        let calls = Locked<Int>(0)
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: .init(call: { _, _, _, _, _ in
            calls.withLock { $0 += 1 }
            return .array([.object(["id": .string("a")])])
        }, serviceResponse: { _, _ in "reads" }, sleep: { _ in try await Task.sleep(for: .milliseconds(40)) }))
        session.start()
        #expect(await eventually { calls.withLock { $0 } >= 2 })
        session.setForeground(false)
        session.stop()
    }

    // MARK: The connection feed

    @Test func theConnectionFeedSubscribesWithRetryAndDeliversPushes() async throws {
        let mock = HAMockConnection()
        let snapshot = EntitySnapshotCache(fileURL: FileManager.default.temporaryDirectory.appending(path: "snap-\(UUID()).json"))
        let connection = HassConnection(server: .example, store: EntityStore(), snapshotCache: snapshot, connection: mock)
        let received = Locked<[Result<JSONValue, Error>]>([])
        let cancel = HassFlowFeed(connection: connection).subscribe(.weatherForecast(entityId: "weather.demo_home", forecastType: .hourly)) { result in
            received.withLock { $0.append(result) }
        }
        let subscription = try #require(mock.pendingSubscriptions.first)
        #expect(subscription.request.type == .webSocket("weather/subscribe_forecast"))
        #expect(subscription.request.shouldRetry)
        #expect(subscription.request.retryDuration == nil)
        #expect(subscription.request.data["entity_id"] as? String == "weather.demo_home")
        #expect(subscription.request.data["forecast_type"] as? String == "hourly")

        // HAKit calls both on its callback queue, never on the main actor.
        nonisolated(unsafe) let pending = subscription
        mock.callbackQueue.async {
            pending.handler(pending.cancellable, HAData(value: ["type": "hourly", "forecast": []]))
            pending.initiated(.failure(.external(.init(code: "unknown", message: "no"))))
        }
        #expect(await eventually { received.withLock { $0.count } == 2 })
        #expect(received.withLock { try? $0[0].get()["type"] } == .string("hourly"))
        cancel()
        #expect(subscription.cancellable.wasCancelled)
    }

    @Test func theTodoSubscriptionUsesTheItemCommand() {
        #expect(ServerUIFlowSubscriptionCommand.command(.todoItems(entityId: "todo.demo_chores")) == "todo/item/subscribe")
        #expect(ServerUIFlowSubscriptionCommand.data(.todoItems(entityId: "todo.demo_chores")) == ["entity_id": "todo.demo_chores"])
    }

    /// Watches a collection and keeps every state it passes through.
    @MainActor final class History {
        private(set) var seen: [(rows: [String], phase: ServerUIRowCollection.Phase)] = []
        private let collection: ServerUIRowCollection
        init(_ collection: ServerUIRowCollection) {
            self.collection = collection
            track()
        }
        private func track() {
            withObservationTracking({ seen.append((collection.rows.map(\.title), collection.phase)) }, onChange: { [weak self] in
                Task { @MainActor [weak self] in self?.track() }
            })
        }
    }

    /// The reconnect HAKit really makes: the connection leaves `ready` and comes back, and HAKit sends the one subscription again (its
    /// `initiated` answers a second time) after which the server pushes the whole list. Nothing in this reaches the session as a failure.
    @Test func aReconnectKeepsTheLastGoodRowsAndResubscribesOnce() async throws {
        let mock = HAMockConnection()
        let snapshot = EntitySnapshotCache(fileURL: FileManager.default.temporaryDirectory.appending(path: "snap-\(UUID()).json"))
        let connection = HassConnection(server: .example, store: EntityStore(), snapshotCache: snapshot, connection: mock)
        let collection = ServerUIRowCollection()
        let session = ServerUIFlowSession(flow: try Self.todoFlow(), collection: collection,
                                          host: .init(feed: HassFlowFeed(connection: connection)))
        session.start()
        mock.setState(.ready(version: "1.0-mock"), waitForQueue: false)
        let subscription = try #require(mock.pendingSubscriptions.first)
        nonisolated(unsafe) let sent = subscription
        func deliver(_ body: @escaping @Sendable () -> Void) async {
            mock.callbackQueue.async(execute: body)
            try? await Task.sleep(for: .milliseconds(50))
        }
        await deliver {
            sent.initiated(.success(.empty))
            sent.handler(sent.cancellable, HAData(value: ["items": [["uid": "1", "summary": "Bins", "status": "needs_action"]]]))
        }
        #expect(await eventually { collection.rows.map(\.title) == ["Bins"] })
        let history = History(collection)
        let published = session.publications

        // The socket drops and the connection goes round again.
        mock.setState(.disconnected(reason: .waitingToReconnect(lastError: nil, atLatest: Date().addingTimeInterval(5), retryCount: 1)), waitForQueue: false)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(collection.phase == .ready, "a reconnect is not a failure")
        #expect(collection.rows.map(\.title) == ["Bins"])
        #expect(session.publications == published, "nothing runs while the socket is down")
        mock.setState(.connecting, waitForQueue: false)
        mock.setState(.authenticating, waitForQueue: false)
        mock.setState(.ready(version: "1.0-mock"), waitForQueue: false)

        // HAKit resends the subscription on the new socket; the server answers with the full list.
        await deliver {
            sent.initiated(.success(.empty))
            sent.handler(sent.cancellable, HAData(value: ["items": [["uid": "1", "summary": "Bins"], ["uid": "2", "summary": "Dishes"]]]))
        }
        #expect(await eventually { collection.rows.map(\.title) == ["Bins", "Dishes"] })
        #expect(collection.phase == .ready)
        #expect(mock.pendingSubscriptions.count == 1, "one subscription, never a second")
        #expect(mock.cancelledSubscriptions.isEmpty, "the session did not cancel and subscribe again")
        #expect(session.publications == published + 1, "one run for the one push")
        #expect(history.seen.allSatisfy { !$0.rows.isEmpty && $0.phase == .ready }, "the list never blanked or went stale: \(history.seen)")
    }

    // MARK: Timeout

    /// A service flow with `timeoutSeconds` 10 whose call never answers (HAKit dropped it across a socket reset).
    @Test func aCallThatNeverAnswersEndsAtTheFlowsTimeout() async throws {
        let sleeper = ManualSleeper()
        var asked: [Duration] = []
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(call: { _, _, _, _, timeout in
            asked.append(timeout)
            try await Task.sleep(for: .seconds(3600)); return .null
        }, sleep: { await sleeper.sleep(for: $0) })
        let session = ServerUIFlowSession(flow: try Self.serviceFlow(), collection: collection, host: host)
        session.start()
        #expect(await eventually { !sleeper.waiting.isEmpty })
        #expect(asked == [.seconds(10)], "the call is told the flow's own timeout")
        #expect(sleeper.waiting.map(\.duration) == [.seconds(10)], "the wait is the flow's timeoutSeconds")
        #expect(collection.phase == .loading)

        // The pull is waiting too: it ends with the timeout.
        let pull = Task { @MainActor in await session.refresh() }
        #expect(await eventually { sleeper.waiting.count == 2 })
        sleeper.fire(duration: .seconds(10))
        await pull.value
        #expect(collection.phase == .failed, "the list stops saying Loading")
        #expect(collection.rows.isEmpty)
    }

    @Test func aTimedOutRefreshKeepsTheLastGoodRowsAsStaleAndTheNextPullRecovers() async throws {
        let sleeper = ManualSleeper()
        var step = 0
        let one: JSONValue = .array([.object(["id": .string("a"), "title": .string("One")])])
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(call: { _, _, _, _, _ in
            step += 1
            if step == 2 { try await Task.sleep(for: .seconds(3600)) }
            return one
        }, sleep: { await sleeper.sleep(for: $0) })
        let session = ServerUIFlowSession(flow: try Self.serviceFlow(), collection: collection, host: host)
        session.start()
        #expect(await eventually { collection.phase == .ready })

        let pull = Task { @MainActor in await session.refresh() }
        #expect(await eventually { step == 2 && !sleeper.waiting.isEmpty })
        sleeper.fire(duration: .seconds(10))
        await pull.value
        #expect(collection.phase == .stale)
        #expect(collection.rows.map(\.title) == ["One"])

        await session.refresh()
        #expect(collection.phase == .ready)
        #expect(step == 3)
    }

    @Test func aFlowsTimeoutIsItsOwnClampedToTheSchemaRange() throws {
        #expect(try Self.serviceFlow().timeout == .seconds(10))
        #expect(try Self.todoFlow().timeout == nil)
    }

    // MARK: The clock

    @Observable final class Ticking {
        var clock = ServerUIClock(now: "2026-11-16T23:59:00", utcOffsetMinutes: 0, timeZone: "UTC")
        @ObservationIgnored var reads = 0
        func read() -> ServerUIClock { reads += 1; return clock }
    }

    /// A flow that reads `clock` runs again when the app's clock moves a minute, on the answer it already has: the service is called once.
    @Test func aFlowThatReadsTheClockRunsAgainWhenTheMinuteMovesWithoutCallingTheServiceAgain() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "ContractCorpus/accept/list-parts-row-action.json")
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: url))
        var found: ServerUIFlow?
        for case .pipeline("upcoming", let flow) in publication.document.dataSources { found = flow }
        let flow = try #require(found)
        #expect(flow.readsClock)
        let response: JSONValue = .object(["todo.demo_chores": .object(["items": .array([
            .object(["uid": "a", "summary": "Water", "status": "needs_action", "due": "2026-11-17"]),
        ])])])
        let ticking = Ticking()
        var calls = 0
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(call: { _, _, _, _, _ in calls += 1; return response },
                                    environment: { (ServerUIViewer(userId: "user-2", isAdmin: false, personEntityId: nil), nil) },
                                    clock: { ticking.read() })
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: host)
        session.start()
        #expect(await eventually { collection.rows.first?.subtitle == "Due tomorrow" })
        #expect(calls == 1)

        // Midnight: the app's clock publishes the new minute.
        ticking.clock = ServerUIClock(now: "2026-11-17T00:00:00", utcOffsetMinutes: 0, timeZone: "UTC")
        #expect(await eventually { collection.rows.first?.subtitle != "Due tomorrow" && collection.rows.first?.subtitle != nil })
        #expect(collection.rows.first?.subtitle == "Due today")
        #expect(calls == 1, "a tick never calls the service")

        // And it keeps watching: the next minute runs it again, and a stopped session does not.
        let published = session.publications
        ticking.clock = ServerUIClock(now: "2026-11-17T00:01:00", utcOffsetMinutes: 0, timeZone: "UTC")
        #expect(await eventually { session.publications == published + 1 })
        session.stop()
        ticking.clock = ServerUIClock(now: "2026-11-17T00:02:00", utcOffsetMinutes: 0, timeZone: "UTC")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(session.publications == published + 1)
        #expect(calls == 1)
    }

    private static func corpusFlow(_ file: String, _ id: String) throws -> ServerUIFlow {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "ContractCorpus/accept/\(file).json")
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: url))
        for case .pipeline(let source, let flow) in publication.document.dataSources where source == id { return flow }
        throw Boom()
    }

    private static let chores: JSONValue = .object(["todo.demo_chores": .object(["items": .array([
        .object(["uid": "a", "summary": "Water", "status": "needs_action", "due": "2026-11-17"]),
    ])])])

    /// A tick must not end the flow's watch on its entities: after it, a change to the watched entity still calls the service again.
    @Test func aTickKeepsTheEntityChangeWatchOfAServiceFlow() async throws {
        let flow = try Self.corpusFlow("list-parts-row-action", "upcoming")
        #expect(flow.readsClock && flow.refresh?.on.contains(.entityChange) == true)
        let ticking = Ticking()
        let light = Light()
        var calls = 0
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(call: { _, _, _, _, _ in calls += 1; return Self.chores },
                                    held: { _ in .init(state: light.state) },
                                    environment: { (ServerUIViewer(userId: "user-2", isAdmin: false, personEntityId: nil), nil) },
                                    clock: { ticking.read() })
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: host)
        session.start()
        #expect(await eventually { collection.phase == .ready && calls == 1 })

        ticking.clock = ServerUIClock(now: "2026-11-17T00:00:00", utcOffsetMinutes: 0, timeZone: "UTC")
        #expect(await eventually { collection.rows.first?.subtitle == "Due today" })
        #expect(calls == 1)

        light.state = "off"
        #expect(await eventually { calls == 2 }, "the watched entity still refreshes the flow after a tick")
        // And a second tick still re-dates the rows, without another call.
        ticking.clock = ServerUIClock(now: "2026-11-17T00:01:00", utcOffsetMinutes: 0, timeZone: "UTC")
        let published = session.publications
        #expect(await eventually { session.publications > published })
        #expect(calls == 2)
        session.stop()
    }

    /// A tick re-dates the rows but never turns an out-of-date list into a current one.
    @Test func aTickAfterATimedOutCallKeepsTheListStale() async throws {
        let flow = try Self.corpusFlow("list-parts-row-action", "upcoming")
        let sleeper = ManualSleeper()
        let ticking = Ticking()
        var step = 0
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(call: { _, _, _, _, _ in
            step += 1
            if step == 2 { try await Task.sleep(for: .seconds(3600)) }
            return Self.chores
        }, environment: { (ServerUIViewer(userId: "user-2", isAdmin: false, personEntityId: nil), nil) },
                                    clock: { ticking.read() }, sleep: { await sleeper.sleep(for: $0) })
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: host)
        session.start()
        #expect(await eventually { collection.phase == .ready })

        let pull = Task { @MainActor in await session.refresh() }
        #expect(await eventually { step == 2 && !sleeper.waiting.isEmpty })
        sleeper.fire(duration: .seconds(10))
        await pull.value
        #expect(collection.phase == .stale)

        ticking.clock = ServerUIClock(now: "2026-11-17T00:00:00", utcOffsetMinutes: 0, timeZone: "UTC")
        #expect(await eventually { collection.rows.first?.subtitle == "Due today" }, "the rows are re-dated")
        #expect(collection.phase == .stale, "no newer answer has come")

        await session.refresh()
        #expect(collection.phase == .ready, "a real answer clears it")
        session.stop()
    }

    @Test func aTickAfterARefusedSubscriptionKeepsTheListStale() async throws {
        let flow = try Self.corpusFlow("pipeline-overdue-chores", "overdue")
        #expect(flow.readsClock && flow.subscription != nil)
        let feed = FakeFlowFeed()
        let ticking = Ticking()
        ticking.clock = ServerUIClock(now: "2026-11-16T09:00:00", utcOffsetMinutes: 0, timeZone: "UTC")
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(feed: feed, environment: { (ServerUIViewer(userId: "user-2", isAdmin: false, personEntityId: nil), nil) },
                                    clock: { ticking.read() })
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: host)
        session.start()
        feed.send(.success(.object(["items": .array([.object(["uid": "a", "summary": "Bins", "status": "needs_action", "due": "2026-11-10"])])])))
        #expect(await eventually { collection.phase == .ready })
        let title = collection.rows.first?.subtitle

        feed.send(.failure(Boom()))
        #expect(await eventually { collection.phase == .stale })
        ticking.clock = ServerUIClock(now: "2026-11-17T09:00:00", utcOffsetMinutes: 0, timeZone: "UTC")
        #expect(await eventually { collection.rows.first?.subtitle != title })
        #expect(collection.phase == .stale, "the refused subscription has not recovered")

        feed.send(.success(.object(["items": .array([.object(["uid": "a", "summary": "Bins", "status": "needs_action", "due": "2026-11-10"])])])))
        #expect(await eventually { collection.phase == .ready })
        session.stop()
    }

    @Test func aFlowThatDoesNotReadTheClockNeverReadsIt() async throws {
        let ticking = Ticking()
        let collection = ServerUIRowCollection()
        let host = ServerUIFlowHost(call: { _, _, _, _, _ in .array([.object(["id": .string("a"), "title": .string("One")])]) }, clock: { ticking.read() })
        let session = ServerUIFlowSession(flow: try Self.serviceFlow(), collection: collection, host: host)
        session.start()
        #expect(await eventually { collection.phase == .ready })
        #expect(ticking.reads == 0, "no read, so the app's tick has nothing to keep alive")
        session.stop()
    }
}

@MainActor
final class ManualSleeper {
    struct Waiter {
        var duration: Duration
        var continuation: CheckedContinuation<Void, Never>
    }

    private(set) var waiting: [Waiter] = []

    func sleep(for duration: Duration) async {
        await withCheckedContinuation { continuation in
            waiting.append(Waiter(duration: duration, continuation: continuation))
        }
    }

    /// Resumes every parked sleep of `duration`.
    func fire(duration: Duration) {
        let due = waiting.filter { $0.duration == duration }
        waiting.removeAll { $0.duration == duration }
        for waiter in due { waiter.continuation.resume() }
    }
}
