import Foundation

/// Which action provider a configured tile uses, so a config can be classified without a screen.
public enum TileActionKind: String, Equatable, Sendable, CaseIterable {
    /// No actions: the tile opens something or only shows state.
    case none
    /// ``StateStyleActions`` over the lock style.
    case lock
    /// ``StateStyleActions`` over the garage door style.
    case garageDoor
    /// ``FanRailActions``.
    case bathroomFan
    /// ``VacuumActions``.
    case vacuum
    /// ``MediaTransportActions``: Power while off, transport while playing.
    case mediaRemote
    /// A single config-defined command with no dedicated provider yet.
    case command
    /// ``CommandActions``: one momentary service or script call (Admin's power recovery).
    case momentaryCommand
    /// ``BedSidePowerActions``: a bed side's power disc on a navigation tile.
    case bedSidePower
    /// ``HotFlashActions``: Hot Flash Mode's snowflake and stop disc.
    case hotFlash
    /// ``SprinklerActions``: Stop Watering on a controller card.
    case sprinkler

    /// The actions the tile carries in its resting state (a remote is off: Power only), which fixes its class.
    public var restingActionCount: Int {
        switch self {
        case .none: 0
        case .lock, .garageDoor, .mediaRemote, .command, .momentaryCommand, .bedSidePower, .hotFlash, .sprinkler: 1
        case .bathroomFan, .vacuum: 2
        }
    }
}
