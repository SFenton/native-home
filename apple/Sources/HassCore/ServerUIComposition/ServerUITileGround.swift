import Foundation

/// A state tile's authored off and disabled grounds (`sh.tile-ground@1`), each exact or following a rule or an entity's color (`sh.rules@1`).
public struct ServerUITileGround: Equatable, Sendable {
    public typealias Fill = ServerUICompositionDocument.TileFill

    /// The exact ground, or the rule's `otherwise` or fallback.
    public var offFill: Fill?
    public var disabledFill: Fill?
    public var offRule: ServerUIDynamicLook<Fill>?
    public var disabledRule: ServerUIDynamicLook<Fill>?
    public var isDeclared: Bool { offFill != nil || disabledFill != nil }

    public init() {}

    /// The exact grounds to draw now. One whose color is still loading keeps what `previous` showed for it.
    public func resolved(in environment: some ServerUIReading, keeping previous: Self? = nil) -> Self {
        func fill(_ base: Fill?, _ rule: ServerUIDynamicLook<Fill>?, _ shown: Fill?) -> Fill? {
            guard let base, let rule else { return base }
            switch rule.resolve(base: base, role: .fill, in: environment) {
            case .value(let value): return value
            case .loading: return shown ?? base
            }
        }
        var out = Self()
        out.offFill = fill(offFill, offRule, previous?.offFill)
        out.disabledFill = fill(disabledFill, disabledRule, previous?.disabledFill)
        return out
    }
}
