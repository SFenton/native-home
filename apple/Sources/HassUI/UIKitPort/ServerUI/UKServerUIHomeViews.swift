#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Status value presentation

@MainActor
enum UKServerUIHomeViews {
    typealias D = ServerUICompositionDocument

    /// An exact fill as light and dark `0xRRGGBB` (one colour is the same in both), or nil for the standard fill.
    static func pair(_ fill: D.TileFill) -> AppearanceFill? {
        guard let (light, dark) = fill.appearances else { return nil }
        func packed(_ rgb: ServerUIRGB) -> UInt32 { UInt32(rgb.red) << 16 | UInt32(rgb.green) << 8 | UInt32(rgb.blue) }
        return AppearanceFill(light: packed(light), dark: packed(dark))
    }

    /// An exact fill's light colour as `0xRRGGBB`, or nil for the standard fill. A caller that draws a pair also reads ``pair(_:)``.
    static func rgb(_ fill: D.TileFill) -> UInt32? { pair(fill)?.light }

    /// The look and text a status chip draws for `value`: the authored look of its state, after any rule or entity color in it has
    /// answered (`sh.rules@1`). `previous` is what the chip showed, kept for a slot whose value is still loading.




    static func announce(_ view: UIView, policy: D.Announcement, previousLabel: String?, previousValue: String?) {
        if policy == .valueChange, previousLabel != nil,
           previousLabel != view.accessibilityLabel || previousValue != view.accessibilityValue,
           view.window != nil, UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: [view.accessibilityLabel, view.accessibilityValue].compactMap { $0 }.joined(separator: ", "))
        }
    }
}


#endif
