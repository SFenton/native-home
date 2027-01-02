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
    private let definitions: [String: ServerUIFormFlow.DraftKey]
    private let visible: (JSONValue, Int, ServerUIPredicate?) -> Bool
    private let enabled: (JSONValue, Int, ServerUIPredicate?) -> Bool
    private var rowViews: [String: UIStackView] = [:]
    private var fieldViews: [String: UIView] = [:]
    private let empty = UILabel()
    init(config: ServerUIFormFlow.Repeat, identifier: String, definitions: [String: ServerUIFormFlow.DraftKey] = [:],
         visible: @escaping (JSONValue, Int, ServerUIPredicate?) -> Bool = { _, _, _ in true },
         enabled: @escaping (JSONValue, Int, ServerUIPredicate?) -> Bool = { _, _, _ in true },
         add: @escaping () -> Void) {
        self.config = config; self.identifier = identifier
        self.definitions = definitions; self.visible = visible; self.enabled = enabled
        super.init(frame: .zero); axis = .vertical; spacing = HassTokens.Spacing.s
        rows.axis = .vertical; addArrangedSubview(rows); addArrangedSubview(self.add)
        empty.text = config.emptyText; empty.numberOfLines = 0; empty.isHidden = true; addArrangedSubview(empty)
        self.add.setTitle(config.addLabel, for: .normal); self.add.accessibilityIdentifier = identifier + ".add"
        self.add.addAction(UIAction { _ in add() }, for: .touchUpInside)
    }
    required init(coder: NSCoder) { fatalError() }
    func focus(row: String, field: String) {
        guard let target = fieldViews[row + ":" + field] else { return }
        if let text = target as? UITextField { text.becomeFirstResponder() }
        else if let text = target as? UITextView { text.becomeFirstResponder() }
        target.scrollToVisible()
        UIAccessibility.post(notification: .layoutChanged, argument: target)
    }
    func show(_ values: [JSONValue], edit: @escaping (String, String, JSONValue) -> Void, move: @escaping (String, Int) -> Void, remove: @escaping (String) -> Void) {
        empty.isHidden = !values.isEmpty || config.emptyText == nil
        let ids = Set(values.compactMap { $0["id"]?.string })
        for (id, view) in rowViews where !ids.contains(id) { view.removeFromSuperview(); rowViews[id] = nil; fieldViews = fieldViews.filter { !$0.key.hasPrefix(id + ":") } }
        for (index, row) in values.enumerated() {
            guard let id = row["id"]?.string else { continue }
            let stack = rowViews[id] ?? UIStackView()
            if rowViews[id] == nil { stack.axis = .vertical; rowViews[id] = stack; rows.addArrangedSubview(stack) } else { stack.arrangedSubviews.forEach { $0.removeFromSuperview() } }
            let title = UILabel.uk(.subheadline, ink: UKDesignInk.primary); title.text = config.itemTitle.replacingOccurrences(of: "{n}", with: "\(index + 1)"); stack.addArrangedSubview(title)
            for definition in config.fields {
                let fieldID = id + ":" + definition.key
                let accessibility = identifier + "." + id + "." + definition.key
                let value = row["values"]?[definition.key]
                let view = fieldViews[fieldID] ?? make(definition, id: id, accessibility: accessibility, edit: edit)
                fieldViews[fieldID] = view
                update(view, value: value, definition: definition, id: id, edit: edit)
                view.isHidden = !visible(row, index, definition.visibleWhen)
                view.isUserInteractionEnabled = enabled(row, index, definition.enabledWhen)
                if view.isUserInteractionEnabled { view.accessibilityTraits.remove(.notEnabled) } else { view.accessibilityTraits.insert(.notEnabled) }
                if view.isHidden { continue }
                stack.addArrangedSubview(UKLabeledField.labeled(definition.label, field: view))
            }
            let actions = UIStackView(); actions.spacing = 8
            let moves: [(String, () -> Void)] = config.reorder ? [("Move Up", { move(id, index - 1) }), ("Move Down", { move(id, index + 1) })] : []
            for (title, action) in moves + [(config.removeLabel, { remove(id) })] {
                let button = UIButton(type: .system); button.setTitle(title, for: .normal); button.accessibilityIdentifier = identifier + "." + id + "." + title
                button.addAction(UIAction { _ in action() }, for: .touchUpInside); button.isEnabled = title != "Move Up" || index > 0
                if title == "Move Down" { button.isEnabled = index < values.count - 1 }
                actions.addArrangedSubview(button)
            }
            stack.isAccessibilityElement = false
            title.isAccessibilityElement = true
            title.accessibilityCustomActions = (config.reorder ? [
                UIAccessibilityCustomAction(name: "Move Up") { _ in move(id, index - 1); return true },
                UIAccessibilityCustomAction(name: "Move Down") { _ in move(id, index + 1); return true }
            ] : []) + [UIAccessibilityCustomAction(name: config.removeLabel) { _ in remove(id); return true }]
            stack.addArrangedSubview(actions)
        }
        for (index, value) in values.enumerated() {
            if let id = value["id"]?.string, let view = rowViews[id] { rows.removeArrangedSubview(view); rows.insertArrangedSubview(view, at: index) }
        }
    }
    private func make(_ field: ServerUIFormFlow.RowField, id: String, accessibility: String, edit: @escaping (String, String, JSONValue) -> Void) -> UIView {
        switch field.control {
        case "toggle":
            let toggle = UISwitch(); toggle.accessibilityIdentifier = accessibility
            toggle.addAction(UIAction { _ in edit(id, field.key, .bool(toggle.isOn)) }, for: .valueChanged); return toggle
        case "weekday-select":
            return UKWeekdayPicker(title: nil, days: [], identifier: accessibility) { days in edit(id, field.key, .array(days.map { .string($0.rawValue) })) }
        case "date", "time":
            let date = field.control == "date"
            let picker = UIDatePicker(); picker.datePickerMode = date ? .date : .time; picker.preferredDatePickerStyle = .compact; picker.accessibilityIdentifier = accessibility
            picker.addAction(UIAction { _ in let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = date ? "yyyy-MM-dd" : "HH:mm"; edit(id, field.key, .string(formatter.string(from: picker.date))) }, for: .valueChanged)
            return picker
        case "choice", "segmented":
            let options = definitions[field.key]?.options ?? []
            if field.control == "segmented" && options.count <= 4 {
                return UKSegmentedChoice(label: field.label, options: options.map(\.value), title: { value in options.first { $0.value == value }?.label ?? value }, selection: nil, identifier: accessibility) { edit(id, field.key, .string($0)) }
            }
            let picker = UKFormPickerRow(title: field.label, identifier: accessibility)
            picker.update(options: options.map { .init(id: $0.value, label: $0.label) }, selected: "") { edit(id, field.key, .string($0)) }
            return picker
        case "multiline":
            let text = UKFormTextView(placeholder: field.placeholder ?? field.label, identifier: accessibility, lines: 2...6)
            text.onChange = { edit(id, field.key, .string($0)) }; return text
        case "number":
            let bounds = definitions[field.key]?.bounds
            let stepper = UKControllerStepper(value: bounds?.min ?? 0, in: (bounds?.min ?? 0)...(bounds?.max ?? 100), step: bounds?.step ?? 1, title: field.label) { edit(id, field.key, .number($0)) }
            stepper.accessibilityIdentifier = accessibility; return stepper
        case "percent":
            let slider = UKValueSliderRow(field.label, value: 0, identifier: accessibility, range: 0...100, step: 1, format: "{value}%") { edit(id, field.key, .number($0)) }
            return slider
        default:
            let text = UITextField(); text.placeholder = field.placeholder ?? field.label; text.accessibilityIdentifier = accessibility
            if field.control == "number" || field.control == "percent" { text.keyboardType = .decimalPad }
            text.addAction(UIAction { _ in
                let value = text.text ?? ""
                if field.control == "number" || field.control == "percent", let number = Double(value) { edit(id, field.key, .number(number)) }
                else if field.control != "number" && field.control != "percent" { edit(id, field.key, .string(value)) }
            }, for: .editingDidEnd)
            return text
        }
    }
    private func update(_ view: UIView, value: JSONValue?, definition: ServerUIFormFlow.RowField, id: String, edit: @escaping (String, String, JSONValue) -> Void) {
        switch view {
        case let toggle as UISwitch: toggle.isOn = value?.bool ?? false
        case let picker as UKWeekdayPicker: picker.show(days: (value?.array ?? []).compactMap { $0.string.flatMap(Weekday.init(rawValue:)) })
        case let picker as UIDatePicker:
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = definition.control == "date" ? "yyyy-MM-dd" : "HH:mm"
            if let text = value?.string, let date = formatter.date(from: text) { picker.date = date }
        case let picker as UKFormPickerRow:
            let options = definitions[definition.key]?.options ?? []
            picker.update(options: options.map { .init(id: $0.value, label: $0.label) }, selected: value?.string ?? "") { edit(id, definition.key, .string($0)) }
        case let picker as UKSegmentedChoice<String>: picker.selection = value?.string
        case let stepper as UKControllerStepper: if let number = value?.finiteNumber { stepper.show(number) }
        case let slider as UKValueSliderRow: if let number = value?.finiteNumber { slider.value = number }
        case let text as UKFormTextView: if !text.textView.isFirstResponder { text.text = value?.string ?? "" }
        case let text as UITextField:
            if !text.isFirstResponder { text.text = value?.string ?? value?.finiteNumber.map { String($0) } ?? "" }
        default: break
        }
    }
}
private extension UIView {
    func scrollToVisible() {
        var parent = superview
        while let view = parent {
            if let scroll = view as? UIScrollView { scroll.scrollRectToVisible(convert(bounds, to: scroll), animated: true); return }
            parent = view.superview
        }
    }
}
#endif
