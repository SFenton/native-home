import Foundation

/// What the household Settings tiles (Admin, Auto-Reset, Special Device Modes, Guest Controls, Car) show and run as action
/// tiles (rollout lane S, audit items 18 to 25; pattern: `.agents/patterns/action-tiles.md`). Pure rules: the views feed them the
/// shown state (``HouseholdSettingsController`` owns the optimistic value and the failure face) and run the spec.
public enum HouseholdTileActions {
    public static let doorsActionId = "lock"
    private static let doorLockStyle = StateStyle(
        id: "lock", name: "Lock", domain: "lock", actionId: doorsActionId, rules: [
            StateRule(["locked"], .resting, action: StateAction(verb: "Unlock", symbol: "lock.fill", service: "unlock")),
            StateRule(["unlocked"], .resting, active: true, action: StateAction(verb: "Lock", symbol: "lock.open", service: "lock")),
            StateRule(["open"], .warning, active: true, action: StateAction(verb: "Lock", symbol: "lock.open", service: "lock")),
            StateRule(["locking"], .inProgress, action: StateAction(verb: "Unlock", symbol: "lock.fill", service: "unlock", isTappable: false)),
            StateRule(["unlocking", "opening"], .inProgress, active: true, action: StateAction(verb: "Lock", symbol: "lock.open", service: "lock", isTappable: false)),
            StateRule(["jammed"], .error, active: true, action: StateAction(verb: "Lock", symbol: "lock.trianglebadge.exclamationmark", service: "lock")),
            StateRule(["unavailable", "unknown"], .unknown, glyph: "lock.fill",
                      action: StateAction(verb: "Unlock", symbol: "lock.fill", service: "unlock", isTappable: false)),
        ], request: StateRequest(lockout: .seconds(0), ackTimeout: .seconds(10), settleTimeout: .seconds(2), errorHold: .seconds(4),
            onTimeout: .revert, pendingStates: ["lock": "locking", "unlock": "unlocking"], errorWords: "Didn't Respond"),
        togglesDisc: true, drawsErrorDisc: true)
    public static let powerActionId = "power"

    public static func powerSpec(entityId: String, symbol: String = "power", state: EntityState?) -> TileActionSpec {
        let on = state?.state == "on"
        let unavailable = EntityState.isUnavailable(state?.state)
        let command = LightControl.power(entityId, on: !on)
        return TileActionSpec(id: powerActionId, verb: on ? "Turn Off" : "Turn On", symbol: symbol, isOn: on,
            phase: unavailable ? .unavailable : .ready, feedback: .optimistic,
            call: ServiceCall(command.domain, command.service, target: entityId),
            optimistic: [OptimisticIntent(entityId, value: on ? "off" : "on")])
    }
    // MARK: - Mapping

    /// The provider kind of a control the document declares, by the control's own kind and never by a house-configuration list: a
    /// switch is a power disc, power recovery a momentary command, a reading or a presence row shows state only
    /// (a presence row opens its own page, which is a destination, not an action).
    public static func kind(of target: HouseholdSettingsTarget.Kind) -> TileActionKind {
        switch target {
        case .toggle: .command
        case .powerRecovery: .momentaryCommand
        case .presence, .readOnly: .none
        }
    }

    /// A control's class from its kind: a switch acts, a reading reads (no tile here opens anything).
    public static func classification(of target: HouseholdSettingsTarget.Kind) -> TileClassification {
        .classify(hasDestination: false, actions: kind(of: target).restingActionCount)
    }

    /// The provider kind of a configured Settings tile that is not a switch: the vehicle's Doors a ``TileActionKind/lock``, a
    /// reading shows state only. A switch is named by its control kind (``kind(of:)-(HouseholdSettingsTarget.Kind)``).
    public static func kind(of tile: HouseholdSettingsConfig.Tile) -> TileActionKind {
        tile.entityId == HouseholdSettingsConfig.Vehicle.lockEntityId ? .lock : .none
    }

    /// A non-switch Settings tile's class: no tile here opens anything, so it acts or it reads.
    public static func classification(of tile: HouseholdSettingsConfig.Tile) -> TileClassification {
        .classify(hasDestination: false, actions: kind(of: tile).restingActionCount)
    }

    /// Admin's power recovery: one momentary command.
    public static var powerRecoveryClassification: TileClassification {
        .classify(hasDestination: false, actions: TileActionKind.momentaryCommand.restingActionCount)
    }

    // MARK: - Power switches

    /// The switch's one action for what the tile shows: Turn Off while on, Turn On while off, dimmed while unavailable.
    /// Explicit `turn_on` / `turn_off`, optimistic. The disc draws the action glyph, never the authored
    /// icon: `power` for every switch, except Front Door Auto-Lock (`isAutoLock`, a house_config role), which draws the lock it
    /// controls: `lock.fill` while on, `lock.open` while off or unavailable.
    public static func specs(entityId: String, isAutoLock: Bool = false, isOn: Bool, isUnavailable: Bool) -> [TileActionSpec] {
        let symbol = isAutoLock ? (isOn && !isUnavailable ? "lock.fill" : "lock.open") : "power"
        let shown = isUnavailable ? "unavailable" : (isOn ? "on" : "off")
        return [powerSpec(entityId: entityId, symbol: symbol, state: EntityState(entityId: entityId, state: shown))]
    }

    /// The state texts a switch tile can show, so the tile reserves room for the longest.
    public static var stateTextCandidates: [String] { ["On", "Off", "Turning On…", "Turning Off…", "Unavailable", "Didn't Respond"] }

    // MARK: - Guest Controls

    /// A guest-stay tile's state line: the Home page's words ("Guests staying" / "No guests").
    public static func guestStateText(isOn: Bool, isUnavailable: Bool, isFailed: Bool) -> String {
        if isUnavailable { return "Unavailable" }
        if isFailed { return "Didn't Respond" }
        return isOn ? "Guests staying" : "No guests"
    }

    // MARK: - Car Doors

    /// The vehicle's door lock: the lock disc (Unlock, Lock).
    public static var doors: StateStyleActions { StateStyleActions(doorLockStyle, entityId: HouseholdSettingsConfig.Vehicle.lockEntityId) }
}
