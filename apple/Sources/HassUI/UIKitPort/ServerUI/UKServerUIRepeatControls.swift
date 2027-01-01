#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKServerUIRepeatControls: UIView, UITextFieldDelegate, UKGridMeasuring {
    let search = UITextField()
    private let clear = UIButton(type: .system)
    private let stack = UIStackView()
    private let options = UIStackView()
    private let resetButton = UIButton(type: .system)
    private var buttons: [String: UIButton] = [:]
    private var fields: [ServerUICompositionDocument.LocalField] = []
    var set: (String, ServerUICompositionDocument.LocalValue) -> Void = { _, _ in }
    var reset: () -> Void = {}
    init() {
        super.init(frame: .zero)
        stack.axis = .vertical; stack.spacing = 8; stack.alignment = .leading
        options.axis = .horizontal; options.spacing = 8; options.alignment = .center
        addSubview(stack); stack.ukPin(to: self)
        search.borderStyle = .roundedRect
        search.layer.cornerRadius = 18; search.clipsToBounds = true
        search.backgroundColor = .secondarySystemGroupedBackground
        clear.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clear.addAction(UIAction { [weak self] _ in
            guard let self else { return }; self.search.text = ""; self.search.sendActions(for: .editingChanged); self.search.becomeFirstResponder()
        }, for: .touchUpInside)
        search.rightView = clear; search.rightViewMode = .whileEditing
        resetButton.addAction(UIAction { [weak self] _ in self?.reset() }, for: .touchUpInside)
        resetButton.isHidden = true
        search.addAction(UIAction { [weak self] _ in
            guard let self, let id = self.search.accessibilityIdentifier else { return }; self.set(id, .string(self.search.text ?? ""))
        }, for: .editingChanged)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func configure(_ props: ServerUIRepeatCollection, fields: [ServerUICompositionDocument.LocalField], values: [String: ServerUICompositionDocument.LocalValue]) {
        self.fields = fields
        guard stack.arrangedSubviews.isEmpty else { sync(values); return }
        if let field = props.search {
            search.placeholder = field.placeholder; search.accessibilityIdentifier = field.stateId; clear.accessibilityLabel = field.clearLabel ?? "Clear search"
            stack.addArrangedSubview(search)
            search.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        for filter in props.filters {
            guard let field = fields.first(where: { $0.id == filter.stateId }) else { continue }
            let button = UIButton(type: .system); button.setTitle(filter.label, for: .normal)
            button.setContentHuggingPriority(.required, for: .horizontal)
            buttons[filter.stateId] = button
            if case .choice(let options) = field.rule {
                button.menu = UIMenu(children: options.map { option in UIAction(title: option.label) { [weak self] _ in self?.set(filter.stateId, .string(option.id)) } })
                button.showsMenuAsPrimaryAction = true
            } else { button.addAction(UIAction { [weak self] _ in guard let self else { return }; self.set(filter.stateId, .boolean(self.buttons[filter.stateId]?.isSelected != true)) }, for: .touchUpInside) }
            button.layer.cornerRadius = 15; button.configuration = .tinted()
            options.addArrangedSubview(button)
        }
        if let sort = props.sort, let field = fields.first(where: { $0.id == sort.stateId }), case .choice(let options) = field.rule {
            let button = UIButton(type: .system); button.setTitle(sort.label, for: .normal)
            button.setContentHuggingPriority(.required, for: .horizontal)
            buttons[sort.stateId] = button
            button.menu = UIMenu(children: options.map { option in UIAction(title: option.label) { [weak self] _ in self?.set(sort.stateId, .string(option.id)) } })
            button.showsMenuAsPrimaryAction = true; self.options.addArrangedSubview(button)
            if let reverse = sort.reverse {
                let button = UIButton(type: .system); button.setTitle(reverse.label, for: .normal)
                buttons[reverse.stateId] = button
                button.addAction(UIAction { [weak self] _ in guard let self else { return }; self.set(reverse.stateId, .boolean(self.buttons[reverse.stateId]?.isSelected != true)) }, for: .touchUpInside)
                self.options.addArrangedSubview(button)
            }
        }
        if !options.arrangedSubviews.isEmpty { stack.addArrangedSubview(options) }
        if props.noMatchText != nil {
            resetButton.setTitle(props.resetLabel ?? "Reset", for: .normal); stack.addArrangedSubview(resetButton)
            resetButton.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        sync(values)
    }
    func sync(_ values: [String: ServerUICompositionDocument.LocalValue]) {
        if let id = search.accessibilityIdentifier, let value = values[id], case .string(let text) = value, !search.isFirstResponder, search.text != text { search.text = text }
        for (id, button) in buttons {
            guard let field = fields.first(where: { $0.id == id }) else { continue }
            button.isSelected = values[id] != field.initial
            button.tintColor = button.isSelected ? .systemBlue : .secondaryLabel
        }
    }
    func showReset(_ show: Bool) { resetButton.isHidden = !show; options.isHidden = show }
    func button(_ id: String) -> UIButton? { buttons[id] }
    func clearSearch() { clear.sendActions(for: .touchUpInside) }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { guard width > 0 else { return 0 }; return stack.systemLayoutSizeFitting(.init(width: width, height: UIView.layoutFittingCompressedSize.height)).height }
}
#endif
