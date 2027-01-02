import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedRepeatCollectionPerformanceTests: XCTestCase {
    func testFiveHundredRowsBuildOnlyVisibleSlots() {
        let host = UIViewController()
        let window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        let view = UKServerUIRepeatCollection(layout: .list)
        var builds = 0
        view.configure(.init(layout: .list)) { _ in builds += 1; let label = UILabel(); label.text = "Item"; return label }
        host.view.addSubview(view); view.frame = host.view.bounds
        let rows = (0..<500).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
        let sections = (0..<20).map { index in ServerUIRepeatEvaluation.Section(key: .number(Double(index)), title: "\(index)", index: index, count: 25, rows: Array(rows[(index * 25)..<((index + 1) * 25)])) }
        view.apply(.init(rows: rows, sections: sections)); view.layoutIfNeeded()
        XCTAssertGreaterThan(builds, 0)
        XCTAssertLessThan(builds, 40)
        XCTAssertEqual(view.templateBuilds, view.liveSlots)
        HostedPage.wait(0.1)
        var configured: [String] = []
        view.configured = { configured.append($0) }
        var changed = rows; changed[10] = .init(row: .object(["id": .string("10"), "changed": .bool(true)]), key: "s:10", index: 10, baseIndex: 10)
        view.apply(.init(rows: changed, sections: sections), changed: ["s:10"]); view.layoutIfNeeded()
        HostedPage.wait(0.1)
        XCTAssertEqual(configured, ["s:10"])
        let options = XCTMeasureOptions(); options.iterationCount = 3
        measure(metrics: [XCTClockMetric()], options: options) { view.apply(.init(rows: rows, sections: sections), changed: ["s:10"]); view.layoutIfNeeded() }
    }
    func testMixedPageSiblingsBuildOnceAndCarouselMountsThreePages() {
        let host = UIViewController(), window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryFixture.json")
        let story = try! JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: fixture))
        var root = try! ServerUIRendererFixture.json()
        root = try! ServerUIRendererFixture.changing(root, path: "/document", to: story)
        root = try! ServerUIRendererFixture.changing(root, path: "/assetManifestSha256", to: .string("4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945"))
        let caps = try! JSONDecoder().decode([String].self, from: Data(contentsOf: fixture.deletingLastPathComponent().appendingPathComponent("W08StoryCapabilities.json"))).filter { $0 != "sh.sheet@1" }
        root = try! ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(caps.map(JSONValue.string)))
        root = try! ServerUIRendererFixture.changing(root, path: "/document/navigation/initialPageId", to: .string("w08-mixed"))
        let collection = ServerUIRowCollection(); collection.maximumRecords = 500
        let renderer = try! UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root), context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(), collections: ["w08-flow": collection])
        let pageWindow = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { pageWindow.isHidden = true }
        let page = try! XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        let lead = page.nodes["w08-mixed-head"]?.view, trail = page.nodes["w08-mixed-tail"]?.view
        XCTAssertNotNil(lead); XCTAssertNotNil(trail)
        let rows = (0..<500).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
        try! collection.apply(records: rows.map(\.row), phase: .ready); HostedPage.wait(0.2)
        XCTAssertTrue(page.nodes["w08-mixed-head"]?.view === lead); XCTAssertTrue(page.nodes["w08-mixed-tail"]?.view === trail)
        let strip = UKServerUIRepeatCarousel(); var props = ServerUIRepeatCollection(layout: .horizontalCarousel)
        props.carousel = .init(sizing: .width(minItemWidth: 160, maxItemWidth: 240), snap: .page)
        strip.configure(props) { _ in UILabel() }
        strip.apply(rows); host.view.addSubview(strip); strip.frame = .init(x: 0, y: 0, width: 390, height: 100); strip.layoutIfNeeded()
        HostedPage.wait(0.1)
        XCTAssertGreaterThan(strip.visibleCount, 0)
        XCTAssertLessThanOrEqual(strip.mountedPages, 3)
    }
    func testRemovalAndUndoRestorePositionAndOffset() {
        let host = UIViewController(), window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        let list = UKServerUIRepeatCollection(layout: .list); list.configure(.init(layout: .list)) { _ in UILabel() }
        host.view.addSubview(list); list.frame = host.view.bounds
        let rows = (0..<100).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
        list.apply(.init(rows: rows)); list.layoutIfNeeded()
        list.controller.collectionView.setContentOffset(.init(x: 0, y: 300), animated: false)
        let offset = list.offset
        list.checkAction = { [weak list] key, _ in
            UKActionToastHost.shared.show("Checked", label: "Undo", duration: 5000, undo: { [weak list] in list?.restore(key) })
        }
        list.toggle("s:10"); HostedPage.wait(0.45)
        XCTAssertFalse(list.displayedKeys.contains("s:10"))
        let button = HostedPage.descendants(of: window).compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "server-ui.action-toast.undo" }
        XCTAssertNotNil(button); button?.sendActions(for: .touchUpInside); HostedPage.wait(0.9)
        XCTAssertEqual(list.displayedKeys[10], "s:10"); XCTAssertEqual(list.offset, offset)
    }
}
