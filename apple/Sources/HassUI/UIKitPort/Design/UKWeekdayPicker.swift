#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// A Sunday to Saturday day picker (`WeekdayPicker`; web day chips).
@MainActor
final class UKWeekdayPicker: UIStackView {
    private let grid = UKDynamicGridView(configuration: UKGridConfiguration(minCellWidth: 52, maxColumns: 7))
    private var chips: [Weekday: UKChipButton] = [:]
    private let host: UKGridHost
    private var days: [Weekday]
    var selectedDays: [Weekday] { days }
    private let onChange: ([Weekday]) -> Void

    /// - Parameter title: The heading above the chips, or nil when the surrounding section already names them.
    convenience init(title: String?, days: [Weekday], identifier: String, onChange: @escaping ([Weekday]) -> Void) {
        self.init(title: title, days: days, choices: Weekday.allCases.map { ($0, $0.shortLabel) },
                  identifier: identifier, accessibilityLabel: { day, _ in day.label }, onChange: onChange)
    }

    /// Authored order and visible labels, retaining the canonical checkmarks and weekday semantics.
    init(title: String?, days: [Weekday], choices: [(Weekday, String)], identifier: String,
         accessibilityLabel: (Weekday, String) -> String = { _, label in label }, onChange: @escaping ([Weekday]) -> Void) {
        self.days = days
        self.onChange = onChange
        host = UKGridHost(grid)
        super.init(frame: .zero)
        axis = .vertical
        spacing = HassTokens.Spacing.s
        if let title {
            let heading = UILabel.uk(.subheadline, weight: .semibold, ink: UKDesignInk.primary)
            heading.text = title
            addArrangedSubview(heading)
        }
        for (day, label) in choices {
            chips[day] = UKChipButton(title: label, accessibilityTitle: accessibilityLabel(day, label), shape: .capsule, spacing: 2, boldWhenSelected: true,
                                      identifier: "\(identifier).\(day.rawValue)") { [weak self] in self?.toggle(day) }
        }
        grid.setItems(choices.compactMap { chips[$0.0] }.map { UKGridItem($0) })
        grid.configuration.minCellWidth = UKFont.scaled(52, relativeTo: .body, traits: traitCollection)
        addArrangedSubview(host)
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        show(days: days)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKWeekdayPicker, _) in
            view.grid.configuration.minCellWidth = UKFont.scaled(52, relativeTo: .body, traits: view.traitCollection)
            view.host.remeasure()
        }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func toggle(_ day: Weekday) {
        let next = Weekday.ordered(days.contains(day) ? days.filter { $0 != day } : days + [day])
        days = next
        show(days: next)
        onChange(next)
    }

    func show(days: [Weekday]) {
        self.days = days
        for (day, chip) in chips { chip.show(chosen: days.contains(day)) }
        host.remeasure()
    }
}

/// An `HH:MM` time bound to a compact time picker (`ClockTimeField`).
@MainActor
enum UKClockTimeField {
    static func make(title: String, time: String, identifier: String, onChange: @escaping (String) -> Void) -> UKDatePickerLine {
        UKDatePickerLine(title: title, mode: .time, date: ClockTimeField.date(time), identifier: identifier) { onChange(ClockTimeField.string($0)) }
    }
}

#endif
