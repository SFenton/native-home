#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKColorPickerControl: UIStackView, UIColorPickerViewControllerDelegate {
    private let well = UIColorWell()
    private let kelvin = UISlider()
    private let send: (String, JSONValue) -> Void
    private var mode = "rgb"
    private var kelvinRange: ServerUICompositionDocument.BoundControl.Range?
    private var timer: Task<Void, Never>?
    private var inFlight = false
    private var latest: (String, JSONValue)?
    var completion: ((String, JSONValue, @escaping @MainActor @Sendable (Bool) -> Void) -> Void)?
    init(title: String, presets: [ServerUICompositionDocument.BoundControl.Color.Preset], identifier: String, channels: [ServerUICompositionDocument.BoundControl.Color.Channel] = [], send: @escaping (String, JSONValue) -> Void) {
        self.send = send; super.init(frame: .zero); axis = .vertical; spacing = HassTokens.Spacing.s
        let label = UILabel.uk(.body, ink: UKDesignInk.primary); label.text = title
        well.supportsAlpha = false; well.accessibilityIdentifier = identifier + ".well"
        well.addAction(UIAction { [weak self] _ in self?.emitWell() }, for: .valueChanged)
        addArrangedSubview(label)
        let swatches = UIStackView(); swatches.spacing = HassTokens.Spacing.s
        for preset in presets {
            let button = UIButton(type: .system); button.setTitle(preset.label, for: .normal); button.accessibilityIdentifier = identifier + "." + preset.id
            button.addAction(UIAction { _ in send(preset.mode, preset.value) }, for: .touchUpInside); swatches.addArrangedSubview(button)
        }
        addArrangedSubview(swatches)
        if channels.contains(where: { $0.mode == "rgb" || $0.mode == "hs" }) || channels.isEmpty { addArrangedSubview(well) }
        if let channel = channels.first(where: { $0.mode == "kelvin" }), let range = channel.range {
            kelvinRange = range; kelvin.minimumValue = 0; kelvin.maximumValue = Float((range.maximum - range.minimum) / range.step)
            kelvin.accessibilityIdentifier = identifier + ".kelvin"; kelvin.minimumTrackTintColor = .systemOrange; kelvin.maximumTrackTintColor = .systemBlue
            kelvin.addAction(UIAction { [weak self] _ in guard let self, let range = self.kelvinRange else { return }; self.settle("kelvin", .number(range.minimum + Double(self.kelvin.value.rounded()) * range.step)) }, for: .valueChanged)
            addArrangedSubview(kelvin)
        }
        if let first = channels.first { mode = first.mode }
    }
    required init(coder: NSCoder) { fatalError() }
    func show(mode: String, value: JSONValue) {
        self.mode = mode
        if mode == "kelvin", let number = value.finiteNumber, let range = kelvinRange { kelvin.value = Float((number - range.minimum) / range.step) }
        if let values = value.array, values.count == 3, let r = values[0].finiteNumber, let g = values[1].finiteNumber, let b = values[2].finiteNumber { well.selectedColor = UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
        if let values = value.array, values.count == 2, let h = values[0].finiteNumber, let s = values[1].finiteNumber { well.selectedColor = UIColor(hue: h / 360, saturation: s / 100, brightness: 1, alpha: 1) }
    }
    private func emitWell() {
        guard let color = well.selectedColor else { return }
        if mode == "hs" { var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; color.getHue(&h, saturation: &s, brightness: &b, alpha: &a); settle("hs", .array([.number((h * 3600).rounded() / 10), .number((s * 1000).rounded() / 10)])) }
        else if let components = color.cgColor.components { settle("rgb", .array(components.prefix(3).map { .number(Double($0 * 255).rounded()) })) }
    }
    private func settle(_ mode: String, _ value: JSONValue) {
        latest = (mode, value); timer?.cancel()
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250)); guard let self, !Task.isCancelled else { return }; self.flush()
        }
    }
    private func flush() {
        guard !inFlight, let latest else { return }; self.latest = nil; inFlight = true
        if let completion { completion(latest.0, latest.1) { [weak self] _ in self?.inFlight = false; self?.flush() } }
        else { send(latest.0, latest.1); inFlight = false; flush() }
    }
    func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) { well.selectedColor = viewController.selectedColor; emitWell() }
    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {}
}
#endif
