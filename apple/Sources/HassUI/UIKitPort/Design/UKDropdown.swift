#if os(iOS)
import HassDesign
import UIKit

// MARK: - Canonical Dropdown primitive

/// A pop-up menu button of choices, the current one checked: blue action value beside an optional symbol and an up-down chevron,
/// at least 44×44 pt (`showsMenuAsPrimaryAction = true`). HIG: Pop-up buttons.
@MainActor
final class UKDropdownButton: UIButton {
    private let content = UIStackView()
    private let symbolView = UIImageView()
    private let valueLabel = UILabel.uk(.body, ink: UKInk.action, lines: 1)
    private let chevron = UIImageView()

    init(label: String, identifier: String) {
        super.init(frame: .zero)
        showsMenuAsPrimaryAction = true
        symbolView.tintColor = UKInk.action
        symbolView.isAccessibilityElement = false
        symbolView.setContentHuggingPriority(.required, for: .horizontal)
        symbolView.isHidden = true
        chevron.image = UIImage(systemName: "chevron.up.chevron.down",
                                withConfiguration: UIImage.SymbolConfiguration(font: UKFont.footnoteEmphasis()))
        chevron.tintColor = UKInk.action
        chevron.isAccessibilityElement = false
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        content.axis = .horizontal
        content.alignment = .center
        content.spacing = 4
        content.isUserInteractionEnabled = false
        content.addArrangedSubview(symbolView)
        content.addArrangedSubview(valueLabel)
        content.addArrangedSubview(chevron)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget),
        ])
        accessibilityIdentifier = identifier
        accessibilityLabel = label
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    override var isEnabled: Bool {
        didSet { updateTint() }
    }

    private func updateTint() {
        let tint = isEnabled ? UKInk.action : UKDesignInk.secondary
        valueLabel.textColor = tint
        symbolView.tintColor = tint
        chevron.tintColor = tint
    }

    /// Shows the current value, optional leading symbol and menu actions.
    func update(value: String, symbol: String? = nil, actions: [UIAction], enabled: Bool = true, hint: String? = nil) {
        valueLabel.text = value
        symbolView.isHidden = symbol == nil
        symbolView.image = symbol.flatMap {
            UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(font: UKFont.bodyEmphasis()))
        }
        accessibilityValue = value
        if let hint { accessibilityHint = hint }
        isEnabled = enabled && !actions.isEmpty
        updateTint()
        menu = UIMenu(children: actions)
        invalidateIntrinsicContentSize()
    }
}

/// The canonical full-row native iOS Dropdown: a module-styled row (leading title + optional symbol, trailing ``UKDropdownButton``)
/// inside a system-appropriate 26 pt pill container when standalone (`isListRow == false`), or a flat row inside a grouped
/// ``UKModuleListView`` (`isListRow == true`).
///
/// On a `.sheet` surface the pill uses ``UKDesignSurface/sheetCell`` (`#FFFFFF` in light mode on `#F2F2F7` system grouped ground,
/// `#2C2C2E` in dark mode on `#1C1C1E`); on a `.page` surface it uses the translucent dark module material.
@MainActor
final class UKDropdownRow: UIView, UKSurfaceStyled {
    let button: UKDropdownButton
    private let row: UKRowView
    private var titleText: String
    private var symbolName: String?
    private var subtitleText: String?

    var surface: TileSurface {
        didSet {
            row.surface = surface
            updateContainer()
        }
    }

    /// When `true` (inside a `module-list` section), the surrounding ``UKModuleListView`` draws the card and hairlines.
    var isListRow = false { didSet { updateContainer() } }

    init(title: String, symbol: String? = nil, identifier: String, surface: TileSurface = .sheet) {
        self.titleText = title
        self.symbolName = symbol
        self.surface = surface
        let button = UKDropdownButton(label: title, identifier: identifier)
        self.button = button
        let row = UKRowView(.init(title, symbol: symbol, style: .module), accessory: button, surface: surface)
        row.isTextAccessible = false
        self.row = row
        super.init(frame: .zero)
        layer.cornerCurve = .continuous
        addSubview(row)
        row.ukPin(to: self)
        updateContainer()
        NotificationCenter.default.addObserver(self, selector: #selector(transparencyChanged),
                                               name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func transparencyChanged() { updateContainer() }

    private func updateContainer() {
        if isListRow {
            layer.cornerRadius = 0
            backgroundColor = .clear
        } else {
            layer.cornerRadius = HassTokens.Radius.module
            backgroundColor = surface == .sheet
                ? UKDesignSurface.sheetCell
                : UKDesignSurface.moduleTint(.thin, reduceTransparency: UIAccessibility.isReduceTransparencyEnabled)
        }
    }

    func update(value: String, valueSymbol: String? = nil, actions: [UIAction], enabled: Bool = true, hint: String? = nil) {
        button.update(value: value, symbol: valueSymbol, actions: actions, enabled: enabled, hint: hint)
    }

    func setEnabled(_ enabled: Bool) {
        button.isEnabled = enabled
    }

    func setSubtitle(_ subtitle: String?) {
        guard subtitleText != subtitle else { return }
        subtitleText = subtitle
        row.update(.init(titleText, subtitle: subtitle, symbol: symbolName, style: .module), accessory: button)
    }
}
#endif
