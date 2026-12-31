import Foundation
@testable import HassCore
import HassTestSupport
import Testing

/// The status chips' colour rules: the contact states.
@Suite(.demoHouse)
struct ChipRulesTests {
    // MARK: Contact chip

    @Test func theChipSaysWhatIsOpenAndWhoIsHome() {
        for away in [true, false] {
            #expect(ContactChipState.resolve(isOpen: false, isAway: away) == .allClosed)
            #expect(ContactChipState.resolve(isOpen: nil, isAway: away) == .unavailable)
        }
        #expect(ContactChipState.resolve(isOpen: true, isAway: false) == .openHome)
        #expect(ContactChipState.resolve(isOpen: true, isAway: true) == .openAway)
        #expect(!ContactChipState.unavailable.isOpen && !ContactChipState.allClosed.isOpen)
        #expect(ContactChipState.openHome.isOpen && ContactChipState.openAway.isOpen)
    }

    @Test func currentReadsTheEffectiveAwayMode() {
        func state(awayMode: String?) -> ContactChipState {
            ContactChipState.current(isOpen: true) { id in
                id == ClimateConfig.homeAwayEntityId ? awayMode.map { EntityState(entityId: id, state: $0) } : nil
            }
        }
        #expect(state(awayMode: "Home") == .openHome)
        #expect(state(awayMode: "Away") == .openAway)
        #expect(state(awayMode: nil) == .openHome, "Nothing known: the quiet state")
    }
}
