@testable import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor final class UKHostedBoundInputsTests: XCTestCase {
    func testDecimalSliderAndTextSubmitUseExplicitValues() {
        var value: Double?
        let slider = UKValueSliderRow("Level", value: 0, identifier: "bound-slider", range: 0...1, step: 0.1, format: "{value}") { value = $0 }
        slider.accessibilityIncrement(); slider.accessibilityIncrement(); slider.accessibilityIncrement()
        XCTAssertEqual(value, 0.3)
        var text: String?
        let row = UKTextSubmitRow(title: "Text", label: "Send", placeholder: nil, identifier: "bound-text") { text = $0 }
        let field = row.arrangedSubviews.compactMap { $0 as? UITextField }.first
        field?.text = "  example  "
        XCTAssertTrue(row.textFieldShouldReturn(field!))
        XCTAssertEqual(text, "example")
    }
    func testRepeatingRowsUseTypedControlsAndRowPredicates() {
        let config = ServerUIFormFlow.Repeat(itemTitle: "Row {n}", addLabel: "Add", removeLabel: "Remove", fields: [
            .init(key: "number", label: "Number", control: "number"),
            .init(key: "time", label: "Time", control: "time"),
            .init(key: "choice", label: "Choice", control: "choice"),
            .init(key: "hidden", label: "Hidden", control: "text", visibleWhen: .all([]))
        ])
        let view = UKRepeatingRowsView(config: config, identifier: "rows", definitions: ["choice": .init(key: "choice", kind: .choice, options: [.init(value: "one", label: "One")])],
            visible: { _, _, predicate in predicate == nil }, enabled: { _, _, _ in true }, add: {})
        let row = JSONValue.object(["id": .string("r1"), "values": .object(["number": .number(3), "time": .string("07:00")])])
        view.show([row], edit: { _, _, _ in }, move: { _, _ in }, remove: { _ in })
        XCTAssertTrue(HostedPage.descendants(of: view).contains { $0 is UIDatePicker })
        XCTAssertTrue(HostedPage.descendants(of: view).contains { $0 is UKTodoPickerRow })
        XCTAssertFalse(HostedPage.descendants(of: view).contains { $0.accessibilityIdentifier == "rows.r1.hidden" })
    }
    func testHighPrecisionSliderUsesIntegerIndexes() {
        let row = UKValueSliderRow("Precision", value: 999999, identifier: "precision", range: 999999...999999.001, step: 0.000001, format: "{value}") { _ in }
        let slider = HostedPage.descendants(of: row).compactMap { $0 as? UISlider }.first
        XCTAssertEqual(slider?.minimumValue, 0)
        XCTAssertEqual(slider?.maximumValue, 1000)
        row.accessibilityIncrement()
        XCTAssertEqual(row.value, 999999.000001, accuracy: 0.0000001)
    }
    func testDualColorWellUsesAuthoredHSWhileActiveModeIsKelvin() async {
        let action = ServerUICallService(domain: "example", service: "set")
        let channels = [
            ServerUICompositionDocument.BoundControl.Color.Channel(mode: "hs", value: .structured(.init(sourceId: "example_color", path: ["attributes", "hs"])), action: action, range: nil),
            .init(mode: "kelvin", value: .operand(.literal(.number(3000))), action: action, range: .init(minimum: 2000, maximum: 6000, step: 100))
        ]
        var sent: String?
        let view = UKColorPickerControl(title: "Color", presets: [], identifier: "color", channels: channels) { mode, _ in sent = mode }
        view.quiet(10); view.active("kelvin")
        let well = HostedPage.descendants(of: view).compactMap { $0 as? UIColorWell }.first!
        well.selectedColor = UIColor(hue: 0.5, saturation: 0.8, brightness: 1, alpha: 1); well.sendActions(for: .valueChanged)
        let done = await FeatureHost.settleAsync(until: { sent != nil })
        XCTAssertTrue(done); XCTAssertEqual(sent, "hs")
    }
    func testHoldFirstSynchronousFailureDoesNotScheduleRepeats() async {
        var calls = 0
        let hold = UKHoldRepeat(initial: 0.01, interval: 0.01) { done in calls += 1; done(false) }
        hold.begin(); await FeatureHost.settleAsync(0.08)
        XCTAssertEqual(calls, 1)
    }
    func testAdminAttachmentIDsSurviveRemovingFirstImage() {
        let a = AdminTodoUpload.Image(data: Data([1]), filename: "a.png", mimeType: "image/png")
        let b = AdminTodoUpload.Image(data: Data([2]), filename: "b.png", mimeType: "image/png")
        let ids = UKAdminTodoAttachments.identifiers([a,b], previous: [], ids: [])
        let next = UKAdminTodoAttachments.identifiers([b], previous: [a,b], ids: ids)
        XCTAssertEqual(next, [ids[1]])
        XCTAssertNotEqual(ids[0], ids[1])
    }
    func testDateLimitsReverseAndRecover() {
        let picker = UKDatePickerLine(title: "Date", mode: .date, date: Date(), identifier: "date") { _ in }
        picker.applyLimits(min: "2027-01-02", max: "2027-01-01"); XCTAssertFalse(picker.picker.isEnabled)
        picker.applyLimits(min: "2027-01-01", max: "2027-01-02"); XCTAssertTrue(picker.picker.isEnabled)
    }
}
