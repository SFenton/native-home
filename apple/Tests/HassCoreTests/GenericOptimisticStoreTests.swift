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
}
