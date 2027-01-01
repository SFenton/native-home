import XCTest
@testable import HassCore

final class GenericOptimisticStoreTests: XCTestCase {
    @MainActor
    func testOlderFailureRevealsNewerLayerAndDoesNotMarkFailure() {
        let store = GenericOptimisticStore()
        let old = ServerUIOptimisticOwner("node", "control", 1)
        let new = ServerUIOptimisticOwner("node", "control", 2)
        store.commit(.init(target: .entity("demo", ["state"]), owner: old, value: .string("on")), live: .string("off"))
        store.commit(.init(target: .entity("demo", ["state"]), owner: new, value: .string("off")), live: .string("on"))
        store.reject(old)
        XCTAssertEqual(store.entity("demo"), .string("off"))
        XCTAssertFalse(store.isFailed("node"))
    }

    @MainActor
    func testPipelinePublicationClearsOnlyTheAcceptedLayer() {
        let store = GenericOptimisticStore()
        let owner = ServerUIOptimisticOwner("node", "control", 1)
        let base: [JSONValue] = [.object(["id": .string("row"), "title": .string("before")])]
        store.commit(.init(target: .pipeline("source", "id", .string("row")), owner: owner,
                           value: .object(["title": .string("after")]), op: "patch"), live: nil)
        store.sourcePublished("source", base)
        XCTAssertEqual(store.project("source", base)[0]["title"], .string("after"))
        store.accepted(owner)
        store.sourcePublished("source", base)
        XCTAssertEqual(store.project("source", base)[0]["title"], .string("before"))
    }

    @MainActor
    func testAcceptedAttributeAndConfirmationPatchRetainUntilMatchingLiveValues() {
        let store = GenericOptimisticStore()
        let owner = ServerUIOptimisticOwner("node", "control", 1)
        let entity = "demo_entity"
        store.commit(.init(target: .entity(entity, ["attributes", "level"]), owner: owner, value: .number(100),
                           clearOn: .confirmation, revertMs: 1000), live: .number(10))
        let base: [JSONValue] = [.object(["id": .string("row"), "title": .string("before")])]
        store.commit(.init(target: .pipeline("source", "id", .string("row")), owner: owner,
                           value: .object(["title": .string("after")]), op: "patch", clearOn: .confirmation), live: nil)
        store.accepted(owner)
        XCTAssertEqual(store.entity(entity, ["attributes", "level"]), .number(100))
        XCTAssertEqual(store.project("source", base)[0]["title"], .string("after"))
        store.live(.entity(entity, ["attributes", "level"]), .number(50))
        store.sourcePublished("source", base)
        XCTAssertEqual(store.entity(entity, ["attributes", "level"]), .number(100))
        XCTAssertEqual(store.project("source", base)[0]["title"], .string("after"))
        store.live(.entity(entity, ["attributes", "level"]), .number(100))
        store.sourcePublished("source", [.object(["id": .string("row"), "title": .string("after")])])
        XCTAssertNil(store.entity(entity, ["attributes", "level"]))
        XCTAssertEqual(store.project("source", base)[0]["title"], .string("before"))
    }

    @MainActor
    func testRollbackIsolatesLocalSnapshotsEntityAndPipelineLayersOnTheSameSite() {
        let store = GenericOptimisticStore()
        var values: [String: JSONValue] = ["a": .bool(false), "b": .bool(false)]
        store.localValue = { values[$0] }
        store.setLocal = { values[$0] = $1 }
        let a = ServerUIOptimisticOwner("site", "a", 1), b = ServerUIOptimisticOwner("site", "b", 1)
        let entity = "demo_entity", pipeline = ServerUIOptimisticTarget.pipeline("rows", "id", .string("one"))
        let base: [JSONValue] = [.object(["id": .string("one"), "title": .string("base")])]
        for (owner, id, value) in [(a, "a", "on"), (b, "b", "off")] {
            store.snapshot(owner, state: id, before: .bool(false), after: .bool(true))
            values[id] = .bool(true)
            store.commit(.init(target: .entity(entity, ["state"]), owner: owner, value: .string(value), clearOn: .confirmation), live: .string("unknown"))
            store.commit(.init(target: pipeline, owner: owner, value: .object(["title": .string(id)]), op: "patch", clearOn: .confirmation), live: nil)
        }
        XCTAssertEqual(store.entity(entity), .string("off"))
        XCTAssertEqual(store.project("rows", base)[0]["title"], .string("b"))
        store.rollback(b)
        XCTAssertEqual(values["a"], .bool(true))
        XCTAssertEqual(values["b"], .bool(false))
        XCTAssertEqual(store.entity(entity), .string("on"))
        XCTAssertEqual(store.project("rows", base)[0]["title"], .string("a"))
        XCTAssertTrue(store.isPending("site"))
        store.rollback(a)
        XCTAssertEqual(values["a"], .bool(false))
        XCTAssertNil(store.entity(entity))
        XCTAssertEqual(store.project("rows", base), base)
        XCTAssertFalse(store.isPending("site"))
    }

    @MainActor
    func testAcceptanceRejectionAndGenerationsAreScopedBySiteAndControl() {
        let store = GenericOptimisticStore()
        let a = ServerUIOptimisticOwner("site", "a", 1), b = ServerUIOptimisticOwner("site", "b", 1)
        let target = ServerUIOptimisticTarget.pipeline("rows", "id", .string("one"))
        let base: [JSONValue] = [.object(["id": .string("one"), "title": .string("base")])]
        store.commit(.init(target: target, owner: a, value: .object(["title": .string("a")]), op: "patch", clearOn: .confirmation), live: nil)
        store.commit(.init(target: target, owner: b, value: .object(["title": .string("b")]), op: "patch", clearOn: .confirmation), live: nil)
        store.accepted(a)
        store.sourcePublished("rows", [.object(["id": .string("one"), "title": .string("a")])])
        XCTAssertEqual(store.project("rows", base)[0]["title"], .string("b"))
        store.reject(b)
        XCTAssertEqual(store.project("rows", base), base)
        XCTAssertTrue(store.isFailed("site"))

        let first = ServerUIOptimisticOwner("first", "same", 1), second = ServerUIOptimisticOwner("second", "same", 2)
        store.commit(.init(target: .entity("demo_entity", ["state"]), owner: first, value: .string("on")), live: .string("off"))
        store.commit(.init(target: .entity("demo_entity", ["state"]), owner: second, value: .string("off")), live: .string("on"))
        store.reject(first)
        XCTAssertEqual(store.entity("demo_entity"), .string("off"))
        XCTAssertTrue(store.isFailed("first"))
        XCTAssertFalse(store.isFailed("second"))
        XCTAssertTrue(store.isPending("second"))
    }

    @MainActor
    func testRepeatedSnapshotsRollBackInReverseWithoutCrossingInterveningChanges() {
        let store = GenericOptimisticStore()
        var value: JSONValue? = .bool(true)
        store.localValue = { _ in value }
        store.setLocal = { _, next in value = next }
        let owner = ServerUIOptimisticOwner("site", "a", 1)
        store.snapshot(owner, state: "a", before: .bool(true), after: .bool(false))
        store.snapshot(owner, state: "a", before: .bool(false), after: .bool(true))
        store.rollback(owner)
        XCTAssertEqual(value, .bool(true))
        store.snapshot(owner, state: "a", before: .bool(false), after: .bool(true))
        value = .string("changed")
        store.rollback(owner)
        XCTAssertEqual(value, .string("changed"))
    }
}
