import XCTest
@testable import HassCore

final class ServerUIActionEngineTests: XCTestCase {
    @MainActor
    func testTargetOptimisticControlAndMathUseScopedReader() async {
        struct Reader: ServerUIReading {
            var viewer: ServerUIViewer? { nil }
            var controlValue: JSONValue? { .number(32) }
            func viewerPersonState() -> ServerUIReadResult { .unavailable }
            func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        }
        var host = ServerUIActionHost { _ in .null }
        host.target = { $0 }
        let engine = ServerUIActionEngine(host: host)
        func entry(_ value: JSONValue, _ path: [String]) -> JSONValue {
            .object(["target": .object(["type": .string("ha-entity"), "sourceId": .string("media_player.demo_speaker"), "path": .array(path.map(JSONValue.string))]), "value": value, "revertMs": .number(100)])
        }
        let control = JSONValue.object(["type": .string("control")])
        let math = JSONValue.object(["type": .string("math"), "op": .string("divide"), "args": .array([control, .object(["type": .string("literal"), "value": .number(100)])])])
        var call = ServerUINormalizedCall(id: "site", domain: "script", service: "demo")
        call.optimistic = [entry(control, ["state"]), entry(math, ["attributes", "volume_level"])]
        let outcome = await engine.call(call, environment: Reader())
        XCTAssertEqual(outcome.state, .succeeded)
        XCTAssertEqual(engine.store.read(.entity("media_player.demo_speaker", ["state"])), .number(32))
        XCTAssertEqual(engine.store.read(.entity("media_player.demo_speaker", ["attributes", "volume_level"])), .number(0.32))
    }
    private struct RowReading: ServerUIReading {
        let item: JSONValue?
        var viewer: ServerUIViewer? { nil }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
    }

    @MainActor
    func testSequenceUsesCapturedRowReader() async {
        var sent: [JSONValue] = []
        let engine = ServerUIActionEngine(host: .init { call in sent.append(call.data); return .null })
        let item = JSONValue.object(["type": .string("item"), "path": .array([.string("id")])])
        let data = JSONValue.object(["type": .string("object"), "fields": .object(["id": item])])
        let steps: [JSONValue] = [.object(["type": .string("call-service"), "domain": .string("demo"), "service": .string("run"), "data": data])]
        let sequence = ServerUIActionSequence(evaluating: .object(["steps": .array(steps)]))
        let reader = RowReading(item: .object(["id": .string("row-0")]))
        let outcome = await engine.sequence(sequence, controlKey: "row", reader: reader)
        XCTAssertEqual(outcome.state, .succeeded)
        XCTAssertEqual(sent, [.object(["id": .string("row-0")])])
    }

    @MainActor
    func testCapturedOriginSurvivesDismissalDuringAwait() async {
        var current = "sheet-a:frame-0"
        let captured = current
        var refreshed = ""
        let origin = ServerUIActionEngine.Origin(pipelineKey: { id in "\(id):\(captured)" }, refresh: { target in refreshed = target["sourceId"]?.string ?? "" })
        let task = Task { @MainActor in
            await ServerUIActionEngine.$origin.withValue(origin) {
                try? await Task.sleep(for: .milliseconds(20))
                return ServerUIActionEngine.origin?.pipelineKey("flow")
            }
        }
        current = "sheet-b:frame-1"
        let key = await task.value
        XCTAssertEqual(key, "flow:sheet-a:frame-0")
        try? await origin.refresh(.object(["sourceId": .string("flow")]))
        XCTAssertEqual(refreshed, "flow")
    }
    @MainActor
    private final class Clock: RevertScheduler {
        final class Work: ScheduledWork { var cancelled = false; func cancel() { cancelled = true } }
        var now = 0
        var tasks: [(Int, Work, @MainActor () -> Void)] = []
        func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
            let parts = delay.components, item = Work()
            tasks.append((now + Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000), item, work))
            return item
        }
        func advance(_ ms: Int) {
            let end = now + ms
            for (at, item, work) in tasks.sorted(by: { $0.0 < $1.0 }) where at <= end && !item.cancelled {
                now = at; work(); item.cancelled = true
            }
            now = end
        }
    }

    @MainActor
    func testDuplicateControlsAndSynchronousSettlement() async {
        let host = ServerUIActionHost { _ in .object(["id": .number(42)]) }
        let engine = ServerUIActionEngine(host: host)
        let call = ServerUINormalizedCall(id: "operation", domain: "script", service: "demo_action")
        let first = await engine.call(call, controlKey: "first")
        XCTAssertEqual(first.state, .succeeded)
        XCTAssertEqual(first.result?["id"], .number(42))
        XCTAssertFalse(engine.isSending("first"))
        let second = await engine.call(call, controlKey: "second")
        XCTAssertEqual(second.state, .succeeded)
        XCTAssertEqual(engine.state("first"), .succeeded)
    }

    @MainActor
    func testCancellingTheCallerReleasesTheTimedWorkWithoutWaitingForItsTimeout() async {
        var started = false
        let host = ServerUIActionHost { _ in
            started = true
            try await Task.sleep(for: .seconds(60))
            return .null
        }
        let engine = ServerUIActionEngine(host: host)
        var call = ServerUINormalizedCall(id: "operation", domain: "script", service: "demo_action")
        call.timeoutMs = 60_000
        let caller = Task { await engine.call(call) }
        for _ in 0..<100 where !started { await Task.yield() }
        XCTAssertTrue(started)
        caller.cancel()
        let result = await caller.value
        XCTAssertEqual(result.state, .superseded)
        XCTAssertFalse(engine.isSending("operation"))
    }

    @MainActor
    func testRejectedLayerDoesNotRemoveAnotherControl() async {
        let store = GenericOptimisticStore()
        let host = ServerUIActionHost { call in if call.service == "demo_fail" { throw ServerUIActionFailure.rejected }; return .null }
        let engine = ServerUIActionEngine(host: host, store: store)
        let ownerA = ServerUIOptimisticOwner("node", "a", 1), ownerB = ServerUIOptimisticOwner("node", "b", 1)
        store.commit(.init(target: .entity("demo_entity", ["state"]), owner: ownerA, value: .string("on")), live: .string("off"))
        store.commit(.init(target: .entity("demo_entity", ["state"]), owner: ownerB, value: .string("off")), live: .string("on"))
        store.reject(ownerA)
        XCTAssertEqual(store.entity("demo_entity"), .string("off"))
        let call = ServerUINormalizedCall(id: "failure", domain: "script", service: "demo_fail")
        let outcome = await engine.call(call)
        XCTAssertEqual(outcome.state, .failed)
        XCTAssertFalse(engine.isSending("failure"))
    }

    @MainActor
    func testLocalCommitAndCompareAndSetRollback() {
        let store = GenericOptimisticStore()
        var base: JSONValue? = .bool(false)
        store.localValue = { _ in base }
        store.setLocal = { _, value in base = value }
        let owner = ServerUIOptimisticOwner("node", "control", 1)
        store.commit(.init(target: .local("demo"), owner: owner, value: .bool(true)), live: base)
        XCTAssertEqual(store.read(.local("demo")), .bool(true))
        XCTAssertEqual(base, .bool(false))
        store.accepted(owner)
        XCTAssertEqual(base, .bool(true))
        store.rollback(owner)
        XCTAssertEqual(base, .bool(false))
    }

    @MainActor
    func testPipelineProjectionDoesNotMutateRows() {
        let store = GenericOptimisticStore()
        let rows: [JSONValue] = [.object(["id": .string("demo"), "name": .string("before")])]
        let owner = ServerUIOptimisticOwner("node", "control", 1)
        store.commit(.init(target: .pipeline("source", "id", .string("demo")), owner: owner,
                           value: .object(["name": .string("after")]), op: "patch"), live: nil)
        XCTAssertEqual(store.project("source", rows)[0]["name"], .string("after"))
        XCTAssertEqual(rows[0]["name"], .string("before"))
        store.reject(owner)
        XCTAssertEqual(store.project("source", rows), rows)
    }

    @MainActor
    func testSequenceRollbackUsesTheHostLocalState() async {
        var local: JSONValue? = .string("before")
        var host = ServerUIActionHost { _ in .null }
        host.localValue = { _ in local }
        host.setLocal = { _, value in local = value; return true }
        let engine = ServerUIActionEngine(host: host)
        let sequence = ServerUIActionSequence(evaluating: .object([
            "steps": .array([.object(["type": .string("set-local"), "stateId": .string("value"),
                "value": .object(["type": .string("literal"), "value": .string("after")])])]),
            "undo": .object(["message": .object(["type": .string("literal"), "value": .string("Done")]), "rollback": .bool(true)])
        ]))
        var undo: (@MainActor () async -> Void)?
        let outcome = await engine.sequence(sequence, controlKey: "control") { _, _, _, action in undo = action }
        XCTAssertEqual(outcome.state, .succeeded)
        XCTAssertEqual(local, .string("after"))
        await undo?()
        XCTAssertEqual(local, .string("before"))
    }

    @MainActor
    func testSensitiveUndoPromptsBeforeSendingAndRejectionSendsNothing() async {
        var sent: [String] = [], prompts: [String] = []
        var host = ServerUIActionHost { call in sent.append(call.id); return .null }
        host.confirm = { step, _ in prompts.append(step["id"]?.string ?? ""); return false }
        let engine = ServerUIActionEngine(host: host)
        let sequence = ServerUIActionSequence(evaluating: .object([
            "steps": .array([.object(["type": .string("call-service"), "id": .string("first"), "domain": .string("script"), "service": .string("demo_action")])]),
            "undo": .object([
                "message": .object(["type": .string("literal"), "value": .string("Changed.")]),
                "action": .object(["steps": .array([.object([
                    "type": .string("call-service"), "id": .string("unlock"), "domain": .string("lock"), "service": .string("unlock"),
                    "confirmation": .object(["type": .string("additional"), "style": .string("alert"), "title": .string("Unlock?"),
                                             "confirmLabel": .string("Unlock"), "cancelLabel": .string("Cancel"), "destructive": .bool(true)])
                ])])])
            ])
        ]))
        var undo: (@MainActor () async -> Void)?
        let outcome = await engine.sequence(sequence, controlKey: "control") { _, _, _, action in undo = action }
        XCTAssertEqual(outcome.state, .succeeded)
        XCTAssertEqual(sent, ["first"])
        XCTAssertNotNil(undo)
        await undo?()
        XCTAssertEqual(prompts, ["unlock"])
        XCTAssertEqual(sent, ["first"])
    }

    @MainActor
    func testSequencePromptIsReentrantButNotSendingAndInnerWireIsSending() async {
        var prompt: CheckedContinuation<Bool, Never>?
        var wire: CheckedContinuation<JSONValue, Never>?
        var host = ServerUIActionHost { _ in await withCheckedContinuation { wire = $0 } }
        host.confirm = { _, _ in await withCheckedContinuation { prompt = $0 } }
        let engine = ServerUIActionEngine(host: host)
        let sequence = ServerUIActionSequence(evaluating: .object(["steps": .array([
            .object(["type": .string("confirm"), "title": .string("Open?"), "confirmLabel": .string("Open")]),
            .object(["type": .string("call-service"), "id": .string("open"), "domain": .string("cover"), "service": .string("open_cover")])
        ])]))
        let first = Task { await engine.sequence(sequence, controlKey: "door") }
        for _ in 0..<100 where prompt == nil { await Task.yield() }
        XCTAssertNotNil(prompt); XCTAssertFalse(engine.isSending("door")); XCTAssertFalse(engine.isSending(node: "door"))
        let duplicate = await engine.sequence(sequence, controlKey: "door")
        XCTAssertEqual(duplicate.state, .ignored)
        prompt?.resume(returning: true)
        for _ in 0..<100 where wire == nil { await Task.yield() }
        XCTAssertNotNil(wire); XCTAssertTrue(engine.isSending("door/open")); XCTAssertTrue(engine.isSending(node: "door"))
        wire?.resume(returning: .null)
        let outcome = await first.value
        XCTAssertEqual(outcome.state, .succeeded); XCTAssertFalse(engine.isSending(node: "door"))
    }

    @MainActor
    func testClearingAnAwaitingSequenceDoesNotReleaseANewerPrompt() async {
        var prompts: [CheckedContinuation<Bool, Never>] = []
        var host = ServerUIActionHost { _ in .null }
        host.confirm = { _, _ in await withCheckedContinuation { prompts.append($0) } }
        let engine = ServerUIActionEngine(host: host)
        let sequence = ServerUIActionSequence(evaluating: .object(["steps": .array([
            .object(["type": .string("confirm"), "title": .string("Open?"), "confirmLabel": .string("Open")])
        ])]))
        let first = Task { await engine.sequence(sequence, controlKey: "door") }
        for _ in 0..<100 where prompts.count < 1 { await Task.yield() }
        engine.clear()
        let second = Task { await engine.sequence(sequence, controlKey: "door") }
        for _ in 0..<100 where prompts.count < 2 { await Task.yield() }
        prompts[0].resume(returning: true)
        let old = await first.value
        XCTAssertEqual(old.state, .cancelled)
        let duplicate = await engine.sequence(sequence, controlKey: "door")
        XCTAssertEqual(duplicate.state, .ignored)
        prompts[1].resume(returning: true)
        let current = await second.value
        XCTAssertEqual(current.state, .succeeded)
    }

    @MainActor
    func testUndoRollbackIsolatesSequenceOwnersOnOneVisualSite() async {
        var values: [String: JSONValue] = ["a": .bool(false), "b": .bool(false)]
        var host = ServerUIActionHost { _ in .null }
        host.localValue = { values[$0] }
        host.setLocal = { values[$0] = $1; return true }
        let store = GenericOptimisticStore()
        let engine = ServerUIActionEngine(host: host, store: store)
        let entity = "demo_entity"
        let base: [JSONValue] = [.object(["id": .string("one"), "title": .string("base")])]
        var offers: [String: @MainActor () async -> Void] = [:]
        for id in ["a", "b"] {
            let sequence = ServerUIActionSequence(evaluating: .object([
                "steps": .array([
                    .object(["type": .string("set-local"), "stateId": .string(id), "value": .object(["type": .string("boolean"), "value": .bool(true)])]),
                    .object(["type": .string("show"), "optimistic": .array([.object([
                        "target": .object(["type": .string("pipeline-item"), "sourceId": .string("rows"), "key": .object(["field": .string("id"), "value": .object(["type": .string("literal"), "value": .string("one")])])]),
                        "op": .string("patch"), "fields": .object(["title": .object(["type": .string("literal"), "value": .string(id)])]), "revertMs": .number(1000)
                    ])])])
                ]),
                "undo": .object(["message": .object(["type": .string("literal"), "value": .string("Changed.")]), "rollback": .bool(true)])
            ]))
            let outcome = await engine.sequence(sequence, controlKey: id, visualSite: "site") { _, _, _, action in offers[id] = action }
            XCTAssertEqual(outcome.state, .succeeded)
            store.commit(.init(target: .entity(entity, ["state"]), owner: .init("site", id, 1), value: .string(id == "a" ? "on" : "off"), clearOn: .confirmation), live: .string("unknown"))
        }
        XCTAssertEqual(values["a"], .bool(true))
        XCTAssertEqual(values["b"], .bool(true))
        XCTAssertEqual(store.project("rows", base)[0]["title"], .string("b"))
        await offers["b"]?()
        XCTAssertEqual(values["a"], .bool(true))
        XCTAssertEqual(values["b"], .bool(false))
        XCTAssertEqual(store.entity(entity), .string("on"))
        XCTAssertEqual(store.project("rows", base)[0]["title"], .string("a"))
        await offers["a"]?()
        XCTAssertEqual(values["a"], .bool(false))
        XCTAssertNil(store.entity(entity))
        XCTAssertEqual(store.project("rows", base), base)
    }

    @MainActor
    func testRefreshDeadlinesContinueBestEffortAndHaltRequired() async {
        let clock = Clock()
        var values: [String: JSONValue] = [:]
        var host = ServerUIActionHost { _ in .null }
        host.later = { ms, work in clock.schedule(after: .milliseconds(ms), work) }
        host.refresh = { _ in try await Task.sleep(for: .seconds(3600)) }
        host.setLocal = { values[$0] = $1; return true }
        let engine = ServerUIActionEngine(host: host)
        func sequence(_ key: String, timeout: Int? = nil, required: Bool = false) -> ServerUIActionSequence {
            var refresh: [String: JSONValue] = ["type": .string("refresh"), "target": .object(["sourceId": .string("rows")])]
            if let timeout { refresh["timeoutSeconds"] = .number(Double(timeout)) }
            if required { refresh["required"] = .bool(true) }
            return .init(evaluating: .object(["steps": .array([
                .object(refresh),
                .object(["type": .string("set-local"), "stateId": .string(key), "value": .object(["type": .string("boolean"), "value": .bool(true)])])
            ])]))
        }
        func flush() async { for _ in 0..<20 { await Task.yield() } }
        let bestEffort = Task { @MainActor in await engine.sequence(sequence("best", timeout: 1), controlKey: "best") }
        await flush()
        clock.advance(999); await flush()
        XCTAssertNil(values["best"])
        clock.advance(1); await flush()
        let continued = await bestEffort.value
        XCTAssertEqual(continued.state, .succeeded)
        XCTAssertEqual(values["best"], .bool(true))

        let required = Task { @MainActor in await engine.sequence(sequence("required", required: true), controlKey: "required") }
        await flush()
        clock.advance(9999); await flush()
        XCTAssertNil(values["required"])
        clock.advance(1); await flush()
        let halted = await required.value
        XCTAssertEqual(halted.state, .failed)
        XCTAssertNil(values["required"])
    }

    @MainActor
    func testRefreshDeadlineInsideCallErrorBranchHonorsContinueAndHalt() async {
        let clock = Clock()
        var values: [String: JSONValue] = [:]
        var host = ServerUIActionHost { _ in throw ServerUIActionFailure.rejected }
        host.later = { ms, work in clock.schedule(after: .milliseconds(ms), work) }
        host.refresh = { _ in try await Task.sleep(for: .seconds(3600)) }
        host.setLocal = { values[$0] = $1; return true }
        let engine = ServerUIActionEngine(host: host)
        func set(_ id: String) -> JSONValue {
            .object(["type": .string("set-local"), "stateId": .string(id), "value": .object(["type": .string("boolean"), "value": .bool(true)])])
        }
        func sequence(_ key: String, required: Bool) -> ServerUIActionSequence {
            var refresh: [String: JSONValue] = ["type": .string("refresh"), "target": .object(["sourceId": .string("rows")]), "timeoutSeconds": .number(1)]
            if required { refresh["required"] = .bool(true) }
            return .init(evaluating: .object(["steps": .array([
                .object(["type": .string("call-service"), "id": .string("first"), "domain": .string("script"), "service": .string("demo"),
                         "onError": .object(["steps": .array([.object(refresh), set("\(key)-branch")]), "then": .string("continue")])]),
                set("\(key)-after")
            ])]))
        }
        func flush() async { for _ in 0..<20 { await Task.yield() } }
        let continued = Task { @MainActor in await engine.sequence(sequence("best", required: false), controlKey: "best") }
        await flush(); clock.advance(1000); await flush()
        let best = await continued.value
        XCTAssertEqual(best.state, .succeeded)
        XCTAssertEqual(values["best-branch"], .bool(true))
        XCTAssertEqual(values["best-after"], .bool(true))

        let halted = Task { @MainActor in await engine.sequence(sequence("required", required: true), controlKey: "required") }
        await flush(); clock.advance(1000); await flush()
        let failed = await halted.value
        XCTAssertEqual(failed.state, .failed)
        XCTAssertNil(values["required-branch"])
        XCTAssertNil(values["required-after"])
    }
}
