#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Shared form chrome

/// Builds the generic header and status sections of an authored form session.
@MainActor
enum UKFormChromeSections {
    static func header(_ header: ServerUIFormHeader) -> UKFormSection? {
        let subtitle = SheetSubtitle.isShown ? nil : header.subtitle
        let instructions = header.instructions
        let key = "\(subtitle ?? "")|\(instructions ?? "")"
        guard subtitle != nil || instructions != nil else { return nil }
        return UKFormSection(id: "header", rows: [UKFormRow(id: "header-" + key, .clear {
            let column = UIStackView()
            column.axis = .vertical
            column.spacing = HassTokens.Spacing.xs
            if let subtitle {
                let label = UILabel.uk(.subheadline, weight: .semibold, ink: UKDesignInk.secondary)
                label.text = subtitle
                label.accessibilityIdentifier = "formflow.subtitle"
                column.addArrangedSubview(label)
            }
            if let instructions {
                let label = UILabel.uk(.body, ink: UKDesignInk.secondary)
                let paragraph = NSMutableParagraphStyle()
                paragraph.paragraphSpacing = 8
                label.attributedText = NSAttributedString(string: instructions, attributes: [.paragraphStyle: paragraph])
                column.addArrangedSubview(label)
            }
            let inset = UKFormInset(column, horizontal: HassTokens.Spacing.l, vertical: HassTokens.Spacing.s)
            inset.isAccessibilityElement = true
            inset.accessibilityLabel = [subtitle, instructions].compactMap { $0 }.joined(separator: ", ")
            return inset
        })])
    }

    static func status(_ status: ServerUIFormStatus) -> UKFormSection {
        let severity: UKInlineAlertView.Severity = switch status.severity {
        case .info: .info
        case .warning: .warning
        case .error: .error
        }
        return UKFormSection(id: "status", rows: [UKFormRow(
            id: "status-\(status.message)-\(status.severity)", .clear {
                let alert = UKInlineAlertView(status.message, severity: severity, stacksAtAccessibilitySizes: true)
                let inset = UKFormInset(alert, horizontal: HassTokens.Spacing.l, vertical: HassTokens.Spacing.xs)
                inset.isAccessibilityElement = true
                inset.accessibilityIdentifier = status.identifier
                inset.accessibilityLabel = alert.accessibilityLabel
                inset.accessibilityTraits = .staticText
                return inset
            }
        )])
    }
}

/// Insets a clear row's content and measures it at the width that remains.
final class UKFormInset: UIView {
    private let child: UIView
    private let horizontal: CGFloat
    private let vertical: CGFloat
    private var measuredWidth: CGFloat = -1

    init(_ child: UIView, horizontal: CGFloat = 0, vertical: CGFloat = 0) {
        self.child = child
        self.horizontal = horizontal
        self.vertical = vertical
        super.init(frame: .zero)
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontal),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontal),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if abs(measuredWidth - bounds.width) > 0.5 {
            measuredWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        let width = targetSize.width.isFinite
            ? max(1, targetSize.width - 2 * horizontal)
            : UIView.layoutFittingCompressedSize.width
        let fitted = child.systemLayoutSizeFitting(
            CGSize(width: width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        return CGSize(
            width: targetSize.width.isFinite ? targetSize.width : fitted.width + 2 * horizontal,
            height: fitted.height + 2 * vertical
        )
    }

    override var intrinsicContentSize: CGSize {
        guard bounds.width > 0 else {
            return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
        }
        return CGSize(
            width: UIView.noIntrinsicMetric,
            height: systemLayoutSizeFitting(
                CGSize(width: bounds.width, height: 0),
                withHorizontalFittingPriority: .fittingSizeLevel,
                verticalFittingPriority: .fittingSizeLevel
            ).height
        )
    }
}
#endif
