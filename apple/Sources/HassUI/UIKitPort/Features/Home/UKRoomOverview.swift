#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Layout helpers

/// One label with room around it, sized at its natural height.
@MainActor
final class UKLabelBox: UIView, UKGridMeasuring {
    let label: UILabel

    init(_ label: UILabel) {
        self.label = label
        super.init(frame: .zero)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func gridHeight(forWidth width: CGFloat) -> CGFloat { ceil(label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height) }
    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width, height: gridHeight(forWidth: size.width)) }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
    }
}

#endif
