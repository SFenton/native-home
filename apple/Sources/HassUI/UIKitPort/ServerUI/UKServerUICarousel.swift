#if os(iOS)
import HassCore
import UIKit

/// Static pages stay mounted; visibility removes them from layout and accessibility without losing their identities.
@MainActor
final class UKServerUICarousel: UIView, UKGridMeasuring, UKStackMeasuring, UKFitCaching {
    private let carousel = UKCarouselView()
    private var children: [(String, UIView, Bool)] = []
    private var definition: ServerUICarousel?
    var blocksPublication: Bool { carousel.blocksPublication }
    var stackNaturalWidth: CGFloat { 0 }
    var stackFillsWidth: Bool { true }
    var stackShrinks: Bool { false }
    override init(frame: CGRect) { super.init(frame: frame); addSubview(carousel) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func needsReparent(_ views: [UIView]) -> Bool { children.map(\.1) != views }
    func clear() { children.forEach { $0.1.removeFromSuperview() } }
    func apply(_ value: ServerUICarousel, children: [(String, UIView, Bool)]) {
        let previous = self.children.filter(\.2).map(\.0)
        let current = previous.indices.contains(carousel.currentPage) ? previous[carousel.currentPage] : nil
        let shown = children.filter(\.2)
        let next = current.flatMap { id in shown.firstIndex(where: { $0.0 == id }) }
            ?? (current.flatMap { id in previous.firstIndex(of: id) }.flatMap { old in
                previous.prefix(old).reversed().compactMap { id in shown.firstIndex(where: { $0.0 == id }) }.first
            } ?? min(carousel.currentPage, max(0, shown.count - 1)))
        self.children = children; definition = value
        for (_, view, visible) in children where !visible && view.superview !== self { addSubview(view) }
        for (_, view, visible) in children { view.isHidden = !visible }
        carousel.configure(value.presentation, spacing: CGFloat(value.spacing.points), label: value.node.title)
        carousel.apply(shown.map { .init(id: $0.0, view: $0.1) })
        carousel.show(page: next, animated: false)
        setNeedsLayout(); ukRemeasureContainers()
    }
    func invalidateFit() { carousel.invalidateFit(); setNeedsLayout() }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { carousel.gridHeight(forWidth: width) }
    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }
    override func layoutSubviews() { super.layoutSubviews(); carousel.frame = bounds }
}
#endif
