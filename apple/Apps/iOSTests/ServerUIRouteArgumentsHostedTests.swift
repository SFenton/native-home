@testable import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class ServerUIRouteArgumentsHostedTests: XCTestCase {
    func testRootFrameRepublishDetachesAddedDefaultsAndDroppedArguments() throws {
        let root = try ServerUIRendererFixture.json()
        let publication = try ServerUIRendererFixture.publication(root)
        let backdrop = try ServerUIRendererFixture.backdrop()
        let renderer = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore(), caller: HostedCaller()), backdrop: backdrop)
        var detached: [Int] = []
        renderer.detachPresentationFrame = { _, frame in detached.append(frame) }
        let id = try renderer.navigation.present(modalID: "modal-swatch", arguments: ["record": .string("A"), "old": .string("frozen")])
        let ids = try XCTUnwrap(root["capabilities"]?.array) + [.string("sh.route-arguments@1")]
        let base = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(ids.sorted { ($0.string ?? "") < ($1.string ?? "") }))
        func altered(_ parameters: String) throws -> ServerUICompositionPublication {
            let value = try JSONDecoder().decode(JSONValue.self, from: Data(parameters.utf8))
            return try ServerUIRendererFixture.publication(ServerUIRendererFixture.changing(base, path: "/document/modals/0/parameters", to: value))
        }
        let baseParameters = #"{"record":{"type":"string","optional":true},"old":{"type":"string","optional":true}}"#
        let updatedParameters = #"{"record":{"type":"string","optional":true},"added":{"type":"string","default":"default"}}"#
        do { try renderer.apply(publication: altered(baseParameters), backdrop: backdrop) } catch { XCTFail("base: \(error)"); return }
        detached.removeAll()
        do { try renderer.apply(publication: altered(updatedParameters), backdrop: backdrop) } catch { XCTFail("add: \(error)"); return }
        XCTAssertEqual(detached, [0])
        XCTAssertEqual(renderer.navigation.snapshot.presentations.first?.id, id)
        XCTAssertEqual(renderer.navigation.snapshot.presentations.first?.arguments, ["record": .string("A"), "added": .string("default")])
        do { try renderer.apply(publication: altered(baseParameters), backdrop: backdrop) } catch { XCTFail("drop: \(error)"); return }
        XCTAssertEqual(detached, [0, 0])
        XCTAssertNil(renderer.navigation.snapshot.presentations.first?.arguments["added"])
    }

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
        gallery.search("Demo Item B")
        let filtered = try XCTUnwrap(gallery.call("demo", "records", [:]))
        XCTAssertEqual(filtered["records"]?.array?.count, 1)
        XCTAssertEqual(filtered["records"]?.array?.first?["id"]?.string, "item-02")
        gallery.search("")
        let modern = try XCTUnwrap(gallery.call("demo", "records", [:]))
        XCTAssertEqual(modern["records"]?.array?.count, 20)
        XCTAssertNil(modern["records"]?.array?[3]["category"])
        XCTAssertNotNil(modern["records"]?.array?[2]["category"])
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
        store.replaceAll(UKRecordPassingGallery.states())
        let renderer = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: HostedCaller()),
                                              backdrop: ServerUIRendererFixture.backdrop(), collections: ["w04-flow": collection], localState: state)
        let flows = UKServerUIFlowWindows()
        let flowWindow = UUID()
        renderer.scopedCollection = { [weak renderer] source, presentation, frame in
            guard let renderer, let value = renderer.navigation.snapshot.presentations.first(where: { $0.id == presentation }),
                  case .pipeline(_, let flow)? = publication.document.dataSources.first(where: { $0.id == source }) else { return nil }
            let arguments = value.arguments(at: frame)
            let host = ServerUIFlowHost(presentArg: { arguments[$0] })
            return flows.scoped(source, flow: flow, window: flowWindow, presentation: presentation, frame: frame, host: host)
        }
        renderer.detachPresentation = { flows.detachPresentation($0) }
        renderer.detachPresentationFrame = { flows.detachPresentationFrame($0, frame: $1) }
        let ipad = UIDevice.current.userInterfaceIdiom == .pad
        let size = ipad ? CGSize(width: 820, height: 1180) : CGSize(width: 390, height: 844)
        let window = HostedPage.show(renderer, size: HostedPage.inScene(size))
        session.start()
        defer { session.stop(); flows.detach(flowWindow) }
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
            HostedPage.wait(0.35)
        }
        func ready() -> Bool {
            guard let view = renderer.modal?.view, let page = renderer.modal?.viewControllers.compactMap({ $0 as? UKServerUIPage }).last,
                  let button = HostedPage.descendants(of: view).compactMap({ $0 as? UKPrimaryButton }).first(where: { $0.title == "Replace with Record B" }) else { return false }
            return renderer.isEnabled(.present(modalId: "w04-detail", arguments: [:], ifPresented: .replace), from: page) && button.isEnabled && button.alpha > 0.99
        }
        func scroll(_ bottom: Bool) {
            guard let scroll = root.pageScroll else { return }
            list.layoutIfNeeded()
            root.view.layoutIfNeeded()
            scroll.layoutIfNeeded()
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
        let scopedA = await HostedPage.settle { HostedPage.labels(in: detail).contains("Scoped entity: Live A") && HostedPage.labels(in: detail).contains("Scoped flow: A") }
        XCTAssertTrue(scopedA)
        let readyA = await HostedPage.settle { ready() }
        XCTAssertTrue(readyA)
        shoot("a")
        try await dismiss()
        try open(1)
        let directB = await HostedPage.settle {
            renderer.modal?.view.map { HostedPage.labels(in: $0).contains { $0.contains("Frozen argument: B") } } == true
        }
        XCTAssertTrue(directB)
        let scopedB = await HostedPage.settle {
            renderer.modal?.view.map { HostedPage.labels(in: $0).contains("Scoped entity: Live B") && HostedPage.labels(in: $0).contains("Scoped flow: B") } == true
        }
        XCTAssertTrue(scopedB)
        let readyB = await HostedPage.settle { ready() }
        XCTAssertTrue(readyB)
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
        let scopedReplacement = await HostedPage.settle {
            renderer.modal?.view.map { HostedPage.labels(in: $0).contains("Scoped entity: Live B") && HostedPage.labels(in: $0).contains("Scoped flow: B") } == true
        }
        XCTAssertTrue(scopedReplacement)
        let readyReplacement = await HostedPage.settle { ready() }
        XCTAssertTrue(readyReplacement)
        shoot("replace")
        try await dismiss()
        try state.set(.string("Demo Item B"), for: "w04-search")
        let filtered = await HostedPage.settle { collection.records.count == 1 }
        XCTAssertTrue(filtered)
        shoot("search")
        try state.set(.string("not-found"), for: "w04-search")
        let empty = await HostedPage.settle { collection.records.isEmpty && collection.phase == .ready }
        XCTAssertTrue(empty)
        shoot("filtered-empty")
        try state.set(.string(""), for: "w04-search")
        let restored = await HostedPage.settle { collection.records.count == 20 && list.drawnCells.count == 20 }
        XCTAssertTrue(restored)
        scroll(true)
        HostedPage.wait(0.15)
        shoot("load-more")
        session.loadMore()
        let failed = await HostedPage.settle { collection.nextPageFailed }
        XCTAssertTrue(failed)
        let footer = try XCTUnwrap(list.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "repeat.load-more" })
        let retry = await HostedPage.settle { footer.title(for: .normal) == "Retry" && !footer.isHidden && footer.bounds.height > 0 && footer.frame.minY > 0 }
        XCTAssertTrue(retry)
        scroll(true)
        HostedPage.wait(0.15)
        footer.setNeedsLayout()
        footer.layoutIfNeeded()
        if let scroll = root.pageScroll {
            let frame = footer.convert(footer.bounds, to: scroll)
            XCTAssertTrue(frame.maxY <= scroll.bounds.maxY + scroll.contentOffset.y + 1, "\(frame) scroll \(scroll.bounds) offset \(scroll.contentOffset) size \(scroll.contentSize)")
            let visible = footer.convert(footer.bounds, to: window)
            XCTAssertTrue(visible.minY >= 0 && visible.maxY <= window.bounds.maxY + 1,
                          "retry \(visible) window \(window.bounds) list \(list.frame) footer \(footer.frame) scroll \(scroll.bounds) offset \(scroll.contentOffset) size \(scroll.contentSize)")
        }
        XCTAssertEqual(footer.currentTitle, "Retry")
        XCTAssertEqual(footer.titleLabel?.text, "Retry")
        XCTAssertTrue(footer.titleLabel?.isHidden == false)
        XCTAssertTrue((footer.titleLabel?.alpha ?? 0) > 0)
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
