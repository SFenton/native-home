#if os(iOS)
import HassDesign
import UIKit

@MainActor
class UKCheckControl: UIControl {
    var onToggle: (() -> Void)?
    private let glyph = UIImageView()
    var showsGlyph = true { didSet { glyph.isHidden = !showsGlyph } }
    var checked = false { didSet { glyph.image = UIImage(systemName: checked ? "checkmark.circle.fill" : "circle"); glyph.tintColor = checked ? UKDesignInk.success : UKDesignInk.secondary; accessibilityValue = checked ? "Checked" : "Unchecked" } }
    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? CGFloat(HassTokens.ControlState.pressedOpacity) : 1 } }
    init() {
        super.init(frame: .zero)
        glyph.tintColor = UKDesignInk.secondary; glyph.isUserInteractionEnabled = false
        addSubview(glyph); glyph.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), glyph.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10), glyph.topAnchor.constraint(equalTo: topAnchor, constant: 10), glyph.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)])
        checked = false
        glyph.image = UIImage(systemName: "circle")
        addAction(UIAction { [weak self] _ in UKTapFeedback.tap(); self?.onToggle?() }, for: .touchUpInside)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: CGSize { .init(width: 44, height: 44) }
}
#endif
