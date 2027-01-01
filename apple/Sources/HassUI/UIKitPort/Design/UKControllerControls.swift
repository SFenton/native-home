#if os(iOS)
import HassDesign
import UIKit

// Controls whose value belongs to a controller, not to the view (`ControllerControls`;
// `.agents/patterns/optimistic-actions.md`). Each shows the value it is given and reports intent through `send`; none keeps a
// copy, so a rejected command leaves the old value on screen: after `send` the control puts its shown value back until the
// controller hands it the new one.

/// A switch that shows a controller's value and sends the requested one (`ControllerToggle`).
///
/// ```swift
/// let toggle = UKControllerToggle(isOn: model.isOn) { model.set($0) }
/// bag.observe { toggle.show(box.state?.state == "on") }
/// ```
public final class UKControllerToggle: UISwitch {
    private let send: (Bool) -> Void
    private var shown: Bool

    /// The value the controller reports.
    public func show(_ isOn: Bool) {
        shown = isOn
        setOn(isOn, animated: window != nil)
    }

    public init(isOn: Bool, send: @escaping (Bool) -> Void) {
        self.send = send
        shown = isOn
        super.init(frame: .zero)
        super.isOn = isOn
        addAction(UIAction { [weak self] _ in self?.changed() }, for: .valueChanged)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func changed() {
        let requested = super.isOn
        send(requested)
        // Show the controller's value again until it echoes the request.
        setOn(shown, animated: true)
    }
}

/// A switch for a controller that toggles itself (`ActionToggle`): a tap reports intent, the value it shows comes only from
/// ``show(_:)``.
public final class UKActionToggle: UISwitch {
    private let action: () -> Void
    private var shown: Bool

    public func show(_ isOn: Bool) {
        shown = isOn
        setOn(isOn, animated: window != nil)
    }

    public init(isOn: Bool, action: @escaping () -> Void) {
        self.action = action
        shown = isOn
        super.init(frame: .zero)
        super.isOn = isOn
        addAction(UIAction { [weak self] _ in self?.changed() }, for: .valueChanged)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func changed() {
        action()
        setOn(shown, animated: true)
    }
}

/// A stepper that shows a controller's value and sends the requested one (`ControllerStepper`). The label shows the value;
/// the plus and minus buttons send `value ± step` within the range.
public final class UKControllerStepper: UIView {
    public let range: ClosedRange<Double>
    public let step: Double
    /// Whether either direction can submit an intent, independent of the current value.
    public var isEnabled = true { didSet { updateButtons() } }

    private let send: (Double) -> Void
    private let decrement = UIButton(type: .system)
    private let increment = UIButton(type: .system)
    private let label = UILabel()
    private let row = UIStackView()
    private let actions = UIView()
    private let title: String?
    private let format: (Double) -> String
    private var shown: Double
    private lazy var fullLabelWidth = label.widthAnchor.constraint(equalTo: row.widthAnchor)

    /// The row around it shows `title`: the label is the value alone, and the buttons speak the title.
    public init(value: Double, in range: ClosedRange<Double>, step: Double, title: String? = nil, format: @escaping (Double) -> String = { "\($0)" },
                send: @escaping (Double) -> Void) {
        self.range = range
        self.step = step
        self.send = send
        self.format = format
        self.title = title
        shown = min(max(value, range.lowerBound), range.upperBound)
        super.init(frame: .zero)
        label.font = UKFont.preferred(.body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = UIColor(HassTokens.RGB.Ink.primary)
        label.numberOfLines = 0
        label.isAccessibilityElement = false
        configure(decrement, increases: false)
        configure(increment, increases: true)
        actions.addSubview(decrement)
        actions.addSubview(increment)
        NSLayoutConstraint.activate([
            decrement.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            increment.leadingAnchor.constraint(equalTo: decrement.trailingAnchor, constant: HassTokens.Spacing.xs),
            increment.trailingAnchor.constraint(equalTo: actions.trailingAnchor),
            decrement.topAnchor.constraint(equalTo: actions.topAnchor),
            increment.topAnchor.constraint(equalTo: actions.topAnchor),
            decrement.bottomAnchor.constraint(equalTo: actions.bottomAnchor),
        ])
        row.addArrangedSubview(label)
        row.addArrangedSubview(actions)
        row.spacing = HassTokens.Spacing.m
        addSubview(row)
        row.ukPin(to: self)
        show(value)
        ukOnContentSizeChange { [weak self] in self?.updateLayout() }
    }

    public convenience init(value: Int, in range: ClosedRange<Int>, step: Int, title: String? = nil, format: @escaping (Int) -> String = { "\($0)" }, send: @escaping (Int) -> Void) {
        self.init(value: Double(value), in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step), title: title, format: { format(Int($0)) }, send: { send(Int($0)) })
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Both directions speak the shared value, including any unavailable copy supplied by the containing row.
    public override var accessibilityValue: String? {
        get { super.accessibilityValue }
        set {
            super.accessibilityValue = newValue
            decrement.accessibilityValue = newValue
            increment.accessibilityValue = newValue
        }
    }

    /// The value the controller reports.
    public func show(_ value: Double) {
        shown = min(max(value, range.lowerBound), range.upperBound)
        let text = format(value)
        accessibilityValue = text
        label.text = text
        updateButtons()
    }

    private func configure(_ button: UIButton, increases: Bool) {
        var configuration = UIButton.Configuration.gray()
        configuration.image = UIImage(systemName: increases ? "plus" : "minus")
        configuration.baseForegroundColor = .label
        button.configuration = configuration
        let action = increases ? String(localized: "Increment") : String(localized: "Decrement")
        button.accessibilityLabel = title.map { "\($0), \(action)" } ?? action
        button.accessibilityIdentifier = increases ? "Increment" : "Decrement"
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: HassTokens.minTarget),
            button.heightAnchor.constraint(equalToConstant: HassTokens.minTarget),
        ])
        button.addAction(UIAction { [weak self] _ in self?.adjust(increases: increases) }, for: .primaryActionTriggered)
    }

    private func updateButtons() {
        decrement.isEnabled = isEnabled && shown > range.lowerBound
        increment.isEnabled = isEnabled && shown < range.upperBound
    }

    private func updateLayout() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        if !stacked { fullLabelWidth.isActive = false }
        row.axis = stacked ? .vertical : .horizontal
        row.alignment = stacked ? .trailing : .center
        if stacked { fullLabelWidth.isActive = true }
        ukRemeasureContainers()
    }

    private func adjust(increases: Bool) {
        guard increases ? increment.isEnabled : decrement.isEnabled else { return }
        let next = increases ? shown + step : shown - step
        let limit = increases ? range.upperBound : range.lowerBound
        send(min(max(next, range.lowerBound), range.upperBound))
    }
}

/// A picker that shows a controller's selection and sends the chosen one (`ControllerPicker`): a menu button.
public final class UKControllerPicker<Value: Hashable>: UIButton {
    public let titleText: String
    private let options: [Value]
    private let optionTitle: (Value) -> String
    private let send: (Value) -> Void
    private var shown: Value

    public init(_ title: String, options: [Value], optionTitle: @escaping (Value) -> String, selection: Value, send: @escaping (Value) -> Void) {
        titleText = title
        self.options = options
        self.optionTitle = optionTitle
        self.send = send
        shown = selection
        super.init(frame: .zero)
        showsMenuAsPrimaryAction = true
        show(selection)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The selection the controller reports.
    public func show(_ selection: Value) {
        shown = selection
        var configuration = UIButton.Configuration.plain()
        configuration.title = optionTitle(selection)
        configuration.image = UIImage(systemName: "chevron.up.chevron.down")
        configuration.imagePlacement = .trailing
        configuration.imagePadding = HassTokens.Spacing.s
        self.configuration = configuration
        accessibilityLabel = titleText
        accessibilityValue = optionTitle(selection)
        menu = UIMenu(children: options.map { option in
            UIAction(title: optionTitle(option), state: option == selection ? .on : .off) { [weak self] _ in self?.send(option) }
        })
    }
}
#endif
