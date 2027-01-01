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
    private var wellMode = "rgb"
    private var quietMs = 250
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
            button.addAction(UIAction { _ in send(preset.mode, preset.value) }, for: .touchUpInside)
            let swatch = UIView(); swatch.backgroundColor = Self.presetColor(preset); swatch.layer.cornerRadius = 9
            swatch.widthAnchor.constraint(equalToConstant: 18).isActive = true; swatch.heightAnchor.constraint(equalToConstant: 18).isActive = true
            swatch.isUserInteractionEnabled = false
            let row = UIStackView(arrangedSubviews: [swatch, button]); row.axis = .horizontal; row.spacing = 4
            swatches.addArrangedSubview(row)
        }
        addArrangedSubview(swatches)
        if channels.contains(where: { $0.mode == "rgb" || $0.mode == "hs" }) || channels.isEmpty { addArrangedSubview(well) }
        if let channel = channels.first(where: { $0.mode == "kelvin" }), let range = channel.range {
            kelvinRange = range; kelvin.minimumValue = 0; kelvin.maximumValue = Float((range.maximum - range.minimum) / range.step)
            kelvin.accessibilityIdentifier = identifier + ".kelvin"; kelvin.minimumTrackTintColor = .clear; kelvin.maximumTrackTintColor = .clear
            kelvin.addAction(UIAction { [weak self] _ in guard let self, let range = self.kelvinRange else { return }; self.settle("kelvin", .number(range.minimum + Double(self.kelvin.value.rounded()) * range.step)) }, for: .valueChanged)
            let track = KelvinTrack(); track.heightAnchor.constraint(equalToConstant: 6).isActive = true
            let holder = UIView(); holder.addSubview(track); holder.addSubview(kelvin); track.translatesAutoresizingMaskIntoConstraints = false; kelvin.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([track.leadingAnchor.constraint(equalTo: holder.leadingAnchor), track.trailingAnchor.constraint(equalTo: holder.trailingAnchor), track.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
                kelvin.leadingAnchor.constraint(equalTo: holder.leadingAnchor), kelvin.trailingAnchor.constraint(equalTo: holder.trailingAnchor), kelvin.topAnchor.constraint(equalTo: holder.topAnchor), kelvin.bottomAnchor.constraint(equalTo: holder.bottomAnchor)])
            holder.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            addArrangedSubview(holder)
        }
        if let first = channels.first { mode = first.mode }
        wellMode = channels.first(where: { $0.mode == "rgb" || $0.mode == "hs" })?.mode ?? "rgb"
    }
    required init(coder: NSCoder) { fatalError() }
    func quiet(_ milliseconds: Int) { quietMs = milliseconds }
    func active(_ mode: String) { self.mode = mode }
    func show(mode: String, value: JSONValue) {
        self.mode = mode
        if mode == "kelvin", let number = value.finiteNumber, let range = kelvinRange { kelvin.value = Float((number - range.minimum) / range.step) }
        if let values = value.array, values.count == 3, let r = values[0].finiteNumber, let g = values[1].finiteNumber, let b = values[2].finiteNumber { well.selectedColor = UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
        if let values = value.array, values.count == 2, let h = values[0].finiteNumber, let s = values[1].finiteNumber { well.selectedColor = UIColor(hue: h / 360, saturation: s / 100, brightness: 1, alpha: 1) }
    }
    private func emitWell() {
        guard let color = well.selectedColor else { return }
        if wellMode == "hs" { var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; color.getHue(&h, saturation: &s, brightness: &b, alpha: &a); settle("hs", .array([.number((h * 3600).rounded() / 10), .number((s * 1000).rounded() / 10)])) }
        else if let components = color.cgColor.components { settle("rgb", .array(components.prefix(3).map { .number(Double($0 * 255).rounded()) })) }
    }
    private func settle(_ mode: String, _ value: JSONValue) {
        latest = (mode, value); timer?.cancel()
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(self?.quietMs ?? 250)); guard let self, !Task.isCancelled else { return }; self.flush()
        }
    }
    private func flush() {
        guard !inFlight, let latest else { return }; self.latest = nil; inFlight = true
        if let completion { completion(latest.0, latest.1) { [weak self] _ in self?.inFlight = false; self?.flush() } }
        else { send(latest.0, latest.1); inFlight = false; flush() }
    }
    private static func presetColor(_ preset: ServerUICompositionDocument.BoundControl.Color.Preset) -> UIColor {
        if preset.mode == "kelvin", let kelvin = preset.value.finiteNumber { return kelvin < 4000 ? .systemOrange : .systemBlue }
        if let values = preset.value.array, values.count == 3, let r = values[0].finiteNumber, let g = values[1].finiteNumber, let b = values[2].finiteNumber {
            return UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
        }
        if let values = preset.value.array, values.count == 2, let h = values[0].finiteNumber, let s = values[1].finiteNumber {
            return UIColor(hue: h / 360, saturation: s / 100, brightness: 1, alpha: 1)
        }
        return .systemGray
    }
    func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) { well.selectedColor = viewController.selectedColor; emitWell() }
    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {}
}

private final class KelvinTrack: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    override init(frame: CGRect) {
        super.init(frame: frame)
        let gradient = layer as! CAGradientLayer
        gradient.colors = [UIColor.systemOrange.cgColor, UIColor.white.cgColor, UIColor.systemBlue.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0.5); gradient.endPoint = CGPoint(x: 1, y: 0.5); gradient.cornerRadius = 3
    }
    required init?(coder: NSCoder) { fatalError() }
}
#endif
