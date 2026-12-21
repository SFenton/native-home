#if os(iOS)
import HassCore
import HassDesign
import Observation
import UIKit

/// The UIKit clock and event adapter for the pure coordinator; each control owns one lane.
@MainActor @Observable
final class UKServerUIContinuousCommit {
    typealias E = ContinuousCommit
    @ObservationIgnored private var state = E.State()
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var lastLive: Double?
    @ObservationIgnored private var config: E.Config
    @ObservationIgnored private var primary: (Double, E.Effect.Use, @escaping @MainActor (Bool) -> Void) -> Void
    @ObservationIgnored private var drag: ((Double, Bool, @escaping @MainActor (Bool) -> Void) -> Void)?
    @ObservationIgnored private var release: ((Double) -> Void)?
    private var generation = 0

    init(policy: ServerUICommitPolicy, min: Double, max: Double, step: Double, detent: Double? = nil,
         hasZero: Bool = false, hasAction: Bool, hasDragCall: Bool = false, holdMs: Double = Double(E.HOLD_MS),
         primary: @escaping (Double, E.Effect.Use, @escaping @MainActor (Bool) -> Void) -> Void = { _, _, done in done(true) },
         drag: ((Double, Bool, @escaping @MainActor (Bool) -> Void) -> Void)? = nil,
         release: ((Double) -> Void)? = nil) {
        let mapped: E.Policy
        switch policy {
        case .release: mapped = .release
        case .live(let interval, let every, let delta): mapped = .live(intervalMs: interval, every: every == .detent ? .detent : .step, minDelta: delta)
        case .settle(let quiet): mapped = .settle(quietMs: quiet)
        }
        config = .init(policy: mapped, min: min, max: max, step: step, detent: detent,
                       hasZeroAction: hasZero, hasAction: hasAction, hasDragCall: hasDragCall, holdMs: holdMs)
        self.primary = primary; self.drag = drag; self.release = release
    }

    deinit { MainActor.assumeIsolated { timer?.cancel() } }

    var isHolding: Bool { state.hold != nil || state.inFlight != nil || state.queued != nil }
    var isDragging: Bool { state.phase == .drag || state.phase == .burst }
    var shown: Double { state.shown }
    var revision: Int { generation }
    var hasFailedHold: Bool { state.hold?.failed == true }
    var inFlightTag: String? { state.inFlight?.tag }
    var activeTag: String? { state.activeTag }
    private(set) var currentEffectTag: String?

    func align(_ value: Double) { if state.phase == .idle { state.shown = value; state.lastLive = value } }

    func syncLive(_ live: Double?) {
        guard let live, lastLive != live else { return }
        lastLive = live
        let result = E.step(state, .liveUpdated(live, now), config: config)
        state = result.state
        schedule(result.wakeAt)
    }

    func displayed(_ live: Double?) -> Double? {
        _ = generation
        if let live, lastLive != live {
            let hadPrevious = lastLive != nil
            lastLive = live
            let result = E.step(state, .liveUpdated(live, now), config: config)
            state = result.state
            if hadPrevious, state.phase == .idle, state.inFlight == nil, state.queued == nil,
               let hold = state.hold, !hold.failed {
                state.hold = nil
                state.shown = live
                schedule(nil)
            } else {
                schedule(result.wakeAt)
            }
        }
        guard let live else { return state.phase == .idle ? nil : state.shown }
        if state.phase == .idle, state.inFlight == nil, state.queued == nil, state.hold == nil { state.shown = live; state.lastLive = live }
        return E.displayedValue(state: state, live: live, now: now)
    }

    func begin(_ value: Double, tag: String? = nil) { process(.begin(value, now), tag: tag) }
    func move(_ value: Double) { process(.move(value, now)) }
    func end(_ value: Double) { process(.release(value, now)) }
    func cancel() { process(.cancel(now)) }
    func step(_ value: Double, tag: String? = nil, from: Double? = nil) { process(.step(value, now), tag: tag, from: from) }

    private var now: Double { ProcessInfo.processInfo.systemUptime * 1_000 }

    private func process(_ input: E.Input, tag: String? = nil, from: Double? = nil) {
        let result = E.step(state, input, config: config, tag: tag, from: from)
        state = result.state
        generation += 1
        schedule(result.wakeAt)
        for effect in result.effects {
            switch effect {
            case .emitLocalDrag(let value, let effectTag):
                currentEffectTag = effectTag; defer { currentEffectTag = nil }
                drag?(value, false, { _ in })
            case .emitRelease(let value, let effectTag):
                currentEffectTag = effectTag; defer { currentEffectTag = nil }
                release?(value)
            case .startCall(let attempt, let value, let use, _, let includeDragCall, let effectTag):
                currentEffectTag = effectTag; defer { currentEffectTag = nil }
                let hasPrimary = use == .zero ? config.hasZeroAction : config.hasAction
                var remaining = (hasPrimary ? 1 : 0) + (includeDragCall && config.hasDragCall ? 1 : 0)
                if remaining == 0 { process(.finished(attempt, true, now)); continue }
                var success = true
                var primaryDone = false
                var dragDone = false
                weak var owner = self
                func complete(_ ok: Bool, once: inout Bool) {
                    guard !once else { return }
                    once = true
                    guard let owner else { return }
                    success = success && ok
                    remaining -= 1
                    if remaining == 0 { owner.process(.finished(attempt, success, owner.now)) }
                }
                if hasPrimary { primary(value, use, { ok in complete(ok, once: &primaryDone) }) }
                if includeDragCall && config.hasDragCall { drag?(value, true, { ok in complete(ok, once: &dragDone) }) }
            }
        }
    }

    private func schedule(_ at: Double?) {
        timer?.cancel(); timer = nil
        guard let at else { return }
        let wait = max(0, at - now)
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.process(.wake(self.now))
        }
    }
}

extension UKServerUIRenderer {
    /// Runs local event leaves directly, without a service call or busy gate.
    func continuousLocal(_ slot: ServerUIContinuousAction?, value: Double, controlValues: [String: JSONValue] = [:], source: UIView? = nil) {
        withCellScope(of: source) {
            guard let slot, case let .setLocal(id, authored)? = slot.resolved(in: self.reader(control: .number(value), controlValues: controlValues)) else { return }
            self.setContinuousLocal(id: id, authored: authored, value: value, controlValues: controlValues)
        }
    }

    private func setContinuousLocal(id: String, authored: ServerUIContinuousAction.SetLocalValue,
                                    value: Double, controlValues: [String: JSONValue]) {
        let local: ServerUICompositionDocument.LocalValue
        switch authored {
        case .literal(let value): local = value
        case .control(let stopper):
            if let stopper, case .number(let value)? = controlValues[stopper] { local = .number(value) }
            else { local = .number(value) }
        }
        do { try localState.set(local, for: id) }
        catch { onError(UKServerUIRendererError(code: .unavailableSource, pointer: "/document/localState")) }
    }

    func continuousRelease(_ slot: ServerUIContinuousAction?, value: Double, controlValues: [String: JSONValue] = [:],
                           page: UKServerUIPage, source: UIView, site: String) {
        withCellScope(of: source) {
            guard let slot else { return }
            switch slot.resolved(in: self.reader(control: .number(value), controlValues: controlValues)) {
            case .setLocal(let id, let authored):
                self.setContinuousLocal(id: id, authored: authored, value: value, controlValues: controlValues)
            case .callService(let call):
                self.activate(.callService(call), from: page, source: source, control: .number(value), controlValues: controlValues,
                              site: site, confirmed: false, clearing: .confirmation, revertAfter: 4, completion: { _ in })
            case nil: break
            }
        }
    }

    func continuousCall(_ slot: ServerUIContinuousAction?, value: Double, controlValues: [String: JSONValue] = [:],
                        page: UKServerUIPage, source: UIView, site: String, completion: @escaping @MainActor (Bool) -> Void) {
        withCellScope(of: source) {
            guard let slot, case let .callService(call)? = slot.resolved(in: self.reader(control: .number(value), controlValues: controlValues)) else {
                completion(true); return
            }
            self.activate(.callService(call), from: page, source: source, control: .number(value), controlValues: controlValues,
                          site: site, confirmed: false, clearing: .confirmation, revertAfter: 4, completion: completion)
        }
    }
}
#endif
