import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedRepeatCollectionTests: XCTestCase {
    func testListReusesSlotsAndRendersSections() {
        let host = UIViewController()
        let window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        let view = UKServerUIRepeatCollection(layout: .list)
        var builds = 0
        view.configure(.init(layout: .list)) { _ in builds += 1; let label = UILabel(); label.text = "Item"; return label }
        host.view.addSubview(view); view.frame = host.view.bounds
        let rows = (0..<20).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
        view.apply(.init(rows: rows, sections: [.init(key: .string("A"), title: "A", index: 0, count: 20, rows: rows)]))
        view.layoutIfNeeded()
        XCTAssertGreaterThan(builds, 0)
        XCTAssertLessThan(builds, rows.count)
    }
    func testStripUsesReusableCells() {
        let strip = UKServerUIRepeatStrip()
        strip.configure(.init(layout: .horizontalCarousel)) { _ in UILabel() }
        strip.apply((0..<500).map { .init(row: .object([:]), key: "s:\($0)", index: $0, baseIndex: $0) })
        XCTAssertEqual(strip.collectionView(UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout()), numberOfItemsInSection: 0), 500)
    }
    func testSlotRebindPendingIsolationAndCheckUndoOffset() {
        let pool = UKServerUIRepeatSlotPool { _ in UILabel() }
        let first = pool.bind(nil, row: .init(row: .object(["id": .string("a")]), key: "s:a", index: 0, baseIndex: 0)) as! UKServerUICellHost
        let second = pool.bind(first, row: .init(row: .object(["id": .string("b")]), key: "s:b", index: 1, baseIndex: 1)) as! UKServerUICellHost
        XCTAssertTrue(first === second); XCTAssertEqual(second.scope.rowKey, "s:b"); XCTAssertEqual(second.scope.index, 1)
        XCTAssertNil(second.scope.section)
        let host = UIViewController(), window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        let list = UKServerUIRepeatCollection(layout: .list)
        list.configure(.init(layout: .list)) { _ in UILabel() }
        host.view.addSubview(list); list.frame = host.view.bounds
        let rows = (0..<40).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
        list.apply(.init(rows: rows)); list.layoutIfNeeded()
        list.controller.collectionView.setContentOffset(.init(x: 0, y: 200), animated: false)
        let offset = list.offset
        list.toggle("s:10"); list.restore("s:10")
        XCTAssertEqual(list.displayedKeys[10], "s:10"); XCTAssertEqual(list.offset, offset)
    }
    func testControlsKeepFocusAndSwipeExposesActions() {
        let controls = UKServerUIRepeatControls()
        var props = ServerUIRepeatCollection(layout: .list)
        props.search = .init(stateId: "search", placeholder: "Search")
        controls.configure(props, fields: [], values: [:])
        controls.search.becomeFirstResponder(); controls.search.text = "Item"
        controls.configure(props, fields: [], values: [:])
        XCTAssertEqual(controls.search.text, "Item")
        controls.showReset(true); controls.showReset(false)
        let list = UKServerUIRepeatCollection(layout: .list)
        list.swipe = { _, leading in UKSwipeAction.configuration([UKSwipeAction(leading ? "Leading" : "Trailing") { $0(true) }]) }
        XCTAssertNotNil(list.recordSwipe(for: "s:a", leading: true))
        XCTAssertNotNil(list.recordSwipe(for: "s:a", leading: false))
        XCTAssertNil(list.recordSwipe(for: "#1", leading: true))
    }
    func testCaptureNativeStills() throws {
        guard let directory = ProcessInfo.processInfo.environment["TANDEM_EVIDENCE_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_EVIDENCE_DIR"] else { return }
        let out = URL(fileURLWithPath: directory).appendingPathComponent("after/native")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (name, layout, grouped) in [("list-inset-sections", ServerUIRepeatCollection.Layout.list, true), ("list-cards", .list, false), ("grid", .grid, false), ("carousel-pages", .horizontalCarousel, false), ("search-active", .list, false), ("no-match", .list, false), ("mixed-page", .list, true), ("list-light-sheet", .list, true)] {
            let host = UIViewController()
            let window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
            var props = ServerUIRepeatCollection(layout: layout)
            if name == "list-cards" { props.listStyle = "cards" }
            if name == "list-light-sheet" { host.overrideUserInterfaceStyle = .light }
            if name == "list-inset-sections" || name == "mixed-page" { props.listStyle = "inset-grouped" }
            if name == "search-active" { props.search = .init(stateId: "search", placeholder: "Search", clearLabel: "Clear") }
            let build: (UKServerUICellScope) -> UIView = { scope in
                let label = UILabel(); label.text = "Item \(scope.index + 1)"; label.font = .preferredFont(forTextStyle: .body); return label
            }
            let rows = (0..<24).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
            if layout == .horizontalCarousel {
                let strip = UKServerUIRepeatStrip(); strip.configure(props, build: build); strip.apply(rows); host.view.addSubview(strip); strip.frame = host.view.bounds
            } else {
                let list = UKServerUIRepeatCollection(layout: layout); list.configure(props, build: build); list.controls.configure(props, fields: [], values: [:])
                if name == "search-active" { list.controls.search.text = "Item" }
                let groups = (0..<3).map { index in ServerUIRepeatEvaluation.Section(key: .number(Double(index)), title: "Group \(index + 1)", index: index, count: 8, rows: Array(rows[(index * 8)..<((index + 1) * 8)])) }
                list.apply(.init(rows: name == "no-match" ? [] : rows, sections: grouped ? groups : []), word: name == "no-match" ? "No match" : nil)
                host.view.addSubview(list); list.frame = host.view.bounds
            }
            host.view.layoutIfNeeded(); HostedPage.wait(0.2)
            let format = UIGraphicsImageRendererFormat(); format.scale = 3
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("\(name).png"))
            window.isHidden = true
        }
        for (name, layout) in [("list-inset-sections", ServerUIRepeatCollection.Layout.list), ("list-cards", .list), ("grid", .grid), ("carousel-pages", .horizontalCarousel), ("search-active", .list), ("no-match", .list), ("mixed-page", .list), ("list-light-sheet", .list)] {
            let host = UIViewController(), window = HostedPage.show(host, size: CGSize(width: 1024, height: 768))
            var props = ServerUIRepeatCollection(layout: layout)
            if name == "list-cards" { props.listStyle = "cards" }
            if name == "list-light-sheet" { host.overrideUserInterfaceStyle = .light }
            if name == "search-active" { props.search = .init(stateId: "search", placeholder: "Search") }
            let rows = (0..<24).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
            let build: (UKServerUICellScope) -> UIView = { scope in let label = UILabel(); label.text = "Item \(scope.index + 1)"; return label }
            if layout == .horizontalCarousel {
                let strip = UKServerUIRepeatStrip(); strip.configure(props, build: build); strip.apply(rows); host.view.addSubview(strip); strip.frame = host.view.bounds
            } else {
                let list = UKServerUIRepeatCollection(layout: layout); list.configure(props, build: build); list.controls.configure(props, fields: [], values: [:]); list.apply(.init(rows: name == "no-match" ? [] : rows), word: name == "no-match" ? "No match" : nil); host.view.addSubview(list); list.frame = host.view.bounds
            }
            host.view.layoutIfNeeded(); HostedPage.wait(0.2)
            let format = UIGraphicsImageRendererFormat(); format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("\(name)-ipad.png"))
            window.isHidden = true
        }
    }
    func testCaptureInteractionKeyframes() throws {
        guard let directory = ProcessInfo.processInfo.environment["TANDEM_EVIDENCE_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_EVIDENCE_DIR"] else { return }
        let out = URL(fileURLWithPath: directory).appendingPathComponent("after/native")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for name in ["search-filter-sort", "check-undo", "swipe-both", "refresh-load-more", "carousel"] {
            let folder = out.appendingPathComponent(name); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let host = UIViewController(), window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
            var props = ServerUIRepeatCollection(layout: name == "carousel" ? .horizontalCarousel : .list)
            props.search = .init(stateId: "search", placeholder: "Search")
            let list = UKServerUIRepeatCollection(layout: .list)
            let strip = UKServerUIRepeatStrip()
            let build: (UKServerUICellScope) -> UIView = { scope in
                let label = UILabel(); label.text = "Item \(scope.index + 1)"; label.font = .preferredFont(forTextStyle: .body); return label
            }
            let rows = (0..<35).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
            list.configure(props, build: build); list.controls.configure(props, fields: [], values: [:]); strip.configure(props, build: build); strip.apply(rows)
            if name == "carousel" { host.view.addSubview(strip); strip.frame = host.view.bounds } else { host.view.addSubview(list); list.frame = host.view.bounds; list.apply(.init(rows: rows)) }
            func shot(_ index: Int) throws {
                host.view.layoutIfNeeded(); HostedPage.wait(0.15)
                let format = UIGraphicsImageRendererFormat(); format.scale = 2
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent(String(format: "%02d.png", index)))
            }
            for index in 0..<6 {
                if name == "search-filter-sort" {
                    list.controls.search.text = index == 0 ? "" : String("Item".prefix(index))
                    list.controls.search.sendActions(for: .editingChanged)
                    if index == 4 { list.controls.search.text = ""; list.controls.search.sendActions(for: .editingChanged) }
                } else if name == "check-undo" {
                    let control = UKCheckControl(); control.checked = index >= 1 && index < 4
                    if index == 1 { list.apply(.init(rows: Array(rows.dropFirst())), cause: .person) }
                    if index == 4 { list.apply(.init(rows: rows), cause: .person) }
                    control.frame = .init(x: 20, y: 90, width: 44, height: 44); host.view.addSubview(control)
                } else if name == "swipe-both" {
                    if index == 1 || index == 3 { list.recordSwipe(for: "s:0", leading: index == 1) }
                } else if name == "refresh-load-more" {
                    list.controller.collectionView.setContentOffset(.init(x: 0, y: CGFloat(index) * 100), animated: false)
                } else {
                    strip.scroll(to: index)
                }
                try shot(index)
            }
            window.isHidden = true
        }
    }
    func testGenuineVideo() throws {
        guard let directory = ProcessInfo.processInfo.environment["TANDEM_EVIDENCE_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_EVIDENCE_DIR"],
              ProcessInfo.processInfo.environment["TANDEM_VIDEO"] == "1" || ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_VIDEO"] == "1" else { return }
        let out = URL(fileURLWithPath: directory).appendingPathComponent("after/native")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let start = Date()
        var markers: [String: Double] = [:]
        for name in ["search-filter-sort", "check-undo", "swipe-both", "refresh-load-more", "carousel"] {
            markers[name] = Date().timeIntervalSince(start)
            let host = UIViewController(), window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
            var props = ServerUIRepeatCollection(layout: name == "carousel" ? .horizontalCarousel : .list)
            props.search = .init(stateId: "search", placeholder: "Search")
            props.host = .page
            props.pullToRefresh = true
            let list = UKServerUIRepeatCollection(layout: .list), strip = UKServerUIRepeatStrip()
            let build: (UKServerUICellScope) -> UIView = { scope in
                let label = UILabel(); label.text = "Item \(scope.index + 1)"; label.font = .preferredFont(forTextStyle: .body); return label
            }
            let rows = (0..<35).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
            list.configure(props, build: build); list.controls.configure(props, fields: [], values: [:]); strip.configure(props, build: build); strip.apply(rows)
            if name == "carousel" { host.view.addSubview(strip); strip.frame = host.view.bounds } else { host.view.addSubview(list); list.frame = host.view.bounds; list.apply(.init(rows: rows)) }
            host.view.layoutIfNeeded()
            let folder = out.appendingPathComponent(name); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<6 {
                if name == "search-filter-sort" {
                    list.controls.search.becomeFirstResponder()
                    list.controls.search.text = ["", "I", "It", "Item", "", ""][index]
                    list.controls.search.sendActions(for: .editingChanged)
                } else if name == "check-undo" {
                    if index == 1 { list.toggle("s:0") }
                    if index == 3 { list.restore("s:0") }
                } else if name == "swipe-both" {
                    if index == 1 || index == 3 {
                        let action = UKSwipeAction(index == 1 ? "Leading" : "Trailing") { done in done(true) }
                        list.swipe = { _, _ in UKSwipeAction.configuration([action]) }
                        _ = list.recordSwipe(for: "s:0", leading: index == 1)
                    }
                } else if name == "refresh-load-more" {
                    if index == 1 { list.refreshAction = {}; list.controller.collectionView.refreshControl?.sendActions(for: .valueChanged) }
                    if index == 3 { list.controller.collectionView.setContentOffset(.init(x: 0, y: 500), animated: true) }
                    if index == 4 { list.paging(available: true, loading: false, failed: false); list.apply(.init(rows: rows + [ServerUIRepeatEvaluation.Row(row: .object(["id": .string("35")]), key: "s:35", index: 35, baseIndex: 35)])) }
                } else if index > 0 { strip.scroll(to: index) }
                host.view.layoutIfNeeded(); HostedPage.wait(0.9)
                let format = UIGraphicsImageRendererFormat(); format.scale = 2
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent(String(format: "%02d.png", index)))
            }
            window.isHidden = true
        }
        let data = try JSONEncoder().encode(markers)
        try data.write(to: out.appendingPathComponent("video-markers.json"))
    }
}
