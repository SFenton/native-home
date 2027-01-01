import Foundation

/// A finite decimal grid, shared by sliders and steppers. The 10,000-step cap bounds work and accessibility targets.
public enum ServerUINumberGrid {
    public static func valid(min: Double, max: Double, step: Double) -> Bool {
        guard min.isFinite, max.isFinite, step.isFinite, abs(min) <= 1_000_000, abs(max) <= 1_000_000,
              step >= 0.000_001, min < max else { return false }
        let steps = (max - min) / step
        return steps.isFinite && steps <= 10_000 && abs(steps - steps.rounded()) <= 0.000_001 * Swift.max(1, abs(steps))
    }
    public static func count(min: Double, max: Double, step: Double) -> Int { Int(((max - min) / step).rounded()) }
    public static func value(min: Double, step: Double, index: Int) -> Double {
        let precision = max(decimals(min), decimals(step))
        let scale = pow(10, Double(precision))
        return (min + Double(index) * step) * scale == 0 ? 0 : ((min + Double(index) * step) * scale).rounded() / scale
    }
    public static func index(_ value: Double, min: Double, max: Double, step: Double) -> Int {
        Swift.min(count(min: min, max: max, step: step), Swift.max(0, Int(((value - min) / step).rounded())))
    }
    public static func decimals(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        let parts = String(value).lowercased().split(separator: "e")
        let base = parts.first.map(String.init) ?? ""
        let fraction = base.split(separator: ".", omittingEmptySubsequences: false).last.map(\.count) ?? 0
        let exponent = parts.count == 2 ? Int(parts[1]) ?? 0 : 0
        return min(6, max(0, (base.contains(".") ? fraction : 0) - exponent))
    }
}
