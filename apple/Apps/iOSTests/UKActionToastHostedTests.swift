import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKActionToastHostedTests: XCTestCase {
    func testToastLayoutAndUndoTargetAcrossFamilies() {
        for width: CGFloat in [390, 540, 720, 1024] {
            let toast = UKActionToastView()
            toast.show("Action completed.", label: "Undo", undo: {}, dismiss: {})
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 800))
            window.addSubview(toast); toast.frame = CGRect(x: 16, y: 100, width: min(width - 32, 420), height: 64)
            toast.setNeedsLayout(); toast.layoutIfNeeded()
            XCTAssertEqual(toast.accessibilityIdentifier, "server-ui.action-toast")
            let undo = toast.descendants.first { $0.accessibilityIdentifier == "server-ui.action-toast.undo" } as? UIButton
            XCTAssertNotNil(undo)
            XCTAssertGreaterThanOrEqual(undo?.bounds.width ?? 0, 44)
            XCTAssertGreaterThanOrEqual(undo?.bounds.height ?? 0, 44)
            XCTAssertEqual(toast.bounds.height, 64)
            XCTAssertEqual(toast.accessibilityPerformEscape(), true)
            XCTAssertNotNil(toast.descendants.first { $0.accessibilityIdentifier == "server-ui.action-toast.dismiss" })
        }
    }

    func testFailureHasNoUndoAndAnnounces() {
        let toast = UKActionToastView()
        toast.show("Couldn't undo.", label: "Undo", undo: nil, dismiss: {}, error: true)
        let undo = toast.descendants.first { $0.accessibilityIdentifier == "server-ui.action-toast.undo" } as? UIButton
        XCTAssertTrue(undo?.isHidden == true)
        let icon = toast.descendants.compactMap { $0 as? UIImageView }.first { $0.image != nil }
        XCTAssertFalse(icon?.isHidden ?? true)
    }
}

private extension UIView {
    var descendants: [UIView] { subviews.flatMap { [$0] + $0.descendants } }
}
