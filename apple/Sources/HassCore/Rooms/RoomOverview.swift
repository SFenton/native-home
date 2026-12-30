import Foundation

/// The words and counts of a room group of lights or contact sensors, as the web computes them.
public enum RoomOverview {
    /// Reads an entity's current state.
    public typealias Read = (String) -> EntityState?

    // MARK: Data

    /// Every light the Lights sheet controls, once each (web `ROOM_LIGHT_ENTITY_IDS`).
    public static var lightEntityIds: [String] { unique(RoomGroups.allLights.flatMap { $0.items.map(\.entityId) }) }
    /// Every contact sensor, once each (web `ROOM_CONTACT_ENTITY_IDS`).
    public static var contactEntityIds: [String] { unique(RoomGroups.allContacts.flatMap { $0.items.map(\.entityId) }) }

    // MARK: Room cards

    /// Whether a room card shows as active (colored rather than muted).
    public static func isActive(_ kind: RoomOverviewKind, _ group: RoomGroup, read: Read) -> Bool {
        switch kind {
        case .lights:
            let groupOn = group.entityId.map { RoomFormat.isActive(read($0)) } ?? false
            return groupOn || lightActiveCount(group, read: read) > 0
        case .contacts: return openCount(group, read: read) > 0
        }
    }

    /// How many of a room's sensors have stopped answering. A dead contact sensor otherwise reads as closed,
    /// which misstates a security-relevant room.
    public static func unavailableCount(_ group: RoomGroup, read: Read) -> Int {
        group.items.filter { read($0.entityId)?.isUnavailable == true }.count
    }

    /// A room's line as VoiceOver reads it: the subtitle, then how many sensors are unavailable.
    static func addingUnavailableSensorCount(_ count: Int, to subtitle: String) -> String {
        let note = "\(PluralCopy.count(count, "sensor")) unavailable"
        return subtitle.isEmpty ? note : "\(subtitle), \(note)"
    }

    /// A room card's subtitle in the overview.
    ///
    /// `words` are the tile's own (`sh.state-words@1`); an absent word is production's.
    public static func cardSubtitle(_ kind: RoomOverviewKind, _ group: RoomGroup, read: Read, words: ServerUIStateWords? = nil) -> String {
        let unavailable = words?.unavailable ?? "Unavailable"
        switch kind {
        case .lights: return lightSubtitle(group, read: read, words: words)
        case .contacts:
            return allUnavailable(group, read: read) ? unavailable : RoomFormat.contactSummary(group, state: read)
        }
    }

    /// Whether every sensor in a room has stopped answering: the card says "Unavailable" instead of a closed
    /// state the sensors cannot vouch for. The card stays navigable; the detail page names each sensor.
    public static func allUnavailable(_ group: RoomGroup, read: Read) -> Bool {
        !group.items.isEmpty && unavailableCount(group, read: read) == group.items.count
    }

    // MARK: Lights

    /// How many of a room's lights are on.
    public static func lightActiveCount(_ group: RoomGroup, read: Read) -> Int {
        group.items.filter { RoomFormat.isActive(read($0.entityId)) }.count
    }

    /// "On", "3 On", else the group light's state with "Off" when it is missing (web `lightGroupSubtitle`).
    public static func lightSubtitle(_ group: RoomGroup, read: Read, words: ServerUIStateWords? = nil) -> String {
        let active = lightActiveCount(group, read: read)
        if active > 0 { return group.items.count == 1 ? words?.on ?? "On" : (words ?? ServerUIStateWords()).countText(active) }
        guard let id = group.entityId, let entity = read(id) else { return words?.off ?? "Off" }
        return RoomFormat.compact(entity)
    }

    /// Lights on across the house, each light once.
    public static func activeLightCount(read: Read) -> Int {
        lightEntityIds.filter { RoomFormat.isActive(read($0)) }.count
    }

    /// "All Off" or "3 On" (web `lightCountSubtitle`).
    public static func lightCountSummary(_ count: Int) -> String {
        count == 0 ? "All Off" : "\(count) On"
    }

    // MARK: Contacts

    /// How many of a room's contact sensors are open.
    public static func openCount(_ group: RoomGroup, read: Read) -> Int {
        group.items.filter { RoomFormat.isOpen(read($0.entityId)) }.count
    }

    /// Open contact sensors across the house, each once.
    public static func openContactCount(read: Read) -> Int {
        contactEntityIds.filter { RoomFormat.isOpen(read($0)) }.count
    }

    /// "2 Open" or "All Closed" (web `contactSensorStatusSubtitle`).
    public static func contactCountSummary(_ count: Int) -> String {
        count > 0 ? "\(count) Open" : "All Closed"
    }

    // MARK: Helpers

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
