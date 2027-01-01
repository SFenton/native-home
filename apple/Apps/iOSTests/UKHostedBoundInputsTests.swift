import HassCore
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
}
