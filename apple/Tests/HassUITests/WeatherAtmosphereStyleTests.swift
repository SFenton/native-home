import Foundation
import HassCore
import HassDesign
import Testing
@testable import HassUI

/// The restored Weather sheet ground: exact legacy stops plus the accessibility and lifecycle guardrails around decoration.
struct WeatherAtmosphereStyleTests {
    @Test func everySceneKeepsTheLegacyPalette() {
        let expected: [WeatherScene: WeatherAtmosphereStyle.Palette] = [
            .sunny: .init(top: HassRGB(red: 0.13, green: 0.40, blue: 0.78), bottom: HassRGB(red: 0.05, green: 0.17, blue: 0.40)),
            .night: .init(top: HassRGB(red: 0.07, green: 0.09, blue: 0.27), bottom: HassRGB(red: 0.02, green: 0.03, blue: 0.10)),
            .clouds: .init(top: HassRGB(red: 0.28, green: 0.36, blue: 0.46), bottom: HassRGB(red: 0.11, green: 0.15, blue: 0.22)),
            .fog: .init(top: HassRGB(red: 0.34, green: 0.39, blue: 0.44), bottom: HassRGB(red: 0.15, green: 0.18, blue: 0.22)),
            .rain: .init(top: HassRGB(red: 0.20, green: 0.28, blue: 0.40), bottom: HassRGB(red: 0.07, green: 0.11, blue: 0.19)),
            .storm: .init(top: HassRGB(red: 0.19, green: 0.16, blue: 0.33), bottom: HassRGB(red: 0.06, green: 0.05, blue: 0.13)),
            .snow: .init(top: HassRGB(red: 0.30, green: 0.40, blue: 0.52), bottom: HassRGB(red: 0.12, green: 0.18, blue: 0.28)),
            .wind: .init(top: HassRGB(red: 0.14, green: 0.40, blue: 0.46), bottom: HassRGB(red: 0.05, green: 0.16, blue: 0.20)),
            .exceptional: .init(top: HassRGB(red: 0.45, green: 0.25, blue: 0.12), bottom: HassRGB(red: 0.17, green: 0.09, blue: 0.05)),
            .neutral: .init(top: HassRGB(red: 0.22, green: 0.30, blue: 0.42), bottom: HassRGB(red: 0.08, green: 0.11, blue: 0.18)),
        ]
        for scene in WeatherScene.allCases {
            #expect(WeatherAtmosphereStyle.palette(for: scene) == expected[scene])
        }
    }

    @Test func dayNightAndNeutralFallbackRemainTheSceneInputs() {
        #expect(WeatherScene(condition: "sunny") == .sunny)
        #expect(WeatherScene(condition: "sunny", isNight: true) == .night)
        #expect(WeatherScene(condition: "clear-night") == .night)
        #expect(WeatherScene(condition: nil) == .neutral)
        #expect(WeatherScene(condition: "unrecognised") == .neutral)
    }

    @Test func increasedContrastIsAnOpaqueDarkerFallbackForOnDarkSecondaryText() {
        for scene in WeatherScene.allCases {
            let normal = WeatherAtmosphereStyle.palette(for: scene)
            let increased = WeatherAtmosphereStyle.palette(for: scene, increasedContrast: true)
            #expect(increased.top != normal.top)
            #expect(increased.bottom != normal.bottom)
            #expect(contrast(whiteAt: 1, over: increased.top.light) >= 5.6)
            #expect(contrast(whiteAt: 0.85, over: increased.top.light) >= 4.5)
        }
    }

    @Test func visibleRainMovesOnlyWhenMotionAndTheAppLifecycleAllowIt() {
        let normal = presentation(.rain)
        #expect(normal.showsDecoration)
        #expect(normal.animatesDecoration)
        #expect(presentation(.sunny).showsDecoration)
        #expect(!presentation(.sunny).animatesDecoration)
        #expect(presentation(.rain, reduceMotion: true).showsDecoration)
        #expect(!presentation(.rain, reduceMotion: true).animatesDecoration)
        #expect(presentation(.rain, animationsPaused: true).showsDecoration)
        #expect(!presentation(.rain, animationsPaused: true).animatesDecoration)
    }

    @Test func hiddenPoliciesStopAndRemoveNonessentialDecoration() {
        for state in [
            presentation(.rain, isAttached: false),
            presentation(.rain, isActive: false),
            presentation(.rain, reduceTransparency: true),
            presentation(.rain, increasedContrast: true),
        ] {
            #expect(!state.showsDecoration)
            #expect(!state.animatesDecoration)
        }
    }

    private func presentation(
        _ scene: WeatherScene,
        isAttached: Bool = true,
        isActive: Bool = true,
        reduceMotion: Bool = false,
        reduceTransparency: Bool = false,
        increasedContrast: Bool = false,
        animationsPaused: Bool = false
    ) -> WeatherAtmosphereStyle.Presentation {
        WeatherAtmosphereStyle.presentation(
            scene: scene,
            isAttached: isAttached,
            isActive: isActive,
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency,
            increasedContrast: increasedContrast,
            animationsPaused: animationsPaused
        )
    }

    private func contrast(whiteAt opacity: Double, over ground: HassRGB.Components) -> Double {
        let foreground = (
            opacity + ground.red * (1 - opacity),
            opacity + ground.green * (1 - opacity),
            opacity + ground.blue * (1 - opacity)
        )
        let foregroundLuminance = luminance(foreground.0, foreground.1, foreground.2)
        let groundLuminance = luminance(ground.red, ground.green, ground.blue)
        return (max(foregroundLuminance, groundLuminance) + 0.05) / (min(foregroundLuminance, groundLuminance) + 0.05)
    }

    private func luminance(_ red: Double, _ green: Double, _ blue: Double) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
