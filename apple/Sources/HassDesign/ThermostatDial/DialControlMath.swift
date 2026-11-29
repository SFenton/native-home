import Foundation

// MARK: - Generic dial arithmetic

/// The authored operands already resolved into plain values for a generic dial control.
public enum DialControlNumber: Equatable, Sendable {
    /// A finite or non-finite authored value ready for the arithmetic layer to validate.
    case number(Double)
    /// A value whose authored operand could not be read.
    case unreadable
}

/// One or two stoppers constrained on the thermostat's fixed 270 degree ring.
public enum DialControlMath {
    /// The largest grid step count accepted by the composition compiler.
    public static let maximumSteps = 2_000
    /// The largest number of authored tick marks accepted for a dial.
    public static let maximumTicks = 60

    /// A dial's numeric domain, including the increment between valid values.
    public struct Range: Equatable, Sendable {
        public var min: Double
        public var max: Double
        public var step: Double

        /// Creates a finite domain with the grid's exact step.
        public init(min: Double, max: Double, step: Double) {
            self.min = min
            self.max = max
            self.step = step
        }
    }

    /// The optional dynamic or authored limits around one stopper.
    public struct Limit: Equatable, Sendable {
        public var min: DialControlNumber?
        public var max: DialControlNumber?

        /// Creates optional lower and upper limits.
        public init(min: DialControlNumber? = nil, max: DialControlNumber? = nil) {
            self.min = min
            self.max = max
        }
    }

    /// One stopper resolved from the source; a `nil` value is not drawn.
    public struct Stopper: Equatable, Sendable {
        public var id: String
        public var value: Double?
        public var limit: Limit?

        /// Creates one stopper, optionally constrained by its own limits.
        public init(id: String, value: Double?, limit: Limit? = nil) {
            self.id = id
            self.value = value
            self.limit = limit
        }
    }

    /// The cross-stop rule for a two-stopper input.
    public struct Between: Equatable, Sendable {
        /// Whether one stopper may pass the other.
        public enum Rule: Equatable, Sendable { case free, stop }
        public var rule: Rule
        public var gap: DialControlNumber?

        /// Creates a relation between the two stoppers, including an optional minimum gap.
        public init(rule: Rule, gap: DialControlNumber? = nil) {
            self.rule = rule
            self.gap = gap
        }
    }

    /// The complete immutable source values for one edit operation.
    public struct Input: Equatable, Sendable {
        public var range: Range
        public var stoppers: [Stopper]
        public var between: Between?

        /// Creates one arithmetic source.
        public init(range: Range, stoppers: [Stopper], between: Between? = nil) {
            self.range = range
            self.stoppers = stoppers
            self.between = between
        }
    }

    /// The interaction state derived from the resolved values and limits.
    public enum State: String, Equatable, Sendable {
        case unavailable
        case readOnly = "read-only"
        case editable
    }

    /// Effective movement limits and the authored marks worth drawing at the constrained edges.
    public struct Bounds: Equatable, Sendable {
        public var lower: Double
        public var upper: Double
        public var lowerMark: Double?
        public var upperMark: Double?
    }

    /// One snapped movement result and whether an authored bound stopped the requested value.
    public struct Move: Equatable, Sendable {
        public var value: Double
        public var stopped: Bool
    }

    private static func clean(_ value: Double) -> Double { (value * 1_000_000_000).rounded() / 1_000_000_000 + 0 }
    private static let epsilon = 1e-9

    /// The final index on the range's finite grid.
    public static func lastStepIndex(_ range: Range) -> Int {
        Int(floor((range.max - range.min) / range.step + epsilon))
    }

    /// The value at a grid index, with binary floating point noise removed.
    public static func valueAtStep(_ range: Range, _ index: Int) -> Double {
        clean(range.min + Double(index) * range.step)
    }

    /// Snaps a value to a grid point.
    public static func snap(_ range: Range, _ value: Double, mode: SnapMode = .nearest) -> Double {
        let position = (min(range.max, max(range.min, value)) - range.min) / range.step
        let rawIndex: Int
        switch mode {
        case .nearest: rawIndex = Int(floor(position + 0.5 + epsilon))
        case .down: rawIndex = Int(floor(position + epsilon))
        case .up: rawIndex = Int(ceil(position - epsilon))
        }
        return valueAtStep(range, min(lastStepIndex(range), max(0, rawIndex)))
    }

    /// The grid direction used when a raw value is snapped.
    public enum SnapMode { case nearest, down, up }

    /// Clamps a value to the range and returns its share of the fixed ring.
    public static func ringShare(_ range: Range, _ value: Double) -> Double {
        min(1, max(0, (value - range.min) / (range.max - range.min)))
    }

    /// Returns the clockwise ring angle for a value, optionally reflected for a right-to-left presentation.
    public static func angle(_ range: Range, _ value: Double, mirrored: Bool = false) -> Double {
        let angle = 135 + ringShare(range, value) * 270
        return clean(mirrored ? 180 - angle : angle)
    }

    /// Returns every authored tick value through the finite range.
    public static func ticks(_ range: Range, every: Double) -> [Double] {
        let count = Int(floor((range.max - range.min) / every + epsilon)) + 1
        return (0..<count).map { clean(range.min + Double($0) * every) }
    }

    /// Resolves availability and editability from the input's values, limits and gap.
    public static func state(_ input: Input) -> State {
        guard input.stoppers.contains(where: { $0.value?.isFinite == true }) else { return .unavailable }
        if case .unreadable? = input.between?.gap { return .readOnly }
        if input.between?.rule == .stop, case let .number(gap)? = input.between?.gap, (!gap.isFinite || gap < 0) {
            return .readOnly
        }
        if input.stoppers.contains(where: { stopper in
            [stopper.limit?.min, stopper.limit?.max].contains(where: {
                guard let number = $0 else { return false }
                switch number {
                case .unreadable: return true
                case .number(let value): return !value.isFinite
                }
            })
        }) { return .readOnly }
        return .editable
    }

    /// Computes one stopper's effective lower and upper movement bounds.
    public static func bounds(_ input: Input, id: String) -> Bounds? {
        guard state(input) == .editable,
              let index = input.stoppers.firstIndex(where: { $0.id == id }),
              let current = input.stoppers[index].value, current.isFinite else { return nil }
        let stopper = input.stoppers[index]
        var lowers: [(Double, Bool)] = [(input.range.min, false)]
        var uppers: [(Double, Bool)] = [(input.range.max, false)]
        func lower(_ value: Double, mark: Bool) { lowers.append((min(value, current), mark)) }
        func upper(_ value: Double, mark: Bool) { uppers.append((max(value, current), mark)) }
        if case let .number(value)? = stopper.limit?.min { lower(value, mark: value > input.range.min) }
        if case let .number(value)? = stopper.limit?.max { upper(value, mark: value < input.range.max) }
        if input.between?.rule == .stop, input.stoppers.count == 2,
           let other = input.stoppers[1 - index].value, other.isFinite {
            let gap: Double
            if case let .number(value)? = input.between?.gap { gap = value } else { gap = 0 }
            if index == 0 { upper(other - gap, mark: gap > 0) } else { lower(other + gap, mark: gap > 0) }
        }
        let lowerAt = lowers.map(\.0).max() ?? input.range.min
        let upperAt = uppers.map(\.0).min() ?? input.range.max
        let lowerMarked = lowers.contains { $0.0 == lowerAt && $0.1 }
        let upperMarked = uppers.contains { $0.0 == upperAt && $0.1 }
        return Bounds(
            lower: clean(lowerAt), upper: clean(upperAt),
            lowerMark: lowerMarked && lowerAt > input.range.min ? clean(lowerAt) : nil,
            upperMark: upperMarked && upperAt < input.range.max ? clean(upperAt) : nil
        )
    }

    /// Snaps a raw pointer value while respecting the stopper's effective bounds.
    public static func move(_ input: Input, id: String, raw: Double) -> Move? {
        guard let bounds = bounds(input, id: id),
              let current = input.stoppers.first(where: { $0.id == id })?.value,
              current.isFinite else { return nil }
        let keep = Move(value: current, stopped: true)
        guard raw.isFinite else { return keep }
        let low = max(bounds.lower, input.range.min), high = min(bounds.upper, input.range.max)
        let lowest = snap(input.range, low, mode: .up), highest = snap(input.range, high, mode: .down)
        guard lowest <= highest, low <= high else { return keep }
        let value = min(highest, max(lowest, snap(input.range, min(high, max(low, raw)))))
        return Move(value: value, stopped: value != snap(input.range, raw))
    }

    /// Moves a stopper by one grid position for a VoiceOver or keyboard adjustment.
    public static func adjust(_ input: Input, id: String, direction: Int) -> Double? {
        guard let stopper = input.stoppers.first(where: { $0.id == id }), let current = stopper.value,
              current.isFinite else { return nil }
        let position = (current - input.range.min) / input.range.step
        let index = direction > 0 ? Int(floor(position + epsilon)) + 1 : Int(ceil(position - epsilon)) - 1
        guard let moved = move(input, id: id, raw: input.range.min + Double(index) * input.range.step) else { return nil }
        return direction > 0 ? (moved.value > current ? moved.value : current)
            : (moved.value < current ? moved.value : current)
    }

    /// Finds the editable stopper nearest a raw ring value.
    public static func nearest(_ input: Input, raw: Double) -> String? {
        guard state(input) == .editable, raw.isFinite else { return nil }
        var best: Stopper?
        for stopper in input.stoppers where stopper.value?.isFinite == true {
            guard let value = stopper.value else { continue }
            guard let heldStopper = best, let held = heldStopper.value else { best = stopper; continue }
            let near = abs(value - raw), distance = abs(held - raw)
            if near < distance - epsilon ||
                (abs(near - distance) <= epsilon && value == held && raw > value) {
                best = stopper
            }
        }
        return best?.id
    }
}

// MARK: - Generic dial editing

/// Keeps one authored dial's previews until its source reads a new value, and de-duplicates a repeated release.
public struct DialControlEditor: Sendable {
    /// One still-pending local stopper preview.
    public struct Pending: Equatable, Sendable {
        public var base: Double?
        public var value: Double
        fileprivate var transactionID: Int?

        /// Creates a local value preview rooted at an authoritative source value.
        public init(base: Double?, value: Double) {
            self.base = base
            self.value = value
            transactionID = nil
        }
    }

    /// A committed edit containing every stopper value owned by the control.
    public struct Commit: Equatable, Sendable {
        public var id: String
        public var values: [String: Double]

        /// Creates the tuple that one control action will submit.
        public init(id: String, values: [String: Double]) {
            self.id = id
            self.values = values
        }
    }

    /// One submitted edit generation: all previews a node-level call carried, or the one stopper an authored stopper call carried.
    public struct Transaction: Equatable, Sendable {
        public let commit: Commit
        fileprivate let id: Int
    }

    private struct SourceRead: Equatable, Sendable {
        let id: String
        let value: Double?
    }

    /// The pending preview of an edit.
    public private(set) var pending: [String: Pending] = [:]
    /// The stopper currently following a pointer drag.
    public private(set) var activeID: String?
    private var dragPreview: (base: Double, raw: Double)?
    private var last: (id: String, value: Double, at: Date)?
    private var nextTransactionID = 0
    private var transactionSources: [Int: [SourceRead]] = [:]

    /// Creates an editor with no active or submitted values.
    public init() {}

    /// A drag previews over submitted edits; both are valid only while their source remains at the starting value.
    public func displayed(_ source: DialControlMath.Input) -> DialControlMath.Input {
        var input = submitted(source)
        if let activeID, let dragPreview,
           let index = source.stoppers.firstIndex(where: { $0.id == activeID }),
           source.stoppers[index].value == dragPreview.base,
           let moved = DialControlMath.move(input, id: activeID, raw: dragPreview.raw) {
            input.stoppers[index].value = moved.value
        }
        return input
    }

    private func submitted(_ source: DialControlMath.Input) -> DialControlMath.Input {
        var input = source
        input.stoppers = source.stoppers.map { stopper in
            var shown = stopper
            if let edit = pending[stopper.id], edit.base == stopper.value { shown.value = edit.value }
            return shown
        }
        return input
    }

    /// Drops previews whose authoritative source moved. A node-level transaction settles as one tuple, while a stopper action settles alone.
    public mutating func reconcile(_ source: DialControlMath.Input) {
        if let activeID, let dragPreview,
           dragPreview.base != source.stoppers.first(where: { $0.id == activeID })?.value {
            self.dragPreview = nil
        }
        var settled = Set(transactionSources.compactMap { id, reads in
            reads.contains { read in
                read.value != source.stoppers.first(where: { $0.id == read.id })?.value
            } ? id : nil
        })
        var unsubmitted = Set<String>()
        for (id, edit) in pending {
            let live = source.stoppers.first(where: { $0.id == id })?.value
            guard edit.base != live else { continue }
            if let transactionID = edit.transactionID { settled.insert(transactionID) }
            else { unsubmitted.insert(id) }
        }
        let removed = pending.filter { edit in
            unsubmitted.contains(edit.key) || edit.value.transactionID.map(settled.contains) == true
        }
        guard !removed.isEmpty || !settled.isEmpty else { return }
        for id in removed.keys { pending[id] = nil }
        for id in settled { transactionSources[id] = nil }
        last = nil
    }

    /// Starts or continues a drag and returns the value now on screen.
    public mutating func drag(_ source: DialControlMath.Input, id: String, raw: Double) -> Double? {
        guard let moved = DialControlMath.move(submitted(source), id: id, raw: raw),
              let base = source.stoppers.first(where: { $0.id == id })?.value else { return nil }
        activeID = id
        dragPreview = (base: base, raw: raw)
        return moved.value
    }

    /// Ends a drag and emits one commit when its displayed value differs from the source.
    public mutating func endDrag(_ source: DialControlMath.Input, id: String, raw: Double, now: Date = Date()) -> Commit? {
        let value = drag(source, id: id, raw: raw)
        cancelDrag()
        guard let value else { return nil }
        return commit(source, id: id, value: value, now: now)
    }

    /// A cancelled gesture discards only its unsent preview, not a previously submitted edit.
    public mutating func cancelDrag() {
        activeID = nil
        dragPreview = nil
    }

    /// Moves the nearest drawn stopper to one ring tap.
    public mutating func tap(_ source: DialControlMath.Input, raw: Double, now: Date = Date()) -> Commit? {
        let shown = submitted(source)
        guard let id = DialControlMath.nearest(shown, raw: raw),
              let moved = DialControlMath.move(shown, id: id, raw: raw) else { return nil }
        return commit(source, id: id, value: moved.value, now: now)
    }

    /// Moves one stopper one grid position through a VoiceOver or keyboard adjustment.
    public mutating func adjust(_ source: DialControlMath.Input, id: String, direction: Int, now: Date = Date()) -> Commit? {
        let shown = submitted(source)
        guard let value = DialControlMath.adjust(shown, id: id, direction: direction) else { return nil }
        return commit(source, id: id, value: value, now: now)
    }

    /// Adopts the previews carried by `commit` into one optimistic generation.
    public mutating func transaction(for commit: Commit, grouped: Bool, source: DialControlMath.Input) -> Transaction {
        nextTransactionID += 1
        let ids = grouped ? Set(commit.values.keys) : Set([commit.id])
        var replaced = Set(transactionSources.compactMap { id, reads in
            reads.contains(where: { ids.contains($0.id) }) ? id : nil
        })
        for id in ids {
            guard let edit = pending[id], commit.values[id] == edit.value else { continue }
            var adopted = edit
            if let previous = edit.transactionID { replaced.insert(previous) }
            adopted.transactionID = nextTransactionID
            pending[id] = adopted
        }
        for id in replaced { transactionSources[id] = nil }
        transactionSources[nextTransactionID] = ids.compactMap { id in
            guard commit.values[id] != nil else { return nil }
            return SourceRead(id: id, value: source.stoppers.first(where: { $0.id == id })?.value)
        }
        return Transaction(commit: commit, id: nextTransactionID)
    }

    /// Rolls back exactly the pending previews owned by this submission generation.
    @discardableResult
    public mutating func rollBack(_ transaction: Transaction) -> Bool {
        let ids = pending.compactMap { $0.value.transactionID == transaction.id ? $0.key : nil }
        transactionSources[transaction.id] = nil
        guard !ids.isEmpty else { return false }
        for id in ids { pending[id] = nil }
        if let last, ids.contains(last.id) { self.last = nil }
        return true
    }

    /// A failed call drops only that matching edit, and the same value can be sent again.
    public mutating func rollBack(id: String, value: Double) {
        last = nil
        guard activeID == nil, pending[id]?.value == value else { return }
        pending[id] = nil
    }

    /// Discards all previews when the host replaces the control's authored source or call shape.
    public mutating func reset() {
        pending.removeAll()
        transactionSources.removeAll()
        activeID = nil
        dragPreview = nil
        last = nil
    }

    private mutating func commit(_ source: DialControlMath.Input, id: String, value: Double, now: Date) -> Commit? {
        guard let base = source.stoppers.first(where: { $0.id == id })?.value else { return nil }
        guard value != base else {
            pending[id] = nil
            if last?.id == id { last = nil }
            return nil
        }
        if let last, last.id == id, last.value == value, pending[id]?.base == base,
           now.timeIntervalSince(last.at) < 0.4 { return nil }
        pending[id] = .init(base: base, value: value)
        last = (id, value, now)
        return Commit(id: id, values: Dictionary(uniqueKeysWithValues: submitted(source).stoppers.compactMap {
            guard let value = $0.value else { return nil }
            return ($0.id, value)
        }))
    }
}
