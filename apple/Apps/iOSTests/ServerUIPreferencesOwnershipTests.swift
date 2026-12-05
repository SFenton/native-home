@testable import HassCore
@testable import HassUI
import UIKit
import XCTest

// MARK: - Passive Preferences rows

/// Supplies only the badge value in memory; no lookup or write is forwarded to preferences.
private final class BadgeFixtureDefaults: UserDefaults {
    private let key: String
    private let badge: Bool?

    init?(key: String, badge: Bool?) {
        self.key = key
        self.badge = badge
        super.init(suiteName: nil)
    }

    override func object(forKey defaultName: String) -> Any? {
        XCTAssertEqual(defaultName, key)
        return defaultName == key ? badge : nil
    }

    override func set(_ value: Bool, forKey defaultName: String) { XCTFail("Unexpected preference write") }
    override func set(_ value: Any?, forKey defaultName: String) { XCTFail("Unexpected preference write") }
}

@MainActor
final class ServerUIPreferencesOwnershipTests: XCTestCase {
    /// The page is only the provider's action context. No window, action dispatch or real icon store.
    @MainActor
    private struct Fixture {
        let provider: UKServerUIPreferencesProvider
        let renderer: UKServerUIRenderer
        let page: UKServerUIPage

        init(badge: Bool? = nil) throws {
            let defaults = try XCTUnwrap(BadgeFixtureDefaults(key: AppIconBadgeSync.enabledKey, badge: badge))
            let blur = BackdropBlurSettings(initialPercent: 50)
            let icons = AppIconPickerModel(platform: .init(supportsAlternateIcons: { true },
                currentName: { AppIconChoice.tealMint.alternateIconName },
                setName: { _ in XCTFail("Unexpected icon change") }), iconStore: .init(defaults: nil))
            provider = .init(id: "preferences", blur: blur, icons: icons,
                             about: .init(info: [:], pasteboard: { _ in XCTFail("Unexpected copy") }),
                             defaults: defaults, isCurrentSession: { true })
            let publication = try ServerUIRendererFixture.publication()
            var context = UKContext(store: EntityStore(), caller: HostedCaller())
            context.appState = .init(push: nil, defaults: defaults)
            renderer = try UKServerUIRenderer(publication: publication, context: context,
                backdrop: .empty(directory: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString), blur: blur))
            let surface = try XCTUnwrap(publication.document.pages.first).surface
            page = UKServerUIPage(surface: surface, context: renderer.pageContext, root: renderer.navigation.snapshot.selection,
                                  presentationID: nil, depth: 0, inheritedGroups: [], close: nil, renderer: renderer)
        }

        func atom(_ kind: ServerUISettingsControl.Kind, id: String, title: String, subtitle: String = "",
                  item: String = "") throws -> UKServerUISettingsAtom {
            let control = ServerUISettingsControl(node: .init(id: id, title: title, span: 1), sourceId: "preferences",
                kind: kind, item: item, subtitle: subtitle,
                icon: .init(name: "gearshape", rendering: .canonical, unavailable: .fallback), destination: nil)
            let atom = UKServerUISettingsAtom()
            try atom.bind(control, provider: provider, page: page)
            return atom
        }
    }

    func testBadgeSwitchAloneOwnsTheNameAndOptionalHint() throws {
        let title = "Fixture badge"
        let id = "fixture-badge"
        for stored: Bool? in [nil, false, true] {
            let fixture = try Fixture(badge: stored)
            for subtitle in ["", "Fixture explanation"] {
                let atom = try fixture.atom(.badge, id: id, title: title, subtitle: subtitle)
                let row = try XCTUnwrap(atom.content as? UKRowView)
                let toggle = try XCTUnwrap(row.accessory as? UISwitch)
                XCTAssertFalse(atom.isAccessibilityElement)
                XCTAssertFalse(row.isAccessibilityElement)
                XCTAssertEqual(row.accessibilityElements?.count, 1)
                XCTAssertTrue(row.accessibilityElements?.first as? UISwitch === toggle)
                XCTAssertTrue(toggle.isAccessibilityElement)
                XCTAssertTrue(toggle.isEnabled)
                XCTAssertEqual(toggle.accessibilityLabel, title)
                XCTAssertEqual(toggle.accessibilityIdentifier, id)
                XCTAssertEqual(toggle.accessibilityHint, subtitle.isEmpty ? nil : subtitle)
                XCTAssertEqual(toggle.isOn, stored ?? true)
                XCTAssertEqual(row.rowContent.title, title)
                XCTAssertEqual(row.rowContent.subtitle, subtitle)
            }
        }
        let ordinary = UKRowView(.init("Other title", subtitle: "Other subtitle"))
        let text = try XCTUnwrap(ordinary.accessibilityElements?.first as? UIView)
        XCTAssertTrue(text.isAccessibilityElement)
        XCTAssertEqual(text.accessibilityLabel, "Other title, Other subtitle")
    }

    func testIconSelectionMovesBetweenExistingRowsWithoutActivation() throws {
        let fixture = try Fixture()
        let choices: [AppIconChoice] = [.tealMint, .default]
        let atoms = try choices.map { try fixture.atom(.iconChoice, id: $0.rawValue, title: $0.displayName, item: $0.rawValue) }
        let rows = try atoms.map { try XCTUnwrap($0.content as? UKRowButton) }
        let previews = try rows.map { try XCTUnwrap($0.row.accessory as? UKAppIconPreviewView) }
        previews.forEach {
            $0.removeFromSuperview()
            $0.frame = CGRect(origin: .zero, size: CGSize(width: 64, height: 64))
            $0.layoutIfNeeded()
        }

        func check(selected index: Int) throws {
            for (i, row) in rows.enumerated() {
                let selected = i == index
                let preview = previews[i]
                XCTAssertTrue(row.isAccessibilityElement)
                XCTAssertTrue(row.accessibilityTraits.contains(.button))
                XCTAssertEqual(row.accessibilityTraits.contains(.selected), selected)
                XCTAssertEqual(row.accessibilityValue, selected ? "Selected" : "")
                XCTAssertFalse(preview.isAccessibilityElement)
                XCTAssertTrue(preview.accessibilityElementsHidden)
                XCTAssertEqual(preview.isSelectedChoice, selected)
                let edge = try XCTUnwrap(preview.subviews.first { $0.layer.borderWidth > 0 })
                XCTAssertEqual(edge.layer.borderWidth, selected ? 3 : 0.5)
                let marks = preview.subviews.compactMap { $0 as? UKChoiceDiscView }.filter { !$0.isHidden }
                XCTAssertEqual(marks.count, selected ? 1 : 0)
                guard selected else { continue }
                let mark = try XCTUnwrap(marks.first)
                XCTAssertFalse(mark.isAccessibilityElement)
                XCTAssertFalse(mark.isUserInteractionEnabled)
                for direction in [UISemanticContentAttribute.forceLeftToRight, .forceRightToLeft] {
                    preview.semanticContentAttribute = direction
                    preview.setNeedsLayout()
                    preview.layoutIfNeeded()
                    XCTAssertGreaterThan(mark.bounds.width, 0)
                    XCTAssertTrue(preview.bounds.contains(mark.frame))
                    if direction == .forceRightToLeft {
                        XCTAssertLessThan(mark.frame.midX, preview.bounds.midX)
                    } else {
                        XCTAssertGreaterThan(mark.frame.midX, preview.bounds.midX)
                    }
                }
            }
        }

        try check(selected: 0) // The provider observes an already-selected, nondefault choice.
        for i in rows.indices {
            UKServerUIPreferencesProvider.applyIconChoiceState(to: rows[i], preview: previews[i],
                isSelected: i == 1, isEnabled: true, isChanging: false)
        }
        try check(selected: 1)
        XCTAssertEqual(fixture.provider.icons.selected, .tealMint)
    }
}
