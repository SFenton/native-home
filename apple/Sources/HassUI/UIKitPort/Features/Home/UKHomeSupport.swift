#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// Measures a view that lays itself out with Auto Layout (the notification banner) for a hand-laid column: its height at a width,
/// and hidden when the child is. The column reads `gridHeight(forWidth:)`.
@MainActor
final class UKFittingBox: UIView, UKGridMeasuring {
    let child: UIView
    var insets: UIEdgeInsets
    /// Called when the child shows or hides, so the page lays out again.
    var onVisibilityChange: (() -> Void)?
    private var observation: NSKeyValueObservation?

    init(_ child: UIView, insets: UIEdgeInsets = .zero) {
        self.child = child
        self.insets = insets
        super.init(frame: .zero)
        addSubview(child)
        isHidden = child.isHidden
        observation = child.observe(\.isHidden, options: [.new]) { [weak self] child, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isHidden != child.isHidden {
                    self.isHidden = child.isHidden
                    self.onVisibilityChange?()
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        guard !child.isHidden else { return 0 }
        let inner = max(1, width - insets.left - insets.right)
        let fitted = child.systemLayoutSizeFitting(CGSize(width: inner, height: UIView.layoutFittingCompressedSize.height),
                                                   withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        return ceil(fitted.height) + insets.top + insets.bottom
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width, height: gridHeight(forWidth: size.width)) }

    override func layoutSubviews() {
        super.layoutSubviews()
        child.frame = bounds.inset(by: insets)
    }
}

extension UIView {
    /// Asks every ancestor, up to the window, to lay out again: the way a height change deep in a
    /// column reaches the column (nothing here uses Auto Layout between the page and its cards).
    func ukSetNeedsLayoutUpward() {
        var view: UIView? = self
        while let current = view {
            current.setNeedsLayout()
            view = current.superview
        }
    }
}

#endif
