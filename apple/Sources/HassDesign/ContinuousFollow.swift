import Foundation

public enum ContinuousFollowMode: String, Sendable, Equatable { case none, snap, scale }
public enum ContinuousFollowDisplay: String, Sendable, Equatable { case own, mean, max }

public struct ContinuousFollowRange: Sendable, Equatable {
    public let min: Double
    public let max: Double
    public let step: Double
    public init(min: Double, max: Double, step: Double) { self.min = min; self.max = max; self.step = step }
    public func unit(_ value: Double) -> Double { min == max ? 0 : ContinuousFollowMath.clamp01((value - min) / (max - min)) }
    public func denorm(_ value: Double) -> Double { min + (max - min) * ContinuousFollowMath.clamp01(value) }
}

public struct ContinuousFollowChildSnapshot: Sendable, Equatable {
    public let id: String
    public let range: ContinuousFollowRange
    public let value: Double?
    public let participates: Bool
    public let dragging: Bool
    public init(id: String, range: ContinuousFollowRange, value: Double?, participates: Bool = true, dragging: Bool = false) {
        self.id = id; self.range = range; self.value = value; self.participates = participates; self.dragging = dragging
    }
}

public struct ContinuousFollowSession: Sendable, Equatable {
    public struct Lane: Sendable, Equatable {
        public let id: String
        public let range: ContinuousFollowRange
        public let c0: Double
        public init(id: String, range: ContinuousFollowRange, c0: Double) { self.id = id; self.range = range; self.c0 = c0 }
    }
    public enum Input: Sendable, Equatable {
        case begin(Double), move(Double), release(Double), step(from: Double?, value: Double), cancel
    }
    public struct Dispatch: Sendable, Equatable {
        public let target: String
        public let input: Input
        public let preview: Double?
        public init(target: String, input: Input, preview: Double?) { self.target = target; self.input = input; self.preview = preview }
    }
    public enum Event: Sendable, Equatable {
        case move(Double), release(Double), step(Double), cancel, detach(String)
    }
    public let mode: ContinuousFollowMode
    public let parentRange: ContinuousFollowRange
    public let p0: Double
    public private(set) var lanes: [Lane]
    public init(mode: ContinuousFollowMode, parentRange: ContinuousFollowRange, p0: Double, lanes: [Lane] = []) {
        self.mode = mode; self.parentRange = parentRange; self.p0 = p0; self.lanes = lanes
    }
    public static func begin(mode: ContinuousFollowMode, parent: ContinuousFollowRange, start: Double,
                             children: [ContinuousFollowChildSnapshot]) -> (session: Self, dispatches: [Dispatch]) {
        let lanes = mode == .none ? [] : children.compactMap { child -> Lane? in
            guard child.participates, !child.dragging, let value = child.value, value.isFinite else { return nil }
            return .init(id: child.id, range: child.range, c0: value)
        }
        return (.init(mode: mode, parentRange: parent, p0: start, lanes: lanes),
                lanes.map { .init(target: $0.id, input: .begin($0.c0), preview: $0.c0) })
    }
    public mutating func move(_ value: Double) -> [Dispatch] { step(.move(value)) }
    public mutating func detach(_ id: String) -> [Dispatch] { step(.detach(id)) }
    public mutating func release(_ value: Double) -> [Dispatch] { step(.release(value)) }
    public mutating func cancel() -> [Dispatch] { step(.cancel) }
    public mutating func step(_ event: Event) -> [Dispatch] {
        switch event {
        case .detach(let id):
            guard lanes.contains(where: { $0.id == id }) else { return [] }
            lanes.removeAll { $0.id == id }
            return [.init(target: id, input: .cancel, preview: nil)]
        case .cancel:
            let result = lanes.map { Dispatch(target: $0.id, input: .cancel, preview: nil) }
            lanes = []; return result
        case .release(let p):
            let result = lanes.map { lane in
                let v = ContinuousFollowMath.map(mode, parent: parentRange, start: p0, value: p, child: lane.range, own: lane.c0)
                return Dispatch(target: lane.id, input: .release(v), preview: nil)
            }
            lanes = []; return result
        case .move(let p):
            return lanes.map { lane in
                let v = ContinuousFollowMath.map(mode, parent: parentRange, start: p0, value: p, child: lane.range, own: lane.c0)
                return .init(target: lane.id, input: .move(v), preview: v)
            }
        case .step(let p):
            return lanes.map { lane in
                let v = ContinuousFollowMath.map(mode, parent: parentRange, start: p0, value: p, child: lane.range, own: lane.c0)
                return .init(target: lane.id, input: .step(from: lane.c0, value: v), preview: nil)
            }
        }
    }
}

public enum ContinuousFollowMath {
    public static let EPS = 1e-9
    public static func clamp01(_ value: Double) -> Double { min(1, max(0, value)) }
    public static func decimalPlaces(_ number: Double) -> Int {
        let parts = String(number).lowercased().split(separator: "e", omittingEmptySubsequences: false)
        let mantissa = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let decimals = mantissa.count > 1 ? mantissa[1].count : 0
        let exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        return max(0, decimals - exponent)
    }
    public static func quantize(_ value: Double, _ range: ContinuousFollowRange) -> Double {
        guard range.min < range.max, range.step > 0 else { return range.min }
        let clamped = min(range.max, max(range.min, value))
        let ratio = (clamped - range.min) / range.step
        guard ratio.isFinite else { return clamped }
        let steps = floor(ratio + 0.5 + EPS)
        let snapped = min(range.max, max(range.min, range.min + steps * range.step))
        let digits = max(decimalPlaces(range.step), max(decimalPlaces(range.min), decimalPlaces(range.max)))
        if digits <= 100, let formatted = Double(String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), snapped)) {
            return min(range.max, max(range.min, formatted))
        }
        guard digits > 0, digits < 308 else { return snapped }
        let factor = pow(10, Double(digits))
        let scaled = snapped * factor
        guard scaled.isFinite else { return snapped }
        return min(range.max, max(range.min, scaled.rounded() / factor))
    }
    public static func map(_ mode: ContinuousFollowMode, parent: ContinuousFollowRange, start: Double, value: Double,
                           child: ContinuousFollowRange, own: Double) -> Double {
        if mode == .none { return own }
        let v: Double
        switch mode {
        case .none: return own
        case .snap: v = child.denorm(parent.unit(value))
        case .scale:
            if abs(value - start) <= EPS { v = own }
            else if value <= parent.min + EPS { v = child.min }
            else if value >= parent.max - EPS { v = child.max }
            else if value > start, parent.max - start > EPS {
                let t = (value - start) / (parent.max - start); v = own + (child.max - own) * t
            } else if value < start, start - parent.min > EPS {
                let s = (value - parent.min) / (start - parent.min); v = child.min + (own - child.min) * s
            } else { v = own }
        }
        var q = quantize(v, child)
        if q <= child.min + EPS, value > parent.min + EPS, mode == .snap || own > child.min + EPS {
            q = min(child.max, quantize(child.min + child.step, child))
        }
        return q
    }
    public static func aggregateDisplay(display: ContinuousFollowDisplay, own: Double?, children: [ContinuousFollowChildSnapshot],
                                        parent: ContinuousFollowRange) -> Double? {
        if display == .own { return own }
        let values = children.compactMap { child -> Double? in
            guard child.participates, let value = child.value, value.isFinite else { return nil }
            return child.range.unit(value)
        }
        guard !values.isEmpty else { return own }
        let aggregate = display == .mean ? values.reduce(0, +) / Double(values.count) : (values.max() ?? 0)
        return quantize(parent.denorm(aggregate), parent)
    }
}
