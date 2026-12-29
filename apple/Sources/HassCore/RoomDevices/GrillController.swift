import Foundation
import Observation

/// Drives the grill sheet (web `GrillModalContent.tsx`): the grill's state and four detail cards; the two switches
/// can be tapped.
@MainActor
@Observable
public final class GrillController {
    /// How a detail card shows.
    public struct DetailDisplay: Equatable, Sendable {
        public var value: String
        public var isActive: Bool
        public var isUnavailable: Bool
        /// A switch that can be tapped.
        public var isActionable: Bool
    }

    public static let revert: Duration = .seconds(2)

    public let config: GrillConfig
    public let commands: RoomDeviceCommands

    /// Creates a controller.
    public init(config: GrillConfig = .bearGrills, store: EntityStore, caller: any HassServiceCalling,
                scheduler: any RevertScheduler = TaskRevertScheduler()) {
        self.config = config
        var rules: [String: OptimisticOverlay.ClearRule] = [:]
        for detail in config.details where detail.isSwitch { rules[detail.entityId] = .liveChange }
        commands = RoomDeviceCommands(store: store, caller: caller, rules: rules, scheduler: scheduler)
    }

    /// The grill's state line, e.g. `Idle` or `Unavailable`.
    public var stateText: String {
        guard let entity = commands.entity(config.stateEntityId) else { return "Unavailable" }
        return EntityState.isUnavailable(entity.state) ? "Unavailable" : StateText.titleCase(entity.state)
    }

    /// The grill is off or unreachable (the room card greys out; web `disabledStates`).
    public var isOff: Bool {
        let state = commands.entity(config.stateEntityId)?.state
        return EntityState.isUnavailable(state) || state == "off"
    }

    /// How a card shows.
    public func display(_ detail: GrillConfig.Detail) -> DetailDisplay {
        let unavailable = EntityState.isUnavailable(commands.entity(detail.entityId)?.state)
        let shown = commands.displayed(detail.entityId)
        var entity = commands.entity(detail.entityId)
        if let shown { entity?.state = shown }
        let value: String = if unavailable { "Unavailable" } else if let entity { Self.value(entity) } else { "Unavailable" }
        return DetailDisplay(value: value, isActive: !unavailable && (entity?.isActive ?? false),
                             isUnavailable: unavailable, isActionable: detail.isSwitch && !unavailable)
    }

    /// A sensor's value with its unit, or a switch's On/Off.
    static func value(_ entity: EntityState) -> String {
        if entity.domain == "switch" { return entity.state == "on" ? "On" : "Off" }
        let unit = entity.attributes["unit_of_measurement"]?.string ?? ""
        return unit.isEmpty || entity.state.hasSuffix(unit) ? entity.state : "\(entity.state)\(unit == "%" ? "" : " ")\(unit)"
    }

    /// Flips a switch with an explicit `turn_on` / `turn_off` (the web sends `homeassistant.toggle`).
    public func toggle(_ detail: GrillConfig.Detail) {
        let display = display(detail)
        guard display.isActionable else { return }
        let next = !display.isActive
        commands.perform(ServiceCall("switch", next ? "turn_on" : "turn_off", target: detail.entityId),
                         intents: [OptimisticIntent(detail.entityId, next ? "on" : "off", revertAfter: Self.revert)])
    }
}
