import Foundation

// MARK: - Built-in styles

extension StateStyle {
    /// The Stop feature bit of a cover (`CoverEntityFeature.STOP`).
    public static let coverStopFeature = 8

    /// A garage door: open and closed rest; opening and closing keep the disc as Stop, or Reverse where Stop is not supported.
    /// Timings and words are the web's (`constants/garageDoors.ts`).
    public static let garageDoor = StateStyle(
        id: "garage-door", name: "Garage door", domain: "cover", actionId: "door",
        rules: [
            StateRule(["closed"], .resting, action: StateAction(verb: "Open", symbol: "door.garage.closed", service: "open_cover")),
            StateRule(["open"], .resting, active: true, action: StateAction(verb: "Close", symbol: "door.garage.open", service: "close_cover")),
            StateRule(["opening"], .inProgress, active: true, action: StateAction(
                verb: "Stop", symbol: "stop.fill", service: "stop_cover", requiresFeature: coverStopFeature,
                otherwise: .init(verb: "Reverse", symbol: "arrow.uturn.down", service: "close_cover"))),
            StateRule(["closing"], .inProgress, active: true, action: StateAction(
                verb: "Stop", symbol: "stop.fill", service: "stop_cover", requiresFeature: coverStopFeature,
                otherwise: .init(verb: "Reverse", symbol: "arrow.uturn.up", service: "open_cover"))),
            StateRule(["unavailable", "unknown"], .unknown, glyph: "door.garage.closed",
                      action: StateAction(verb: "Open", symbol: "door.garage.closed", service: nil, isTappable: false)),
        ],
        request: StateRequest(lockout: .seconds(2), ackTimeout: .seconds(10), settleTimeout: .seconds(45), errorHold: .seconds(8),
                              pendingWords: ["open_cover": "Sending Open…", "close_cover": "Sending Close…", "stop_cover": "Stopping…"],
                              pendingStates: ["open_cover": "opening", "close_cover": "closing"]),
        togglesDisc: true)

    /// A lock: locked and unlocked rest; moving states (locking, unlocking, opening) ignore taps; `open` warns; `jammed` is an error and a tap locks.
    public static let lock = StateStyle(
        id: "lock", name: "Lock", domain: "lock", actionId: "lock",
        rules: [
            StateRule(["locked"], .resting, action: StateAction(verb: "Unlock", symbol: "lock.fill", service: "unlock")),
            StateRule(["unlocked"], .resting, active: true, action: StateAction(verb: "Lock", symbol: "lock.open", service: "lock")),
            StateRule(["open"], .warning, active: true, action: StateAction(verb: "Lock", symbol: "lock.open", service: "lock")),
            StateRule(["locking"], .inProgress, action: StateAction(verb: "Unlock", symbol: "lock.fill", service: "unlock", isTappable: false)),
            StateRule(["unlocking", "opening"], .inProgress, active: true, action: StateAction(verb: "Lock", symbol: "lock.open", service: "lock", isTappable: false)),
            StateRule(["jammed"], .error, active: true, action: StateAction(verb: "Lock", symbol: "lock.trianglebadge.exclamationmark", service: "lock")),
            StateRule(["unavailable", "unknown"], .unknown, glyph: "lock.fill",
                      action: StateAction(verb: "Unlock", symbol: "lock.fill", service: "unlock", isTappable: false)),
        ],
        request: StateRequest(lockout: .seconds(0), ackTimeout: .seconds(10), settleTimeout: .seconds(2), errorHold: .seconds(4),
                              onTimeout: .revert, pendingStates: ["lock": "locking", "unlock": "unlocking"], errorWords: "Didn't Respond"),
        togglesDisc: true, drawsErrorDisc: true)

    /// A blind: open and closed rest; opening and closing keep the disc as Stop where the cover supports it, else the arc stands in.
    public static let blind = StateStyle(
        id: "blind", name: "Blind", domain: "cover", actionId: "blind",
        rules: [
            StateRule(["closed"], .resting, glyph: "blinds.horizontal.closed",
                      action: StateAction(verb: "Open", symbol: "blinds.horizontal.closed", service: "open_cover")),
            StateRule(["open"], .resting, active: true, glyph: "blinds.horizontal.open",
                      action: StateAction(verb: "Close", symbol: "blinds.horizontal.open", service: "close_cover")),
            StateRule(["opening", "closing"], .inProgress, active: true, glyph: "blinds.horizontal.open", action: StateAction(
                verb: "Stop", symbol: "stop.fill", service: "stop_cover", requiresFeature: coverStopFeature, otherwise: nil)),
            StateRule(["unavailable", "unknown"], .unknown, glyph: "blinds.horizontal.closed"),
        ],
        request: StateRequest(lockout: .seconds(2), ackTimeout: .seconds(10), settleTimeout: .seconds(45), errorHold: .seconds(4),
                              errorWords: "Didn't Respond"),
        togglesDisc: true)

    /// The glyph of a docked robot: the house, as the reference derives it.
    public static let robotDockedGlyph = "house"
    /// The glyph of a robot in any other state, and of one that cannot be read.
    public static let robotGlyph = "robotic.vacuum"

    /// A robot: docked and idle rest; cleaning and mowing rest lit and breathe; paused warns; returning is in progress; error fails.
    /// The glyph follows the state: the house while docked, the robot otherwise and when unavailable; a tile's authored symbol stays the
    /// fallback where this OS draws neither.
    public static let robot = StateStyle(
        id: "robot", name: "Robot", domain: "vacuum", actionId: "robot",
        rules: [
            StateRule(["docked"], .resting, glyph: robotDockedGlyph),
            StateRule(["idle"], .resting, glyph: robotGlyph),
            StateRule(["cleaning", "mowing"], .resting, active: true, glyph: robotGlyph, indicator: .breathe),
            StateRule(["paused"], .warning, glyph: robotGlyph),
            StateRule(["returning"], .inProgress, glyph: robotGlyph),
            StateRule(["error"], .error, glyph: robotGlyph),
            StateRule(["unavailable", "unknown"], .unknown, glyph: robotGlyph),
        ])

    /// A detector (smoke, gas, carbon monoxide, moisture, problem, tamper, safety): off rests, on is an error.
    public static let detector = StateStyle(
        id: "detector", name: "Detector", domain: "binary_sensor", actionId: "detector",
        rules: [StateRule(["off"], .resting), StateRule(["on"], .error), StateRule(["unavailable", "unknown"], .unknown)])

    /// A notice (battery, heat, cold, update, connectivity): off rests, on warns.
    public static let notice = StateStyle(
        id: "notice", name: "Notice", domain: "binary_sensor", actionId: "notice",
        rules: [StateRule(["off"], .resting), StateRule(["on"], .warning), StateRule(["unavailable", "unknown"], .unknown)])

    /// A switch: off rests unlit, on rests lit.
    public static let `switch` = StateStyle(
        id: "switch", name: "Switch", domain: "switch", actionId: "switch",
        rules: [StateRule(["off"], .resting), StateRule(["on"], .resting, active: true), StateRule(["unavailable", "unknown"], .unknown)])

    /// Every built-in style, in the library's order.
    public static let builtIn: [StateStyle] = [garageDoor, lock, blind, robot, detector, notice, `switch`]

    /// The built-in style with `id`.
    public static func builtIn(id: String) -> StateStyle? { builtIn.first { $0.id == id } }
}
