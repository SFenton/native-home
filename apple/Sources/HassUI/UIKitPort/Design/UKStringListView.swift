#if os(iOS)
import HassDesign
import UIKit

@MainActor
final class UKStringListView: UIStackView {
    private let field = UITextField()
    private let items = UIStackView()
    private var values: [String] = []
    private let send: ([String]) -> Void
    init(label: String, placeholder: String?, identifier: String, send: @escaping ([String]) -> Void) {
        self.send = send; super.init(frame: .zero); axis = .vertical; spacing = HassTokens.Spacing.s
        field.placeholder = placeholder; field.accessibilityIdentifier = identifier + ".input"
        let add = UIButton(type: .system); add.setTitle(label, for: .normal); add.accessibilityIdentifier = identifier + ".add"
        add.addAction(UIAction { [weak self] _ in guard let self, let value = self.field.text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }; self.values.append(value); self.field.text = ""; self.field.resignFirstResponder(); self.send(self.values); self.show(self.values) }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [field, add]); row.spacing = HassTokens.Spacing.s
        items.axis = .vertical; addArrangedSubview(row); addArrangedSubview(items)
    }
    required init(coder: NSCoder) { fatalError() }
    func show(_ values: [String]) {
        self.values = values; items.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, value) in values.enumerated() {
            let button = UIButton(type: .system); button.setTitle(value, for: .normal); button.accessibilityIdentifier = "string-list.\(index).remove"
            button.accessibilityLabel = "Remove \(value)"
            button.addAction(UIAction { [weak self] _ in guard let self else { return }; self.values.removeAll { $0 == value }; self.send(self.values); self.show(self.values) }, for: .touchUpInside)
            items.addArrangedSubview(button)
        }
    }
}
#endif
