import HassCore
import HassDesign

/// The values-only Weather ground shared by native renderers. It restores the shipped scene palette without knowing an entity,
/// connection or forecast.
enum WeatherAtmosphereStyle {
    struct Palette: Equatable, Sendable {
        let top: HassRGB
        let bottom: HassRGB
    }

    struct Presentation: Equatable, Sendable {
        let showsDecoration: Bool
        let animatesDecoration: Bool
    }

    /// Increase Contrast keeps the text treatment from the shipped dark palette and makes the ground itself darker. There is no
    /// decoration in this mode, so the opaque fallback does not introduce a bright composited patch beneath text.
    static let increasedContrastDarkening = 0.12

    /// The exact sRGB stops shipped by the compiled Weather sheet. Increase Contrast uses the same hue at a tested darker value.
    static func palette(for scene: WeatherScene, increasedContrast: Bool = false) -> Palette {
        let palette: Palette
        switch scene {
        case .sunny: palette = Palette(
            top: HassRGB(red: 0.13, green: 0.40, blue: 0.78),
            bottom: HassRGB(red: 0.05, green: 0.17, blue: 0.40)
        )
        case .night: palette = Palette(
            top: HassRGB(red: 0.07, green: 0.09, blue: 0.27),
            bottom: HassRGB(red: 0.02, green: 0.03, blue: 0.10)
        )
        case .clouds: palette = Palette(
            top: HassRGB(red: 0.28, green: 0.36, blue: 0.46),
            bottom: HassRGB(red: 0.11, green: 0.15, blue: 0.22)
        )
        case .fog: palette = Palette(
            top: HassRGB(red: 0.34, green: 0.39, blue: 0.44),
            bottom: HassRGB(red: 0.15, green: 0.18, blue: 0.22)
        )
        case .rain: palette = Palette(
            top: HassRGB(red: 0.20, green: 0.28, blue: 0.40),
            bottom: HassRGB(red: 0.07, green: 0.11, blue: 0.19)
        )
        case .storm: palette = Palette(
            top: HassRGB(red: 0.19, green: 0.16, blue: 0.33),
            bottom: HassRGB(red: 0.06, green: 0.05, blue: 0.13)
        )
        case .snow: palette = Palette(
            top: HassRGB(red: 0.30, green: 0.40, blue: 0.52),
            bottom: HassRGB(red: 0.12, green: 0.18, blue: 0.28)
        )
        case .wind: palette = Palette(
            top: HassRGB(red: 0.14, green: 0.40, blue: 0.46),
            bottom: HassRGB(red: 0.05, green: 0.16, blue: 0.20)
        )
        case .exceptional: palette = Palette(
            top: HassRGB(red: 0.45, green: 0.25, blue: 0.12),
            bottom: HassRGB(red: 0.17, green: 0.09, blue: 0.05)
        )
        case .neutral: palette = Palette(
            top: HassRGB(red: 0.22, green: 0.30, blue: 0.42),
            bottom: HassRGB(red: 0.08, green: 0.11, blue: 0.18)
        )
        }
        guard increasedContrast else { return palette }
        return Palette(
            top: palette.top.mixed(with: .black, amount: increasedContrastDarkening),
            bottom: palette.bottom.mixed(with: .black, amount: increasedContrastDarkening)
        )
    }

    /// Resolves the visibility and compositor-motion policy at a lifecycle or accessibility change. All nonessential motion is
    /// gated here rather than in a drawing callback.
    static func presentation(
        scene: WeatherScene,
        isAttached: Bool,
        isActive: Bool,
        reduceMotion: Bool,
        reduceTransparency: Bool,
        increasedContrast: Bool,
        animationsPaused: Bool
    ) -> Presentation {
        let visible = isAttached && isActive && !reduceTransparency && !increasedContrast
        let falling = scene == .rain || scene == .storm || scene == .snow
        return Presentation(
            showsDecoration: visible,
            animatesDecoration: visible && falling && !reduceMotion && !animationsPaused
        )
    }
}
