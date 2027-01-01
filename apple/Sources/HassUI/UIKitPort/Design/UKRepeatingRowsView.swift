#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKRepeatingRowsView: UIStackView {
    private let rows = UIStackView()
    private let add = UIButton(type: .system)
    private let config: ServerUIFormFlow.Repeat
    private let identifier: String
    init(config: ServerUIFormFlow.Repeat, identifier: String, add: @escaping () -> Void) {
        self.config = config; self.identifier = identifier
        super.init(frame: .zero); axis = .vertical; spacing = HassTokens.Spacing.s
        rows.axis = .vertical; addArrangedSubview(rows); addArrangedSubview(self.add)
        self.add.setTitle(config.addLabel, for: .normal); self.add.accessibilityIdentifier = identifier + ".add"
        self.add.addAction(UIAction { _ in add() }, for: .touchUpInside)
    }
    required init(coder: NSCoder) { fatalError() }
    func focus(row: String, field: String) {
        guard let target = rows.arrangedSubviews.flatMap({ $0.subviews }).compactMap({ $0 as? UIStackView }).flatMap({ $0.arrangedSubviews }).compactMap({ $0 as? UIStackView }).flatMap({ $0.arrangedSubviews }).compactMap({ $0 as? UITextField }).first(where: { $0.accessibilityIdentifier == identifier + "." + row + "." + field }) else { return }
        target.becomeFirstResponder()
        UIAccessibility.post(notification: .layoutChanged, argument: target)
    }
    func show(_ values: [JSONValue], edit: @escaping (String, String, JSONValue) -> Void, move: @escaping (String, Int) -> Void, remove: @escaping (String) -> Void) {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, row) in values.enumerated() {
            guard let id = row["id"]?.string else { continue }
            let stack = UIStackView(); stack.axis = .vertical
            let title = UILabel.uk(.subheadline, ink: UKDesignInk.primary); title.text = config.itemTitle.replacingOccurrences(of: "{n}", with: "\(index + 1)"); stack.addArrangedSubview(title)
            for definition in config.fields {
                if definition.control == "toggle" {
                    let toggle = UISwitch(); toggle.isOn = row["values"]?[definition.key]?.bool ?? false
                    toggle.accessibilityIdentifier = identifier + "." + id + "." + definition.key
                    toggle.addAction(UIAction { _ in edit(id, definition.key, .bool(toggle.isOn)) }, for: .valueChanged)
                    stack.addArrangedSubview(UKToggleLine(title: definition.label, symbol: nil, toggle: toggle, identifier: toggle.accessibilityIdentifier ?? ""))
                    continue
                }
                if definition.control == "weekday-select" {
                    let days = (row["values"]?[definition.key]?.array ?? []).compactMap { $0.string.flatMap(Weekday.init(rawValue:)) }
                    let picker = UKWeekdayPicker(title: definition.label, days: days, identifier: identifier + "." + id + "." + definition.key) { days in edit(id, definition.key, .array(days.map { .string($0.rawValue) })) }
                    stack.addArrangedSubview(picker); continue
                }
                let field = UITextField(); field.text = row["values"]?[definition.key]?.string; field.placeholder = definition.placeholder ?? definition.label
                field.accessibilityIdentifier = identifier + "." + id + "." + definition.key
                field.addAction(UIAction { _ in if let text = field.text { edit(id, definition.key, .string(text)) } }, for: .editingDidEnd)
                stack.addArrangedSubview(UKLabeledField.labeled(definition.label, field: field))
            }
            let actions = UIStackView(); for (title, action) in [("Move Up", { move(id, index - 1) }), ("Move Down", { move(id, index + 1) }), (config.removeLabel, { remove(id) })] {
                let button = UIButton(type: .system); button.setTitle(title, for: .normal); button.accessibilityIdentifier = identifier + "." + id + "." + title
                button.addAction(UIAction { _ in action() }, for: .touchUpInside); actions.addArrangedSubview(button)
            }
            stack.isAccessibilityElement = false
            title.isAccessibilityElement = true
            title.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "Move Up") { _ in move(id, index - 1); return true },
                UIAccessibilityCustomAction(name: "Move Down") { _ in move(id, index + 1); return true },
                UIAccessibilityCustomAction(name: config.removeLabel) { _ in remove(id); return true }
            ]
            stack.addArrangedSubview(actions); rows.addArrangedSubview(stack)
        }
    }
}
#endif
