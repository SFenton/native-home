import Foundation
import Testing
@testable import HassDesign

struct ContinuousCommitTests {
    typealias E = ContinuousCommit
    private func config(_ policy: E.Policy = .release, zero: Bool = false, action: Bool = true, drag: Bool = false) -> E.Config {
        .init(policy: policy, min: 0, max: 100, step: 1, detent: 10, hasZeroAction: zero, hasAction: action, hasDragCall: drag)
    }
    private func run(_ state: E.State, _ input: E.Input, _ config: E.Config) -> E.StepResult { E.step(state, input, config: config) }

    @Test func releaseOnlyAndPureLocal() {
        let c = config()
        var s = run(.init(), .begin(20, 0), c).state
        #expect(run(s, .release(20, 1), c).effects.isEmpty)
        s = run(s, .move(30, 2), c).state
        let release = run(s, .release(40, 3), c)
        #expect(release.effects == [.emitLocalDrag(40), .startCall(1, 40, .action, true, false), .emitRelease(40)])
        let local = config(action: false)
        s = run(.init(), .begin(20, 0), local).state
        s = run(s, .move(30, 1), local).state
        let end = run(s, .release(30, 2), local)
        #expect(end.effects == [.emitRelease(30)])
        #expect(end.state.hold == nil && end.wakeAt == nil)
    }

    @Test func livePacesAndClearsStaleDue() {
        let c = config(.live(intervalMs: 300))
        var s = run(.init(), .begin(20, 0), c).state
        s = run(s, .move(40, 1), c).state
        s = run(s, .move(60, 2), c).state
        #expect(s.due == 60 && run(s, .wake(2), c).wakeAt == 301)
        s = run(s, .move(40, 3), c).state
        #expect(s.due == nil && run(s, .wake(3), c).wakeAt == nil)
        s = run(s, .move(70, 4), c).state
        let wake = run(s, .wake(301), c)
        #expect(wake.state.queued?.value == 70)
        #expect(wake.state.inFlight?.value == 40)
    }

    @Test func queuedFinalSurvivesMidDragFailureAndCancelNeverHoldsDroppedQueue() {
        let c = config(.live(intervalMs: 300))
        var s = run(.init(), .begin(20, 0), c).state
        s = run(s, .move(40, 1), c).state
        s = run(s, .move(60, 2), c).state
        s = run(s, .wake(301), c).state
        s = run(s, .move(80, 302), c).state
        s = run(s, .release(80, 303), c).state
        let failed = run(s, .finished(1, false, 304), c)
        #expect(failed.state.inFlight?.value == 80)
        #expect(failed.state.inFlight?.isFinal == true)
        var second = run(.init(), .begin(20, 0), c).state
        second = run(second, .move(40, 1), c).state
        second = run(second, .move(60, 2), c).state
        second = run(second, .wake(301), c).state
        let cancel = run(second, .cancel(302), c)
        #expect(cancel.state.queued == nil && cancel.state.hold?.value == 40)
    }

    @Test func settleZeroAndEcho() {
        let c = config(.settle(quietMs: 400), zero: true)
        var s = run(.init(), .begin(0, 0), c).state
        s = run(s, .move(0, 1), c).state
        // The wake sits inside the zero window's dwell (the settle's quiet, 400 ms from the hold's start): a hold that
        // has not dwelled yet echoes nothing. Past the dwell the hold fires the zero — the shared `live-zero-hold`
        // vector and the hosted hold test pin that; the echo path below is what this test is about.
        #expect(run(s, .wake(399), c).effects.isEmpty)
        s = run(s, .move(10, 2), c).state
        s = run(s, .wake(402), c).state
        #expect(s.lastSent == 10)
        s = run(s, .release(0, 403), c).state
        #expect(s.queued?.use == .zero)
        #expect(E.displayedValue(state: s, live: 40, now: 404) == 0)
        #expect(run(s, .liveUpdated(0, 405), c).state.hold == nil)
    }

    @Test func stepBurstsAndEarliestDeadline() {
        let c = config()
        var s = run(.init(), .step(1, 0), c).state
        s = run(s, .step(0, 1), c).state
        #expect(run(s, .wake(401), c).effects.isEmpty)
        let live = config(.live(intervalMs: 300))
        s = run(.init(), .begin(0, 0), live).state
        s = run(s, .move(10, 1), live).state
        s = run(s, .move(20, 2), live).state
        #expect(run(s, .wake(2), live).wakeAt == 301)
    }

    @Test func sharedParityVectors() throws {
        struct Vector: Decodable {
            struct Config: Decodable {
                struct Policy: Decodable { let mode: String; let intervalMs: Int?; let every: String?; let minDelta: Double?; let quietMs: Int? }
                let policy: Policy?; let min: Double?; let max: Double?; let step: Double?; let detent: Double?
                let hasZeroAction: Bool?; let hasAction: Bool?; let hasDragCall: Bool?; let holdMs: Double?
            }
            struct Input: Decodable { let type: String; let value: Double?; let now: Double; let attempt: Int?; let ok: Bool?; let tag: String?; let from: Double? }
            struct Call: Decodable { let value: Double; let use: String?; let isFinal: Bool?; let includeDragCall: Bool?; let tag: String? }
            enum CodingKeys: String, CodingKey { case id, config, inputs, calls, releases, releaseTags, locals, hold, holdValue, holdFailed, holding, queued, lastSent, wake, display }
            let id: String; let config: Config; let inputs: [Input]; let calls: [Call]?; let releases: [Double]?; let releaseTags: [String]?; let locals: [Double]?
            let hold: Bool; let holdValue: Double?; let holdFailed: Bool?; let holding: Bool?; let queued: Bool; let lastSent: Bool; let wake: Double?; let display: Double?
            let expectsWake: Bool
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                id = try c.decode(String.self, forKey: .id); config = try c.decode(Config.self, forKey: .config); inputs = try c.decode([Input].self, forKey: .inputs)
                calls = try c.decodeIfPresent([Call].self, forKey: .calls); releases = try c.decodeIfPresent([Double].self, forKey: .releases)
                releaseTags = try c.decodeIfPresent([String].self, forKey: .releaseTags)
                locals = try c.decodeIfPresent([Double].self, forKey: .locals); hold = c.contains(.hold); holdValue = try c.decodeIfPresent(Double.self, forKey: .holdValue)
                holdFailed = try c.decodeIfPresent(Bool.self, forKey: .holdFailed); holding = try c.decodeIfPresent(Bool.self, forKey: .holding); queued = c.contains(.queued); lastSent = c.contains(.lastSent)
                wake = try c.decodeIfPresent(Double.self, forKey: .wake); expectsWake = c.contains(.wake); display = try c.decodeIfPresent(Double.self, forKey: .display)
            }
        }
        struct Corpus: Decodable { let format: Int; let vectors: [Vector] }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/continuous-commit-vectors.json")
        let corpus = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url))
        #expect(corpus.vectors.count >= 30)
        for vector in corpus.vectors {
            let v = vector.config
            let policy: E.Policy
            if v.policy?.mode == "live" { policy = .live(intervalMs: v.policy?.intervalMs ?? 300, every: v.policy?.every == "detent" ? .detent : .step, minDelta: v.policy?.minDelta) }
            else if v.policy?.mode == "settle" { policy = .settle(quietMs: v.policy?.quietMs ?? 400) }
            else { policy = .release }
            let c = E.Config(policy: policy, min: v.min ?? 0, max: v.max ?? 100, step: v.step ?? 1, detent: v.detent,
                             hasZeroAction: v.hasZeroAction ?? false, hasAction: v.hasAction ?? true, hasDragCall: v.hasDragCall ?? false,
                             holdMs: v.holdMs ?? Double(E.HOLD_MS))
            var s = E.State(40), live = 40.0
            var calls: [Vector.Call] = [], releases: [Double] = [], releaseTags: [String] = [], locals: [Double] = [], wakes: [Double?] = []
            for item in vector.inputs {
                let input: E.Input
                switch item.type {
                case "begin": input = .begin(item.value ?? 0, item.now)
                case "move": input = .move(item.value ?? 0, item.now)
                case "release": input = .release(item.value ?? 0, item.now)
                case "cancel": input = .cancel(item.now)
                case "step": input = .step(item.value ?? 0, item.now)
                case "wake": input = .wake(item.now)
                case "finished": input = .finished(item.attempt ?? 0, item.ok ?? true, item.now)
                case "liveUpdated": live = item.value ?? live; input = .liveUpdated(live, item.now)
                default: Issue.record("unknown vector input \(item.type)"); continue
                }
                let result = E.step(s, input, config: c, tag: item.tag, from: item.from); s = result.state; wakes.append(result.wakeAt)
                for effect in result.effects {
                    switch effect {
                    case .startCall(_, let value, let use, let final, let drag, let tag):
                        calls.append(.init(value: value, use: use == .zero ? "zero" : "action", isFinal: final, includeDragCall: drag, tag: tag))
                    case .emitRelease(let value, let tag):
                        releases.append(value)
                        if let tag { releaseTags.append(tag) }
                    case .emitLocalDrag(let value, _): locals.append(value)
                    }
                }
            }
            if let expected = vector.calls {
                #expect(calls.count == expected.count, "\(vector.id)")
                for (call, expected) in zip(calls, expected) {
                    #expect(call.value == expected.value && (expected.use == nil || call.use == expected.use)
                            && (expected.isFinal == nil || call.isFinal == expected.isFinal)
                            && (expected.includeDragCall == nil || call.includeDragCall == expected.includeDragCall)
                            && (expected.tag == nil || call.tag == expected.tag), "\(vector.id)")
                }
            }
            if let expected = vector.releases { #expect(releases == expected, "\(vector.id)") }
            if let expected = vector.releaseTags { #expect(releaseTags == expected, "\(vector.id)") }
            if let expected = vector.locals { #expect(locals == expected, "\(vector.id)") }
            if vector.hold { #expect(s.hold == nil, "\(vector.id)") }
            if let value = vector.holdValue { #expect(s.hold?.value == value, "\(vector.id)") }
            if vector.queued { #expect(s.queued == nil, "\(vector.id)") }
            if vector.lastSent { #expect(s.lastSent == nil, "\(vector.id)") }
            if vector.expectsWake { #expect(wakes.contains { $0 == vector.wake }, "\(vector.id)") }
            if let failed = vector.holdFailed { #expect(s.hold?.failed == failed, "\(vector.id)") }
            if let holding = vector.holding { #expect(E.isHolding(s, now: vector.inputs.last?.now ?? 0) == holding, "\(vector.id)") }
            if let value = vector.holdValue { #expect(s.hold?.value == value, "\(vector.id)") }
            if let display = vector.display { #expect(E.displayedValue(state: s, live: live, now: vector.inputs.last?.now ?? 0) == display, "\(vector.id)") }
        }
    }
}
