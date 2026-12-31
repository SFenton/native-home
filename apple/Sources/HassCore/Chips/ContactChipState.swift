import Foundation

/// What a Contact Sensors chip says about the house: one rule shared by Home's chip and every room rail
/// (`.agents/patterns/status-rail.md`, "Contact chip states").
public enum ContactChipState: Equatable, Sendable {
    /// No sensor reading (the group entity is missing or unavailable).
    case unavailable
    /// Everything is shut.
    case allClosed
    /// Something is open and someone is home: a warning, not an alert.
    case openHome
    /// Something is open and the whole household is away.
    case openAway

    /// The state for a chip.
    /// - Parameters:
    ///   - isOpen: Whether the chip's sensors report something open; `nil` when they report nothing.
    ///   - isAway: Whether the household is effectively away (``ClimateLogic/isEffectivelyAway(_:)``).
    public static func resolve(isOpen: Bool?, isAway: Bool) -> ContactChipState {
        guard let isOpen else { return .unavailable }
        guard isOpen else { return .allClosed }
        return isAway ? .openAway : .openHome
    }

    /// The state read from the live entities.
    /// - Parameters:
    ///   - isOpen: See ``resolve(isOpen:isAway:)``.
    ///   - read: Looks up an entity's current state; reads the home/away entities.
    public static func current(isOpen: Bool?, read: EntityLookup) -> ContactChipState {
        resolve(isOpen: isOpen, isAway: ClimateLogic.isEffectivelyAway(read))
    }

    /// Whether anything is open.
    public var isOpen: Bool { self == .openHome || self == .openAway }
}
