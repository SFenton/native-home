import XCTest
@testable import HassCore

final class ServerUIActionEngineTests: XCTestCase {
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
}
