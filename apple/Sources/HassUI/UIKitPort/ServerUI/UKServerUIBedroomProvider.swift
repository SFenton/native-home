#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Injected bedroom providers

/// Scene-owned providers. No ServerUI component discovers house configuration or creates a connection.
@MainActor
enum UKServerUIBedroomProvider {
    case bed(BedSideController)
    case wake(WakeLightController)
    case draft(ServerUIBedroomDraft)

    var identity: ObjectIdentifier {
        switch self {
        case .bed(let controller): ObjectIdentifier(controller)
        case .wake(let controller): ObjectIdentifier(controller)
        case .draft(let draft): ObjectIdentifier(draft)
        }
    }

    var available: Bool {
        switch self {
        case .bed(let controller): controller.sideAvailable
        case .wake(let controller): controller.live.available
        case .draft: true
        }
    }

    var kind: ServerUIBedroomControl.ProviderKind {
        switch self {
        case .bed: .bed
        case .wake: .wake
        case .draft(let draft):
            if case .bed = draft.value { .bedDraft } else { .wakeDraft }
        }
    }

    var protectsPublication: Bool {
        switch self {
        case .bed(let controller): controller.hasPendingCommands
        case .wake(let controller): controller.hasPendingCommands
        case .draft(let draft): draft.protectsPublication
        }
    }

    /// The canonical Bed family and fill, shared by the generic and compatibility tiles.
    static func tileFace(_ controller: BedSideController, isAvailable: Bool) -> ThermostatTileFace {
        var face = BedroomStyle.face(action: controller.action, level: controller.displayedTarget, isAvailable: isAvailable)
        if controller.scope.readOnly { face.isActive = false }
        return face
    }

    /// The Wake controller owns the subtitle and fill, but not whether the tile opens.
    static func tileFace(_ controller: WakeLightController, symbol: String) -> UKGlassTileModel {
        let snapshot = controller.snapshot
        let title = controller.config.title
        return UKGlassTileModel(title: title, subtitle: WakeLight.subtitle(snapshot), symbol: symbol, family: .lights,
                                isActive: WakeLight.fillsTile(snapshot), kind: .navigate, identifier: "room.card.\(title)")
    }

    /// The canonical disc face and typed route for a bed-side Power intent.
    func powerSpec() -> TileActionSpec? {
        guard case .bed(let controller) = self else { return nil }
        let state = EntityState(entityId: controller.config.climateEntityId,
                                state: controller.sideAvailable ? (controller.isOn ? "on" : "off") : "unavailable")
        var spec = BedSidePowerActions(controller.config, isReadOnly: controller.scope.readOnly).actions(for: state)[0]
        if controller.hasPendingCommands, spec.phase == .ready { spec = spec.with(phase: .inFlight) }
        spec.isError = spec.phase == .ready && controller.powerFailed
        return spec
    }

    var error: String? {
        switch self {
        case .bed(let controller):
            controller.commandError ?? (controller.overlay.failures.isEmpty ? nil : "Home Assistant did not respond.")
        case .wake(let controller): controller.error
        case .draft(let draft): draft.error ?? draft.problems.first
        }
    }
}
#endif
