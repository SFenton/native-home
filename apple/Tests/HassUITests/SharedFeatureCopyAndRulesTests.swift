import Foundation
import HassCore
import HassDesign
import SwiftUI
import Testing
@testable import HassUI

/// The words and small rules the UIKit pages read from `HassUI/Features` and `HassUI/Controls`: what a person is told, and which
/// actions VoiceOver offers.
struct SharedFeatureCopyAndRulesTests {
    // MARK: Time Sensitive copy

    @Test func timeSensitiveOnOnlyAcknowledges() {
        let copy = TimeSensitiveCopy(isOn: true)
        #expect(copy.status == "On")
        #expect(copy.action == .acknowledge)
        #expect(copy.actionTitle == "Got It")
        #expect(copy.secondaryTitle == nil)
        #expect(TimeSensitiveCopy.rowStatus(isOn: true).hasPrefix("On."))
    }

    @Test func timeSensitiveOffSendsThePersonToSettingsWithANotNow() {
        let copy = TimeSensitiveCopy(isOn: false)
        #expect(copy.status == "Off")
        #expect(copy.action == .openSettings)
        #expect(copy.actionTitle == "Open Settings")
        #expect(copy.secondaryTitle == "Not Now")
        #expect(TimeSensitiveCopy.rowStatus(isOn: false).hasPrefix("Off."))
        #expect(TimeSensitiveCopy.points.map(\.key) == ["urgent", "focus", "settings"])
        #expect(TimeSensitiveCopy.statusLabel == "Time Sensitive Notifications")
        #expect(TimeSensitiveCopy.notificationsRowStatus.hasPrefix("On."))
    }

    // MARK: Location account section

    @Test func locationWarningsNameTheProblemOnlyWhenThereIsOne() {
        #expect(LocationAccountSection.warning(stage: .notDetermined)?.contains("isn't set") == true)
        #expect(LocationAccountSection.warning(stage: .denied)?.contains("is off") == true)
        #expect(LocationAccountSection.warning(stage: .reducedAccuracy)?.contains("Precise Location") == true)
        #expect(LocationAccountSection.warning(stage: .whenInUse) == nil)
        #expect(LocationAccountSection.warning(stage: .always) == nil)
        #expect(LocationAccountSection.footer.contains("iPhone"))
        #expect(LocationAccountSection.footerWithoutPerson.contains("iPad"))
    }

    @Test func presenceLinkNoticesExplainWhatToDo() {
        #expect(LocationAccountSection.linkNotice(.needsAdmin)?.contains("administrator") == true)
        #expect(LocationAccountSection.linkNotice(.noPerson)?.contains("No person") == true)
        #expect(LocationAccountSection.linkNotice(.trackerMissing)?.contains("next sign-in") == true)
        #expect(LocationAccountSection.linkNotice(.failed)?.contains("Couldn't") == true)
        #expect(LocationAccountSection.linkNotice(.linked(person: "person.demo_a")) == nil)
        #expect(LocationAccountSection.linkNotice(.alreadyLinked(person: "person.demo_a")) == nil)
        #expect(LocationAccountSection.linkNotice(.compositeManaged(person: "person.demo_a")) == nil)
        #expect(LocationAccountSection.linkNotice(nil) == nil)
    }

    // MARK: Bedroom clock field

    @Test func clockTimesRoundTripAsTwoDigitHoursAndMinutes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = ClockTimeField.date("06:45", calendar: calendar)
        #expect(ClockTimeField.string(date, calendar: calendar) == "06:45")
        #expect(ClockTimeField.string(ClockTimeField.date("7", calendar: calendar), calendar: calendar) == "07:00")
        #expect(ClockTimeField.string(ClockTimeField.date("", calendar: calendar), calendar: calendar) == "07:00", "no value: 7:00")
    }

    // MARK: Thermostat targets

    @Test func aRejectedSetpointSaysWhichTemperatureFailed() {
        #expect(ThermostatTargets.single(68).failureMessage == "Couldn't set 68°. Check the connection.")
        #expect(ThermostatTargets.single(68.5).failureMessage == "Couldn't set 68.5°. Check the connection.")
        #expect(ThermostatTargets.range(low: 66, high: 72.5).failureMessage == "Couldn't set 66° to 72.5°. Check the connection.")
    }

    @Test func setTemperatureServiceDataTargetsOneOrManyEntities() {
        let single = ThermostatTargets.single(70).setTemperatureData(entityIds: ["climate.demo_a"])
        #expect(single["entity_id"] as? String == "climate.demo_a")
        #expect(single["temperature"] as? Double == 70)
        let range = ThermostatTargets.range(low: 66, high: 72).setTemperatureData(entityIds: ["climate.demo_a", "climate.demo_b"])
        #expect(range["entity_id"] as? [String] == ["climate.demo_a", "climate.demo_b"])
        #expect(range["target_temp_low"] as? Double == 66)
        #expect(range["target_temp_high"] as? Double == 72)
    }
}
