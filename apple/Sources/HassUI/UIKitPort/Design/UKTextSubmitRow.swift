#if os(iOS)
import HassDesign
import UIKit

@MainActor
final class UKTextSubmitRow: UIStackView, UITextFieldDelegate {
    private let field = UITextField()
    private let button = UIButton(type: .system)
    private let send: (String, @escaping @MainActor @Sendable (Bool) -> Void) -> Void
    private let maxLength: Int
    private let trim: Bool
    private let clearOnSubmit: Bool
    init(title: String, label: String, placeholder: String?, identifier: String, maxLength: Int = 1000, trim: Bool = true, clearOnSubmit: Bool = true, autocorrect: Bool = false, send: @escaping (String, @escaping @MainActor @Sendable (Bool) -> Void) -> Void) {
        self.send = send; self.maxLength = maxLength; self.trim = trim; self.clearOnSubmit = clearOnSubmit
        super.init(frame: .zero); axis = .horizontal; spacing = HassTokens.Spacing.s
        field.placeholder = placeholder; field.accessibilityLabel = title; field.accessibilityIdentifier = identifier + ".input"
        field.returnKeyType = .send; field.autocorrectionType = autocorrect ? .yes : .no; field.delegate = self
        button.setTitle(label, for: .normal); button.accessibilityIdentifier = identifier + ".submit"
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        button.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        addArrangedSubview(field); addArrangedSubview(button)
    }
    required init(coder: NSCoder) { fatalError() }
    convenience init(title: String, label: String, placeholder: String?, identifier: String, send: @escaping (String) -> Void) {
        self.init(title: title, label: label, placeholder: placeholder, identifier: identifier, maxLength: 1000, trim: true, clearOnSubmit: true, autocorrect: false) { value, done in send(value); done(true) }
    }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { submit(); return true }
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        textField.markedTextRange != nil || ((textField.text as NSString?)?.replacingCharacters(in: range, with: string).utf16.count ?? 0) <= maxLength
    }
    private func submit() {
        guard field.markedTextRange == nil, let raw = field.text else { return }
        let value = trim ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw
        guard !value.isEmpty, value.utf16.count <= maxLength else { return }
        field.resignFirstResponder()
        send(value) { [weak self] success in if success, self?.clearOnSubmit == true { self?.clear() } }
    }
    func clear() { field.text = "" }
    func show(_ text: String) { if !field.isEditing { field.text = text } }
}
#endif
