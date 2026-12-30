import Foundation

// MARK: - Display values

/// How a room card shows right now (web `DefaultRoomSourceCard`, `DashboardViewPage.tsx:1154`).
public struct RoomCardDisplay: Equatable, Sendable {
    public var title: String
    public var subtitle: String?
    /// The entity is missing, unavailable or unknown.
    public var isUnavailable: Bool
    /// Drawn dimmed (unavailable, a disabled state, or an inactive light/fan/media/power card).
    public var isOff: Bool
    /// Tapping does something now.
    public var isEnabled: Bool
    /// What assistive technologies hear.
    public var semantics: RoomTileSemantics
    /// A state wash behind the tile.
    public var background: RoomColor?
}

/// A room tile's role (web `ControlSemantics` with `modal`).
public enum RoomTileSemantics: Equatable, Sendable {
    /// Opens a sheet: chevron, button.
    case modal
    /// Fires a command.
    case command
    /// An on/off switch.
    case toggle(isOn: Bool)
    /// One of a set; `.isSelected` when chosen.
    case selection(isSelected: Bool)
    /// Shows state only; not a button.
    case state
}

// MARK: - Value-only room presentation

extension RoomCardDisplay {
    /// State ownership stays with the caller.
    public static func resolve(_ card: RoomCard, entity: EntityState?, subtitle: String?) -> Self {
        let unavailable = RoomFormat.isUnavailable(entity)
        let disabled = entity.map { card.disabledStates.contains($0.state) } ?? false
        let active = entity.map { card.activeStates.contains($0.state) } == true || RoomFormat.isActive(entity)
        let muted = !unavailable && !active && RoomFormat.mutedWhenInactive.contains(card.kind)
        let semantics: RoomTileSemantics
        switch card.semantics {
        case .modal: semantics = .modal
        case .command: semantics = .command
        case .rule(let rule):
            switch rule.semantics(for: entity?.state) {
            case .toggle(let isOn): semantics = .toggle(isOn: isOn)
            case .selection(let selected): semantics = .selection(isSelected: selected)
            case .command: semantics = .command
            case .state: semantics = .state
            }
        case nil:
            switch card.action {
            case .flip: semantics = .toggle(isOn: active)
            case .remote: semantics = .command
            case nil: semantics = card.sheet == nil ? .state : .modal
            }
        }
        return Self(title: card.title, subtitle: subtitle, isUnavailable: unavailable,
                    isOff: unavailable || disabled || muted, isEnabled: card.hasInteraction && !unavailable && !disabled,
                    semantics: semantics, background: RoomFormat.background(card, entity))
    }
}
