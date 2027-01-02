#if os(iOS)
import XCTest
import HassCore
@testable import HassUI

@MainActor
final class UKHostedAvatarTests: XCTestCase {
    func testAvatarUsesGenericRowSizeAndOptionalTitle() {
        let view = UKServerUIAvatar()
        let node = ServerUICompositionDocument.Node(id: "avatar", title: "Viewer", span: 1)
        let avatar = ServerUICompositionDocument.Avatar(node: node, person: .viewer, size: .row)
        view.apply(avatar, viewer: .init(name: "Alex Demo"), store: EntityStore(), avatar: nil)
        XCTAssertEqual(view.accessibilityIdentifier, "avatar")
        XCTAssertEqual(view.accessibilityLabel, "Viewer")
        XCTAssertFalse(view.isUserInteractionEnabled)
        view.setBadge("3", "3 items")
        let badge = view.badgeView
        XCTAssertTrue(badge.superview === view)
        var ancestor: UIView? = badge.superview
        while let current = ancestor, current !== view { XCTAssertFalse(current.clipsToBounds); ancestor = current.superview }
        XCTAssertFalse(view.clipsToBounds)
    }
}
#endif
