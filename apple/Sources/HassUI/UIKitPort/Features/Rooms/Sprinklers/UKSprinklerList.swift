#if os(iOS)
import HassDesign
import UIKit

// MARK: - Width-driven rows

/// A row whose height follows its width (a grid, two rows of buttons): Auto Layout cannot ask a frame-laid view for a height at a
/// width, so the view keeps a height constraint equal to ``height(forWidth:)`` at its current width, and the list (self-sizing
/// invalidation) grows the cell when it changes. Before the first layout it assumes ``estimatedWidth``.
@MainActor
class UKSprinklerWidthDrivenView: UIView {
    /// The width a row is assumed to get before layout (the list sets it).
    static var estimatedWidth: CGFloat = 340

    private var heightConstraint: NSLayoutConstraint!
    private var measuredWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        heightConstraint = heightAnchor.constraint(equalToConstant: HassTokens.minTarget)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The height at `width`. Subclasses override.
    func height(forWidth width: CGFloat) -> CGFloat { HassTokens.minTarget }

    /// Lays the children out in `bounds`. Subclasses override.
    func layoutContent() {}

    /// The content changed in a way that changes its height: measure again.
    func invalidateHeight() {
        measuredWidth = 0
        applyHeight(width: bounds.width > 0 ? bounds.width : Self.estimatedWidth)
        setNeedsLayout()
    }

    private func applyHeight(width: CGFloat) {
        let height = ceil(height(forWidth: width))
        measuredWidth = width
        if heightConstraint.constant != height { heightConstraint.constant = height }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, abs(bounds.width - measuredWidth) > 0.5 { applyHeight(width: bounds.width) }
        layoutContent()
    }
}
#endif
