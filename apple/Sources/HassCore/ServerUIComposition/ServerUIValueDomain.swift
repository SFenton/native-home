import Foundation

/// Two operands describing the ends of a shared numeric domain.
public struct ServerUIValueDomain: Equatable, Sendable {
    public var min: ServerUIOperand
    public var max: ServerUIOperand

    public init(min: ServerUIOperand, max: ServerUIOperand) { self.min = min; self.max = max }

    public var sourceIds: Set<String> { min.sourceIds.union(max.sourceIds) }

    public static func ends(_ domain: Self?, in reader: some ServerUIReading) -> (min: Double, max: Double)? {
        guard let domain, let min = number(domain.min.evaluate(reader)), let max = number(domain.max.evaluate(reader)),
              min < max else { return nil }
        return (min, max)
    }

    public static func share(_ value: Double?, min: Double, max: Double) -> Double? {
        guard let value, value.isFinite, min.isFinite, max.isFinite, min < max else { return nil }
        return Swift.min(1, Swift.max(0, (value - min) / (max - min)))
    }

    private static func number(_ result: ServerUIReadResult) -> Double? {
        guard case .value(.number(let value)) = result, value.isFinite else { return nil }
        return value
    }
}
