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
}
