#if os(iOS)
import HassDesign
import HassCore
import UIKit

/// One adjustable authored value row; direct consumers and gesture owners share the same control.
@MainActor
final class UKValueSliderRow: UKRowView {
    let title: String
    let identifier: String
    var range: ClosedRange<Double>
    var step: Double
    var format: String?
    var onChange: (Double) -> Void
    var onBegin: ((Double) -> Void)?
    var onEnd: ((Double) -> Void)?
    var onCancel: (() -> Void)?
    var onStep: ((Double) -> Void)?
    var canBegin: () -> Bool = { true }
    var value: Double {
        didSet {
            guard value != oldValue else { return }
            slider.value = Float(ServerUINumberGrid.index(value, min: range.lowerBound, max: range.upperBound, step: step))
            show()
        }
    }
    var isEnabled = true {
        didSet { slider.isEnabled = isEnabled; alpha = isEnabled ? 1 : 0.5 }
    }
    private let slider = UISlider()
    private var began = false
    private var tickLabels: [Double: String] = [:]
    private var tickInterval: Double?

    init(_ title: String, value: Double, identifier: String, range: ClosedRange<Double> = 0...100,
         step: Double = 5, format: String? = nil, horizontalPadding: CGFloat? = nil,
         insets: NSDirectionalEdgeInsets = .zero, onChange: @escaping (Double) -> Void) {
        self.title = title; self.identifier = identifier; self.range = range; self.step = step; self.format = format
        self.value = value; self.onChange = onChange
        var content = UKRowContent(title, style: .form)
        content.titleInk = .label; content.valueInk = .label
        content.horizontalPadding = horizontalPadding; content.outerInsets = insets
        super.init(content)
        slider.minimumValue = 0; slider.maximumValue = Float(ServerUINumberGrid.count(min: range.lowerBound, max: range.upperBound, step: step)); slider.value = Float(ServerUINumberGrid.index(value, min: range.lowerBound, max: range.upperBound, step: step))
        slider.minimumTrackTintColor = .systemBlue; slider.maximumTrackTintColor = .systemGray3
        slider.tintColor = .systemBlue; slider.thumbTintColor = .systemBlue
        slider.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        slider.addAction(UIAction { [weak self] _ in self?.slid() }, for: .valueChanged)
        slider.addAction(UIAction { [weak self] _ in self?.start() }, for: .touchDown)
        slider.addAction(UIAction { [weak self] _ in self?.end() }, for: [.touchUpInside, .touchUpOutside])
        slider.addAction(UIAction { [weak self] _ in self?.cancel() }, for: .touchCancel)
        setBody(slider)
        isAccessibilityElement = true; accessibilityTraits = .adjustable
        accessibilityLabel = title; accessibilityIdentifier = identifier
        show()
    }

    func ticks(interval: Double, labels: [Double: String]) {
        tickInterval = interval; tickLabels = labels
        let marks = UIStackView(); marks.axis = .horizontal; marks.distribution = .equalSpacing
        let count = Int(((range.upperBound - range.lowerBound) / interval).rounded())
        for index in 0...min(count, 40) {
            let value = range.lowerBound + Double(index) * interval
            let label = UILabel(); label.font = .preferredFont(forTextStyle: .caption2); label.textColor = .label
            label.text = labels[value] ?? (index == 0 || index == count ? value.formatted(.number.precision(.fractionLength(0...6))) : "·")
            marks.addArrangedSubview(label)
        }
        setBody(nil)
        let column = UIStackView(arrangedSubviews: [slider, marks]); column.axis = .vertical; setBody(column)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var accessibilityElements: [Any]? { get { nil } set {} }

    private func text(_ value: Double) -> String {
        if let format { return format.replacingOccurrences(of: "{value}", with: value.formatted(.number.precision(.fractionLength(0...6)))) }
        return value.formatted(.number.precision(.fractionLength(0...6))) + "%"
    }

    private func show() {
        var content = rowContent
        content.titleInk = .label; content.valueInk = .label; content.value = text(value); update(content)
        accessibilityValue = tickLabels[value] ?? (format == nil ? "\(text(value)) percent" : text(value))
    }

    private func snapped(_ raw: Double) -> Double {
        let index = Int(((raw - range.lowerBound) / step).rounded())
        return min(range.upperBound, max(range.lowerBound, ServerUINumberGrid.value(min: range.lowerBound, step: step, index: index)))
    }

    private func start() {
        guard isEnabled, !began, canBegin() else { return }
        began = true; onBegin?(value)
    }

    private func slid() {
        start()
        let index = Int(slider.value.rounded())
        let snapped = ServerUINumberGrid.value(min: range.lowerBound, step: step, index: index)
        slider.value = Float(index)
        guard snapped != value else { return }
        value = snapped; UKTapFeedback.step(); onChange(snapped)
    }

    private func end() {
        guard began else { return }
        began = false; onEnd?(value)
    }

    private func cancel() {
        guard began else { return }
        began = false; onCancel?()
    }

    private func adjust(increment: Bool) {
        guard isEnabled else { return }
        let adjusted = snapped(value + (increment ? step : -step))
        guard adjusted != value else { return }
        value = adjusted
        if let onStep { onStep(adjusted) } else { onChange(adjusted) }
    }

    override func accessibilityIncrement() { adjust(increment: true) }
    override func accessibilityDecrement() { adjust(increment: false) }
}
#endif
