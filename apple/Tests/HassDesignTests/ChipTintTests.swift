import Foundation
@testable import HassDesign
import Testing

/// The chip tints keep white text at 4.5:1 and the glyph at 3:1. `ServerUIAppStateTests` holds the same rule for a colour Home Assistant supplies.
struct ChipTintTests {
    private func assertReads(_ tint: ChipTint, _ label: String) {
        #expect(ChipTint.contrast(0xFFFFFF, tint.fill) >= 4.5, "\(label) text on the fill")
        #expect(ChipTint.contrast(0xFFFFFF, tint.liftedFill) >= 4.5, "\(label) text under the top highlight")
        #expect(ChipTint.contrast(tint.glyph, tint.fill) >= 3, "\(label) glyph on the fill")
        #expect(ChipTint.contrast(tint.glyph, tint.liftedFill) >= 3, "\(label) glyph under the highlight")
    }

    @Test func everyContactTintReads() {
        assertReads(.contactClosed, "closed")
        assertReads(.contactOpenHome, "open at home")
        assertReads(.contactOpenAway, "open away")
        assertReads(.contactOpenArmed, "open armed")
    }

    @Test func contactStatesAreVisiblyDifferent() {
        let fills = [ChipTint.contactClosed, .contactOpenHome, .contactOpenAway, .contactOpenArmed].map(\.fill)
        #expect(Set(fills).count == 4)
        #expect(ChipTint.contactClosed.fill == ColorFamily.contact.spec.fill, "All closed is the contact family's soft green")
        #expect(ChipTint.contactOpenArmed.fill == ColorFamily.securityTriggered.spec.fill, "Armed and open is the triggered red")
        #expect(ChipTint.contactOpenAway.fill == 0xB23A26, "Away and open is the web's window-open coral")
    }

    @Test func familyTintsMatchTheFamilyChipValues() {
        let climate = ChipTint(family: .climate)
        #expect(climate?.fill == 0x195482 && climate?.glyph == 0xFFCC00)
        #expect(ChipTint(family: .lights)?.fill == ColorFamily.lights.chipFillRGB)
        #expect(ChipTint(family: .neutral) == nil)
    }

    @Test func powerChipReads() throws {
        let chip = try #require(ChipTint(family: .power))
        assertReads(chip, "power")
    }

    @Test func contrastMatchesTheWCAGDefinition() {
        #expect(abs(ChipTint.contrast(0xFFFFFF, 0x000000) - 21) < 0.001)
        #expect(abs(ChipTint.contrast(0x777777, 0x777777) - 1) < 0.001)
        #expect(ChipTint.luminance(0x000000) == 0)
    }
}
