import Foundation

// MARK: - Corner button groups (`sh.surface-controls@1`)

/// What a map button does.
public enum ServerUIMapControlAction: Equatable, Sendable {
    case surface(ServerUIPictureSurface.SurfaceCommand)
    /// A service call or a navigation, run through the renderer like any other action.
    case perform(ServerUICompositionDocument.Action)
}

/// One button of a corner group: a 44 pt glass button with a symbol and a label VoiceOver and Voice Control read.
public struct ServerUIMapControlButton: Equatable, Sendable {
    /// The id, unique across the whole surface; `map.control.<id>` is its accessibility identifier (Locate keeps `vacuum.locate`).
    public let id: String
    /// What VoiceOver adds after the label.
    public let hint: String?
    /// What the button does when pressed.
    public let action: ServerUIMapControlAction
    /// The symbol, label, `visibleWhen` and `enabledWhen`, each plain or following a rule (`sh.tile-disc-rules@1`, as a tile's buttons do).
    /// Its own `action` is not used: ``action`` is the button's action.
    public let look: ServerUITileParts.Disc

    public init(id: String, hint: String?, action: ServerUIMapControlAction, look: ServerUITileParts.Disc) {
        self.id = id
        self.hint = hint
        self.action = action
        self.look = look
    }

    /// The accessibility identifier: Locate keeps the one it has always had.
    public var identifier: String { "surface.control.\(id)" }
}

/// One corner's group: a row or a column of buttons in authored order.
public struct ServerUIMapControlGroup: Equatable, Sendable {
    /// The corner the group sits in.
    public let corner: MapControlCorner
    /// Whether the buttons run in a row or a column.
    public let axis: MapControlAxis
    /// The buttons in authored order.
    public let buttons: [ServerUIMapControlButton]

    public init(corner: MapControlCorner, axis: MapControlAxis, buttons: [ServerUIMapControlButton]) {
        self.corner = corner
        self.axis = axis
        self.buttons = buttons
    }
}

/// The rules for a surface's groups that are not the shape: what an unauthored map draws, and the truth `locate` must state.
public enum ServerUIMapControls {
    /// The most groups: one for each corner.
    public static let maximumGroups = 4
    /// The most buttons in a group; the fit rule, not this limit, decides how many show.
    public static let maximumButtons = 8

    /// The groups as the fit rule takes them.
    public static func fitGroups(_ groups: [ServerUIMapControlGroup]) -> [MapControlFit.Group] {
        groups.map { .init(corner: $0.corner, axis: $0.axis, count: $0.buttons.count) }
    }
}
