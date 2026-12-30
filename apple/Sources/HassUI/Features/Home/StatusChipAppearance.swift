import HassCore
import HassDesign
import SwiftUI

/// What a status chip draws, decided from live entities (pattern: `.agents/patterns/status-rail.md`, "Chip colours").
///
/// Pure, so every colour rule is tested without a view: every configured chip resolves through here.
struct StatusChipAppearance: Equatable {
    /// The SF Symbol.
    var symbol: String
    /// The family the chip draws in when it has no computed ``tint``.
    var family: ColorFamily?
    /// Whether the chip draws filled (in its family colour or its tint), rather than neutral.
    var isFilled: Bool
    /// A computed look that wins over ``family``: the contact state.
    var tint: ChipTint?

    // MARK: - Symbols

    /// A contact chip's glyphs.
    static let doorClosedSymbol = "door.left.hand.closed"
    static let doorOpenSymbol = "door.left.hand.open"
    /// The alert glyph on an open door while the system is armed.
    static let alertSymbol = "exclamationmark.triangle"

    // MARK: - Contact

    /// The tint for a contact chip state; nil while unavailable (the chip draws neutral).
    static func tint(for contact: ContactChipState) -> ChipTint? {
        switch contact {
        case .unavailable: nil
        case .allClosed: .contactClosed
        case .openHome: .contactOpenHome
        case .openAway: .contactOpenAway
        case .openArmed: .contactOpenArmed
        }
    }

    /// The glyph for a contact chip state.
    static func symbol(for contact: ContactChipState, fallback: String) -> String {
        switch contact {
        case .unavailable: fallback
        case .allClosed: doorClosedSymbol
        case .openHome, .openAway: doorOpenSymbol
        case .openArmed: alertSymbol
        }
    }

    /// A contact chip: filled in the colour of what the house is doing, or neutral while unavailable.
    static func contact(_ state: ContactChipState, fallbackSymbol: String) -> StatusChipAppearance {
        let tint = tint(for: state)
        return StatusChipAppearance(symbol: symbol(for: state, fallback: fallbackSymbol), family: .contact,
                                    isFilled: tint != nil, tint: tint)
    }

    // MARK: - Home

    /// A Home or Security chip.
    /// - Parameters:
    ///   - chip: The chip's config.
    ///   - read: Looks up an entity's current state.
    static func home(_ chip: HomeConfig.StatusChip, read: EntityLookup) -> StatusChipAppearance {
        let symbol = SymbolMap.symbol(for: chip.icon)
        let entity = read(chip.entityId)
        switch chip.tone {
        case .light:
            return StatusChipAppearance(symbol: symbol, family: .lights, isFilled: entity?.isActive ?? false)
        case .security:
            let family = ColorFamily.security(alarmState: entity?.state)
            return StatusChipAppearance(symbol: symbol, family: family, isFilled: family != nil)
        case .contact:
            let state = ContactChipState.current(isOpen: RoomOverview.openContactCount(read: read) > 0, read: read)
            return contact(state, fallbackSymbol: symbol)
        }
    }
}
