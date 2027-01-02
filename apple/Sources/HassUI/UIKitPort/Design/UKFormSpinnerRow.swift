#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// A loading list's arc, centred in a 44 pt row (`ArcSpinner(.compact, label: "Loading …")`).
@MainActor
final class UKFormSpinnerRow: UIView {
    private let spinner: UKArcSpinnerView

    init(label: String) {
        spinner = UKArcSpinnerView(.compact, label: label)
        super.init(frame: .zero)
        spinner.color = UKDesignInk.primary
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor), spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
