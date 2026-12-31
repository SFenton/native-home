import Foundation

/// State text and activity rules shared by room cards, chips and sheets, ported from the web helpers.
///
/// Source: `ha-sfenton-react-dash@9ac2a46:src/components/hass/entityState.ts`,
/// `src/pages/DashboardViewPage.tsx:628-646`.
public enum RoomFormat {
    // MARK: - Entity states

    /// `formatCompactEntityState`: binary sensors read Active/Clear, lights On/Off,
    /// sensors and text helpers their state with each word's first letter raised, everything else title case. A missing entity reads "Unavailable".
    public static func compact(_ entity: EntityState?) -> String {
        guard let entity else { return "Unavailable" }
        let state = entity.state
        if state == "unavailable" { return "Unavailable" }
        if entity.domain == "binary_sensor" { return state == "on" ? "Active" : "Clear" }
        if entity.domain == "light" { return state == "on" ? "On" : "Off" }
        // Sensors and text helpers keep their text (a time, a number, a range), with the first letter of each word
        // raised, so a status word reads "Scheduled" and not the raw "scheduled" (direction-g Copy: Title Case labels, owner
        // 2026-10-16: the Wake-Light Alarms tile). Numbers, times and ranges have no letter to change.
        return StateText.titleCase(state)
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

    /// Kinds whose cards dim while their entity is inactive (web `DefaultRoomSourceCard.inactiveMuted`).
    static let mutedWhenInactive: Set<RoomCardKind> = [.fan, .grill, .light, .media, .power]
}
