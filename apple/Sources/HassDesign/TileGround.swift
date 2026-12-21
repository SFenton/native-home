import Foundation

/// The analytic tile finish: a neutral ground, an optional band and the same single sheen in both renderers.
public enum TileSurfaceModel {
    public struct Ground: Equatable, Sendable {
        public var top: HassRGB
        public var bottom: HassRGB
        public var custom: Bool

        public init(top: HassRGB, bottom: HassRGB? = nil, custom: Bool = false) {
            self.top = top
            self.bottom = bottom ?? top
            self.custom = custom
        }
    }

    public struct Band: Equatable, Sendable {
        public var top: HassRGB
        public var bottom: HassRGB
        public var fraction: Double
    }

    public struct Paint: Equatable, Sendable {
        public var ground: Ground
        public var band: Band?
    }

    public static let lightestBackdrop = HassRGB(red: 0.46, green: 0.46, blue: 0.46)
    public static let darkestBackdrop = HassRGB(rgb: 0x111723)

    public static func neutral(surface: TileSurface, appearance: TileAppearance, finish: TileFinish,
                               dense: Bool = false) -> Ground {
        if surface == .sheet { return Ground(top: HassRGB(rgb: appearance == .light ? HassTokens.Palette.sheetCellLight : HassTokens.Palette.sheetCell)) }
        if finish == .solid { return Ground(top: HassRGB(rgb: dense ? HassTokens.Palette.moduleDense : HassTokens.Palette.moduleThin)) }
        let tokens = TileFinish.Tokens.tintedGlass(on: surface)
        return Ground(top: HassRGB(rgb: dense ? HassTokens.Palette.moduleDense : HassTokens.Palette.moduleThin,
                                   alpha: dense ? 0.78 : tokens.underlay))
    }

    public static func tinted(_ rgb: UInt32, surface: TileSurface, finish: TileFinish) -> HassRGB {
        let tokens = TileFinish.Tokens.tintedGlass(on: surface)
        if finish != .solid, surface == .page, tokens.fillOpacity < 1 {
            return over(HassRGB(rgb: rgb, alpha: tokens.fillOpacity),
                        HassRGB(rgb: HassTokens.Palette.moduleThin, alpha: tokens.fillUnderlay))
        }
        return HassRGB(rgb: rgb)
    }

    public static func ground(style: TileFaceStyle, surface: TileSurface, appearance: TileAppearance, finish: TileFinish,
                              isDisabled: Bool = false, isUnavailable: Bool = false, offFill: UInt32? = nil,
                              disabledFill: UInt32? = nil) -> Ground {
        if style == .error || style == .warning { return neutral(surface: surface, appearance: appearance, finish: finish, dense: true) }
        if let rgb = (isDisabled || isUnavailable ? disabledFill ?? offFill : offFill) {
            return Ground(top: tinted(rgb, surface: surface, finish: finish), custom: true)
        }
        return neutral(surface: surface, appearance: appearance, finish: finish)
    }

    public static func band(style: TileFaceStyle, surface: TileSurface, appearance: TileAppearance, finish: TileFinish, level: Double?, tint: HassRGB?,
                            isDisabled: Bool = false, isUnavailable: Bool = false) -> Band? {
        guard style != .error, !isDisabled, !isUnavailable else { return nil }
        let share = level ?? (style.isFilledOrLit ? 1 : nil)
        guard let share, share > 0 else { return nil }
        let fraction = min(1, share)
        switch style {
        case .lit:
            let top = tint.map { over($0.opacity(LitTile.bulbTint), LitTile.bandTopToken) } ?? LitTile.bandTopToken
            let bottom = tint.map { over($0.opacity(LitTile.bulbTint), LitTile.bandBottomToken) } ?? LitTile.bandBottomToken
            return Band(top: top, bottom: bottom, fraction: fraction)
        case .colored(let rgb):
            let fill = tinted(rgb, surface: surface, finish: finish)
            return Band(top: fill, bottom: fill, fraction: fraction)
        case .filled(let family):
            let fill = family.spec.fill ?? 0xFFD60A
            if family.spec.darkInk { return Band(top: LitTile.powerTopToken, bottom: HassRGB(rgb: fill), fraction: fraction) }
            let token = tinted(fill, surface: surface, finish: finish)
            return Band(top: token, bottom: token, fraction: fraction)
        case .off, .tinted, .warning:
            let base: HassRGB = surface == .sheet
                ? HassRGB(rgb: appearance == .light ? HassTokens.Palette.sheetCellLight : HassTokens.Palette.sheetCell)
                : HassRGB(rgb: style == .warning ? HassTokens.Palette.moduleDense : HassTokens.Palette.moduleThin)
            let fallback = HassRGB(rgb: style == .warning
                ? appearance.warningRGB
                : (appearance == .light ? HassTokens.Palette.tintTextLight : HassTokens.Palette.tintText))
            let token = over((tint ?? fallback).opacity(0.32), base)
            return Band(top: token, bottom: token, fraction: fraction)
        case .error: return nil
        }
    }

    public static func over(_ front: HassRGB, _ back: HassRGB) -> HassRGB {
        front.zip(back) { top, bottom in
            let alpha = top.alpha + bottom.alpha * (1 - top.alpha)
            guard alpha > 0 else { return .init(red: 0, green: 0, blue: 0, alpha: 0) }
            func channel(_ a: Double, _ b: Double) -> Double { (a * top.alpha + b * bottom.alpha * (1 - top.alpha)) / alpha }
            return .init(red: channel(top.red, bottom.red), green: channel(top.green, bottom.green),
                         blue: channel(top.blue, bottom.blue), alpha: alpha)
        }
    }

    /// One point on the sheen; it is the only overlay above the ground and band.
    public static func sheen(_ color: HassRGB, at fraction: Double, tokens: TileFinish.Tokens, highlight: Bool = true) -> HassRGB {
        let stop = TileFinish.Tokens.sheenClearStop
        if fraction <= stop {
            return over(HassRGB.white.opacity(highlight ? tokens.sheenTop * (1 - fraction / stop) : 0), color)
        }
        return over(HassRGB.black.opacity(tokens.sheenBottom * (fraction - stop) / (1 - stop)), color)
    }

    public static func resolved(_ color: HassRGB, backdrop: HassRGB? = nil) -> HassRGB {
        backdrop.map { over(color, $0) } ?? color
    }
}
