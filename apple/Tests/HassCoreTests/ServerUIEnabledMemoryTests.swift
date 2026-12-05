import Testing
@testable import HassCore

private struct EnabledMemoryReader: ServerUIReading {
    var state: String?
    var item: JSONValue?
    var index: Int?
    var viewer: ServerUIViewer? { nil }

    func read(sourceId: String, path: [String]) -> ServerUIReadResult {
        state.map { .value(.string($0)) } ?? .unavailable
    }

    func viewerPersonState() -> ServerUIReadResult { .unavailable }
}

@MainActor
private final class EnabledMemoryPageLifetime {
    let memory = ServerUIEnabledMemory()
}

private final class WeakEnabledMemoryPageLifetime {
    weak var value: EnabledMemoryPageLifetime?

    init(_ value: EnabledMemoryPageLifetime) {
        self.value = value
    }
}

@Suite @MainActor struct ServerUIEnabledMemoryLifetimeTests {
    private let rule = ServerUIEnabledRule(
        condition: .state(sourceId: "fan", path: ["state"], values: ["on"]),
        whenUnknown: .keep)
    private let cellRule = ServerUIEnabledRule(
        condition: .compare(.eq, left: .item(path: ["label"]),
                            right: .read(sourceId: "fan", path: ["state"], as: .string)),
        whenUnknown: .keep)

    @Test func knownToUnknownKeepsExactlyOneAnswerPerCell() {
        let first = ServerUIEnabledMemory()
        let peer = ServerUIEnabledMemory()
        #expect(first.isEnabled(rule, id: "row", in: EnabledMemoryReader(state: "on")))
        #expect(!peer.isEnabled(rule, id: "row", in: EnabledMemoryReader(state: "off")))
        #expect(first.rememberedAnswerCount == 1)
        #expect(peer.rememberedAnswerCount == 1)

        #expect(first.isEnabled(rule, id: "row", in: EnabledMemoryReader()))
        #expect(!peer.isEnabled(rule, id: "row", in: EnabledMemoryReader()))
        #expect(first.rememberedAnswerCount == 1)
        #expect(peer.rememberedAnswerCount == 1)
    }

    @Test func presentMissingFieldIsFalseButUnavailableReadIsUnknown() {
        let memory = ServerUIEnabledMemory()
        let missingField = EnabledMemoryReader(
            state: "on", item: .object([:]), index: 0)
        #expect(cellRule.condition.evaluate(missingField) == .no)
        #expect(!memory.isEnabled(cellRule, id: "row", in: missingField))

        let unavailableRead = EnabledMemoryReader(
            item: .object(["label": .string("off")]), index: 0)
        #expect(cellRule.condition.evaluate(unavailableRead) == .unknown)
        #expect(!memory.isEnabled(cellRule, id: "row", in: unavailableRead))
        #expect(memory.rememberedAnswerCount == 1)
    }

    @Test func noRuleAndExplicitUnknownPoliciesKeepTheirContract() {
        let unavailable = EnabledMemoryReader()
        let memory = ServerUIEnabledMemory()
        #expect(memory.isEnabled(nil, id: "none", in: unavailable))
        let enabled = ServerUIEnabledRule(condition: rule.condition, whenUnknown: .enabled)
        #expect(memory.isEnabled(enabled, id: "enabled", in: unavailable))
        let disabled = ServerUIEnabledRule(condition: rule.condition, whenUnknown: .disabled)
        #expect(rule.condition.evaluate(unavailable) == .unknown)
        #expect(!disabled.isEnabled(previous: nil, in: unavailable))
        #expect(!memory.isEnabled(disabled, id: "disabled", in: unavailable))
        #expect(memory.isEnabled(rule, id: "keep", in: unavailable))
        #expect(memory.rememberedAnswerCount == 0)
    }

    @Test func twoVisitsAndBothCellOrdersKeepIndependentAnswers() {
        for visit in 0..<2 {
            for order in [[0, 1], [1, 0]] {
                let memories = [ServerUIEnabledMemory(), ServerUIEnabledMemory()]
                for index in order {
                    let label = index == 0 ? "off" : "on"
                    let known = EnabledMemoryReader(
                        state: "on", item: .object(["label": .string(label)]), index: index)
                    #expect(memories[index].isEnabled(
                        cellRule, id: "cell-\(visit)-\(index)", in: known) == (index == 1))
                }
                for index in order {
                    let label = index == 0 ? "off" : "on"
                    let unknown = EnabledMemoryReader(
                        item: .object(["label": .string(label)]), index: index)
                    #expect(memories[index].isEnabled(
                        cellRule, id: "cell-\(visit)-\(index)", in: unknown) == (index == 1))
                    #expect(memories[index].rememberedAnswerCount == 1)
                }
            }
        }
    }

    @Test func aToBToAUsesAThirdOwnershipAndNeverBorrowsTheOldAnswer() {
        let firstA = ServerUIEnabledMemory()
        #expect(!firstA.isEnabled(rule, id: "row", in: EnabledMemoryReader(state: "off")))

        let b = ServerUIEnabledMemory()
        #expect(b.isEnabled(rule, id: "row", in: EnabledMemoryReader(state: "on")))

        let secondA = ServerUIEnabledMemory()
        #expect(ObjectIdentifier(firstA) != ObjectIdentifier(secondA))
        #expect(secondA.isEnabled(rule, id: "row", in: EnabledMemoryReader()))
        #expect(secondA.rememberedAnswerCount == 0)
        #expect(!firstA.isEnabled(rule, id: "row", in: EnabledMemoryReader()))
        #expect(b.isEnabled(rule, id: "row", in: EnabledMemoryReader()))
    }

    @Test func retainedPagesKeepTheirAnswerAndRepeatedRetirementReleasesIt() {
        let retained = EnabledMemoryPageLifetime()
        #expect(retained.memory.isEnabled(rule, id: "retained", in: EnabledMemoryReader(state: "on")))
        #expect(retained.memory.isEnabled(rule, id: "retained", in: EnabledMemoryReader()))
        #expect(retained.memory.rememberedAnswerCount == 1)

        var page: EnabledMemoryPageLifetime?
        var retired: [WeakEnabledMemoryPageLifetime] = []
        for visit in 0..<256 {
            if let page { retired.append(.init(page)) }
            page = EnabledMemoryPageLifetime()
            #expect(page?.memory.isEnabled(rule, id: "visit-\(visit)",
                                          in: EnabledMemoryReader(state: "on")) == true)
            #expect(page?.memory.rememberedAnswerCount == 1)
        }
        if let page { retired.append(.init(page)) }
        page = nil
        #expect(retired.count == 256)
        #expect(retired.allSatisfy { $0.value == nil })
        #expect(retained.memory.rememberedAnswerCount == 1)
    }
}
