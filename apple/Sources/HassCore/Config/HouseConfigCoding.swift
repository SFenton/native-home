import Foundation

// MARK: - Shared coding helpers

extension Duration {
    /// The duration in seconds, the form the document stores (whole seconds in use, so the round trip is exact).
    var houseSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    /// A duration from the document's seconds.
    init(houseSeconds seconds: Double) {
        self = .seconds(seconds)
    }
}

/// `SchedulePhase` keys a dictionary in `BedSideConfig`; this makes that dictionary encode as a keyed object
/// (`{"asleep": …, "bedtime": …}`) instead of an unordered alternating array.
extension SchedulePhase: CodingKeyRepresentable {}

// MARK: - Durations as seconds

extension OptimisticIntent {
    private enum Keys: String, CodingKey { case entityId, value, revertAfterSeconds, failsOnTimeout }

    /// Reads an intent; `revertAfterSeconds` is a number of seconds.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(
            try c.decode(String.self, forKey: .entityId), try c.decode(String.self, forKey: .value),
            revertAfter: Duration(houseSeconds: try c.decode(Double.self, forKey: .revertAfterSeconds)),
            failsOnTimeout: try c.decode(Bool.self, forKey: .failsOnTimeout)
        )
    }

    /// Writes an intent with `revertAfterSeconds` as a number of seconds.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(entityId, forKey: .entityId)
        try c.encode(value, forKey: .value)
        try c.encode(revertAfter.houseSeconds, forKey: .revertAfterSeconds)
        try c.encode(failsOnTimeout, forKey: .failsOnTimeout)
    }
}
