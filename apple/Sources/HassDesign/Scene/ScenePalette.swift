import Foundation

/// Shared sRGB palette stops and the accessibility fallback.
public enum ScenePalette {
    public struct Palette: Equatable, Sendable {
        public let top: HassRGB
        public let bottom: HassRGB
        public init(top: HassRGB, bottom: HassRGB) { self.top = top; self.bottom = bottom }
    }

    public static let increasedContrastDarkening = 0.12
    public static let rgb: [[UInt32]] = [
        [0x2166C7, 0x0D2B66], [0x121745, 0x05081A], [0x475C75, 0x1C2638],
        [0x576370, 0x262E38], [0x334766, 0x121C30], [0x302954, 0x0F0D21],
        [0x4C6685, 0x1F2E47], [0x246675, 0x0D2933], [0x73401F, 0x2B170D],
        [0x384C6B, 0x141C2E]
    ]

    public static func palette(kind: Int32, increasedContrast: Bool = false) -> Palette {
        let pair = rgb[Swift.max(0, Swift.min(9, Int(kind)))]
        let palette = Palette(top: HassRGB(rgb: pair[0]), bottom: HassRGB(rgb: pair[1]))
        guard increasedContrast else { return palette }
        return Palette(top: palette.top.mixed(with: .black, amount: increasedContrastDarkening),
                       bottom: palette.bottom.mixed(with: .black, amount: increasedContrastDarkening))
    }
}
