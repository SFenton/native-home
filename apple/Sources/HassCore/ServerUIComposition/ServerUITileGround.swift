import Foundation

/// A state tile's authored off and disabled grounds (`sh.tile-ground@1`).
public struct ServerUITileGround: Equatable, Sendable {
    public var offFill: ServerUITileInk.Tint?
    public var disabledFill: ServerUITileInk.Tint?
    public var isDeclared = false

    public init() {}
}
