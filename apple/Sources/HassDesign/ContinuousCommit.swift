import Foundation

/// A pure, paced coordinator for a value gesture. It owns no services, clocks or UI.
public enum ContinuousCommit {
    public enum Policy: Equatable, Sendable {
        case release
        case live(intervalMs: Int, every: Every = .step, minDelta: Double? = nil)
        case settle(quietMs: Int)
        public enum Every: Equatable, Sendable { case step, detent }
    }

    public struct Config: Equatable, Sendable {
        public var policy: Policy
        public var min: Double
        public var max: Double
        public var step: Double
        public var detent: Double?
        public var hasZeroAction: Bool
        public var hasAction: Bool
        public var hasDragCall: Bool
        public var holdMs: Double
        public init(policy: Policy, min: Double, max: Double, step: Double, detent: Double? = nil,
                    hasZeroAction: Bool = false, hasAction: Bool = true, hasDragCall: Bool = false,
                    holdMs: Double = Double(HOLD_MS)) {
            self.policy = policy; self.min = min; self.max = max; self.step = step; self.detent = detent
            self.hasZeroAction = hasZeroAction; self.hasAction = hasAction; self.hasDragCall = hasDragCall
            self.holdMs = holdMs
        }
        fileprivate var hasAnyCall: Bool { hasAction || hasDragCall }
    }

    public struct State: Equatable, Sendable {
        public enum Phase: Equatable, Sendable { case idle, drag, burst }
        public struct Hold: Equatable, Sendable { public var value: Double; public var until: Double; public var failed: Bool }
        public struct Unit: Equatable, Sendable {
            public var attempt: Int
            public var value: Double
            public var use: Effect.Use
            public var isFinal: Bool
            public var includeDragCall: Bool
            public var tag: String? = nil
        }
        public struct PriorHold: Equatable, Sendable {
            public var hold: Hold
            public var sent: [Double]
            public var start: Double
        }
        public var phase = Phase.idle
        public var start: Double = 0
        public var shown: Double = 0
        public var lastLive: Double = 0
        public var activeTag: String?
        public var anySent = false
        public var sent: [Double] = []
        public var priorHold: PriorHold?
        public var lastSent: Double?
        public var lastSubmitted: Double?
        public var lastSentAt: Double?
        public var due: Double?
        public var quietAt: Double?
        public var burstEndAt: Double?
        /// The zero window's dwell: when the finger entered the window (nil = outside it) and whether the dwell's zero already fired.
        public var zeroSince: Double?
        public var zeroFired = false
        public var hold: Hold?
        public var inFlight: Unit?
        public var queued: Unit?
        public var nextAttempt = 0
        public var step: Double = 1
        public init(_ shown: Double = 0) { self.start = shown; self.shown = shown; self.lastLive = shown }
    }

    public enum Input: Equatable, Sendable {
        case begin(Double, Double), move(Double, Double), release(Double, Double), cancel(Double)
        case step(Double, Double), wake(Double), finished(Int, Bool, Double), liveUpdated(Double, Double)
    }

    public enum Effect: Equatable, Sendable {
        public enum Use: Equatable, Sendable { case action, zero }
        case emitLocalDrag(Double, tag: String? = nil)
        case startCall(Int, Double, Use, Bool, Bool, tag: String? = nil)
        case emitRelease(Double, tag: String? = nil)
    }

    public struct StepResult: Equatable, Sendable {
        public var state: State
        public var effects: [Effect]
        public var wakeAt: Double?
    }

    public static let STEP_QUIET_MS = 400
    public static let HOLD_MS = 4_000

    public static func confirms(_ state: State, live: Double, hold: Double, step: Double) -> Bool {
        let exact = step / 2
        if abs(live - hold) <= exact { return true }
        guard step <= 1, abs(live - hold) <= step * (1 + 1e-9) else { return false }
        // A neighbouring echo is not confirmation when it belongs to a superseded command.
        return ([state.start] + state.sent).filter { abs($0 - hold) > exact }
            .allSatisfy { abs(live - $0) > exact }
    }

    public static func isHolding(_ state: State, now: Double) -> Bool {
        if state.inFlight != nil || state.queued != nil { return true }
        guard let hold = state.hold else { return false }
        return !hold.failed && now < hold.until
    }

    public static func displayedValue(state: State, live: Double, now: Double) -> Double {
        displayedValue(state: state, live: live, now: now, step: state.step)
    }

    /// The epsilon comparison is supplied separately so callers can use the authored grid.
    public static func displayedValue(state: State, live: Double, now: Double, step: Double) -> Double {
        if state.phase != .idle { return state.shown }
        if state.inFlight != nil || state.queued != nil {
            return state.hold?.value ?? state.queued?.value ?? state.inFlight?.value ?? live
        }
        if let hold = state.hold, !hold.failed, now < hold.until, !confirms(state, live: live, hold: hold.value, step: step) { return hold.value }
        return live
    }

    /**
     * The bottom of a drag is a target zone, not a point. The value under a finger is the drawn swipe track mapped across
     * the range and snapped to the step: the track's leading edge reads the exact minimum, a finger a few points inside the
     * track lands a few steps in, and a release within this window of the minimum reads as the minimum — the zero action —
     * so the drag's bottom is where the zero action fires, whatever point of the bottom the finger landed on. The window
     * never falls below one step: the smallest nonzero value is the least a release near the minimum can give up to the zone.
     */
    public static func zeroWindow(_ config: Config) -> Double { max(config.step, 0.05 * (config.max - config.min)) }

    /**
     * The zero window's dwell: a hold inside it must last one mid-drag cadence — the live interval, or the settle's quiet —
     * before the zero action fires while the finger is still down. A release-only policy has no mid-drag cadence: there the
     * zero fires on release alone, and no dwell exists.
     */
    private static func dwellMs(_ p: Policy) -> Double? {
        switch p {
        case .release: return nil
        case .live(let interval, _, _): return Double(interval)
        case .settle(let quiet): return Double(quiet)
        }
    }

    private static func wakeAt(_ s: State, _ p: Policy) -> Double? {
        var dates: [Double] = []
        if (s.phase == .drag || s.phase == .burst), case .live(let interval, _, _) = p,
           s.due != nil, let at = s.lastSentAt { dates.append(at + Double(interval)) }
        if s.phase == .drag, case .settle = p, let at = s.quietAt { dates.append(at) }
        if s.phase == .burst, let at = s.burstEndAt { dates.append(at) }
        if s.phase == .idle, let hold = s.hold, !hold.failed { dates.append(hold.until) }
        if (s.phase == .drag || s.phase == .burst), let dwell = dwellMs(p), let since = s.zeroSince, !s.zeroFired { dates.append(since + dwell) }
        return dates.min()
    }

    public static func step(_ state: State, _ input: Input, config: Config, tag: String? = nil, from: Double? = nil) -> StepResult {
        var s = state
        s.step = config.step
        var effects: [Effect] = []
        func confirmsPrior(_ prior: State.PriorHold, live: Double) -> Bool {
            var snapshot = s
            snapshot.start = prior.start; snapshot.sent = prior.sent
            return confirms(snapshot, live: live, hold: prior.hold.value, step: s.step)
        }
        func restore(_ now: Double) {
            guard let prior = s.priorHold else { return }
            if now < prior.hold.until, !confirmsPrior(prior, live: s.lastLive) {
                s.hold = prior.hold; s.sent = prior.sent; s.start = prior.start; s.shown = prior.hold.value; s.phase = .idle
            }
            s.priorHold = nil
        }
        func emit(_ unit: State.Unit) {
            s.inFlight = unit; s.priorHold = nil; s.sent.append(unit.value)
            effects.append(.startCall(unit.attempt, unit.value, unit.use, unit.isFinal, unit.includeDragCall, tag: unit.tag))
        }
        func submit(_ value: Double, use: Effect.Use = .action, final: Bool = false, dragCall: Bool = config.hasDragCall) {
            guard use == .zero ? config.hasZeroAction : config.hasAnyCall else { return }
            s.lastSent = value
            s.nextAttempt += 1
            let unit = State.Unit(attempt: s.nextAttempt, value: value, use: use, isFinal: final, includeDragCall: dragCall, tag: s.activeTag)
            if let flight = s.inFlight {
                if flight.value == value, flight.use == use, flight.tag == s.activeTag {
                    if final, !flight.isFinal {
                        s.inFlight?.isFinal = true
                        s.inFlight?.includeDragCall = flight.includeDragCall || dragCall
                    }
                    if s.queued?.isFinal != true || final { s.queued = nil }
                    return
                }
                if var queued = s.queued, queued.value == value, queued.use == use, queued.tag == s.activeTag {
                    queued.isFinal = queued.isFinal || final
                    queued.includeDragCall = queued.includeDragCall || dragCall
                    s.queued = queued
                    return
                }
                if final || s.queued?.isFinal != true { s.queued = unit }
            } else {
                emit(unit)
            }
        }
        func atBound(_ value: Double, _ bound: Double) -> Bool {
            abs(value - bound) < min(1e-6, config.step / 2)
        }
        func atZero(_ value: Double) -> Bool {
            value <= config.min + Self.zeroWindow(config) + 1e-9
        }
        func clamp(_ value: Double) -> Double {
            config.hasZeroAction && atBound(value, config.min) ? min(config.max, config.min + config.step) : value
        }
        func detent(_ value: Double) -> Bool {
            guard let detent = config.detent else { return true }
            let ratio = (value - config.min) / detent
            return atBound(value, config.min) || atBound(value, config.max) || abs(ratio - ratio.rounded()) < 1e-6
        }
        func flush(_ value: Double, now: Double) {
            guard value != s.lastSent else { return }
            submit(value)
            s.lastSent = value; s.lastSentAt = now; s.anySent = true
        }
        func move(_ value: Double, _ now: Double) {
            if value == s.shown { return }
            s.shown = value
            effects.append(.emitLocalDrag(value, tag: s.activeTag))
            // The zero window's dwell clock: entering the window starts it, leaving it resets it (and re-arms the zero for the
            // next hold). A transient dip in and out of the window never dwells — the light never blinks off for it.
            if config.hasZeroAction {
                if atZero(value) { if s.zeroSince == nil { s.zeroSince = now } }
                else { s.zeroSince = nil; s.zeroFired = false }
            }
            guard config.hasAnyCall else { return }
            if value == s.start && !s.anySent { s.due = nil; return }
            switch config.policy {
            case .release: break
            case .live(let interval, let every, let minDelta):
                let p = clamp(value)
                if every == .detent && !detent(p) { s.due = nil; return }
                let ref = s.lastSent ?? s.start
                if let minDelta, abs(p - ref) < minDelta - min(1e-9, minDelta * 1e-6) { s.due = nil; return }
                if p == s.lastSent { s.due = nil; return }
                if s.lastSentAt == nil || now - (s.lastSentAt ?? now) >= Double(interval) {
                    flush(p, now: now); s.due = nil
                } else { s.due = p }
            case .settle(let quiet): s.quietAt = now + Double(quiet)
            }
        }
        func release(_ value: Double, _ now: Double) {
            if value == s.start && !s.anySent {
                if s.inFlight == nil { restore(now) }
                s.due = nil; s.quietAt = nil; s.burstEndAt = nil; s.phase = .idle; return
            }
            let zero = config.hasZeroAction && atZero(value)
            // A release within the zero window reads as the minimum: the call, the emitted release and the hold all carry the
            // true zero, so the optimistic face says the zero word at once and the house's confirmation of the minimum clears it.
            let settled = zero ? config.min : value
            if settled != s.shown { s.shown = settled; effects.append(.emitLocalDrag(settled, tag: s.activeTag)) }
            let sends = zero || config.hasAnyCall
            if sends {
                // A dwell-fired zero is already the light's commanded state: with nothing pending, the release confirms the zero
                // locally (the emitted release and the hold carry it) instead of firing a redundant second zero call. A zero
                // still in flight or queued takes the final through submit's dedup below.
                let zeroDone = zero && s.zeroFired && s.lastSent == config.min && s.inFlight == nil && s.queued == nil
                if !zeroDone && (zero || settled != s.lastSent) {
                    submit(settled, use: zero ? .zero : .action, final: true, dragCall: !zero && !config.hasAction && config.hasDragCall)
                    s.lastSent = settled
                } else if s.queued != nil {
                    s.queued?.isFinal = true
                    if !config.hasAction && config.hasDragCall { s.queued?.includeDragCall = true }
                } else if s.inFlight != nil {
                    s.inFlight?.isFinal = true
                    if !config.hasAction && config.hasDragCall { s.inFlight?.includeDragCall = true }
                }
            }
            if settled != s.start { effects.append(.emitRelease(settled, tag: s.activeTag)) }
            s.hold = sends ? .init(value: settled, until: now + config.holdMs, failed: false) : nil
            s.due = nil; s.quietAt = nil; s.burstEndAt = nil; s.phase = .idle
        }
        switch input {
        case .begin(let start, let now):
            if s.phase == .burst { release(s.shown, now) }
            let tag = tag ?? s.activeTag
            let prior = s.hold.flatMap { hold in
                !hold.failed && now < hold.until && s.activeTag == tag ? State.PriorHold(hold: hold, sent: s.sent, start: s.start) : nil
            }
            s.phase = .drag; s.start = start; s.shown = start; s.activeTag = tag; s.anySent = false; s.sent = []; s.priorHold = prior; s.lastSent = nil; s.lastSubmitted = nil
            s.due = nil; s.quietAt = nil; s.burstEndAt = nil; s.hold = nil
            s.zeroSince = config.hasZeroAction && atZero(start) ? now : nil; s.zeroFired = false
        case .move(let value, let now): move(value, now)
        case .release(let value, let now): release(value, now)
        case .cancel(let now):
            s.due = nil; s.quietAt = nil; s.burstEndAt = nil
            if s.queued?.isFinal != true { s.queued = nil }
            if !s.anySent, s.inFlight == nil { restore(now) }
            let transmitted = s.inFlight?.value ?? s.lastSubmitted
            if config.hasAnyCall, let transmitted {
                s.hold = .init(value: transmitted, until: now + config.holdMs, failed: false); s.shown = transmitted
            } else if s.hold == nil { s.shown = s.start }
            s.phase = .idle
        case .step(let value, let now):
            if s.phase == .burst, let tag, s.activeTag != tag { release(s.shown, now) }
            if s.phase == .idle {
                let start = from ?? s.shown
                s.phase = .burst; s.start = start; s.shown = start; if let tag { s.activeTag = tag }; s.anySent = false; s.sent = []; s.lastSent = nil; s.lastSubmitted = nil; s.hold = nil
                s.zeroSince = config.hasZeroAction && atZero(start) ? now : nil; s.zeroFired = false
            }
            move(value, now)
            if case .settle(let quiet) = config.policy { s.burstEndAt = now + Double(quiet) } else { s.burstEndAt = now + Double(Self.STEP_QUIET_MS) }
        case .wake(let now):
            if s.phase == .drag || s.phase == .burst {
                if config.hasZeroAction, !s.zeroFired, let since = s.zeroSince, let dwell = dwellMs(config.policy), now >= since + dwell {
                    // A sustained hold at the bottom is the drag's zero target: after one mid-drag cadence inside the window the
                    // zero action fires while the finger is still down — the house no longer waits for the release to turn off.
                    // The stale due/quiet goes with it: the zero is the last thing the drag commanded, so the next wake must not
                    // flush a brighter value behind it. The face snaps to the true zero — the zero word — and the release still
                    // decides the final: a pending zero takes it, one already fired and delivered is not sent again.
                    s.zeroFired = true
                    s.due = nil; s.quietAt = nil
                    submit(config.min, use: .zero, final: false, dragCall: false)
                    s.lastSent = config.min; s.lastSentAt = now; s.anySent = true
                    if s.shown != config.min { s.shown = config.min; effects.append(.emitLocalDrag(config.min, tag: s.activeTag)) }
                }
                if case .live(let interval, _, _) = config.policy, let due = s.due,
                   s.lastSentAt == nil || now >= (s.lastSentAt ?? now) + Double(interval) {
                    flush(due, now: now); s.due = nil
                }
                if s.phase == .drag, case .settle = config.policy, let quiet = s.quietAt, now >= quiet {
                    let p = clamp(s.shown)
                    if p != s.lastSent && (s.shown != s.start || s.anySent) { flush(p, now: now) }
                    s.quietAt = nil
                }
                if s.phase == .burst, let end = s.burstEndAt, now >= end { release(s.shown, now) }
            } else if s.phase == .idle, let hold = s.hold, now >= hold.until { s.hold = nil; s.sent = []; s.shown = s.lastLive }
        case .finished(let attempt, let ok, let now):
            if let done = s.inFlight, done.attempt == attempt {
                s.inFlight = nil
                if ok { s.lastSubmitted = done.value }
                if ok || s.queued?.isFinal == true {
                    if let queued = s.queued {
                        s.queued = nil; emit(queued)
                    }
                } else {
                    s.queued = nil
                    if s.phase == .drag || s.phase == .burst { s.lastSent = nil }
                    else if !done.isFinal, let confirmed = s.lastSubmitted, confirmed != done.value {
                        if confirms(s, live: s.lastLive, hold: confirmed, step: config.step) { s.hold = nil; s.sent = []; s.shown = s.lastLive }
                        else { s.hold = .init(value: confirmed, until: now + config.holdMs, failed: false); s.shown = confirmed }
                    } else if s.hold != nil { s.hold?.failed = true; s.shown = s.lastLive }
                }
            }
        case .liveUpdated(let live, let now):
            s.lastLive = live
            if let prior = s.priorHold, now >= prior.hold.until || confirmsPrior(prior, live: live) { s.priorHold = nil }
            if s.phase == .idle, let hold = s.hold, !hold.failed, confirms(s, live: live, hold: hold.value, step: config.step) { s.hold = nil; s.sent = [] }
            if s.phase == .idle, s.inFlight == nil, s.queued == nil,
               s.hold == nil || s.hold?.failed == true || now >= (s.hold?.until ?? 0) { s.shown = live }
        }
        return .init(state: s, effects: effects, wakeAt: wakeAt(s, config.policy))
    }
}
