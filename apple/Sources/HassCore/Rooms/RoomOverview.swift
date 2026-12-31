import Foundation

/// The words and counts of a room's group of lights, as the web computes them.
public enum RoomOverview {
    /// Reads an entity's current state.
    public typealias Read = (String) -> EntityState?

    /// Whether a room's lights show as active (colored rather than muted).
    public static func isActive(_ group: RoomGroup, read: Read) -> Bool {
        let groupOn = group.entityId.map { RoomFormat.isActive(read($0)) } ?? false
        return groupOn || lightActiveCount(group, read: read) > 0
    }

    /// How many of a room's lights are on.
    public static func lightActiveCount(_ group: RoomGroup, read: Read) -> Int {
        group.items.filter { RoomFormat.isActive(read($0.entityId)) }.count
    }

    /// "On", "3 On", else the group light's state with "Off" when it is missing (web `lightGroupSubtitle`).
    ///
    /// `words` are the tile's own (`sh.state-words@1`); an absent word is production's.
    public static func lightSubtitle(_ group: RoomGroup, read: Read, words: ServerUIStateWords? = nil) -> String {
        let active = lightActiveCount(group, read: read)
        if active > 0 { return group.items.count == 1 ? words?.on ?? "On" : (words ?? ServerUIStateWords()).countText(active) }
        guard let id = group.entityId, let entity = read(id) else { return words?.off ?? "Off" }
        return RoomFormat.compact(entity)
    }
}
