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
        XCTAssertEqual(first["next_cursor"]?.number, 20)
        XCTAssertThrowsError(try gallery.call("demo_library", "list", ["cursor": .number(20)]))
        let second = try XCTUnwrap(gallery.call("demo_library", "list", ["cursor": .number(20)]))
        XCTAssertEqual(second["records"]?.array?.count, 20)
        let third = try XCTUnwrap(gallery.call("demo_library", "list", ["cursor": .number(40)]))
        XCTAssertEqual(third["records"]?.array?.count, 5)
        XCTAssertEqual(third["has_more"]?.bool, false)
        XCTAssertEqual(gallery.clock.timeZone, "America/Los_Angeles")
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
            try? image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("native-w04-footer.png"))
        }
        view.paging(more, failed: false, loading: true, available: true, action: nil)
        XCTAssertEqual(footer?.title(for: .normal), "Loading")
        XCTAssertEqual(footer?.isEnabled, false)
    }
}
