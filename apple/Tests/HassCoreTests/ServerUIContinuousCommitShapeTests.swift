import Foundation
import Testing
@testable import HassCore

struct ServerUIContinuousCommitShapeTests {
    @Test func policyShapeMatchesClosedCodes() {
        let cases: [(JSONValue, ServerUICompositionError.Code, String)] = [
            (.string("live"), .unknownVariant, ""), (.number(5), .invalidValue, ""),
            (.object([:]), .missingRequired, "/mode"), (.object(["mode": .number(5)]), .invalidValue, "/mode"),
            (.object(["mode": .string("turbo")]), .unknownVariant, "/mode"),
            (.object(["mode": .string("live")]), .missingRequired, "/intervalMs"),
            (.object(["mode": .string("live"), "intervalMs": .number(50)]), .limitExceeded, "/intervalMs"),
            (.object(["mode": .string("live"), "intervalMs": .number(150.5)]), .invalidValue, "/intervalMs"),
            (.object(["mode": .string("settle"), "quietMs": .number(50)]), .limitExceeded, "/quietMs")
        ]
        for (value, code, suffix) in cases {
            let issues = ServerUICompositionShape.issues(of: value, against: ServerUICompositionShape.commitPolicy, at: "/commit")
            #expect(issues.contains { $0.code == code && $0.pointer == "/commit" + suffix })
        }
    }

    @Test func decimalMinDeltaAndEveryDefaults() {
        #expect(ServerUICompositionShape.issues(of: .object(["mode": .string("live"), "intervalMs": .number(300), "minDelta": .number(0)]),
                                                against: ServerUICompositionShape.commitPolicy, at: "/commit")
            .contains { $0.code == .invalidValue && $0.pointer == "/commit/minDelta" })
        #expect(ServerUICompositionShape.issues(of: .object(["mode": .string("live"), "intervalMs": .number(300)]),
                                                against: ServerUICompositionShape.commitPolicy, at: "/commit").isEmpty)
        let bad = ServerUICompositionShape.issues(of: .object(["mode": .string("live"), "intervalMs": .number(50.5)]),
                                                  against: ServerUICompositionShape.commitPolicy, at: "/commit")
        #expect(bad.map(\.code).sorted { $0.rawValue < $1.rawValue } == [.invalidValue, .limitExceeded])
    }

    @Test func continuousActionCollapsesOnlyConditional() {
        let badLeaf = ServerUICompositionShape.issues(of: .object(["type": .string("zzz")]),
                                                       against: ServerUICompositionShape.continuousAction, at: "/slot")
        #expect(badLeaf == [.init(.unknownVariant, "/slot")])
        let badConditional = ServerUICompositionShape.issues(of: .object(["type": .string("conditional"), "cases": .array([]),
                                                                           "otherwise": .object(["type": .string("none")])]),
                                                              against: ServerUICompositionShape.continuousAction, at: "/slot")
        #expect(badConditional == [.init(.limitExceeded, "/slot/cases")])
    }
}
