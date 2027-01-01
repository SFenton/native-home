import Foundation
import Testing
@testable import HassCore

@Suite struct ServerUIRouteArgumentsTests {
    struct Reader: ServerUIReading {
        var viewer: ServerUIViewer? { nil }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
    }

    @Test func defaultsDoNotReplaceExplicitFrozenValues() {
        let parameter = ServerUIPresentArguments.Parameter(type: "string", default: .string("default"))
        let values = ServerUIPresentArguments.freeze(["id": .literal(.string("record"))], parameters: ["id": parameter], environment: Reader())
        #expect(values == ["id": .string("record")])
        #expect(ServerUIPresentArguments.freeze([:], parameters: ["id": parameter], environment: Reader()) == ["id": .string("default")])
        #expect(ServerUIPresentArguments.freeze([:], parameters: ["id": .init(type: "string")], environment: Reader()) == nil)
    }

    @Test func pagingDeduplicatesAndRejectsMissingIdentity() {
        let paging = ServerUIFlow.Paging(cursorField: "cursor", nextCursor: ["next"], identity: ["id"])
        var state = ServerUIFlowPaging()
        let a = JSONValue.object(["id": .string("a"), "name": .string("first")])
        let b = JSONValue.object(["id": .string("a"), "name": .string("second")])
        let first = state.merge([a], response: .object(["next": .string("cursor")]), paging: paging)
        #expect(first)
        #expect(state.next == .ready && state.cursor == .string("cursor"))
        let second = state.merge([b], response: .object(["next": .null]), paging: paging)
        #expect(second)
        #expect(state.records == [b] && state.next == .end)
        let invalid = state.merge([.object([:])], response: .null, paging: paging)
        #expect(!invalid)
    }
}
