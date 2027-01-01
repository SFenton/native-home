#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKColorPickerControl: UIStackView, UIColorPickerViewControllerDelegate {
    private let well = UIColorWell()
    private let kelvin = UISlider()
    private let send: (JSONValue) -> Void
    init(title: String, presets: [ServerUICompositionDocument.BoundControl.Color.Preset], identifier: String, send: @escaping (JSONValue) -> Void) {
        self.send = send; super.init(frame: .zero); axis = .horizontal; spacing = HassTokens.Spacing.s
        let label = UILabel.uk(.body, ink: UKDesignInk.primary); label.text = title
        well.supportsAlpha = false; well.accessibilityIdentifier = identifier + ".well"
        well.addAction(UIAction { [weak self] _ in self?.send(.array((self?.well.selectedColor?.cgColor.components ?? []).prefix(3).map { .number(Double($0 * 255).rounded()) })) }, for: .valueChanged)
        addArrangedSubview(label)
        for preset in presets {
            let button = UIButton(type: .system); button.setTitle(preset.label, for: .normal); button.accessibilityIdentifier = identifier + "." + preset.id
            button.addAction(UIAction { _ in send(preset.value) }, for: .touchUpInside); addArrangedSubview(button)
        }
        addArrangedSubview(well)
    }
    required init(coder: NSCoder) { fatalError() }
    func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) { if let color = viewController.selectedColor.cgColor.components { send(.array(color.prefix(3).map { .number(Double($0 * 255).rounded()) })) } }
    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {}
}
#endif
