import XCTest
import HassCore
@testable import HassUI

@MainActor
final class ServerUIRepeatCollectionHostedTests: XCTestCase {
    func testUndoKeepsRowVisibleUntilRepublish() {
        let store = GenericOptimisticStore()
        let owner = ServerUIOptimisticOwner("repeat", "remove", 1)
        let row = JSONValue.object(["id": .string("row")])
        store.rows = { _ in [row] }
        store.commit(.init(target: .pipeline("flow", "id", .string("row")), owner: owner, value: .null, op: "remove", revertMs: 15000, holdMs: 5000), live: row)
        store.beginUndo([owner])
        XCTAssertEqual(store.project("flow", [row]), [row])
        store.endUndo([owner], succeeded: true)
        XCTAssertEqual(store.project("flow", [row]), [row])
    }
}
