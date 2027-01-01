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
}
