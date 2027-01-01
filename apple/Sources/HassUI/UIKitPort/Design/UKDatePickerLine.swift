#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// A `DatePicker` row: the title on the left and the compact picker on the right, 44 pt at least.
@MainActor
final class UKDatePickerLine: UIView {
    let picker = UIDatePicker()

    init(title: String, mode: UIDatePicker.Mode, date: Date, identifier: String, onChange: @escaping (Date) -> Void) {
        super.init(frame: .zero)
        picker.datePickerMode = mode
        picker.preferredDatePickerStyle = .compact
        picker.date = date
        picker.accessibilityIdentifier = identifier
        picker.accessibilityLabel = title
        picker.addAction(UIAction { [weak picker] _ in if let picker { onChange(picker.date) } }, for: .valueChanged)
        let label = UILabel.uk(.body, ink: UKDesignInk.primary)
        label.text = title
        picker.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, picker])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = HassTokens.Spacing.s
        addSubview(row)
        row.ukPin(to: self)
        heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func applyLimits(min: String?, max: String?) {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = picker.datePickerMode == .date ? "yyyy-MM-dd" : "HH:mm"
        picker.isEnabled = !(min != nil && max != nil && min! > max!)
        picker.minimumDate = min.flatMap { formatter.date(from: $0) }
        picker.maximumDate = max.flatMap { formatter.date(from: $0) }
    }
}

#endif
