#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Shared form chrome

/// Builds the generic header and status sections shared by legacy and authored form sessions.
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
            let inset = UKScanInset(column, horizontal: HassTokens.Spacing.l, vertical: HassTokens.Spacing.s)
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
                let inset = UKScanInset(alert, horizontal: HassTokens.Spacing.l, vertical: HassTokens.Spacing.xs)
                inset.isAccessibilityElement = true
                inset.accessibilityIdentifier = status.identifier
                inset.accessibilityLabel = alert.accessibilityLabel
                inset.accessibilityTraits = .staticText
                return inset
            }
        )])
    }
}
#endif
