import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedChipUndersizedTests: XCTestCase {
    private func pill(_ title: String, _ value: String) -> UKStatusPillView {
        let pill = UKStatusPillView(label: title, value: value, symbol: "circle")
        pill.placement = .rail
        pill.configureStatus(fill: nil, glyph: nil, action: {})
        return pill
    }

    private func host(_ rail: UIView, width: CGFloat, category: UIContentSizeCategory) -> (UIViewController, UIWindow) {
        let controller = UIViewController()
        controller.view.addSubview(rail)
        rail.frame = CGRect(x: 0, y: 0, width: width, height: 10)
        controller.traitOverrides.preferredContentSizeCategory = category
        return (controller, HostedPage.show(controller, size: CGSize(width: width, height: 900)))
    }

    private func settle(_ rail: UIView) { for _ in 0..<3 { HostedPage.wait(0.05); rail.window?.layoutIfNeeded(); rail.layoutIfNeeded() } }

    func testPillsFitAtDefaultAndAX5() {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let rail = UKChipRailView(), pills = [pill("Lights", "3 On"), pill("Occupancy", "Clear"), pill("Climate", "72°")]
            rail.setChips(pills)
            let (_, window) = host(rail, width: 390, category: category)
            defer { window.isHidden = true }
            settle(rail)
            for pill in pills {
                let measured = pill.sizeThatFits(CGSize(width: pill.frame.width, height: 10_000))
                XCTAssertGreaterThanOrEqual(pill.frame.height + 0.5, measured.height)
                XCTAssertGreaterThanOrEqual(pill.frame.height + 0.5, 48)
                XCTAssertTrue(pill.accessibilityTraits.contains(.button))
            }
        }
    }

    func testPillRemeasuresAfterTextAndTraitChanges() {
        let rail = UKChipRailView(), pill = pill("Occupancy", "Clear")
        rail.setChips([pill])
        let (controller, window) = host(rail, width: 390, category: .large)
        defer { window.isHidden = true }
        settle(rail)
        pill.configure(label: "Occupancy sensors", value: "Detected in a very long room name", symbol: "person")
        controller.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        settle(rail)
        XCTAssertGreaterThanOrEqual(pill.frame.height, pill.sizeThatFits(CGSize(width: pill.frame.width, height: 10_000)).height - 0.5)
    }

    func testAuthoredAspectIsMinimumAtDefaultAndAX5() {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let cell = UKRecordCardCell(frame: .zero)
            cell.traitOverrides.preferredContentSizeCategory = category
            let tile = UKGlassTileView(model: .init(title: "A generic two-line navigation title", symbol: "house", isActive: false, kind: .navigate))
            cell.configure(tile, aspect: 1.18)
            let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
            attributes.size = CGSize(width: 150, height: 1)
            let fitted = cell.preferredLayoutAttributesFitting(attributes)
            XCTAssertGreaterThanOrEqual(fitted.size.height, 150 / 1.18 - 0.5)
            XCTAssertEqual(cell.contentView.layer.cornerRadius, 0)
            let host = UKServerUICellHost(scope: .init(index: 0), content: tile)
            host.minHeight = 44
            cell.configure(host, aspect: 1.18)
            XCTAssertEqual(cell.contentView.layer.cornerRadius, 0)
            XCTAssertFalse(cell.contentView.layer.masksToBounds)
            cell.frame = CGRect(origin: .zero, size: fitted.size)
            cell.layoutIfNeeded()
            host.layoutIfNeeded()
            tile.layoutIfNeeded()
            XCTAssertGreaterThanOrEqual(tile.bounds.height + 1, tile.bounds.width / 1.18)
            XCTAssertEqual(tile.bounds.height, fitted.size.height, accuracy: 1)
            if category == .accessibilityExtraExtraExtraLarge {
                XCTAssertGreaterThanOrEqual(tile.bounds.height, tile.gridHeight(forWidth: tile.bounds.width) - 1)
            }
            cell.configure(UIView())
            XCTAssertEqual(cell.contentView.layer.cornerRadius, 12)
            XCTAssertTrue(cell.contentView.layer.masksToBounds)
        }
    }

    func testUIKitReaderForwardsKeyedAppState() {
        let bindings = UKServerUIBindings(sources: [.appState(id: "visits", topic: .pageVisits)], context: UKContext(store: EntityStore()))
        bindings.appState.visits.record("page-a")
        let reader = UKServerUIReader(bindings: bindings, viewerSource: UKServerUIViewerSource(), runner: nil)
        XCTAssertNotEqual(reader.read(sourceId: "visits", path: ["lastVisitedAt"], key: "page-a"), .unavailable)
        XCTAssertEqual(reader.read(sourceId: "visits", path: ["lastVisitedAt"], key: "missing"), .unavailable)
    }
}
