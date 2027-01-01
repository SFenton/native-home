#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
enum UKLabeledField {
    static func labeled(_ title: String, field: UIView) -> UIStackView {
        let heading = UILabel.uk(.subheadline, weight: .semibold, ink: UKDesignInk.primary)
        heading.text = title
        let column = UIStackView(arrangedSubviews: [heading, field])
        column.axis = .vertical; column.spacing = HassTokens.Spacing.s
        return column
    }
}
#endif
