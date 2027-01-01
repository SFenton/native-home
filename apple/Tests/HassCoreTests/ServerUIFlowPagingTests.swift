import Foundation
@testable import HassCore
import Testing

struct ServerUIFlowPagingTests {
    @Test func mergesIdentityKeepsOrderAndStopsRepeatedCursor() {
        var paging = ServerUIFlowPaging()
        let definition = ServerUIFlow.Paging(cursorField: "cursor", nextCursor: ["next"], hasMore: ["more"], identity: ["id"])
        let first = JSONValue.object(["id": .string("a"), "value": .number(1)])
        let second = JSONValue.object(["id": .string("b")])
        let merged = paging.merge([first], response: .object(["next": .string("one"), "more": .bool(true)]), paging: definition)
        #expect(merged)
        #expect(paging.next == .ready)
        let updated = paging.merge([second, .object(["id": .string("a"), "value": .number(2)])], response: .object(["next": .string("one"), "more": .bool(true)]), paging: definition)
        #expect(updated)
        #expect(paging.records.map { $0["id"]?.string } == ["a", "b"])
        #expect(paging.records.first?["value"]?.number == 2)
        #expect(paging.next == .error)
    }

    @Test func missingIdentityAndCursorAreErrors() {
        var paging = ServerUIFlowPaging()
        let definition = ServerUIFlow.Paging(cursorField: "cursor", nextCursor: ["next"], hasMore: ["more"], identity: ["id"])
        let invalid = paging.merge([.object([:])], response: .null, paging: definition)
        #expect(!invalid)
        let missing = paging.merge([], response: .object(["more": .bool(true)]), paging: definition)
        #expect(missing)
        #expect(paging.next == .error)
    }
}
