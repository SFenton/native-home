#if os(iOS)
import HassDesign
import UIKit

// MARK: - Step footer

/// Primary and secondary actions for a native authored form-flow step.
@MainActor
final class UKFormStepFooter: UIView {
    var onPrimary: () -> Void = {}
    var onSecondary: () -> Void = {}
    private let stack = UIStackView()
    private lazy var primary = UKPrimaryButton("Next", action: { [weak self] in self?.onPrimary() })
    private lazy var secondary = UKPrimaryButton("Secondary", prominence: .plain,
                                                 action: { [weak self] in self?.onSecondary() })

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = HassTokens.Spacing.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        primary.accessibilityIdentifier = "formflow.primary"
        secondary.accessibilityIdentifier = "formflow.secondary"
        stack.addArrangedSubview(primary)
        stack.addArrangedSubview(secondary)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates labels and state without replacing either button.
    func update(primaryTitle: String?, primaryEnabled: Bool, secondaryTitle: String?, secondaryEnabled: Bool) {
        let before = (primary.title, primary.isEnabled, primary.isHidden,
                      secondary.title, secondary.isEnabled, secondary.isHidden)
        primary.isHidden = primaryTitle == nil
        if let primaryTitle, primary.title != primaryTitle { primary.title = primaryTitle }
        if primary.isEnabled != primaryEnabled { primary.isEnabled = primaryEnabled }
        secondary.isHidden = secondaryTitle == nil
        if let secondaryTitle, secondary.title != secondaryTitle { secondary.title = secondaryTitle }
        if secondary.isEnabled != secondaryEnabled { secondary.isEnabled = secondaryEnabled }
        let after = (primary.title, primary.isEnabled, primary.isHidden,
                     secondary.title, secondary.isEnabled, secondary.isHidden)
        guard before != after else { return }
        accessibilityElements = stack.arrangedSubviews.filter { !$0.isHidden }
        invalidateIntrinsicContentSize()
        ukRemeasureContainers(includingSelf: true)
    }

    /// The first visible action; camera geometry clears the real button, not its host.
    var clearanceAnchor: UIView {
        [primary, secondary].first { !$0.isHidden && $0.alpha > 0 } ?? self
    }
}
#endif
