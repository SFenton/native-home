#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKColorPickerControl: UIStackView, UIColorPickerViewControllerDelegate, UKGridMeasuring {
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
    private var sources: [String: JSONValue?] = [:]
    var completion: ((String, JSONValue, @escaping @MainActor @Sendable (Bool) -> Void) -> Void)?
    init(title: String, presets: [ServerUICompositionDocument.BoundControl.Color.Preset], identifier: String, channels: [ServerUICompositionDocument.BoundControl.Color.Channel] = [], send: @escaping (String, JSONValue) -> Void) {
        self.send = send; super.init(frame: .zero); axis = .vertical; spacing = HassTokens.Spacing.s
        let label = UILabel.uk(.body, ink: UKDesignInk.primary); label.text = title
        well.supportsAlpha = false; well.accessibilityIdentifier = identifier + ".well"
        well.addAction(UIAction { [weak self] _ in self?.emitWell() }, for: .valueChanged)
        addArrangedSubview(label)
        if !presets.isEmpty {
            let swatches = UKFlowView(spacing: HassTokens.Spacing.s)
            swatches.setContentHuggingPriority(.defaultLow, for: .horizontal)
            swatches.setContentCompressionResistancePriority(.required, for: .horizontal)
            swatches.setChildren(presets.map { preset in
                let button = PresetButton(preset: preset); button.accessibilityIdentifier = identifier + "." + preset.id
                button.addAction(UIAction { [weak self] _ in self?.applyPreset(preset) }, for: .touchUpInside)
                return button
            })
            addArrangedSubview(swatches)
            swatches.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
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
    override var intrinsicContentSize: CGSize {
        CGSize(width: 320, height: super.intrinsicContentSize.height)
    }
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        let visible = arrangedSubviews.filter { !$0.isHidden }
        let heights = visible.map { view -> CGFloat in
            if let flow = view as? UKFlowView { return flow.gridHeight(forWidth: width) }
            if let label = view as? UILabel { return ceil(label.font.lineHeight) }
            if view is UIColorWell { return 28 }
            return ceil(view.sizeThatFits(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)).height)
        }
        return heights.reduce(0, +) + spacing * CGFloat(max(0, visible.count - 1))
    }
    func quiet(_ milliseconds: Int) { quietMs = milliseconds }
    func active(_ mode: String) { self.mode = mode }
    func show(mode: String, value: JSONValue) {
        sources[mode] = value
        guard latest == nil, !inFlight, !kelvin.isTracking else { return }
        draw(mode: mode, value: value)
    }
    func showNeutral(mode: String) {
        sources[mode] = nil
        guard latest == nil, !inFlight, !kelvin.isTracking else { return }
        draw(mode: mode, value: nil)
    }
    private func draw(mode: String, value: JSONValue?) {
        if mode == "rgb" || mode == "hs" {
            if let values = value?.array, values.count == 3, let r = values[0].finiteNumber, let g = values[1].finiteNumber, let b = values[2].finiteNumber {
                well.selectedColor = UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
            } else if let values = value?.array, values.count == 2, let h = values[0].finiteNumber, let s = values[1].finiteNumber {
                well.selectedColor = UIColor(hue: h / 360, saturation: s / 100, brightness: 1, alpha: 1)
            } else if value == nil { well.selectedColor = .white }
        }
        if mode == "kelvin", let range = kelvinRange {
            let number = value?.finiteNumber ?? 4000
            let clamped = min(range.maximum, max(range.minimum, number))
            let snapped = (clamped - range.minimum) / range.step
            kelvin.value = Float(snapped.rounded())
        }
    }
    private func redrawSources() {
        for (mode, value) in sources { draw(mode: mode, value: value) }
    }
    private func applyPreset(_ preset: ServerUICompositionDocument.BoundControl.Color.Preset) {
        timer?.cancel(); timer = nil
        latest = (preset.mode, preset.value)
        draw(mode: preset.mode, value: preset.value)
        flush()
    }
    static func sRGBChannels(_ color: UIColor) -> [Int]? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let parts = color.cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components, parts.count >= 3 else { return nil }
        return parts.prefix(3).map { Int((min(1, max(0, $0)) * 255).rounded()) }
    }
    private func emitWell() {
        guard let color = well.selectedColor else { return }
        guard let channels = Self.sRGBChannels(color) else { return }
        if wellMode == "hs" {
            var h: CGFloat = 0, s: CGFloat = 0
            UIColor(red: CGFloat(channels[0]) / 255, green: CGFloat(channels[1]) / 255, blue: CGFloat(channels[2]) / 255, alpha: 1)
                .getHue(&h, saturation: &s, brightness: nil, alpha: nil)
            let hue = (h * 3600).rounded() / 10
            settle("hs", .array([.number(hue.truncatingRemainder(dividingBy: 360)), .number(min(100, max(0, (s * 1000).rounded() / 10)))]))
        } else { settle("rgb", .array(channels.map { .number(Double($0)) })) }
    }
    private func settle(_ mode: String, _ value: JSONValue) {
        latest = (mode, value); timer?.cancel()
        if mode == "kelvin" { draw(mode: mode, value: value) }
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(self?.quietMs ?? 250)); guard let self, !Task.isCancelled else { return }; self.timer = nil; self.flush()
        }
    }
    private func flush() {
        guard !inFlight, let latest else { return }; self.latest = nil; inFlight = true
        if let completion { completion(latest.0, latest.1) { [weak self] _ in self?.finished() } }
        else { send(latest.0, latest.1); finished() }
    }
    private func finished() {
        inFlight = false
        if latest != nil { flush() } else { redrawSources() }
    }
    static func presetColor(_ preset: ServerUICompositionDocument.BoundControl.Color.Preset) -> UIColor {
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

private final class PresetButton: UIButton {
    init(preset: ServerUICompositionDocument.BoundControl.Color.Preset) {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .init(top: 8, leading: 12, bottom: 8, trailing: 12)
        configuration.imagePadding = 6
        configuration.baseForegroundColor = UKDesignInk.primary
        configuration.baseBackgroundColor = .secondarySystemFill
        configuration.image = Self.dot(UKColorPickerControl.presetColor(preset))
        configuration.title = preset.label
        self.configuration = configuration
    }
    required init?(coder: NSCoder) { fatalError() }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let fitted = super.sizeThatFits(size)
        return CGSize(width: min(size.width, max(44, fitted.width)), height: max(44, fitted.height))
    }
    private static func dot(_ color: UIColor) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18))
        return renderer.image { context in
            color.setFill(); context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 18, height: 18))
        }
    }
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
