#if os(iOS)
import HassDesign
import UIKit

@MainActor
final class UKTextSubmitRow: UIStackView, UITextFieldDelegate {
    private let field = UITextField()
    private let button = UIButton(type: .system)
    private let send: (String) -> Void
    init(title: String, label: String, placeholder: String?, identifier: String, send: @escaping (String) -> Void) {
        self.send = send; super.init(frame: .zero); axis = .horizontal; spacing = HassTokens.Spacing.s
        field.placeholder = placeholder; field.accessibilityLabel = title; field.accessibilityIdentifier = identifier + ".input"
        field.returnKeyType = .send; field.autocorrectionType = .no; field.delegate = self
        button.setTitle(label, for: .normal); button.accessibilityIdentifier = identifier + ".submit"
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        button.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        addArrangedSubview(field); addArrangedSubview(button)
    }
    required init(coder: NSCoder) { fatalError() }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { submit(); return true }
    private func submit() { guard let value = field.text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }; send(value) }
    func clear() { field.text = "" }
    func show(_ text: String) { if !field.isEditing { field.text = text } }
}
#endif
