import Foundation
@testable import HassCore
import HassTestSupport
import Testing

/// The status chips' colour rules: the contact states.
@Suite(.demoHouse)
struct ChipRulesTests {
    // MARK: Contact chip

    @Test(arguments: ["armed_home", "armed_away", "armed_night", "armed_vacation", "armed_custom_bypass", "triggered"])
    func everyArmedModeCountsAsArmed(_ mode: String) {
        #expect(ContactChipState.isArmed(mode))
    }

    @Test(arguments: [nil, "disarmed", "arming", "pending", "unknown", "unavailable"] as [String?])
    func otherPanelStatesAreNotArmed(_ mode: String?) {
        #expect(!ContactChipState.isArmed(mode))
    }

    @Test func allClosedIgnoresTheHouseAndTheAlarm() {
        for alarm in ["armed_away", "disarmed", nil] as [String?] {
            for away in [true, false] {
                #expect(ContactChipState.resolve(isOpen: false, alarmState: alarm, isAway: away) == .allClosed)
            }
        }
    }

    @Test func openDoorsReadTheHouseWithTheAlarmFirst() {
        #expect(ContactChipState.resolve(isOpen: true, alarmState: "disarmed", isAway: false) == .openHome)
        #expect(ContactChipState.resolve(isOpen: true, alarmState: nil, isAway: false) == .openHome)
        #expect(ContactChipState.resolve(isOpen: true, alarmState: "disarmed", isAway: true) == .openAway)
        #expect(ContactChipState.resolve(isOpen: true, alarmState: "arming", isAway: true) == .openAway, "Arming is not armed yet")
        for mode in ["armed_home", "armed_away", "armed_night", "triggered"] {
            // Armed beats away and home alike.
            #expect(ContactChipState.resolve(isOpen: true, alarmState: mode, isAway: true) == .openArmed, "\(mode)")
            #expect(ContactChipState.resolve(isOpen: true, alarmState: mode, isAway: false) == .openArmed, "\(mode)")
        }
    }

    @Test func noReadingIsUnavailable() {
        #expect(ContactChipState.resolve(isOpen: nil, alarmState: "armed_home", isAway: false) == .unavailable)
        #expect(!ContactChipState.unavailable.isOpen && !ContactChipState.allClosed.isOpen)
        #expect(ContactChipState.openHome.isOpen && ContactChipState.openAway.isOpen && ContactChipState.openArmed.isOpen)
    }

    @Test func currentReadsTheAlarmAndTheEffectiveAwayMode() {
        func state(_ alarm: String?, awayMode: String?) -> ContactChipState {
            let read: EntityLookup = { id in
                switch id {
                case SecurityConfig.alarmEntityId: alarm.map { EntityState(entityId: id, state: $0) }
                case ClimateConfig.homeAwayEntityId: awayMode.map { EntityState(entityId: id, state: $0) }
                default: nil
                }
            }
            return ContactChipState.current(isOpen: true, read: read)
        }
        #expect(state("disarmed", awayMode: "Home") == .openHome)
        #expect(state("disarmed", awayMode: "Away") == .openAway)
        #expect(state("armed_home", awayMode: "Home") == .openArmed)
        #expect(state(nil, awayMode: nil) == .openHome, "Nothing known: the quiet state")
    }
}
