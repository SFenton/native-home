import Foundation

/// Classifies a configured tile (rooms, security, media, guest toggles) from what its config carries, using
/// ``TileClassification``. The mapping from entity or control to ``TileActionKind`` is the only knowledge added here.
public enum TileActionCatalog {
    // MARK: - Mapping

    /// The provider kind of a room card: its control first, then its action, then its kind.
    public static func kind(of card: RoomCard) -> TileActionKind {
        switch card.control {
        case .bathroomFan?: return .bathroomFan
        case .garageDoor?: return .garageDoor
        case nil: break
        }
        switch card.action {
        case .flip?: return .power
        case .remote?:
            if card.kind == .power { return .power }
            // A Music Room source chooses (audit items 5 and 7).
            if card.entityId == MediaRemotes.MusicRoom.activeMediaSourceEntityId { return .sourceSelect }
            // Nintendo Switch and Cinema Streamer: a power disc tracked through a script (audit items 6 and 8).
            if ScriptPowerActions.all.contains(where: { $0.activeEntityId == card.entityId }) { return .scriptPower }
            return .command
        case nil: break
        }
        if card.kind == .vacuum { return .vacuum }
        // A humidifier opens its sheet and carries a power disc (audit item 2); a bed side opens its sheet and
        // carries a power disc with a confirmed off (item 4).
        if powerEntityId(of: card) != nil { return .power }
        if bedSide(of: card) != nil { return .bedSidePower }
        if card.kind == .media, let sheet = card.sheet, MediaRemotes.config(id: sheet) != nil { return .mediaRemote }
        return .none
    }

    /// The entity a humidifier card's power disc switches: its power switch. Nil for every other card.
    public static func powerEntityId(of card: RoomCard) -> String? {
        card.kind == .humidifier && card.sheet != nil ? card.entityId : nil
    }

    /// The bed side a room card shows, when the card opens a bed sheet.
    public static func bedSide(of card: RoomCard) -> BedSideConfig? {
        card.sheet.flatMap(MasterBedroom.bed(id:))
    }

    /// The provider kind of a Security tile.
    public static func kind(of tile: SecurityConfig.Tile) -> TileActionKind {
        switch tile.kind {
        case .alarm: .none
        case .lock, .vehicle: .lock
        case .garageDoor: .garageDoor
        }
    }

    // MARK: - Classification

    /// A room card: a sheet is its destination.
    public static func classification(of card: RoomCard) -> TileClassification {
        .classify(hasDestination: card.sheet != nil, actions: kind(of: card).restingActionCount)
    }

    /// A Security tile: the alarm opens its sheet (its actions follow with the owner's go), locks and doors act.
    public static func classification(of tile: SecurityConfig.Tile) -> TileClassification {
        .classify(hasDestination: tile.kind == .alarm, actions: kind(of: tile).restingActionCount)
    }

    /// The provider kind of a Media page device tile (a Music Room source chooses; Switch and SHIELD are tracked power discs).
    public static func kind(of card: MediaPageConfig.Card) -> TileActionKind {
        if card.remote != nil { return .mediaRemote }
        guard card.device.action != nil else { return .none }
        if card.device.entityId == MediaRemotes.MusicRoom.activeMediaSourceEntityId { return .sourceSelect }
        if ScriptPowerActions.all.contains(where: { $0.activeEntityId == card.device.entityId }) { return .scriptPower }
        return .command
    }

    /// A Media page tile: a remote opens (and carries Power), a source runs its command, anything else shows state.
    public static func classification(of card: MediaPageConfig.Card) -> TileClassification {
        .classify(hasDestination: card.remote != nil, actions: kind(of: card).restingActionCount)
    }

    /// A device tile on a remote's Devices tab.
    public static func classification(of device: MediaRemoteDevice) -> TileClassification {
        .classify(hasDestination: false, actions: device.action == nil ? 0 : 1)
    }

    /// A guest-stay toggle on the Settings pages: one power action, no destination.
    public static func classification(of toggle: HomeConfig.GuestToggle) -> TileClassification {
        .classify(hasDestination: false, actions: TileActionKind.power.restingActionCount)
    }

    /// A light or switch tile (audit items 9, 10 and 11): a power disc on every one. Tapping the body flips power, or (a Custom Lights tile)
    /// opens the light's sheet, which makes it a navigation tile that keeps the disc beside its chevron.
    public static func classification(ofLightOpensDetails opensDetails: Bool) -> TileClassification {
        .classify(hasDestination: opensDetails, actions: TileActionKind.power.restingActionCount)
    }

    /// A Home overview Lights room card (audit item 12): opens the room's lights and carries the room power disc.
    public static func classification(ofLightsRoom group: RoomGroup) -> TileClassification {
        .classify(hasDestination: true, actions: TileActionKind.roomLightsPower.restingActionCount)
    }

    /// The provider kind of a Quick Links tile (audit item 17): Security System carries Arm Home / Disarm; the rest only open.
    public static func kind(of link: QuickLink) -> TileActionKind {
        link.id == "security-system" ? .alarmMode : .none
    }

    /// A Quick Links tile: every one opens a page or a detail (and carries the chevron), the alarm with its disc.
    public static func classification(of link: QuickLink) -> TileClassification {
        .classify(hasDestination: true, actions: kind(of: link).restingActionCount)
    }
}
