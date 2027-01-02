#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// The generic circular glyph key; its title is spoken, never drawn.
@MainActor
final class UKKeyButton: UIControl, UKGridMeasuring {
    private let circle = UIView(), ring = UIView(), glyph = UIImageView()
    private var active = false, toggle = false, activeLabel: String?, title = "", symbol = "", activeSymbol: String?
    private var activeFill: ServerUICompositionDocument.TileFill?
    private var failed = false
    var size: ServerUICompositionDocument.BoundControl.Key.Size = .regular { didSet { invalidateIntrinsicContentSize(); setNeedsLayout(); update() } }
    var action: (() -> Void)?
    var suppressTap = false
    private var diameter: CGFloat { size == .compact ? 44 : 56 }
    private var glyphSize: CGFloat { size == .compact ? 18 : 24 }
    var gridMinimumWidth: CGFloat { diameter }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { diameter }
    override var intrinsicContentSize: CGSize { CGSize(width: diameter, height: diameter) }
    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }

    init() {
        super.init(frame: .zero)
        isAccessibilityElement = true
        showsLargeContentViewer = true
        for item in [circle, ring, glyph] { item.isUserInteractionEnabled = false; addSubview(item) }
        glyph.contentMode = .center
        ring.layer.borderWidth = 2
        addAction(UIAction { [weak self] _ in guard let self, !self.suppressTap else { return }; self.fire() }, for: .touchUpInside)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: Self, _) in view.update() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(title: String, symbol: String, toggle: Bool, active: Bool, activeSymbol: String? = nil, activeLabel: String? = nil, activeFill: ServerUICompositionDocument.TileFill? = nil, failed: Bool = false) {
        self.title = title; self.symbol = symbol; self.toggle = toggle; self.active = active; self.activeSymbol = activeSymbol; self.activeLabel = activeLabel; self.activeFill = activeFill; self.failed = failed
        update()
    }
    override var isEnabled: Bool { didSet { if !isEnabled { UKHoldRepeat.cancel(self) }; update() } }
    override var isHighlighted: Bool { didSet { updatePress() } }
    override var isHidden: Bool { didSet { if isHidden { UKHoldRepeat.cancel(self) } } }
    override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { UKHoldRepeat.cancel(self) } }
    private func update() {
        let drawn = active ? activeSymbol ?? symbol : symbol
        let font = UIFont.systemFont(ofSize: glyphSize, weight: .semibold)
        glyph.image = UIImage(systemName: drawn, withConfiguration: UIImage.SymbolConfiguration(font: font))
        glyph.tintColor = active ? activeInk : UKDesignInk.primary
        circle.backgroundColor = active ? fill : UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: 0x767680, alpha: 0.24) : UIColor(rgb: 0x767680, alpha: 0.12) }
        ring.isHidden = !failed && (!toggle || active)
        ring.layer.borderColor = (failed ? UKDesignInk.danger : UKDesignSurface.separator).resolvedColor(with: traitCollection).cgColor
        alpha = isEnabled ? 1 : 0.38
        accessibilityLabel = active ? activeLabel ?? title : title
        accessibilityValue = toggle && activeLabel == nil ? (active ? "On" : "Off") : nil
        accessibilityTraits = (toggle && activeLabel == nil ? UIAccessibilityTraits.toggleButton : .button).union(isEnabled ? [] : .notEnabled)
        largeContentTitle = accessibilityLabel
        largeContentImage = glyph.image
        updatePress()
    }
    private var fill: UIColor {
        guard let rgb = activeFill?.rgb(isDark: traitCollection.userInterfaceStyle == .dark) else { return UKDesignInk.actionFill }
        return UIColor(red: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 1)
    }
    private var activeInk: UIColor {
        guard let rgb = activeFill?.rgb(isDark: traitCollection.userInterfaceStyle == .dark) else { return .white }
        let packed = UInt32(rgb.red) << 16 | UInt32(rgb.green) << 8 | UInt32(rgb.blue)
        return UIColor(TileFaceInk.onGround(rgb: packed, surface: .sheet, finish: .solid).primary)
    }
    private func updatePress() {
        let pressed = isHighlighted && isEnabled
        let reduce = UIAccessibility.isReduceMotionEnabled
        transform = pressed && !reduce ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        if pressed && reduce { alpha = 0.7 } else { alpha = isEnabled ? 1 : 0.38 }
    }
    private func fire() { guard isEnabled else { return }; UKTapFeedback.tap(); action?() }
    override func accessibilityActivate() -> Bool { guard isEnabled else { return false }; fire(); return true }
    override func layoutSubviews() {
        super.layoutSubviews()
        circle.frame = bounds; ring.frame = bounds.insetBy(dx: 1, dy: 1)
        circle.layer.cornerRadius = bounds.width / 2; ring.layer.cornerRadius = ring.bounds.width / 2
        glyph.frame = bounds
    }
}
#endif
