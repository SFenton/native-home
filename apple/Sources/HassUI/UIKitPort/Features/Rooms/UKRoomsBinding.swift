#if os(iOS)
import HassCore
import HassDesign
import Observation
import UIKit
/// Binding helpers: a tile follows the entities its model closure reads, and the grid measures again when its text changed height.
@MainActor
enum UKRoomsBind {
    /// Shows `model()` on `tile` now and again whenever anything it read changes. The first run never cross-fades.
    static func tile(_ tile: UKGlassTileView, bag: UKObservationBag, environment: UKTileEnvironment,
                     action: (() -> Void)? = nil, perform: ((TileActionItem.ID) -> Void)? = nil, model: @escaping @MainActor () -> UKGlassTileModel) {
        var first = true
        bag.observe { [weak tile] in
            guard let tile else { return }
            let next = model()
            let old = tile.model
            tile.configure(next, environment: environment, animated: !first, action: action, perform: perform)
            if !first, old.subtitle != next.subtitle || old.title != next.title { tile.ukRemeasureContainers() }
            first = false
        }
    }

    /// A read-only tile (`.state`): sensors and entity readings.
    static func readOnly(bag: UKObservationBag, environment: UKTileEnvironment, model: @escaping @MainActor () -> UKGlassTileModel) -> UKGlassTileView {
        let view = UKGlassTileView(model: model(), environment: environment)
        tile(view, bag: bag, environment: environment, model: model)
        return view
    }

}
#endif
