@testable import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedRepeatCollectionTests: XCTestCase {
    func testListReusesSlotsAndRendersSections() {
        let host = UIViewController()
        let window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        host.view.backgroundColor = .systemBackground
        host.overrideUserInterfaceStyle = .dark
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
        let strip = UKServerUIRepeatCarousel()
        var props = ServerUIRepeatCollection(layout: .horizontalCarousel)
        props.carousel = .init(sizing: .width(minItemWidth: 160, maxItemWidth: 240), snap: .page)
        strip.configure(props) { _ in UILabel() }
        strip.apply((0..<500).map { .init(row: .object([:]), key: "s:\($0)", index: $0, baseIndex: $0) })
        strip.frame = .init(x: 0, y: 0, width: 390, height: 100); strip.layoutIfNeeded()
        XCTAssertGreaterThan(strip.visibleCount, 0)
    }
    func testStripDoesNotShareAHostWithAMountedCell() {
        let pool = UKServerUIRepeatSlotPool { _ in UILabel() }
        let row = ServerUIRepeatEvaluation.Row(row: .object(["id": .string("a")]), key: "s:a", index: 0, baseIndex: 0)
        let mounted = pool.bind(nil, row: row)
        let parent = UIView(); parent.addSubview(mounted)
        let second = pool.bind(nil, row: row)
        XCTAssertFalse(mounted === second)
    }
    func testRendererCarouselRebindsVisibleRowText() throws {
        let (renderer, _) = try story(page: "w08-carousel", caller: HostedCaller())
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        let strip = try XCTUnwrap((page.nodes["w08-strip"]?.view as? UKRepeatView)?.strip)
        strip.scroll(to: 2); HostedPage.wait(0.8)
        let cells = strip.scroller.subviews.compactMap { $0 as? UKServerUICellHost }
        XCTAssertGreaterThan(cells.count, 0)
        for cell in cells {
            guard let title = cell.scope.record?["title"]?.string else { continue }
            XCTAssertTrue(HostedPage.labels(in: cell).contains(title), "visible \(title), drew \(HostedPage.labels(in: cell))")
        }
    }
    func testLateCarouselStackCellMountsItsChildren() throws {
        var document = try storyDocument()
        let child = try XCTUnwrap(document["pages"]?.array?[2]["components"]?.array?.first?["children"]?.array?.first)
        let nested = try ServerUIRendererFixture.changing(child, path: "/id", to: .string("w08-stack-row"))
        let stack = JSONValue.object(["id": .string("w08-strip-cell"), "title": .string("Cell"), "type": .string("stack"),
            "layout": .object(["span": .number(1)]), "props": .object(["axis": .string("vertical"), "spacing": .object(["type": .string("token"), "name": .string("s")])]),
            "children": .array([nested])])
        document = try ServerUIRendererFixture.changing(document, path: "/pages/2/components/0/children/0", to: stack)
        let (renderer, collection) = try story(page: "w08-carousel", document: document, caller: HostedCaller(), initial: nil)
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        let strip = try XCTUnwrap((page.nodes["w08-strip"]?.view as? UKRepeatView)?.strip)
        try collection.apply(records: rows(0..<6), phase: .ready)
        HostedPage.wait(0.3)
        XCTAssertTrue(HostedPage.labels(in: strip).contains("Item 1"))
        XCTAssertTrue(HostedPage.descendants(of: strip).contains { $0 is UKServerUIRow })
    }
    func testStripGeometryMatchesStudioColumns() {
        let strip = UKServerUIRepeatCarousel()
        var props = ServerUIRepeatCollection(layout: .horizontalCarousel)
        props.carousel = .init(sizing: .width(minItemWidth: 300, maxItemWidth: 600), snap: .page)
        strip.configure(props) { _ in UILabel() }
        for (width, expected) in [(390.0, 1), (608.0, 2), (768.0, 2), (1024.0, 3)] {
            strip.frame = .init(x: 0, y: 0, width: width, height: 164); strip.layoutIfNeeded()
            XCTAssertEqual(strip.columns, expected)
            XCTAssertGreaterThanOrEqual(strip.itemWidth, 300)
        }
        props.carousel = .init(sizing: .width(minItemWidth: 160, maxItemWidth: 600), snap: .page); strip.configure(props) { _ in UILabel() }
        for (width, expected) in [(390.0, 2), (768.0, 4), (1024.0, 6)] {
            strip.frame = .init(x: 0, y: 0, width: width, height: 164); strip.layoutIfNeeded()
            XCTAssertEqual(strip.columns, expected)
        }
    }
    func testRendererNoMatchSurvivesInitialAndLaterPaging() throws {
        let (renderer, collection) = try story(page: "w08-home", search: "zzzz", caller: HostedCaller())
        collection.setPaging(failed: false, loading: false, action: {})
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        let list = try XCTUnwrap((page.nodes["w08-list"]?.view as? UKRepeatView)?.collection)
        XCTAssertEqual(list.stateText, "No matches")
        list.paging(available: true, loading: true, failed: false)
        XCTAssertEqual(list.stateText, "No matches")
        collection.setPaging(failed: false, loading: true, action: {})
        HostedPage.wait(0.2)
        XCTAssertEqual(list.stateText, "No matches")
        XCTAssertTrue(HostedPage.labels(in: list).contains("No matches"))
        let reset = HostedPage.descendants(of: list).compactMap { $0 as? UIButton }.first { $0.title(for: .normal) == "Reset" }
        XCTAssertNotNil(reset); XCTAssertFalse(reset?.isHidden ?? true)
    }
    func testRendererLiveSearchUpdatesSectionHeader() throws {
        let (renderer, _) = try story(page: "w08-home", search: "", caller: HostedCaller())
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        let list = try XCTUnwrap((page.nodes["w08-list"]?.view as? UKRepeatView)?.collection)
        XCTAssertTrue(HostedPage.labels(in: list).contains("Alpha (10)"))
        try renderer.localState.set(.string("Item 1"), for: "w08-search")
        HostedPage.wait(0.3)
        XCTAssertTrue(HostedPage.labels(in: list).contains("Alpha (5)"))
        XCTAssertFalse(HostedPage.labels(in: list).contains("Alpha (10)"))
        XCTAssertEqual(list.displayedKeys.count, 11)
        list.controls.clearSearch()
        HostedPage.wait(0.3)
        XCTAssertTrue(HostedPage.labels(in: list).contains("Alpha (10)"))
    }
    func testRendererRepeatRetainsItsPullToRefreshControl() throws {
        let (renderer, _) = try story(page: "w08-home", caller: HostedCaller())
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        XCTAssertNotNil(page.pageScroll?.refreshControl)
        XCTAssertTrue(page.pageScroll?.alwaysBounceVertical == true)
    }
    func testRendererInlineRepeatsRefreshFromThePageScroll() throws {
        var document = try storyDocument()
        let components = try XCTUnwrap(document["pages"]?.array?[5]["components"]?.array)
        let base = try XCTUnwrap(components[1])
        let first = try ServerUIRendererFixture.changing(base, path: "/id", to: .string("w08-inline-first"))
        let firstProps = try ServerUIRendererFixture.changing(first, path: "/props/pullToRefresh", to: .bool(true))
        var second = try ServerUIRendererFixture.changing(base, path: "/id", to: .string("w08-inline-second"))
        second = try ServerUIRendererFixture.changing(second, path: "/children/0/id", to: .string("w08-inline-second-cell"))
        second = try ServerUIRendererFixture.changing(second, path: "/props/pullToRefresh", to: .bool(true))
        second = try ServerUIRendererFixture.changing(second, path: "/props/providerId", to: .string("w08-other"))
        document = try ServerUIRendererFixture.changing(document, path: "/pages/5/components", to: .array([components[0], firstProps, second, components[2]]))
        let source = try XCTUnwrap(document["dataSources"]?.array?.first)
        var other = try ServerUIRendererFixture.changing(source, path: "/id", to: .string("w08-other"))
        other = try ServerUIRendererFixture.changing(other, path: "/inputs/request/service", to: .string("other"))
        document = try ServerUIRendererFixture.changing(document, path: "/dataSources", to: .array([source, other]))
        let secondCollection = ServerUIRowCollection()
        let (renderer, firstCollection) = try story(page: "w08-mixed", document: document, caller: HostedCaller(), initial: nil, sources: ["w08-other": secondCollection])
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        let firstView = try XCTUnwrap((page.nodes["w08-inline-first"]?.view as? UKRepeatView)?.collection)
        let secondView = try XCTUnwrap((page.nodes["w08-inline-second"]?.view as? UKRepeatView)?.collection)
        XCTAssertTrue(firstView.controller.embedded); XCTAssertTrue(secondView.controller.embedded)
        XCTAssertFalse(firstView.controller.collectionView.isScrollEnabled); XCTAssertFalse(secondView.controller.collectionView.isScrollEnabled)
        var calls: [String: Int] = [:]
        func session(_ source: JSONValue, _ collection: ServerUIRowCollection) throws -> ServerUIFlowSession {
            let flow = try XCTUnwrap(source["inputs"].flatMap { ServerUIFlowDecoder.decode($0, at: "").flow })
            let host = ServerUIFlowHost(call: { _, service, _, _, _ in
                calls[service, default: 0] += 1
                try? await Task.sleep(for: .milliseconds(180))
                return .object(["records": .array([])])
            }, serviceResponse: { _, _ in "reads" })
            return .init(flow: flow, collection: collection, host: host)
        }
        let firstFlow = try session(source, firstCollection), secondFlow = try session(other, secondCollection)
        firstFlow.start(); secondFlow.start()
        XCTAssertTrue(HostedPage.until { calls["records"] == 1 && calls["other"] == 1 && firstFlow.publications == 1 && secondFlow.publications == 1 })
        let scroll = try XCTUnwrap(page.pageScroll)
        XCTAssertTrue(scroll === page.body)
        let refresh = try XCTUnwrap(scroll.refreshControl)
        refresh.beginRefreshing(); refresh.sendActions(for: .valueChanged)
        XCTAssertTrue(HostedPage.until { calls["records"] == 2 && calls["other"] == 2 })
        XCTAssertTrue(refresh.isRefreshing)
        XCTAssertTrue(HostedPage.until { !refresh.isRefreshing })
        XCTAssertEqual(calls, ["records": 2, "other": 2])
        firstFlow.stop(); secondFlow.stop()
    }
    func testRendererLoadingPlaceholderWithoutWordSurvivesPaging() throws {
        var patch = try storyDocument()
        let text = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"id":"w08-loading","title":"Loading placeholder","type":"text","layout":{"span":1},"props":{"value":{"type":"literal","value":"Loading placeholder"},"style":"body","unavailableText":"Unavailable"}}
        """.utf8))
        // The fixture's repeat has one row; replace the dedicated loading template without changing that row.
        let row = try XCTUnwrap(patch["pages"]?.array?.first?["components"]?.array?.first?["children"]?.array?.first)
        patch = try ServerUIRendererFixture.changing(patch, path: "/pages/0/components/0/children", to: .array([row, text]))
        patch = try ServerUIRendererFixture.changing(patch, path: "/pages/0/components/0/props/placeholder", to: .object(["count": .number(1)]))
        let (renderer, collection) = try story(page: "w08-home", document: patch, caller: HostedCaller(), initial: nil)
        collection.setPaging(failed: false, loading: true, action: {})
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        let list = try XCTUnwrap((page.nodes["w08-list"]?.view as? UKRepeatView)?.collection)
        XCTAssertNil(list.stateText)
        XCTAssertTrue(HostedPage.labels(in: list).contains("Loading placeholder"))
        list.paging(available: true, loading: false, failed: false)
        HostedPage.wait(0.2)
        XCTAssertTrue(HostedPage.labels(in: list).contains("Loading placeholder"))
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
    func testCollectionStatesRenderEmptyNoMatchLoadingAndError() {
        var props = ServerUIRepeatCollection(layout: .list); props.noMatchText = "No matches"
        let list = UKServerUIRepeatCollection(layout: .list)
        list.configure(props) { _ in UILabel() }
        list.setState(words: .init(loading: "Loading", empty: "Empty", unavailable: "Unavailable", error: "Error", stale: "Stale"), truncated: nil, limit: 100)
        list.apply(.init(), word: list.stateWord(phase: .ready, noMatch: false)); XCTAssertEqual(list.stateText, "Empty")
        list.apply(.init(noMatch: true), word: list.stateWord(phase: .ready, noMatch: true)); XCTAssertEqual(list.stateText, "No matches")
        list.apply(.init(), word: list.stateWord(phase: .loading, noMatch: false)); XCTAssertEqual(list.stateText, "Loading")
        list.apply(.init(), word: list.stateWord(phase: .failed, noMatch: false)); XCTAssertEqual(list.stateText, "Error")
    }
    func testVoiceOverSwipeOnlyExecutesSelectedAction() {
        let host = UIViewController(), window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        var props = ServerUIRepeatCollection(layout: .list)
        let action = ServerUIRepeatCollection.Swipe(id: "mark", label: "Mark", symbol: .init(name: "circle", rendering: .canonical, unavailable: .fallback), tone: "positive", action: .back)
        props.leading = .init(fullSwipe: true, actions: [action])
        let list = UKServerUIRepeatCollection(layout: .list)
        list.configure(props) { _ in UILabel() }
        list.actions = { _, _ in [action] }
        var calls: [String] = []
        list.runSwipe = { key, leading, id in calls.append("\(key):\(leading):\(id)") }
        host.view.addSubview(list); list.frame = host.view.bounds
        list.apply(.init(rows: [.init(row: .object(["id": .string("a")]), key: "s:a", index: 0, baseIndex: 0)])); list.layoutIfNeeded()
        let custom = list.rowHost("s:a")?.accessibilityCustomActions?.first
        XCTAssertNotNil(custom)
        XCTAssertTrue(custom.flatMap { action in action.actionHandler?(action) } == true)
        XCTAssertEqual(calls, ["s:a:true:mark"])
        XCTAssertTrue(list.recordSwipe(for: "s:a", leading: true)?.performsFirstActionWithFullSwipe == true)
    }
    func testRendererVoiceOverSwipeDispatchesOnlyVisibleAction() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryFixture.json")
        let story = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: fixture))
        var root = try ServerUIRendererFixture.json()
        root = try ServerUIRendererFixture.changing(root, path: "/document", to: story)
        root = try ServerUIRendererFixture.changing(root, path: "/assetManifestSha256", to: .string("4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945"))
        let caps = try JSONDecoder().decode([String].self, from: Data(contentsOf: fixture.deletingLastPathComponent().appendingPathComponent("W08StoryCapabilities.json"))).filter { !["sh.sheet@1","sh.actions.navigation@1"].contains($0) }
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(caps.map(JSONValue.string)))
        root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/initialPageId", to: .string("w08-actions"))
        let actions = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"leading":{"actions":[{"id":"yes","label":"Yes","symbol":{"type":"sf-symbol","name":"circle","rendering":"canonical","unavailable":"fallback"},"tone":"positive","when":{"type":"compare","op":"eq","left":{"type":"literal","value":1},"right":{"type":"literal","value":1}},"action":{"type":"call-service","domain":"demo","service":"run","data":{"type":"object","fields":{"id":{"type":"item","path":["id"]}}}}},{"id":"no","label":"No","symbol":{"type":"sf-symbol","name":"circle","rendering":"canonical","unavailable":"fallback"},"tone":"neutral","when":{"type":"compare","op":"eq","left":{"type":"literal","value":1},"right":{"type":"literal","value":2}},"action":{"type":"call-service","domain":"demo","service":"run"}}]}}
        """.utf8))
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/4/components/0/props/swipeActions", to: actions)
        let collection = ServerUIRowCollection(); collection.maximumRecords = 500
        try collection.apply(records: [.object(["id": .string("row-0"), "title": .string("Item 1"), "group": .string("Alpha")])], phase: .ready)
        let caller = HostedCaller()
        let renderer = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root), context: UKContext(store: EntityStore(), caller: caller), backdrop: ServerUIRendererFixture.backdrop(), collections: ["w08-flow": collection])
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        HostedPage.wait(0.2)
        let list = try XCTUnwrap((page.nodes["w08-actions-list"]?.view as? UKRepeatView)?.collection)
        let host = try XCTUnwrap(list.rowHost("s:row-0"))
        XCTAssertEqual(host.accessibilityCustomActions?.map(\.name), ["Yes"])
        let custom = try XCTUnwrap(host.accessibilityCustomActions?.first)
        XCTAssertTrue(custom.actionHandler?(custom) == true); HostedPage.wait(0.2)
        XCTAssertEqual(caller.calls, ["demo.run"])
        XCTAssertEqual(caller.data.first?["id"] as? String, "row-0")
    }
    func testCaptureNativeStills() throws {
        guard ProcessInfo.processInfo.environment["TANDEM_LEGACY_STILLS"] == "1" else { return }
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
                let label = UILabel(); label.text = "Item \(scope.index + 1)"; label.textColor = .label; label.font = .preferredFont(forTextStyle: .body); return label
            }
            let rows = (0..<24).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
            if layout == .horizontalCarousel {
                let strip = UKServerUIRepeatCarousel(); strip.configure(props, build: build); strip.apply(rows); host.view.addSubview(strip); strip.frame = .init(x: 16, y: 100, width: host.view.bounds.width - 32, height: 180)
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
            host.view.backgroundColor = .systemBackground
            host.overrideUserInterfaceStyle = name == "list-light-sheet" ? .light : .dark
            var props = ServerUIRepeatCollection(layout: layout)
            if name == "list-cards" { props.listStyle = "cards" }
            if name == "list-light-sheet" { host.overrideUserInterfaceStyle = .light }
            if name == "search-active" { props.search = .init(stateId: "search", placeholder: "Search") }
            let rows = (0..<24).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
            let build: (UKServerUICellScope) -> UIView = { scope in let label = UILabel(); label.text = "Item \(scope.index + 1)"; label.textColor = .label; return label }
            if layout == .horizontalCarousel {
                let strip = UKServerUIRepeatCarousel(); strip.configure(props, build: build); strip.apply(rows); host.view.addSubview(strip); strip.frame = .init(x: 16, y: 100, width: host.view.bounds.width - 32, height: 180)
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
    private func storyDocument() throws -> JSONValue {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryFixture.json")
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: fixture))
    }

    private func story(page: String, document: JSONValue? = nil, search: String? = nil, caller: HostedCaller, initial: [JSONValue]? = [], sources: [String: ServerUIRowCollection] = [:]) throws -> (UKServerUIRenderer, ServerUIRowCollection) {
        var root = try ServerUIRendererFixture.json()
        root = try ServerUIRendererFixture.changing(root, path: "/document", to: document ?? storyDocument())
        root = try ServerUIRendererFixture.changing(root, path: "/assetManifestSha256", to: .string("4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945"))
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryCapabilities.json")
        var caps = try JSONDecoder().decode([String].self, from: Data(contentsOf: fixture))
        caps.removeAll { $0 == "sh.sheet@1" }
        if let document, String(decoding: try JSONEncoder().encode(document), as: UTF8.self).contains("\"type\":\"stack\"") { caps += ["sh.stack@1", "sh.text-style@1"] }
        if document?["pages"]?.array?.last?["id"]?.string == "w08-mixed",
           document?["pages"]?.array?[4]["components"]?.array?.first?["props"]?["swipeActions"]?["leading"]?["actions"]?.array?.first?["id"]?.string == "yes" {
            caps.removeAll { $0 == "sh.actions.navigation@1" }
        }
        if page == "w08-home", search != nil {
            var predicate = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"type":"compare","op":"eq","left":{"type":"text","op":"contains","of":{"type":"text","op":"lower","of":{"type":"item","path":["title"]}},"search":{"type":"text","op":"lower","of":{"type":"read","from":{"type":"local-state","stateId":"w08-search"},"as":"string","missing":"unavailable"}}},"right":{"type":"literal","value":true}}
            """.utf8))
            if document?["pages"]?.array?.first?["components"]?.array?.first?["props"]?["filters"] != nil {
                let filter = try JSONDecoder().decode(JSONValue.self, from: Data("""
                {"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"local-state","stateId":"w08-filter"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":false}},{"type":"compare","op":"eq","left":{"type":"item","path":["group"]},"right":{"type":"literal","value":"Alpha"}}]}
                """.utf8))
                predicate = .object(["type": .string("all"), "of": .array([predicate, filter])])
            }
            root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components/0/props/where", to: predicate)
            root = try ServerUIRendererFixture.changing(root, path: "/document/localState/0/initial", to: .string(search ?? ""))
        }
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(caps.sorted().map(JSONValue.string)))
        root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/initialPageId", to: .string(page))
        let collection = ServerUIRowCollection(); collection.maximumRecords = 500
        if let initial { try collection.apply(records: initial.isEmpty ? rows(0..<30) : initial, phase: .ready) }
        let renderer = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root), context: UKContext(store: EntityStore(), caller: caller), backdrop: ServerUIRendererFixture.backdrop(), collections: sources.merging(["w08-flow": collection]) { current, _ in current })
        return (renderer, collection)
    }

    private func rows(_ range: Range<Int>) -> [JSONValue] {
        range.map { index in .object(["id": .string("row-\(index)"), "title": .string("Item \(index + 1)"), "group": .string(["Alpha", "Beta", "Gamma"][index % 3])]) }
    }

    private func capture(_ window: UIWindow, _ folder: URL, _ index: Int) throws {
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent(String(format: "%02d.png", index)))
    }

    func testGenuineVideo() throws {
        guard let directory = ProcessInfo.processInfo.environment["TANDEM_EVIDENCE_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_EVIDENCE_DIR"],
              ProcessInfo.processInfo.environment["TANDEM_VIDEO"] == "1" || ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_VIDEO"] == "1" else { return }
        let out = URL(fileURLWithPath: directory).appendingPathComponent("after/native")
        let start = Date(); var markers: [String: Double] = ["video-start": start.timeIntervalSince1970]
        for name in ["search-filter-sort", "check-undo", "swipe-both", "refresh-load-more", "carousel"] {
            markers[name] = Date().timeIntervalSince(start)
            let folder = out.appendingPathComponent(name); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let caller = HostedCaller(); let pageID = name == "carousel" ? "w08-carousel" : name == "check-undo" || name == "swipe-both" ? "w08-actions" : "w08-home"
            var document = try storyDocument()
            if name == "swipe-both" {
                let actions = try JSONDecoder().decode(JSONValue.self, from: Data("""
                {"leading":{"actions":[{"id":"yes","label":"Yes","symbol":{"type":"sf-symbol","name":"circle","rendering":"canonical","unavailable":"fallback"},"tone":"positive","action":{"type":"sequence","steps":[{"type":"call-service","domain":"demo","service":"run","data":{"type":"object","fields":{"id":{"type":"item","path":["id"]}}}}],"undo":{"message":{"type":"literal","value":"Leading action"},"durationMs":30000,"action":{"steps":[{"type":"call-service","domain":"demo","service":"restore"}]}}}}]},"trailing":{"actions":[{"id":"remove","label":"Remove","symbol":{"type":"sf-symbol","name":"trash","rendering":"canonical","unavailable":"fallback"},"tone":"destructive","action":{"type":"sequence","steps":[{"type":"call-service","domain":"demo","service":"remove","data":{"type":"object","fields":{"id":{"type":"item","path":["id"]}}}}],"undo":{"message":{"type":"literal","value":"Trailing action"},"durationMs":30000,"action":{"steps":[{"type":"call-service","domain":"demo","service":"restore"}]}}}}]}}
                """.utf8))
                document = try ServerUIRendererFixture.changing(document, path: "/pages/4/components/0/props/swipeActions", to: actions)
            }
            if name == "refresh-load-more" {
                document = try ServerUIRendererFixture.changing(document, path: "/pages/0/components/0/props/loadMore/trigger", to: .string("button"))
            }
            let (renderer, collection) = try story(page: pageID, document: document, search: name == "search-filter-sort" ? "" : nil, caller: caller, initial: rows(0..<30))
            var session: ServerUIFlowSession?
            var cursors: [String] = []
            if name == "refresh-load-more" {
                let flow = try XCTUnwrap(document["dataSources"]?.array?.first?["inputs"].flatMap { ServerUIFlowDecoder.decode($0, at: "").flow })
                let host = ServerUIFlowHost(call: { _, _, _, data, _ in
                    if let cursor = data["cursor"]?.string { cursors.append(cursor) }
                    try? await Task.sleep(for: .milliseconds(450))
                    let next = data["cursor"]?.string == "next"
                    return .object(["records": .array(self.rows(next ? 30..<60 : 0..<30)), "next": next ? .null : .string("next")])
                }, serviceResponse: { _, _ in "reads" })
                session = .init(flow: flow, collection: collection, host: host)
                session?.start()
            }
            let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 844)); window.overrideUserInterfaceStyle = .dark
            defer { window.isHidden = true }
            defer { session?.stop() }
            let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
            let id = name == "carousel" ? "w08-strip" : name == "check-undo" || name == "swipe-both" ? "w08-actions-list" : "w08-list"
            let view = try XCTUnwrap(page.nodes[id]?.view as? UKRepeatView)
            let list = view.collection
            for index in 0..<6 {
                if name == "search-filter-sort", let list {
                    let search = list.controls.search
                    if index == 0 { search.becomeFirstResponder() }
                    if index == 1 { search.text = "Item 1"; search.sendActions(for: .editingChanged) }
                    if index == 2 { list.controls.button("w08-filter")?.sendActions(for: .touchUpInside) }
                    if index == 3 { let menu = list.controls.button("w08-sort")?.menu; let action = menu?.children.compactMap { $0 as? UIAction }.first { $0.title == "Title" }; XCTAssertNotNil(action); action?.performWithSender(nil, target: nil) }
                    if index == 4 { list.controls.clearSearch() }
                } else if name == "check-undo", let list {
                    if index == 1 { list.toggle("s:row-0") }
                    if index == 2 { XCTAssertFalse(list.displayedKeys.contains("s:row-0")) }
                    if index == 3 { let button = HostedPage.descendants(of: window).compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "server-ui.action-toast.undo" }; XCTAssertNotNil(button); button?.sendActions(for: .touchUpInside) }
                    if index == 4 { XCTAssertTrue(list.displayedKeys.contains("s:row-0")) }
                } else if name == "swipe-both", let list {
                    if index == 1 || index == 3 {
                        let host = try XCTUnwrap(list.rowHost("s:row-0"))
                        let action = try XCTUnwrap(host.accessibilityCustomActions?.first { $0.name == (index == 1 ? "Yes" : "Remove") })
                        XCTAssertTrue(action.actionHandler?(action) == true)
                    }
                    if index == 2 { XCTAssertTrue(caller.calls.contains("demo.run")) }
                    if index == 4 { XCTAssertTrue(caller.calls.contains("demo.remove")); XCTAssertEqual(caller.data.last?["id"] as? String, "row-0") }
                } else if name == "refresh-load-more", let list {
                    if index == 1 { list.controller.collectionView.refreshControl?.sendActions(for: .valueChanged) }
                    if index == 2 {
                        let scroll = list.controller.collectionView
                        scroll.setContentOffset(.init(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: true)
                    }
                    if index == 3 { let button = HostedPage.descendants(of: list).compactMap { $0 as? UIButton }.first { $0.title(for: .normal) == "Load More" }; XCTAssertNotNil(button); button?.sendActions(for: .touchUpInside) }
                    if index == 5 { XCTAssertEqual(cursors, ["next"]); XCTAssertEqual(list.displayedKeys.count, 60) }
                } else if name == "carousel", let strip = view.strip {
                    if index == 1 || index == 3 { strip.scroll(to: index == 1 ? 1 : 2) }
                    if index == 2 || index == 4 { XCTAssertEqual(strip.page, index == 2 ? 1 : 2) }
                }
                HostedPage.wait(index == 0 ? 0.6 : 0.9)
                markers["\(name)-\(index)"] = Date().timeIntervalSince(start)
                try capture(window, folder, index)
            }
            window.isHidden = true
        }
        try JSONEncoder().encode(markers).write(to: out.appendingPathComponent("video-markers.json"))
    }
    func testMatchedStoryStills() throws {
        guard let directory = ProcessInfo.processInfo.environment["TANDEM_EVIDENCE_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_EVIDENCE_DIR"] else { return }
        let out = URL(fileURLWithPath: directory).appendingPathComponent("after/native")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryFixture.json")
        let story = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: fixture))
        let selected = (ProcessInfo.processInfo.environment["TANDEM_STILLS"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_STILLS"])?.split(separator: ",").map(String.init)
        let scenarios = [("list-inset-sections","w08-home"),("list-cards","w08-cards"),("grid","w08-grid"),("carousel-pages","w08-carousel"),("search-active","w08-home"),("no-match","w08-home"),("mixed-page","w08-mixed"),("list-light-sheet","w08-home")].filter { selected?.contains($0.0) ?? true }
        for (name, page) in scenarios {
            for (suffix, size) in [("", CGSize(width: 390, height: 844)), ("-ipad", CGSize(width: 1024, height: 768))] {
                if ProcessInfo.processInfo.environment["TANDEM_IPAD_ONLY"] == "1" || ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_IPAD_ONLY"] == "1" {
                    if suffix.isEmpty { continue }
                }
                if ProcessInfo.processInfo.environment["TANDEM_PHONE_ONLY"] == "1" || ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_PHONE_ONLY"] == "1" {
                    if !suffix.isEmpty { continue }
                }
                var root = try ServerUIRendererFixture.json()
                root = try ServerUIRendererFixture.changing(root, path: "/document", to: story)
                root = try ServerUIRendererFixture.changing(root, path: "/assetManifestSha256", to: .string("4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945"))
                let capabilityFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryCapabilities.json")
                var capabilities = try JSONDecoder().decode([String].self, from: Data(contentsOf: capabilityFile))
                capabilities.removeAll { $0 == "sh.sheet@1" }
                if name == "list-light-sheet" { capabilities.append("sh.sheet@1") }
                root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
                root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/initialPageId", to: .string(page))
                if name == "search-active" || name == "no-match" {
                    let value = name == "search-active" ? "Item 1" : "zzzz"
                    root = try ServerUIRendererFixture.changing(root, path: "/document/localState/0/initial", to: .string(value))
                    let predicate = try JSONDecoder().decode(JSONValue.self, from: Data("""
                    {"type":"compare","op":"eq","left":{"type":"text","op":"contains","of":{"type":"text","op":"lower","of":{"type":"item","path":["title"]}},"search":{"type":"text","op":"lower","of":{"type":"read","from":{"type":"local-state","stateId":"w08-search"},"as":"string","missing":"unavailable"}}},"right":{"type":"literal","value":true}}
                    """.utf8))
                    root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components/0/props/where", to: predicate)
                }
                if name == "list-light-sheet" {
                    let base = try ServerUIRendererFixture.json()
                    var modal = try XCTUnwrap(base["document"]?["modals"]?.array?.first)
                    if case .object(var object) = modal {
                        object["id"] = .string("w08-sheet"); object["title"] = .string("Collection")
                        func rename(_ node: JSONValue) -> JSONValue {
                            guard case .object(var value) = node else { return node }
                            if let id = value["id"]?.string { value["id"] = .string("sheet-" + id) }
                            if case .array(let children)? = value["children"] { value["children"] = .array(children.map(rename)) }
                            return .object(value)
                        }
                        object["components"] = .array((story["pages"]?.array?.first?["components"]?.array ?? []).map(rename))
                        if case .object(var presentation)? = object["presentation"] { presentation["appearance"] = .string("system"); object["presentation"] = .object(presentation) }
                        modal = .object(object)
                    }
                    root = try ServerUIRendererFixture.changing(root, path: "/document/modals", to: .array([modal]))
                }
                let collection = ServerUIRowCollection(); collection.maximumRecords = 500
                let rows = (0..<30).map { index in JSONValue.object(["id": .string("row-\(index)"), "title": .string("Item \(index + 1)"), "group": .string(["Alpha","Beta","Gamma"][index % 3])]) }
                try collection.apply(records: rows, phase: .ready)
                let publication = try ServerUIRendererFixture.publication(root)
                let renderer = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(), collections: ["w08-flow": collection])
                let window = HostedPage.show(renderer, size: size)
                window.overrideUserInterfaceStyle = name == "list-light-sheet" ? .light : .dark
                if name == "list-light-sheet", let page = renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage {
                    try renderer.perform(.present(modalId: "w08-sheet", arguments: [:], ifPresented: .reject), from: page)
                    renderer.modal?.overrideUserInterfaceStyle = .light
                }
                HostedPage.wait(0.4)
                let shown = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
                if name == "carousel-pages", let strip = (shown.nodes["w08-strip"]?.view as? UKRepeatView)?.strip {
                    XCTAssertGreaterThan(strip.bounds.height, 0); XCTAssertGreaterThan(strip.visibleCount, 0)
                }
                if name == "no-match", let list = (shown.nodes["w08-list"]?.view as? UKRepeatView)?.collection {
                    XCTAssertTrue(HostedPage.labels(in: list).contains("No matches"))
                }
                if suffix.isEmpty == false { XCTAssertGreaterThan(window.bounds.width, 700) }
                let format = UIGraphicsImageRendererFormat(); format.scale = 2
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(name + suffix + ".png"))
                window.isHidden = true
            }
        }
    }
}
