#if os(iOS)
import HassDesign
import UIKit

/// The look of ``UKPrimaryButton`` (`PrimaryButtonStyle`): the 50 pt capsule, and its fill and label colours.
@MainActor
public enum UKPrimaryButtonStyle {
    /// The button's height, and twice its corner radius.
    public static let height: CGFloat = PrimaryButtonStyle.height

    /// The destructive fill and label: the red that carries white text (4.8:1), in light and dark alike.
    public static let destructive: (fill: UIColor, label: UIColor) = (UIColor(HassTokens.RGB.Ink.badge), .white)

    /// The fill and label colours: the tint with white, or a family's glyph colour with dark text. Both are fixed, in light and
    /// dark sheets alike (the same values as `PrimaryButtonStyle.colors(_:)`).
    public static func colors(_ family: ColorFamily?) -> (fill: UIColor, label: UIColor) {
        guard let family else { return (UIColor(HassTokens.RGB.Ink.actionFill), .white) }
        return (UIColor(rgb: family.spec.glyph), UIColor(HassTokens.RGB.Ink.onFamilyFill))
    }
}

/// A screen's one primary action (`.agents/design/direction-g.md`, Controls: Primary buttons): a 50 pt capsule filled with
/// G's `#0071E3` and a white label, or a family's colour with dark text. The label wraps and the button grows at large
/// Dynamic Type rather than truncating.
///
/// ```swift
/// let save = UKPrimaryButton("Save") { model.save() }
/// let water = UKPrimaryButton("Start Watering", family: .water, isBusy: sending, busyTitle: "Starting") { start() }
/// save.isEnabled = model.canSave          // dims to 40% with the quick fade
/// ```
///
/// While `isBusy` the label gives way to an arc spinner and the busy title; the button keeps its colour and size and ignores
/// presses; VoiceOver reads the title with value "Busy". Fill it horizontally with constraints (it takes its parent's width),
/// or put it in a ``UKPillRow`` to keep it to its title's width.
public final class UKPrimaryButton: UIControl {
    /// The button's fill: the screen's primary action, a grey secondary one, or a red one that loses data or the session.
    public enum Prominence: Equatable, Sendable { case prominent, plain, destructive }

    /// The action; runs on touch-up inside unless the button is busy.
    public var action: () -> Void
    public var title: String { didSet { refresh() } }
    public var systemImage: String? { didSet { refresh() } }
    public var family: ColorFamily? { didSet { applyColors(animated: true) } }
    public var prominence: Prominence { didSet { applyColors(animated: true) } }
    public var busyTitle: String? { didSet { refresh() } }
    public var isBusy: Bool { didSet { if isBusy != oldValue { refresh() } } }

    /// The title shown and spoken while busy.
    public var activeTitle: String { isBusy ? (busyTitle ?? title) : title }

    /// Holds the busy arc still (a UI test launch: a turning arc keeps XCUITest from ever seeing the app idle).
    public var holdsSpinnerStill: Bool {
        get { spinner.isPaused }
        set { spinner.isPaused = newValue }
    }

    /// The width the title may take before it wraps, when the button's own width comes from the title (``UKPillRow`` sets it).
    var titleLimit: CGFloat? { didSet { if titleLimit != oldValue { wrapTitle() } } }

    private let fill = UIView()
    private let label = UILabel()
    private let icon = UIImageView()
    private let spinner = UKArcSpinnerView(.inline, label: "Loading")
    private let content = UIStackView()
    private var lastColors: (fill: UIColor, label: UIColor)?

    public init(_ title: String, systemImage: String? = nil, family: ColorFamily? = nil,
                prominence: Prominence = .prominent, isBusy: Bool = false,
                busyTitle: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.family = family
        self.prominence = prominence
        self.isBusy = isBusy
        self.busyTitle = busyTitle
        self.action = action
        super.init(frame: .zero)
        build()
        refresh()
        applyColors(animated: false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func build() {
        fill.isUserInteractionEnabled = false
        addSubview(fill)
        fill.ukPin(to: self)
        label.font = UKFont.preferred(.body, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body, scale: .default)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        spinner.setContentHuggingPriority(.required, for: .horizontal)
        spinner.isAccessibilityElement = false
        content.axis = .horizontal
        content.alignment = .center
        content.spacing = HassTokens.Spacing.s
        content.isUserInteractionEnabled = false
        [spinner, icon, label].forEach(content.addArrangedSubview)
        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        let minHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: UKPrimaryButtonStyle.height)
        NSLayoutConstraint.activate([
            minHeight,
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.topAnchor.constraint(equalTo: topAnchor, constant: HassTokens.Spacing.s),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -HassTokens.Spacing.s),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: HassTokens.Spacing.xl),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -HassTokens.Spacing.xl),
        ])
        fill.layer.cornerCurve = .continuous
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    private func refresh() {
        label.text = activeTitle
        spinner.isHidden = !isBusy
        spinner.accessibilityLabel = activeTitle
        if let systemImage, !isBusy {
            icon.image = UIImage(systemName: systemImage)
            icon.isHidden = false
        } else {
            icon.isHidden = true
        }
        accessibilityLabel = activeTitle
        accessibilityValue = isBusy ? "Busy" : ""
        invalidateIntrinsicContentSize()
    }

    private func applyColors(animated: Bool) {
        let colors: (fill: UIColor, label: UIColor) = switch prominence {
        case .prominent: UKPrimaryButtonStyle.colors(family)
        case .plain: (UKDesignInk.primary.withAlphaComponent(0.2), UKDesignInk.primary)
        case .destructive: UKPrimaryButtonStyle.destructive
        }
        defer { lastColors = colors }
        let apply = { [self] in
            fill.backgroundColor = colors.fill
            label.textColor = colors.label
            icon.tintColor = colors.label
            spinner.color = colors.label
        }
        if animated, lastColors != nil, lastColors?.fill != colors.fill, window != nil { UKMotion.stateColor(apply) } else { apply() }
    }

    @objc private func tapped() {
        if !isBusy { action() }
    }

    public override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { UKHoldRepeat.cancel(self) }
            // Enabling or disabling fades with `quick`.
            UKMotion.animate(.quick) { [self] in alpha = currentAlpha }
            accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        }
    }

    public override var isHighlighted: Bool {
        didSet { alpha = currentAlpha } // The press dim is immediate.
    }
    public override var isHidden: Bool { didSet { if isHidden { UKHoldRepeat.cancel(self) } } }
    public override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { UKHoldRepeat.cancel(self) } }

    private var currentAlpha: CGFloat {
        if !isEnabled { return CGFloat(HassTokens.ControlState.disabledOpacity) }
        return isHighlighted && !isBusy ? CGFloat(HassTokens.ControlState.pressedOpacity) : 1
    }

    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !isBusy && super.point(inside: point, with: event)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        wrapTitle()
        // A capsule, not a fixed radius: a wrapped label makes the button taller than 50 pt, and its ends stay round.
        fill.layer.cornerRadius = bounds.height / 2
    }

    /// The title wraps within the button's width (fixed by its parent) or ``titleLimit``, never at its own last width.
    private func wrapTitle() {
        UKWrapWidth.set(label, to: (titleLimit ?? bounds.width) - 2 * HassTokens.Spacing.xl - UKWrapWidth.reserved(besides: label, in: content))
    }
}

/// A ``UKPrimaryButton`` as a centred pill, as wide as its title. The row's width comes from its parent and is what the title wraps at.
final class UKPillRow: UIView {
    private let button: UKPrimaryButton
    private let side: CGFloat

    /// - Parameters:
    ///   - side: The least space on either side of the pill.
    ///   - bottom: The space below it.
    init(_ button: UKPrimaryButton, side: CGFloat = 0, bottom: CGFloat = 0) {
        self.button = button
        self.side = side
        super.init(frame: .zero)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        let hug = button.widthAnchor.constraint(equalToConstant: 0)
        hug.priority = .fittingSizeLevel
        NSLayoutConstraint.activate([
            hug,
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottom),
            button.centerXAnchor.constraint(equalTo: centerXAnchor),
            button.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: side),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0 { button.titleLimit = bounds.width - 2 * side }
    }
}
#endif
