import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedBoundSliderTests: XCTestCase {
    func testBoundSliderDefaultsToReleaseAndUsesAuthoredRange() {
        var calls: [Double] = []
        let engine = UKServerUIContinuousCommit(policy: .release, min: 10, max: 30, step: 2, hasAction: true,
                                                primary: { value, _, done in calls.append(value); done(true) })
        let row = UKValueSliderRow("Position", value: 10, identifier: "slider", range: 10...30, step: 2, format: "{value}") { _ in }
        row.onBegin = { engine.begin($0) }
        row.onChange = { engine.move($0) }
        row.onEnd = { engine.end($0) }
        row.onStep = { engine.step($0) }
        row.onBegin?(10)
        row.onChange(18)
        XCTAssertTrue(calls.isEmpty)
        row.onEnd?(18)
        XCTAssertEqual(calls, [18])
        row.accessibilityIncrement()
        XCTAssertEqual(calls, [18])
    }

    func testDelayedCallsKeepTheFinalQueuedValueAfterMidDragFailure() async throws {
        let caller = DelayedMockServiceCaller()
        var releases: [Double] = []
        let engine = UKServerUIContinuousCommit(policy: .live(intervalMs: 100, every: .step, minDelta: nil),
                                                min: 0, max: 100, step: 1, hasAction: true,
                                                primary: { value, _, done in
            Task { @MainActor in
                do { try await caller.callService("demo", "set", data: ["value": value]); done(true) }
                catch { done(false) }
            }
        }, release: { releases.append($0) })
        engine.begin(40)
        engine.move(50)
        let first = await FeatureHost.settleAsync(until: { caller.calls.count == 1 })
        XCTAssertTrue(first)
        engine.move(60)
        engine.end(60)
        XCTAssertEqual(releases, [60])
        XCTAssertEqual(caller.calls.count, 1)
        caller.finish(success: false)
        let final = await FeatureHost.settleAsync(until: { caller.calls.count == 2 })
        XCTAssertTrue(final)
        XCTAssertEqual(caller.calls.map(\.data), [["value": "50.0"], ["value": "60.0"]])
        caller.finish()
        let drained = await FeatureHost.settleAsync(until: { engine.inFlightTag == nil })
        XCTAssertTrue(drained)
    }

    func testAdapterDispatchesZeroActionWithoutPrimaryAction() {
        var sent: [(Double, ContinuousCommit.Effect.Use)] = []
        let engine = UKServerUIContinuousCommit(policy: .release, min: 0, max: 100, step: 1,
                                                hasZero: true, hasAction: false,
                                                primary: { value, use, done in sent.append((value, use)); done(true) })
        engine.begin(50)
        engine.move(0)
        engine.end(0)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.0, 0)
        XCTAssertEqual(sent.first?.1, .zero)
    }
}
