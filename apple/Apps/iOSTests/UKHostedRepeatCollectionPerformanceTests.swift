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
        let list = UKServerUIRepeatCollection(layout: .list)
        let lead = UILabel(), trail = UILabel(); lead.text = "Lead"; trail.text = "Trail"
        list.setSiblings([("lead", lead, true), ("trail", trail, false)])
        var builds = 0
        list.configure(.init(layout: .list)) { _ in builds += 1; return UILabel() }
        host.view.addSubview(list); list.frame = host.view.bounds
        let rows = (0..<500).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
        list.apply(.init(rows: rows)); list.layoutIfNeeded()
        let first = builds; list.apply(.init(rows: rows)); list.layoutIfNeeded()
        XCTAssertEqual(first, builds)
        let strip = UKServerUIRepeatStrip(); strip.configure(.init(layout: .horizontalCarousel)) { _ in UILabel() }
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
        list.toggle("s:10"); list.restore("s:10")
        XCTAssertEqual(list.displayedKeys[10], "s:10"); XCTAssertEqual(list.offset, offset)
    }
}
