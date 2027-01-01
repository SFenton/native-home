import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

// MARK: - Authored domain measuring and keyed bindings

/// Network-free fixtures, runnable unchanged on the three iOS device families.
@MainActor
final class ServerUIDeviceProvidersHostedTests: XCTestCase {
    private func publication() throws -> ServerUICompositionPublication {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try .decode(Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIDeviceProvidersFixture.json")))
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    func testCanonicalDeviceAtomsMeasureAtPhoneFoldedAndWideWidthsAndKeepIdentityAcrossLiveUpdates() throws {
        for width: CGFloat in [355, 390, 768, 1024] {
            let store = EntityStore()
            store.replaceAll([
                .init(entityId: "sensor.demo_sprinkler", state: "auto"), .init(entityId: "sensor.demo_battery", state: "80"),
                .init(entityId: "valve.demo_zone", state: "closed", attributes: ["station": .number(1), "zone_name": "Demo"]),
                .init(entityId: "switch.demo_program", state: "on", attributes: [
                    "frequency": .object(["type": .string("days"), "days": .array([.number(1)])]),
                    "start_times": .array([.string("07:00")]), "budget": .number(100),
                    "run_times": .array([.object(["station": .number(1), "run_time": .number(20)])])
                ])
            ])
            let renderer = try UKServerUIRenderer(publication: publication(), context: UKContext(store: store, caller: HostedCaller()),
                                                 backdrop: ServerUIRendererFixture.backdrop())
            let window = HostedPage.show(renderer, size: HostedPage.inScene(CGSize(width: width, height: 900)))
            let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
            HostedPage.layoutTracked()
            let timeRows = try XCTUnwrap(page.nodes["times"]?.view as? UKServerUIDeviceAtom)
            let rain = try XCTUnwrap(page.nodes["rain"]?.view as? UKServerUIDeviceAtom)
            XCTAssertGreaterThan(timeRows.gridHeight(forWidth: width - 32), 0)
            XCTAssertGreaterThan(rain.gridHeight(forWidth: width - 32), 0)
            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            store.apply([.init(entityId: "switch.demo_rain", state: "on")])
            HostedPage.layoutTracked()
            XCTAssertTrue(page.nodes["times"]?.view === timeRows)
            XCTAssertGreaterThan(timeRows.gridHeight(forWidth: width - 32), 0)
            try renderer.validateUpdate(publication())
            window.isHidden = true
        }
    }

    func testSprinklerToggleNamesItsSwitchAndKeepsItsGlyphAtEveryFamilyWidth() throws {
        for width: CGFloat in [393, 466, 834] {
            let store = EntityStore()
            store.replaceAll([.init(entityId: "sensor.demo_sprinkler", state: "auto"), .init(entityId: "switch.demo_rain", state: "on")])
            let renderer = try UKServerUIRenderer(publication: publication(), context: UKContext(store: store, caller: HostedCaller()),
                                                 backdrop: ServerUIRendererFixture.backdrop())
            let window = HostedPage.show(renderer, size: HostedPage.inScene(CGSize(width: width, height: 900)))
            defer { window.isHidden = true }
            let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
            HostedPage.layoutTracked()
            let atom = try XCTUnwrap(page.nodes["rain"]?.view as? UKServerUIDeviceAtom)
            let row = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKSprinklerToggleContent }.first)
            XCTAssertEqual(row.rowContent.symbol, "cloud.heavyrain")
            let toggle = try XCTUnwrap(HostedPage.descendants(of: row).compactMap { $0 as? UISwitch }.first)
            XCTAssertEqual(toggle.accessibilityLabel, row.rowContent.title)
        }
    }
}
