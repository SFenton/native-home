import Foundation

/// State text and activity rules shared by room cards, chips and sheets, ported from the web helpers.
///
/// Source: `ha-sfenton-react-dash@9ac2a46:src/components/hass/entityState.ts`,
/// `src/pages/DashboardViewPage.tsx:628-646`.
public enum RoomFormat {
    // MARK: - Entity states

    /// `formatCompactEntityState`: contact sensors read Open/Closed, other binary sensors Active/Clear, lights On/Off,
    /// sensors and text helpers their state with each word's first letter raised, everything else title case. A missing entity reads "Unavailable".
    public static func compact(_ entity: EntityState?) -> String {
        guard let entity else { return "Unavailable" }
        let state = entity.state
        if state == "unavailable" { return "Unavailable" }
        if entity.entityId.hasPrefix("binary_sensor.contact") { return state == "on" ? "Open" : "Closed" }
        if entity.domain == "binary_sensor" { return state == "on" ? "Active" : "Clear" }
        if entity.domain == "light" { return state == "on" ? "On" : "Off" }
        // Sensors and text helpers keep their text (a time, a number, a range), with the first letter of each word
        // raised, so a status word reads "Scheduled" and not the raw "scheduled" (direction-g Copy: Title Case labels, owner
        // 2026-10-16: the Wake-Light Alarms tile). Numbers, times and ranges have no letter to change.
        return StateText.titleCase(state)
    }

    /// `formatContactEntityState`: Open / Closed.
    public static func contact(_ entity: EntityState?) -> String {
        guard let entity else { return "Unavailable" }
        switch entity.state {
        case "unavailable": return "Unavailable"
        case "unknown": return "Unknown"
        case _ where isOpen(entity): return "Open"
        case "off", "closed": return "Closed"
        default: return StateText.titleCase(entity.state)
        }
    }

    /// The state line a contact sensor's tile draws by default (owner, 2026-10-30): none for Open and Closed, which the glyph and fill
    /// already say (VoiceOver still reads the state), but Unavailable and Unknown, which they cannot. A `room-card` whose composition
    /// authors a subtitle source or `showState` draws that line instead (``contactCardSubtitle(authored:entity:hasAction:hasPower:hasSubtitleSources:showState:)``).
    public static func contactTileSubtitle(_ entity: EntityState?) -> String {
        let text = contact(entity)
        return text == "Open" || text == "Closed" ? "" : text
    }

    /// The subtitle a contact room card draws. Native owns the line (``contactTileSubtitle(_:)``) only for a card with no action, no power
    /// and nothing authored: a subtitle source or `showState` in the composition keeps `authored`.
    public static func contactCardSubtitle(authored: String?, entity: EntityState?, hasAction: Bool, hasPower: Bool,
                                           hasSubtitleSources: Bool, showState: Bool) -> String? {
        guard !hasAction, !hasPower, !hasSubtitleSources, !showState else { return authored }
        return contactTileSubtitle(entity)
    }

    /// What VoiceOver reads for a contact room card: always the contact state, plus the drawn line when it adds to it, so a sighted
    /// and a VoiceOver user get the same information ("Open, 80 %"). A blank line or one equal to the state adds nothing.
    public static func contactCardSpokenValue(entity: EntityState?, drawn: String?) -> String {
        let state = contact(entity)
        guard let drawn, !drawn.isEmpty, drawn != state else { return state }
        return "\(state), \(drawn)"
    }

    /// `isContactOpen`.
    public static func isOpen(_ entity: EntityState?) -> Bool {
        ["on", "open"].contains(entity?.state ?? "")
    }

    /// `isActiveState`: alarm panels are active unless disarmed; others when on, open, playing, recording, home,
    /// heat or cool. (Narrower than `EntityState.isActive`, which the Home rail uses.)
    public static func isActive(_ entity: EntityState?) -> Bool {
        guard let entity else { return false }
        if entity.domain == "alarm_control_panel" { return entity.state != "disarmed" }
        return ["on", "open", "playing", "recording", "home", "heat", "cool"].contains(entity.state)
    }

    /// Missing, `unavailable` or `unknown` (web `isUnavailable` on room cards).
    public static func isUnavailable(_ entity: EntityState?) -> Bool {
        EntityState.isUnavailable(entity?.state)
    }

    /// `formatRoomSourceSubtitleEntity`: the compact state plus its unit, e.g. `45%`.
    public static func withUnit(_ entity: EntityState?) -> String {
        let value = compact(entity)
        guard let unit = entity?.attributes["unit_of_measurement"]?.string, !unit.isEmpty,
              value != "Unavailable", value != "Unknown", !value.hasSuffix(unit) else { return value }
        return value + unit
    }

    // MARK: - Cards

    /// `formatRoomSourceState`: a configured label, else the compact state.
    public static func cardState(_ card: RoomCard, _ entity: EntityState?) -> String {
        guard let entity else { return "Unavailable" }
        if let label = card.stateLabels[entity.state] { return label }
        return compact(entity)
    }

    /// The configured color for a card's current state, if any (web `roomSourceBackgroundColor`).
    public static func background(_ card: RoomCard, _ entity: EntityState?) -> RoomColor? {
        entity.flatMap { card.stateColors[$0.state] }
    }

    // MARK: - Group sheets

    /// Whether a contact item is a window (else a door), from its title and entity (web `contactItemKind`).
    public static func isWindow(_ item: RoomGroupItem) -> Bool {
        if let kind = item.contactKind { return kind == .window }
        return "\(item.title) \(item.entityId)".lowercased().contains("window")
    }

    /// "Door Open", "All Windows Closed", "2 Doors Open"; mixed rooms join the open kinds with ", " or read
    /// "All Closed" (web `contactGroupOpenSummary`, `roomGroupSummaries.ts`).
    public static func contactSummary(_ group: RoomGroup, state: (String) -> EntityState?) -> String {
        var open = [false: 0, true: 0]
        var total = [false: 0, true: 0]
        for item in group.items {
            let window = isWindow(item)
            total[window, default: 0] += item.contactCount
            if isOpen(state(item.entityId)) { open[window, default: 0] += 1 }
        }
        func summary(window: Bool) -> String {
            let noun = window ? "Window" : "Door"
            let (openCount, totalCount) = (open[window, default: 0], total[window, default: 0])
            if totalCount == 1 { return openCount == 1 ? "\(noun) Open" : "\(noun) Closed" }
            if openCount == 0 { return "All \(noun)s Closed" }
            if openCount == totalCount { return "All \(noun)s Open" }
            return "\(openCount) \(noun)\(openCount == 1 ? "" : "s") Open"
        }
        let kinds = [true, false].filter { total[$0, default: 0] > 0 }
        if kinds.count == 1 { return summary(window: kinds[0]) }
        let parts = kinds.filter { open[$0, default: 0] > 0 }.map { summary(window: $0) }
        return parts.isEmpty ? "All Closed" : parts.joined(separator: ", ")
    }

    /// Kinds whose cards dim while their entity is inactive (web `DefaultRoomSourceCard.inactiveMuted`).
    static let mutedWhenInactive: Set<RoomCardKind> = [.fan, .grill, .light, .media, .power]
}
