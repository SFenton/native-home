import Foundation
import Testing
@testable import HassDesign

struct DialControlEditorTests {
    private let source = DialControlMath.Input(
        range: .init(min: 60, max: 80, step: 0.5),
        stoppers: [
            .init(id: "low", value: 68),
            .init(id: "high", value: 75),
        ],
        between: .init(rule: .stop, gap: .number(5)))
    private let start = Date(timeIntervalSince1970: 0)

    @Test func pendingValuesRemainUntilTheSourceMoves() {
        var editor = DialControlEditor()
        let commit = editor.endDrag(source, id: "low", raw: 69, now: start)
        #expect(commit == .init(id: "low", values: ["low": 69, "high": 75]))
        #expect(editor.displayed(source).stoppers.first?.value == 69)

        var echoed = source
        echoed.stoppers[0].value = 68.5
        #expect(editor.displayed(echoed).stoppers.first?.value == 68.5)
    }

    @Test func aMatchingFailureRollsBackAndPermitsRetry() {
        var editor = DialControlEditor()
        #expect(editor.endDrag(source, id: "low", raw: 69, now: start) != nil)
        editor.rollBack(id: "low", value: 69)
        #expect(editor.displayed(source).stoppers.first?.value == 68)
        #expect(editor.endDrag(source, id: "low", raw: 69, now: start.addingTimeInterval(0.1)) != nil)
    }

    @Test func lateFailureNeverUndoesANewerEdit() {
        var editor = DialControlEditor()
        #expect(editor.endDrag(source, id: "low", raw: 69, now: start) != nil)
        #expect(editor.adjust(source, id: "low", direction: 1, now: start.addingTimeInterval(0.5)) != nil)
        let newer = editor.displayed(source)
        editor.rollBack(id: "low", value: 69)
        #expect(editor.displayed(source) == newer)
        _ = editor.drag(source, id: "low", raw: 70)
        let dragged = editor.displayed(source)
        editor.rollBack(id: "low", value: 70)
        #expect(editor.displayed(source) == dragged)
    }

    @Test func aNodeFailureRollsBackOneCommittedTupleGeneration() {
        var editor = DialControlEditor()
        let first = editor.endDrag(source, id: "low", raw: 69, now: start)!
        let old = editor.transaction(for: first, grouped: true, source: source)
        let second = editor.adjust(source, id: "high", direction: 1, now: start.addingTimeInterval(0.5))!
        let latest = editor.transaction(for: second, grouped: true, source: source)

        let oldRolledBack = editor.rollBack(old)
        #expect(!oldRolledBack)
        #expect(editor.displayed(source).stoppers.map(\.value) == [69, 75.5])
        let latestRolledBack = editor.rollBack(latest)
        #expect(latestRolledBack)
        #expect(editor.displayed(source).stoppers.map(\.value) == [68, 75])
    }

    @Test func independentStopperFailuresDoNotShareAGeneration() {
        var editor = DialControlEditor()
        let low = editor.adjust(source, id: "low", direction: 1, now: start)!
        let lowTransaction = editor.transaction(for: low, grouped: false, source: source)
        let high = editor.adjust(source, id: "high", direction: 1, now: start.addingTimeInterval(0.5))!
        let highTransaction = editor.transaction(for: high, grouped: false, source: source)

        let lowRolledBack = editor.rollBack(lowTransaction)
        #expect(lowRolledBack)
        #expect(editor.displayed(source).stoppers.map(\.value) == [68, 75.5])
        let highRolledBack = editor.rollBack(highTransaction)
        #expect(highRolledBack)
        #expect(editor.displayed(source).stoppers.map(\.value) == [68, 75])
    }

    @Test func aFailureDuringAnotherDragDropsOnlyTheSubmittedPreview() throws {
        var editor = DialControlEditor()
        let adjustment = editor.adjust(source, id: "low", direction: 1, now: start)
        let low = try #require(adjustment)
        let transaction = editor.transaction(for: low, grouped: false, source: source)
        _ = editor.drag(source, id: "high", raw: 76)

        let rolledBack = editor.rollBack(transaction)
        #expect(rolledBack)
        #expect(editor.activeID == "high")
        #expect(editor.displayed(source).stoppers.map(\.value) == [68, 76])
        #expect(editor.endDrag(source, id: "high", raw: 76, now: start)?.values == ["low": 68, "high": 76])
    }

    @Test func aRefusedSiblingReclampsTheActiveDragBeforeRelease() throws {
        var editor = DialControlEditor()
        let release = editor.endDrag(source, id: "low", raw: 63, now: start)
        let transaction = editor.transaction(for: try #require(release), grouped: true, source: source)
        _ = editor.drag(source, id: "high", raw: 69)
        #expect(editor.displayed(source).stoppers.map(\.value) == [63, 69])

        let rolledBack = editor.rollBack(transaction)
        #expect(rolledBack)
        #expect(editor.displayed(source).stoppers.map(\.value) == [68, 73])
        #expect(editor.endDrag(source, id: "high", raw: 69, now: start)?.values == ["low": 68, "high": 73])
    }

    @Test func aDuplicateReleaseStillOwnsTheSubmittedPreview() throws {
        var editor = DialControlEditor()
        let release = editor.endDrag(source, id: "low", raw: 69, now: start)
        let commit = try #require(release)
        let transaction = editor.transaction(for: commit, grouped: true, source: source)

        _ = editor.drag(source, id: "low", raw: 70)
        #expect(editor.endDrag(source, id: "low", raw: 69, now: start.addingTimeInterval(0.2)) == commit)
        let rolledBack = editor.rollBack(transaction)
        #expect(!rolledBack)
        #expect(editor.displayed(source).stoppers.map(\.value) == [69, 75])
        #expect(editor.endDrag(source, id: "low", raw: 69, now: start.addingTimeInterval(0.3)) == commit)
    }

    @Test func cancellingADragKeepsOnlyTheStillPendingSubmission() throws {
        var editor = DialControlEditor()
        let release = editor.endDrag(source, id: "low", raw: 69, now: start)
        let transaction = editor.transaction(for: try #require(release), grouped: true, source: source)

        _ = editor.drag(source, id: "low", raw: 70)
        editor.cancelDrag()
        #expect(editor.displayed(source).stoppers.map(\.value) == [69, 75])

        _ = editor.drag(source, id: "low", raw: 70)
        let rolledBack = editor.rollBack(transaction)
        #expect(rolledBack)
        #expect(editor.displayed(source).stoppers.map(\.value) == [70, 75])
        editor.cancelDrag()
        #expect(editor.displayed(source).stoppers.map(\.value) == [68, 75])
    }

    @Test func authoritativeTupleMovementSettlesTheWholeTransaction() {
        var editor = DialControlEditor()
        let first = editor.adjust(source, id: "low", direction: 1, now: start)!
        _ = editor.transaction(for: first, grouped: true, source: source)
        let second = editor.adjust(source, id: "high", direction: 1, now: start.addingTimeInterval(0.5))!
        _ = editor.transaction(for: second, grouped: true, source: source)

        editor.reconcile(source)
        #expect(editor.displayed(source).stoppers.map(\.value) == [68.5, 75.5])
        var echoed = source
        echoed.stoppers[0].value = 68.5
        editor.reconcile(echoed)
        #expect(editor.displayed(echoed).stoppers.map(\.value) == [68.5, 75])

        editor.reconcile(source)
        #expect(editor.displayed(source).stoppers.map(\.value) == [68, 75],
                "a settled transaction cannot resurrect when the source later repeats an old read")
    }

    @Test func movementOfAnUneditedTupleMemberSettlesTheNodeTransaction() {
        var editor = DialControlEditor()
        let commit = editor.adjust(source, id: "low", direction: 1, now: start)!
        _ = editor.transaction(for: commit, grouped: true, source: source)
        var authoritative = source
        authoritative.stoppers[1].value = 76

        editor.reconcile(authoritative)

        #expect(editor.displayed(authoritative).stoppers.map(\.value) == [68, 76])
    }

    @Test func identicalReleaseInsideWindowIsNotDeduplicated() {
        var editor = DialControlEditor()
        #expect(editor.endDrag(source, id: "low", raw: 69, now: start) != nil)
        #expect(editor.endDrag(source, id: "low", raw: 69, now: start.addingTimeInterval(0.2)) != nil)
        #expect(editor.endDrag(source, id: "low", raw: 69, now: start.addingTimeInterval(0.5)) != nil)
    }

    @Test func oneCallCarriesEveryDrawnStopperValue() {
        var input = source
        var editor = DialControlEditor()
        let commit = editor.endDrag(input, id: "high", raw: 76, now: start)
        #expect(commit?.values == ["low": 68, "high": 76])

        input.stoppers[0].value = nil
        editor.reset()
        let other = editor.adjust(input, id: "high", direction: 1, now: start)
        #expect(other?.values == ["high": 75.5])
    }
}
