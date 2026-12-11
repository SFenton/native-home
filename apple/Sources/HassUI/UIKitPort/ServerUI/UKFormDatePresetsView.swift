#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Date preset rows

/// Single-choice calendar offsets drawn in authored order with a native checkmark trait.
@MainActor
final class UKFormDatePresetsView: UIView {
    private let stack = UIStackView()
    private var rows: [Row] = []
    private let selected: (Int) -> Bool
    private let choose: (Int) -> Void

    init(presets: [ServerUIFormFlow.Preset], identifier: String,
         selected: @escaping (Int) -> Bool, choose: @escaping (Int) -> Void) {
        self.selected = selected
        self.choose = choose
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        for (index, preset) in presets.enumerated() {
            let row = Row(title: preset.label, identifier: identifier + ".\(index)")
            row.addAction(UIAction { [weak self] _ in self?.choose(index) }, for: .touchUpInside)
            rows.append(row)
            stack.addArrangedSubview(row)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Reapplies selected and enabled state without replacing a row.
    func update(enabled: Bool) {
        for (index, row) in rows.enumerated() {
            row.isEnabled = enabled
            row.show(selected: selected(index))
        }
    }

    private final class Row: UIControl {
        private let label = UILabel.uk(.body, ink: UKDesignInk.primary)
        private let check = UIImageView(image: UIImage(systemName: "checkmark"))

        init(title: String, identifier: String) {
            super.init(frame: .zero)
            label.text = title
            label.numberOfLines = 0
            check.tintColor = UKDesignInk.action
            check.isHidden = true
            check.setContentHuggingPriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [label, check])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = HassTokens.Spacing.m
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: HassTokens.Spacing.m),
                row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -HassTokens.Spacing.m),
                row.topAnchor.constraint(equalTo: topAnchor, constant: HassTokens.Spacing.s),
                row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -HassTokens.Spacing.s),
                heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget),
            ])
            accessibilityIdentifier = identifier
            accessibilityLabel = title
            accessibilityTraits = .button
            isAccessibilityElement = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func show(selected: Bool) {
            check.isHidden = !selected
            var traits: UIAccessibilityTraits = [.button]
            if selected { traits.insert(.selected) }
            if !isEnabled { traits.insert(.notEnabled) }
            accessibilityTraits = traits
        }

        override var isEnabled: Bool {
            didSet {
                alpha = isEnabled ? 1 : 0.4
                if !isEnabled { accessibilityTraits.insert(.notEnabled) }
            }
        }
    }
}
#endif
