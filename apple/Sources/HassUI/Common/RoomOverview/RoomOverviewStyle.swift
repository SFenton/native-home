import HassDesign

/// Symbols shared by the contact tiles.
enum RoomOverviewStyle {
    /// Door or window, open or closed (web `ContactIcon`).
    static func contactSymbol(window: Bool, open: Bool) -> String {
        SymbolMap.symbol(for: window ? (open ? "mdi:window-open" : "mdi:window-closed") : (open ? "mdi:door-open" : "mdi:door"))
    }
}
