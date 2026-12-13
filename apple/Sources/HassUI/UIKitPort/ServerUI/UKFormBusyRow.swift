#if os(iOS)
import HassDesign
import UIKit

// MARK: - Blocking operation

/// A centred indeterminate activity row for one blocking form-flow operation.
@MainActor
final class UKFormBusyRow: UIView {
    private let spinner = UIActivityIndicatorView(style: .large)
    private let label = UILabel.uk(.subheadline, ink: UKDesignInk.primary, alignment: .center)

    init(_ text: String) {
        super.init(frame: .zero)
        label.text = text
        label.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = HassTokens.Spacing.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: HassTokens.Spacing.xl),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -HassTokens.Spacing.xl),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: HassTokens.Spacing.xl),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -HassTokens.Spacing.xl),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
        ])
        isAccessibilityElement = true
        accessibilityLabel = text
        accessibilityValue = "Busy"
        accessibilityTraits = [.updatesFrequently, .staticText]
        accessibilityIdentifier = "formflow.busy"
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil || UKDesign.animationsPaused { spinner.stopAnimating() } else { spinner.startAnimating() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
