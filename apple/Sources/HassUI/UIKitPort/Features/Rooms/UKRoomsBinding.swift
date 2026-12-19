#if os(iOS)
import HassCore
import HassDesign
import Observation
import UIKit

/// A ``UKDynamicGridView`` whose minimum tile width scales with Dynamic Type (`@ScaledMetric(relativeTo:)`) and that avoids the window's
/// hinge on a page.
@MainActor
class UKRoomsGrid: UKDynamicGridView {
    private let base: CGFloat
    private let style: UIFont.TextStyle
    /// Pages follow the Duo's fold (``UKDynamicGridView/followsFold``); a sheet does not.
    var avoidsHinge = true { didSet { followsFold = avoidsHinge } }

    init(minCellWidth: CGFloat, maxColumns: Int, spacing: CGFloat = HassTokens.Spacing.m, equalRowHeights: Bool = false,
         relativeTo style: UIFont.TextStyle = .subheadline, fill: UKGridFill = .share) {
        base = minCellWidth
        self.style = style
        super.init(configuration: UKGridConfiguration(minCellWidth: minCellWidth, maxColumns: maxColumns, spacing: spacing,
                                                      equalRowHeights: equalRowHeights, fill: fill))
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (grid: UKRoomsGrid, _) in grid.rescale() }
        rescale()
        followsFold = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func rescale() {
        var configuration = configuration
        let scaled = UKFont.scaled(base, relativeTo: style, traits: traitCollection)
        // A section minimum only grows with text size (duo-widths rule 5): text removes section columns, never adds them.
        configuration.minCellWidth = base >= DynamicGridMetrics.sectionMinWidth ? max(base, scaled) : scaled
        self.configuration = configuration
    }
}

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
