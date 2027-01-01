@testable import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class ServerUIRouteArgumentsHostedTests: XCTestCase {
    func testRecordPassingGalleryHas45RecordsAndRetry() throws {
        let gallery = UKRecordPassingGallery()
        let first = try XCTUnwrap(gallery.call("demo_library", "list", [:]))
        XCTAssertEqual(first["records"]?.array?.count, 20)
        XCTAssertEqual(first["records"]?.array?.first?["title"]?.string, "Record A")
        XCTAssertEqual(first["next_cursor"]?.number, 20)
        XCTAssertThrowsError(try gallery.call("demo_library", "list", ["cursor": .number(20)]))
        let second = try XCTUnwrap(gallery.call("demo_library", "list", ["cursor": .number(20)]))
        XCTAssertEqual(second["records"]?.array?.count, 20)
        let third = try XCTUnwrap(gallery.call("demo_library", "list", ["cursor": .number(40)]))
        XCTAssertEqual(third["records"]?.array?.count, 5)
        XCTAssertEqual(third["has_more"]?.bool, false)
        XCTAssertEqual(gallery.clock.timeZone, "America/Los_Angeles")
        gallery.search("Record B")
        let filtered = try XCTUnwrap(gallery.call("demo", "records", [:]))
        XCTAssertEqual(filtered["records"]?.array?.count, 1)
        XCTAssertEqual(filtered["records"]?.array?.first?["id"]?.string, "B")
    }

    func testRepeatFooterShowsRetryAndLoading() {
        let view = UKRepeatView()
        let more = ServerUIRepeat.LoadMore(label: "More", loadingLabel: "Loading", retryLabel: "Retry", trigger: "button")
        var tapped = false
        view.paging(more, failed: false, loading: false, available: true, action: { tapped = true })
        let footer = view.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "repeat.load-more" }
        XCTAssertEqual(footer?.title(for: .normal), "More")
        footer?.sendActions(for: .touchUpInside)
        XCTAssertTrue(tapped)
        view.paging(more, failed: true, loading: false, available: true, action: nil)
        XCTAssertEqual(footer?.title(for: .normal), "Retry")
        if let directory = ProcessInfo.processInfo.environment["FENTON_SHOT_DIR"], !directory.isEmpty {
            let node = ServerUICompositionDocument.Node(id: "items", title: "Records", span: 1)
            let words = ServerUIRepeat.Words(loading: "Loading", empty: "Empty", unavailable: "Unavailable", error: "Error", stale: "Stale")
            let repeatValue = ServerUIRepeat(node: node, providerId: "records", axis: .vertical, spacing: .token(.s), words: words, children: [])
            let cells = (1...3).map { index -> UKServerUICellHost in
                let label = UILabel()
                label.text = "Record \(index)"
                label.textColor = .label
                return UKServerUICellHost(scope: UKServerUICellScope(index: index), content: label)
            }
            let container = UIView(frame: .init(x: 0, y: 0, width: 390, height: 250))
            container.backgroundColor = .systemBackground
            container.addSubview(view)
            view.apply(repeatValue, cells: cells, word: nil, footnote: nil)
            view.paging(more, failed: true, loading: false, available: true, action: nil)
            view.frame = .init(x: 16, y: 16, width: 358, height: 210)
            container.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: container.bounds).image { container.layer.render(in: $0.cgContext) }
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try? image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("native-w04-footer-unit.png"))
        }
        view.paging(more, failed: false, loading: true, available: true, action: nil)
        XCTAssertEqual(footer?.title(for: .normal), "Loading")
        XCTAssertEqual(footer?.isEnabled, false)
    }

    func testNearEndStopsAfterThreeEmptyPagesAndManualResumes() throws {
        let scroll = UIScrollView(frame: .init(x: 0, y: 0, width: 390, height: 844))
        let view = UKRepeatView(frame: .init(x: 0, y: 0, width: 390, height: 100))
        scroll.addSubview(view)
        let more = ServerUIRepeat.LoadMore(trigger: "near-end")
        var tapped = 0
        let action = { tapped += 1 }
        view.paging(more, failed: false, loading: false, available: true, action: action, recordCount: 0)
        for _ in 0..<3 {
            view.paging(more, failed: false, loading: true, available: false, action: nil, recordCount: 0)
            view.paging(more, failed: false, loading: false, available: true, action: action, recordCount: 0)
        }
        XCTAssertEqual(tapped, 3)
        let footer = try XCTUnwrap(view.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "repeat.load-more" })
        XCTAssertFalse(footer.isHidden)
        footer.sendActions(for: .touchUpInside)
        XCTAssertEqual(tapped, 4)
    }

    func testRecordPassingStoryCapturesAtoBSearchAndPagination() async throws {
        guard let path = ProcessInfo.processInfo.environment["FENTON_W04_STORY"], !path.isEmpty else { throw XCTSkip("no W04 story envelope") }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
        let publication = try ServerUICompositionPublication.decode(bytes)
        let state = try ServerUILocalState(fields: publication.document.localState)
        let gallery = UKRecordPassingGallery()
        let collection = ServerUIRowCollection()
        collection.maximumRecords = 200
        let flow = try XCTUnwrap(publication.document.dataSources.compactMap { if case .pipeline("w04-flow", let flow) = $0 { return flow }; return nil }.first)
        let host = ServerUIFlowHost(call: { [weak state] domain, service, _, data, _ in
            if let value = state?.values["w04-search"]?.json.string { gallery.search(value) }
            let response = try gallery.call(domain, service, data) ?? .null
            return response
        }, localState: { [weak state] id in state?.values[id]?.json }, clock: { gallery.clock })
        let session = ServerUIFlowSession(flow: flow, collection: collection, host: host)
        let store = EntityStore()
        let renderer = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: HostedCaller()),
                                              backdrop: ServerUIRendererFixture.backdrop(), collections: ["w04-flow": collection], localState: state)
        let ipad = UIDevice.current.userInterfaceIdiom == .pad
        let size = ipad ? CGSize(width: 820, height: 1180) : CGSize(width: 390, height: 844)
        let window = HostedPage.show(renderer, size: HostedPage.inScene(size))
        session.start()
        defer { session.stop() }
        let root = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        func find(_ view: UIView) -> UKRepeatView? {
            if let view = view as? UKRepeatView { return view }
            return view.subviews.compactMap(find).first
        }
        let list = try XCTUnwrap(find(root.view))
        func shoot(_ name: String) {
            guard let directory = ProcessInfo.processInfo.environment["FENTON_SHOT_DIR"], !directory.isEmpty else { return }
            let filename = "native-w04-\(ipad && name == "iphone" ? "ipad" : name)\(ipad && name != "iphone" ? "-ipad" : "").png"
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try? image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent(filename))
        }
        func open(_ index: Int) throws {
            let cell = try XCTUnwrap(list.drawnCells[safe: index])
            let button = try XCTUnwrap(HostedPage.descendants(of: cell).first(where: { $0.accessibilityIdentifier == "w04-cell" }) as? UKRowButton)
            button.sendActions(for: .touchUpInside)
        }
        func dismiss() async throws {
            let current = try XCTUnwrap(renderer.modal?.viewControllers.compactMap { $0 as? UKServerUIPage }.last)
            try renderer.perform(.dismiss(scope: .currentModal), from: current)
            let dismissed = await HostedPage.settle { renderer.modal == nil }
            XCTAssertTrue(dismissed)
        }
        func scroll(_ bottom: Bool) {
            guard let scroll = root.pageScroll else { return }
            let offset = bottom ? max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom) : -scroll.adjustedContentInset.top
            scroll.setContentOffset(.init(x: 0, y: offset), animated: false)
            root.view.layoutIfNeeded()
        }
        shoot("loading")
        let initial = await HostedPage.settle { collection.records.count == 20 }
        XCTAssertTrue(initial)
        try await Task.sleep(for: .seconds(1))
        shoot("iphone")
        shoot("dst")
        try open(0)
        HostedPage.wait(0.5)
        let detail = try XCTUnwrap(renderer.modal?.view)
        XCTAssertTrue(HostedPage.labels(in: detail).contains { $0.contains("Frozen argument: A") })
        shoot("a")
        try await dismiss()
        try open(1)
        let directB = await HostedPage.settle {
            renderer.modal?.view.map { HostedPage.labels(in: $0).contains { $0.contains("Frozen argument: B") } } == true
        }
        XCTAssertTrue(directB)
        shoot("b")
        try await dismiss()
        try open(0)
        HostedPage.wait(0.5)
        let again = try XCTUnwrap(renderer.modal?.view)
        let replace = try XCTUnwrap(HostedPage.descendants(of: again).first(where: { $0 is UKPrimaryButton && ($0 as? UKPrimaryButton)?.title == "Replace with Record B" }) as? UKPrimaryButton)
        replace.sendActions(for: .touchUpInside)
        let replaced = await HostedPage.settle {
            renderer.modal?.view.map { HostedPage.labels(in: $0).contains { $0.contains("Frozen argument: B") } } == true
        }
        XCTAssertTrue(replaced)
        shoot("replace")
        try await dismiss()
        try state.set(.string("Record B"), for: "w04-search")
        let filtered = await HostedPage.settle { collection.records.count == 1 }
        XCTAssertTrue(filtered)
        shoot("search")
        try state.set(.string("not-found"), for: "w04-search")
        let empty = await HostedPage.settle { collection.records.isEmpty && collection.phase == .ready }
        XCTAssertTrue(empty)
        shoot("filtered-empty")
        try state.set(.string(""), for: "w04-search")
        let restored = await HostedPage.settle { collection.records.count == 20 }
        XCTAssertTrue(restored)
        scroll(true)
        HostedPage.wait(0.15)
        shoot("load-more")
        session.loadMore()
        let failed = await HostedPage.settle { collection.nextPageFailed }
        XCTAssertTrue(failed)
        shoot("retry")
        session.loadMore()
        let more = await HostedPage.settle { collection.records.count == 40 }
        XCTAssertTrue(more)
        let drawn = await HostedPage.settle { list.drawnCells.count == 40 }
        XCTAssertTrue(drawn)
        scroll(true)
        HostedPage.wait(0.15)
        shoot("more")
        for component in publication.document.pages[0].surface.components {
            if case .repeatNode(var value) = component {
                value.limit = 2
                list.apply(value, cells: Array(list.drawnCells.prefix(2)), word: nil, footnote: value.truncatedText)
                scroll(true)
                shoot("truncated")
            }
        }
        session.stop()
        scroll(false)
        collection.resetPaging()
        try collection.apply(records: [], phase: .ready)
        let emptyState = await HostedPage.settle { HostedPage.labels(in: root.view).contains("Nothing to show") }
        XCTAssertTrue(emptyState)
        shoot("empty")
        try collection.apply(nil, phase: .unavailable)
        let unavailable = await HostedPage.settle { HostedPage.labels(in: root.view).contains("Unavailable") }
        XCTAssertTrue(unavailable)
        shoot("unavailable")
    }
}
