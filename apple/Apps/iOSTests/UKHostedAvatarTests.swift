#if os(iOS)
import XCTest
import HassCore
import UIKit
@testable import HassUI

@MainActor
final class UKHostedAvatarTests: XCTestCase {
    func testAvatarNodeRendersExactlyOneBadgeInItsHierarchy() throws {
        var fixture = try ServerUIRendererFixture.json()
        let avatar: JSONValue = .object([
            "id": .string("avatar-badge"), "title": .string("Viewer"), "type": .string("avatar"), "layout": .object(["span": .number(1)]),
            "props": .object(["person": .object(["type": .string("viewer")])]),
            "badge": .object(["type": .string("value"), "value": .object(["type": .string("literal"), "value": .string("9+")])])
        ])
        let components = try XCTUnwrap(fixture["document"]?["pages"]?.array?.first?["components"]?.array)
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/pages/0/components", to: .array(components + [avatar]))
        let capabilities = try XCTUnwrap(fixture["capabilities"]?.array).compactMap(\.string) + ["sh.avatar@1", "sh.badges@1", "sh.badge-nodes@1", "sh.operands@1"]
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/capabilities", to: .array(Set(capabilities).sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(fixture)
        let renderer = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(renderer); defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(renderer)
        let view = try XCTUnwrap(page.nodes["avatar-badge"]?.view as? UKServerUIAvatar)
        let badges = HostedPage.descendants(of: view).compactMap { $0 as? UKSegmentBadge }
        XCTAssertEqual(badges.count, 1)
        XCTAssertTrue(badges.first === view.badgeView)
        XCTAssertFalse(badges[0].isHidden)
    }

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
