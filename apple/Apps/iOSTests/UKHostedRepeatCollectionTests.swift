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
        let caps = try JSONDecoder().decode([String].self, from: Data(contentsOf: fixture.deletingLastPathComponent().appendingPathComponent("W08StoryCapabilities.json"))).filter { !["sh.sheet@1","sh.local-state-read@1","sh.text-ops@1","sh.actions.navigation@1"].contains($0) }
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
                let strip = UKServerUIRepeatStrip(); strip.configure(props, build: build); strip.apply(rows); host.view.addSubview(strip); strip.frame = .init(x: 16, y: 100, width: host.view.bounds.width - 32, height: 180)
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
                let strip = UKServerUIRepeatStrip(); strip.configure(props, build: build); strip.apply(rows); host.view.addSubview(strip); strip.frame = .init(x: 16, y: 100, width: host.view.bounds.width - 32, height: 180)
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
            host.overrideUserInterfaceStyle = .dark; host.view.backgroundColor = .systemBackground
            var props = ServerUIRepeatCollection(layout: name == "carousel" ? .horizontalCarousel : .list)
            props.search = .init(stateId: "search", placeholder: "Search")
            props.host = .page
            props.pullToRefresh = true
            if name == "carousel" { props.indicator = "pill-dots"; props.snap = "page"; props.buttons = "regular-width"; props.peek = 16 }
            if name == "check-undo" { props.checkable = .init(checked: .exists(.literal(.null)), label: .literal(.string("Check item")), action: .setLocal(stateId: "filter", value: .boolean(true)), uncheck: nil, enabledWhen: nil) }
            if name == "swipe-both" {
                let mark = ServerUIRepeatCollection.Swipe(id: "leading", label: "Leading", symbol: .init(name: "circle", rendering: .canonical, unavailable: .fallback), tone: "positive", action: .back)
                let remove = ServerUIRepeatCollection.Swipe(id: "trailing", label: "Trailing", symbol: .init(name: "trash", rendering: .canonical, unavailable: .fallback), tone: "destructive", action: .back)
                props.leading = .init(fullSwipe: true, actions: [mark]); props.trailing = .init(fullSwipe: true, actions: [remove])
            }
            props.filters = [.init(stateId: "filter", label: "Filter")]
            props.sort = .init(stateId: "sort", label: "Sort", orders: [], reverse: .init(stateId: "reverse", label: "Reverse"))
            let list = UKServerUIRepeatCollection(layout: .list), strip = UKServerUIRepeatStrip()
            let engine = ServerUIActionEngine(host: .init(call: { _ in try? await Task.sleep(for: .milliseconds(100)); return .null }))
            let sequenceJSON = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"type":"sequence","steps":[{"type":"call-service","domain":"demo","service":"records"}],"undo":{"message":{"type":"literal","value":"Item checked"},"action":{"steps":[{"type":"call-service","domain":"demo","service":"records"}]}}}
            """.utf8))
            let sequence = ServerUIActionSequence(evaluating: sequenceJSON)
            let story = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryFixture.json")))
            let flow = try XCTUnwrap(story["dataSources"]?.array?.first?["inputs"].flatMap { ServerUIFlowDecoder.decode($0, at: "").flow })
            let flowRows = (0..<35).map { index in JSONValue.object(["id": .string("row-\(index)"), "title": .string("Item \(index + 1)"), "group": .string(["Alpha","Beta","Gamma"][index % 3])]) }
            let flowCollection = ServerUIRowCollection(); flowCollection.maximumRecords = 500
            let session = ServerUIFlowSession(flow: flow, collection: flowCollection, host: .init(call: { _, _, _, _, _ in try? await Task.sleep(for: .milliseconds(800)); return .object(["records": .array(flowRows), "next": .string("next")]) }))
            session.start()
            let build: (UKServerUICellScope) -> UIView = { scope in
                let label = UILabel(); label.text = "Item \(scope.index + 1)"; label.textColor = .label; label.font = .preferredFont(forTextStyle: .body); return label
            }
            let rows = (0..<35).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
            let fields = [ServerUICompositionDocument.LocalField(id: "filter", initial: .boolean(false), rule: .boolean),
                          .init(id: "sort", initial: .string("name"), rule: .choice(options: [.init(id: "name", label: "Name"), .init(id: "date", label: "Date")])),
                          .init(id: "reverse", initial: .boolean(false), rule: .boolean)]
            list.configure(props, build: build); list.controls.configure(props, fields: fields, values: [:]); strip.configure(props, build: build); strip.apply(rows)
            list.actions = { _, leading in (leading ? props.leading : props.trailing)?.actions ?? [] }
            if name == "carousel" { host.view.addSubview(strip); strip.frame = .init(x: 16, y: 100, width: 358, height: 180) } else { host.view.addSubview(list); list.frame = host.view.bounds; list.apply(.init(rows: rows)) }
            host.view.layoutIfNeeded()
            if (name == "swipe-both" || name == "carousel") && (ProcessInfo.processInfo.environment["TANDEM_GESTURE_WAIT"] == "1" || ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_GESTURE_WAIT"] == "1") { HostedPage.wait(15) }
            let folder = out.appendingPathComponent(name); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<6 {
                if name == "search-filter-sort" {
                    list.controls.search.becomeFirstResponder()
                    list.controls.search.text = ["", "I", "It", "Item", "", ""][index]
                    list.controls.search.sendActions(for: .editingChanged)
                    if index == 2 { list.controls.button("filter")?.sendActions(for: .touchUpInside) }
                    if index == 3 { list.controls.button("reverse")?.sendActions(for: .touchUpInside) }
                    if index == 4 { list.controls.clearSearch() }
                } else if name == "check-undo" {
                    if index == 1 {
                        list.checkAction = { [weak list] key, _ in
                            Task { @MainActor in
                                _ = await engine.sequence(sequence, controlKey: "w08-list#\(key)/check", visualSite: "w08-list#\(key)/check", toast: { message, label, duration, undo in
                                    UKActionToastHost.shared.show(message, label: label, duration: duration, undo: { [weak list] in list?.restore(key); await undo() })
                                })
                            }
                        }
                        list.toggle("s:0")
                    }
                    if index == 3 {
                        let button = HostedPage.descendants(of: window).compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "server-ui.action-toast.undo" }
                        button?.sendActions(for: .touchUpInside)
                    }
                } else if name == "swipe-both" {
                    if index == 1 || index == 3 {
                        let action = UKSwipeAction(index == 1 ? "Leading" : "Trailing") { done in done(true) }
                        list.swipe = { _, _ in UKSwipeAction.configuration([action]) }
                        list.runSwipe = { key, leading, id in
                            Task { @MainActor in _ = await engine.sequence(sequence, controlKey: "w08-list#\(key)/swipe/\(id)", visualSite: "w08-list#\(key)/swipe/\(id)", toast: { message, label, duration, undo in
                                UKActionToastHost.shared.show(leading ? "Leading" : "Trailing", label: label, duration: duration, undo: undo)
                            }) }
                        }
                        let custom = list.rowHost("s:0")?.accessibilityCustomActions?.first(where: { $0.name == (index == 1 ? "Leading" : "Trailing") })
                        if let custom { _ = custom.actionHandler?(custom) }
                    }
                } else if name == "refresh-load-more" {
                    if index == 1 { list.refreshAction = { await session.refresh() }; list.controller.collectionView.refreshControl?.sendActions(for: .valueChanged) }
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
    func testMatchedStoryStills() throws {
        guard let directory = ProcessInfo.processInfo.environment["TANDEM_EVIDENCE_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_EVIDENCE_DIR"] else { return }
        let out = URL(fileURLWithPath: directory).appendingPathComponent("after/native")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryFixture.json")
        let story = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: fixture))
        let scenarios = [("list-inset-sections","w08-home"),("list-cards","w08-cards"),("grid","w08-grid"),("carousel-pages","w08-carousel"),("search-active","w08-home"),("no-match","w08-home"),("mixed-page","w08-mixed"),("list-light-sheet","w08-home")]
        for (name, page) in scenarios {
            for (suffix, size) in [("", CGSize(width: 390, height: 844)), ("-ipad", CGSize(width: 1024, height: 768))] {
                if ProcessInfo.processInfo.environment["TANDEM_IPAD_ONLY"] == "1" || ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_IPAD_ONLY"] == "1" {
                    if suffix.isEmpty { continue }
                }
                var root = try ServerUIRendererFixture.json()
                root = try ServerUIRendererFixture.changing(root, path: "/document", to: story)
                root = try ServerUIRendererFixture.changing(root, path: "/assetManifestSha256", to: .string("4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945"))
                let capabilityFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("W08StoryCapabilities.json")
                var capabilities = try JSONDecoder().decode([String].self, from: Data(contentsOf: capabilityFile))
                capabilities.removeAll { ["sh.sheet@1","sh.local-state-read@1","sh.text-ops@1"].contains($0) }
                if name == "search-active" || name == "no-match" { capabilities += ["sh.local-state-read@1","sh.text-ops@1"] }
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
                let window = HostedPage.show(renderer, size: size, inScene: suffix.isEmpty)
                window.overrideUserInterfaceStyle = name == "list-light-sheet" ? .light : .dark
                if name == "list-light-sheet", let page = renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage {
                    try renderer.perform(.present(modalId: "w08-sheet", arguments: [:], ifPresented: .reject), from: page)
                }
                HostedPage.wait(0.4)
                let format = UIGraphicsImageRendererFormat(); format.scale = 2
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(name + suffix + ".png"))
                window.isHidden = true
            }
        }
    }
}
