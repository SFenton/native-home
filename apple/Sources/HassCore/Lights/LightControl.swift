import Foundation

/// Light power and brightness commands (web `LightBrightnessCard.tsx`).
///
/// Power is always an explicit `turn_on` / `turn_off` chosen from the shown state, never `toggle`:
/// Presence Based Lighting's Presence Lock (SFenton/presence-based-lighting) reverts light changes in
/// empty rooms and only honors an exact `turn_on` from an app user as a manual-on hold.
public enum LightControl {
    // MARK: - Commands

    /// One service call, kept as plain values so it can be tested without a connection.
    public struct Command: Equatable, Sendable {
        /// e.g. `light`.
        public var domain: String
        /// `turn_on` or `turn_off`.
        public var service: String
        /// The target entity.
        public var entityId: String

        /// Service data for ``HassConnection/callService(_:_:data:)``.
        public var serviceData: [String: any Sendable] {
            ["entity_id": entityId]
        }
    }

    /// Domains whose own `turn_on` / `turn_off` services exist; anything else goes through `homeassistant`.
    static let powerDomains: Set<String> = ["light", "switch", "fan", "input_boolean"]

    /// Turns the entity on or off. A bare `turn_on` (no brightness) is what PBL treats as a manual on.
    public static func power(_ entityId: String, on: Bool) -> Command {
        let domain = String(entityId.prefix { $0 != "." })
        return Command(
            domain: powerDomains.contains(domain) ? domain : "homeassistant",
            service: on ? "turn_on" : "turn_off",
            entityId: entityId
        )
    }

}
