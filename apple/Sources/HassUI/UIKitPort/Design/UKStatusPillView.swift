#if os(iOS)
import HassDesign
import UIKit

/// A labeled status value with a tone (`StatusPill`, pattern: `.agents/patterns/status-pill.md`). Read-only: VoiceOver reads the
/// label, then the value and detail, as one element.
///
/// ```swift
/// bag.observe { [weak pill] in pill?.configure(label: "Garage", value: store.entity(id).state, symbol: "door.garage.closed", tone: .ok) }
/// ```
@MainActor
final class UKStatusPillView: UIControl, UKGridMeasuring {
    enum Placement { case rail, cell }
    var placement: Placement = .cell { didSet { setNeedsLayout(); invalidateIntrinsicContentSize() } }
    private let ground = CALayer()
    private let highlight = CAGradientLayer()
    private var fill: ChipTint?
    private var glyph: UIColor?
    private var action: (() -> Void)?
    private(set) var label: String
    private(set) var value: String
    private(set) var detail: String?
    private(set) var symbol: String
    private(set) var tone: StatusPill.Tone
    private let surface: StatusPill.Surface
    /// The first values have not arrived (`EnvironmentValues.valuesPending`): the value is a muted placeholder, never "Unavailable".
    var valuesPending = false { didSet { if valuesPending != oldValue { refresh(animated: false) } } }

    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let iconView = UIImageView()
    private let labelView = UILabel()
    private let valueView = UILabel()
    private let detailView = UILabel()
    private let pendingBar = UKPendingValueBar()

    init(label: String, value: String, detail: String? = nil, symbol: String, tone: StatusPill.Tone = .neutral, surface: StatusPill.Surface = .page) {
        self.label = label
        self.value = value
        self.detail = detail
        self.symbol = symbol
        self.tone = tone
        self.surface = surface
        super.init(frame: .zero)
        layer.addSublayer(ground)
        ground.masksToBounds = true
        highlight.colors = [UIColor.white.withAlphaComponent(ChipTint.highlight).cgColor, UIColor.clear.cgColor]
        highlight.startPoint = CGPoint(x: 0.5, y: 0); highlight.endPoint = CGPoint(x: 0.5, y: 0.5)
        ground.addSublayer(highlight)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        layer.cornerRadius = HassTokens.Radius.chip
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        switch surface {
        case .page: addSubview(blur)
        case .groupedList: backgroundColor = .secondarySystemGroupedBackground
        case .module: break
        }
        iconView.contentMode = .center
        labelView.textColor = UKInk.secondary
        valueView.textColor = UKInk.primary
        detailView.textColor = UKInk.secondary
        for view in [labelView, valueView, detailView] { view.numberOfLines = 0 }
        for view in [iconView, labelView, valueView, detailView, pendingBar] as [UIView] { view.isAccessibilityElement = false; addSubview(view) }
        isAccessibilityElement = true
        ukOnContentSizeChange { [weak self] in self?.refresh(animated: false) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows new values; a tone change cross-fades the icon.
    func configure(label: String, value: String, detail: String? = nil, symbol: String, tone: StatusPill.Tone = .neutral) {
        let toneChanged = tone != self.tone
        self.label = label
        self.value = value
        self.detail = detail
        self.symbol = symbol
        self.tone = tone
        refresh(animated: toneChanged)
    }
    func configureStatus(fill: ChipTint?, glyph: UIColor?, action: (() -> Void)?) {
        self.fill = fill; self.glyph = glyph; self.action = action
        isUserInteractionEnabled = action != nil
        accessibilityTraits = action == nil ? .staticText : .button
        accessibilityHint = action == nil ? nil : "Opens its details"
        refresh(animated: window != nil)
    }
    @objc private func tapped() { action?() }
    override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { alpha = isHighlighted ? 0.8 : 1 } } }

    /// The size the containers above were last told about (``UIView/ukRemeasureContainers(ifSizeChangedFrom:)``).
    private var measured = CGSize.zero

    private func refresh(animated: Bool) {
        iconView.image = UKFont.symbol(symbol, style: .body, weight: .semibold, filled: fill != nil, traits: traitCollection)
        labelView.font = UKFont.preferred(.footnote, traits: traitCollection)
        valueView.font = UKFont.rowTitle(traitCollection, monospacedDigit: true)
        detailView.font = UKFont.preferred(.footnote, traits: traitCollection)
        labelView.text = label
        valueView.text = valuesPending ? nil : value
        valueView.isHidden = valuesPending
        pendingBar.isHidden = !valuesPending
        detailView.text = valuesPending ? nil : detail
        detailView.isHidden = valuesPending || detail == nil
        let color = glyph ?? fill.map { UIColor(rgb: $0.glyph) } ?? UIColor(StatusPill.colorToken(valuesPending ? .unavailable : tone))
        let ink = fill != nil ? UIColor.white : UKInk.primary
        labelView.textColor = fill != nil ? .white : UKInk.secondary
        valueView.textColor = ink
        detailView.textColor = fill != nil ? .white : UKInk.secondary
        ground.backgroundColor = fill.map { UIColor(rgb: $0.fill).cgColor }
        highlight.opacity = fill == nil ? 0 : 1
        blur.isHidden = fill != nil
        if animated, window != nil {
            MotionAudit.noteStateColor("StatusPill")
            UIView.animate(withDuration: UKMotion.stateDuration, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) { self.iconView.tintColor = color }
        } else {
            iconView.tintColor = color
        }
        accessibilityLabel = label
        accessibilityValue = valuesPending ? StatusPill.pendingValue : StatusPill.accessibilityValue(value: value, detail: detail)
        setNeedsLayout()
        invalidateIntrinsicContentSize()
        // Text, symbol or size category changed the pill's size: the containers above measure it again (a live tick that keeps it does nothing).
        ukRemeasureContainers(ifSizeChangedFrom: &measured, atWidth: bounds.width > 0 ? bounds.width : 10_000)
    }

    private struct Frames {
        var size: CGSize
        var icon, label, value, detail, pending: CGRect
    }

    private func frames(width: CGFloat) -> Frames {
        let pad = HassTokens.Spacing.m
        let trailing = placement == .rail ? HassTokens.Spacing.l : pad
        let gap = HassTokens.Spacing.s
        let iconSize = iconView.image?.size ?? .zero
        let textWidth = max(1, width - pad - trailing - iconSize.width - gap)
        func height(_ label: UILabel) -> CGFloat {
            ceil(label.sizeThatFits(CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)).height)
        }
        let labelHeight = height(labelView)
        var y = placement == .rail ? HassTokens.Spacing.xs : pad
        let labelFrame = CGRect(x: pad + iconSize.width + gap, y: y, width: textWidth, height: labelHeight)
        y += labelHeight + 2
        var valueFrame = CGRect.zero, pendingFrame = CGRect.zero, detailFrame = CGRect.zero
        if valuesPending {
            let size = pendingBar.sizeThatFits(.zero)
            pendingFrame = CGRect(x: labelFrame.minX, y: y, width: size.width, height: size.height)
            y += size.height
        } else {
            let valueHeight = height(valueView)
            valueFrame = CGRect(x: labelFrame.minX, y: y, width: textWidth, height: valueHeight)
            y += valueHeight
            if detail != nil {
                let detailHeight = height(detailView)
                detailFrame = CGRect(x: labelFrame.minX, y: y + 2, width: textWidth, height: detailHeight)
                y += 2 + detailHeight
            }
        }
        let total = max(y + (placement == .rail ? HassTokens.Spacing.xs : pad), placement == .rail ? 48 : HassTokens.minTarget)
        // The icon sits on the first text baseline (`HStack(alignment: .firstTextBaseline)`).
        let baseline = labelFrame.minY + labelView.font.ascender
        let iconBaseline = iconView.image?.baselineOffsetFromBottom ?? 0
        let iconFrame = CGRect(x: pad, y: baseline - (iconSize.height - iconBaseline), width: iconSize.width, height: iconSize.height)
        let natural = max(labelView.sizeThatFits(.init(width: 10_000, height: CGFloat.greatestFiniteMagnitude)).width,
                          valueView.sizeThatFits(.init(width: 10_000, height: CGFloat.greatestFiniteMagnitude)).width,
                          detailView.isHidden ? 0 : detailView.sizeThatFits(.init(width: 10_000, height: CGFloat.greatestFiniteMagnitude)).width)
        let usedWidth = placement == .rail ? min(width, ceil(pad + iconSize.width + gap + natural + trailing)) : width
        return Frames(size: CGSize(width: usedWidth, height: total), icon: iconFrame, label: labelFrame, value: valueFrame, detail: detailFrame, pending: pendingFrame)
    }

    func gridHeight(forWidth width: CGFloat) -> CGFloat { frames(width: width).size.height }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { ukRemeasureContainers(ifSizeChangedFrom: &measured, atWidth: bounds.width > 0 ? bounds.width : 10_000) }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let text = [labelView, valueView, detailView].filter { !$0.isHidden && $0.text?.isEmpty == false }
            .map { $0.sizeThatFits(unbounded).width }.max() ?? 0
        let pending = valuesPending ? pendingBar.sizeThatFits(unbounded).width : 0
        let natural = 2 * HassTokens.Spacing.m + HassTokens.Spacing.s + (iconView.image?.size.width ?? 0) + max(text, pending)
        let width = size.width.isFinite && size.width > 0 ? min(size.width, natural) : natural
        return frames(width: max(1, width)).size
    }
    override var intrinsicContentSize: CGSize { sizeThatFits(CGSize(width: 10_000, height: 0)) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = frames(width: bounds.width)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ground.frame = bounds
        ground.cornerRadius = placement == .rail ? UKChipShape.cornerRadius(height: bounds.height, title: labelView.font, summary: valueView.font) : HassTokens.Radius.chip
        ground.cornerCurve = .continuous
        highlight.frame = ground.bounds
        CATransaction.commit()
        blur.frame = bounds
        iconView.frame = frames.icon
        labelView.frame = frames.label
        valueView.frame = frames.value
        detailView.frame = frames.detail
        pendingBar.frame = frames.pending
    }
}
/// Corner geometry shared with the rail: wrapped text keeps the one-line radius.
enum UKChipShape {
    static func cornerRadius(height: CGFloat, title: UIFont?, summary: UIFont?) -> CGFloat {
        let lines = ceil(title?.lineHeight ?? 0) + ceil(summary?.lineHeight ?? 0)
        let oneLine = max(48, lines + 2 * HassTokens.Spacing.xs)
        return min(height, oneLine) / 2
    }
}
#endif
