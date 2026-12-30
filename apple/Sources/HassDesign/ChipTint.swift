import SwiftUI

/// A status chip's computed look: its fill and glyph as `0xRRGGBB`, kept raw so tests can check contrast
/// (`.agents/patterns/status-rail.md`, "Chip colours").
///
/// Most chips take their colours from a ``ColorFamily`` (``init(family:)``). Contact Sensors take
/// theirs from what is open and what the house is doing, and an authored chip from its own rule or entity color
/// (`ServerUIColorText` clamps that one). White text always sits on ``fill``, so every fill keeps white at 4.5:1, including
/// under the chip's top highlight (``liftedFill``), and its glyph at 3:1 (WCAG 1.4.11).
public struct ChipTint: Equatable, Sendable {
    /// The chip's capsule colour.
    public var fill: UInt32
    /// The glyph colour.
    public var glyph: UInt32

    /// Creates a tint from raw values.
    public init(fill: UInt32, glyph: UInt32) {
        self.fill = fill
        self.glyph = glyph
    }

    /// The tint a family's active chip draws, or nil when the family has no chip fill.
    public init?(family: ColorFamily) {
        guard let fill = family.chipFillRGB else { return nil }
        self.init(fill: fill, glyph: family.chipGlyphRGB)
    }

    /// ``fill`` as a colour.
    public var fillColor: Color { Color(rgb: fill) }

    /// ``glyph`` as a colour.
    public var glyphColor: Color { Color(rgb: glyph) }

    /// The ground under the chip's text near the top, where `StatusChipStyle` lays a 12% white highlight.
    public var liftedFill: UInt32 { ColorFamily.mix(0xFFFFFF, fill, Self.highlight) }

    // MARK: - Contact states

    /// Everything shut: the contact family's soft green (`#3B523E`) with its green glyph.
    public static let contactClosed = ChipTint(fill: 0x3B523E, glyph: 0x7ED787)
    /// Open while someone is home and the system is off: a darkened `#FFB340` warning amber.
    public static let contactOpenHome = ChipTint(fill: 0x8A5200, glyph: 0xFFC25C)
    /// Open while the household is away: the web's window-open coral.
    public static let contactOpenAway = ChipTint(fill: 0xB23A26, glyph: 0xFFD2C8)
    /// Open while the system is armed: the triggered red.
    public static let contactOpenArmed = ChipTint(fill: 0xD70015, glyph: 0xFFFFFF)

    /// The chip's top highlight opacity (`StatusChipStyle`).
    public static let highlight = 0.12

    // MARK: - Contrast

    /// WCAG relative luminance of `0xRRGGBB`.
    public static func luminance(_ rgb: UInt32) -> Double {
        func linear(_ shift: UInt32) -> Double {
            let c = Double((rgb >> shift) & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    /// WCAG contrast ratio between two `0xRRGGBB` colours.
    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
