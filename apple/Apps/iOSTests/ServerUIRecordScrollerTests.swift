import HassCore
import HassDesign
import Observation
import UIKit
import XCTest
@testable import HassUI

// MARK: - A page that is one record collection scrolls the collection

/// A page whose body is one Todo, Inventory or Recipes collection hosts a ``UKRecordCollectionController`` as its scroller: only the
/// visible records exist as views, cells are reused, the grid pages and prefetches, and a live change reconfigures only the records
/// that changed. The geometry is the former one: the page base's side padding and measure, `RecipeGrid.columnCount` columns of cards
/// `HassTokens.Spacing.m` apart, rows as wide as the page's column. They run unchanged on iPhone, iPhone Duo (folded and unfolded)
/// and iPad.
@MainActor
final class ServerUIRecordScrollerTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private static let sizes = [CGSize(width: 390, height: 844), CGSize(width: 466, height: 678),
                                CGSize(width: 744, height: 1133), CGSize(width: 1024, height: 768)]

    private final class GeometryView: UIView, UKGridMeasuring {
        private let height: CGFloat

        init(height: CGFloat) {
            self.height = height
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
        func gridHeight(forWidth width: CGFloat) -> CGFloat { height }
        override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: height) }
    }

    private final class GeometryOwner: UKRecordCollectionOwner {
        let header = GeometryView(height: 24)

        func recordView(for key: String, reusing old: UIView?) -> UIView? { old ?? GeometryView(height: 52) }
        func recordSwipe(for key: String, leading: Bool) -> UISwipeActionsConfiguration? { nil }
        func recordMenu(for key: String) -> UIMenu? { nil }
        func recordDisplayed(_ key: String) {}
        func recordImageURL(for key: String) -> URL? { nil }
        func auxiliaryView(for item: UKRecordCollectionItem) -> UIView? {
            if case .header = item { header } else { nil }
        }
    }

    private func collectionComponent(template: String) -> JSONValue {
        .object(["id": "record-list", "title": "Items", "type": "collection", "layout": .object(["span": .number(1)]),
                 "props": .object(["providerId": "demo-items", "template": .string(template), "loadingText": "Loading Items",
                                   "emptyText": "No Items"])])
    }

    /// The fixture page with the collection as its whole body (and only the capabilities it needs), or after the base content.
    private func fixture(template: String, mixed: Bool = false) throws -> JSONValue {
        var root = try ServerUIRendererFixture.json()
        let base = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components",
            to: .array(mixed ? base + [collectionComponent(template: template)] : [collectionComponent(template: template)]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/chrome/groups/1/items/0/priority", to: .string("normal"))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities.filter { mixed || $0 != "sh.grid@1" } + ["sh.collection@1"]
        return try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
    }

    private func host(_ source: any UKServerUICollectionSource, template: String, size: CGSize, mixed: Bool = false)
        throws -> (UKServerUIRenderer, UKServerUIPage, UKServerUICollectionView, UIWindow) {
        let renderer = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(fixture(template: template, mixed: mixed)),
            context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(),
            records: UKServerUIRecords(collections: ["demo-items": source]))
        let window = HostedPage.show(renderer, size: HostedPage.inScene(size))
        let page = try ServerUIRendererFixture.root(renderer)
        let collection = try XCTUnwrap(page.nodes["record-list"]?.view as? UKServerUICollectionView)
        return (renderer, page, collection, window)
    }



    /// The page base's content column inside a scroller: leading edge and width (padding, then centred up to the measure).
    private func column(of page: UKServerUIPage) throws -> (leading: CGFloat, width: CGFloat, padding: UIEdgeInsets) {
        let scroll = try XCTUnwrap(page.pageScroll)
        let body = try XCTUnwrap(page.body)
        let available = scroll.bounds.width - scroll.adjustedContentInset.left - scroll.adjustedContentInset.right
        let inner = min(body.maxWidth, available - body.padding.left - body.padding.right)
        return (body.padding.left + (available - body.padding.left - body.padding.right - inner) / 2, inner, body.padding)
    }

    // MARK: Two sides

    /// A page that is one collection and uses sides keeps its scroller and narrows it to the region before the band while partly folded.
    func testASingleCollectionOnATwoSidesPageIsNarrowedToTheLeadingRegion() throws {
        var root = try fixture(template: "recipes")
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/layout/foldSides", to: .string("auto"))
        let capabilities = (try XCTUnwrap(root["capabilities"]?.array) + [.string("sh.fold-sides@1")]).sorted { ($0.string ?? "") < ($1.string ?? "") }
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(capabilities))
        let shell = UKShellEnvironment()
        var context = UKContext(store: EntityStore())
        context.shell = shell
        let renderer = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(root), context: context,
            backdrop: ServerUIRendererFixture.backdrop(), records: UKServerUIRecords(collections: ["demo-items": ServerUIRecordFixtureSource(recipes: true)]))
        let window = HostedPage.show(renderer, size: CGSize(width: 868, height: 669))
        defer { window.isHidden = true }
        window.traitOverrides.horizontalSizeClass = .regular
        let page = try ServerUIRendererFixture.root(renderer)
        let collection = try XCTUnwrap(page.pageScroll as? UICollectionView)
        HostedPage.wait(0.5)
        func cellRight() -> CGFloat { collection.visibleCells.map { $0.convert($0.bounds, to: nil).maxX }.max() ?? 0 }
        // The band is derived from the area the collection occupies: on the Duo's hosted scene (its folded 466 pt display) the window sticks out of the scene and the page's content
        // area ends 84 pt short of the window's trailing edge, so a band at a fixed x left the trailing side under the minimum.
        let area = collection.convert(collection.bounds, to: nil)
        let band = HostedWindow.hingeBand(centredOn: collection, in: window)
        XCTAssertGreaterThanOrEqual((area.width - band.width) / 2, SplitPolicy.minimumPaneWidth, "the 868 pt window must hold two sides on every family")
        XCTAssertGreaterThan(cellRight(), band.maxX, "flat, the collection fills the page")
        shell.windowHinge = band
        HostedPage.wait(0.8)
        collection.layoutIfNeeded()
        XCTAssertFalse(collection.visibleCells.isEmpty)
        XCTAssertLessThanOrEqual(cellRight(), band.minX + 0.5, "partly folded, the collection ends at the band")
        XCTAssertTrue(page.pageScroll === collection, "the same scroller in both poses")
    }

    // MARK: Hosting





    func testAPageMovesBetweenOneCollectionAndAMixedBodyWithoutLosingItsScroller() throws {
        let source = ServerUIRecordFixtureSource(recipes: true)
        let (renderer, page, collection, window) = try host(source, template: "recipes", size: Self.sizes[0])
        defer { window.isHidden = true }
        XCTAssertTrue(page.pageScroll is UICollectionView)
        let mixed = try ServerUIRendererFixture.publication(fixture(template: "recipes", mixed: true))
        try renderer.apply(publication: mixed, backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(HostedPage.until { page.pageScroll === page.body })
        XCTAssertTrue(page.nodes["record-list"]?.view === collection)
        XCTAssertNotNil(collection.superview)
        XCTAssertNotNil(page.body?.superview)
        let single = try ServerUIRendererFixture.publication(fixture(template: "recipes"))
        try renderer.apply(publication: single, backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(HostedPage.until { page.pageScroll is UICollectionView })
        XCTAssertNil(page.body?.superview)
        XCTAssertTrue(HostedPage.until { !collection.rows.isEmpty }, "The grid shows its cards again after the move")
    }

    // MARK: Geometry

    func testListAppearanceKeepsTheDefaultOrUsesExactSystemGeometryInBothSizeClasses() throws {
        let poses: [(UKRecordCollectionController.ListAppearance, UIUserInterfaceSizeClass, CGFloat, CGFloat)] = [
            (.plain, .compact, 16, 12),
            (.plain, .regular, 16, 12),
            (.insetGrouped, .compact, 16, 8),
            (.insetGrouped, .regular, 20, 8),
        ]
        for (appearance, sizeClass, side, gap) in poses {
            let host = UIViewController()
            host.traitOverrides.horizontalSizeClass = sizeClass
            let size = CGSize(width: sizeClass == .compact ? 382 : 669, height: 580)
            let controller = UKRecordCollectionController(shape: .list)
            let owner = GeometryOwner()
            controller.owner = owner
            controller.listAppearance = appearance
            controller.padding = UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
            let scroll = controller.collectionView
            scroll.contentInsetAdjustmentBehavior = .never
            host.view.addSubview(scroll)
            scroll.frame = CGRect(origin: .zero, size: size)
            let window = HostedPage.show(host, size: size, inScene: false)
            defer { window.isHidden = true }
            XCTAssertEqual(scroll.traitCollection.horizontalSizeClass, sizeClass)

            controller.apply(.init(
                leading: [],
                groups: [.init(id: "items", title: "Items", keys: ["first"], dense: false)],
                showsFooter: false
            ), changed: [], surface: .page, cause: .reset)
            XCTAssertTrue(HostedPage.until {
                controller.collectionView.visibleCells.contains { $0 is UKRecordRowCell }
                    && controller.collectionView.visibleCells.contains { $0 is UKRecordAuxiliaryCell }
            })
            scroll.layoutIfNeeded()
            let header = try XCTUnwrap(scroll.visibleCells.compactMap { $0 as? UKRecordAuxiliaryCell }.first)
            let row = try XCTUnwrap(scroll.visibleCells.compactMap { $0 as? UKRecordRowCell }.first)
            let label = "\(appearance), \(sizeClass)"
            XCTAssertEqual(header.frame.minY, 12, accuracy: 0.5, "\(label): authored first-row inset")
            XCTAssertEqual(row.frame.minY - header.frame.maxY, gap, accuracy: 0.5, "\(label): header-to-row gap")
            XCTAssertEqual(header.frame.minX, side, accuracy: 0.5, "\(label): heading system inset")
            XCTAssertEqual(row.frame.minX, side, accuracy: 0.5, "\(label): row system inset")
            XCTAssertEqual(row.frame.width, size.width - 2 * side, accuracy: 0.5, "\(label): row width")
            HostedPage.hideTracked()
        }
    }

    func testRecipeGridKeepsTheFormerLayoutAtFourWidths() throws {
        for size in Self.sizes {
            let (_, page, collection, window) = try host(ServerUIRecordFixtureSource(recipes: true), template: "recipes", size: size)
            defer { window.isHidden = true }
            let controller = try XCTUnwrap(collection.recordController)
            XCTAssertTrue(HostedPage.until { controller.visibleKeys.count == 6 }, "Six recipes show at \(size.width)")
            HostedPage.wait(0.2)
            let place = try column(of: page)
            XCTAssertEqual(place.padding.left, HassTokens.Spacing.l, "The page base's side padding is unchanged")
            let spacing = HassTokens.Spacing.m
            let scroll = try XCTUnwrap(page.pageScroll as? UICollectionView)
            let cards = scroll.visibleCells.compactMap { $0 as? UKRecordCardCell }
            XCTAssertEqual(cards.count, 6)
            if UKHinge.hasFold {
                let xs = Set(cards.map { $0.frame.minX.rounded() })
                XCTAssertGreaterThanOrEqual(xs.count, 2, "A folded or unfolded Duo lays at least two tracks")
                XCTAssertEqual(xs.count % 2, 0, "Duo tracks are even in number, symmetric about the page's midpoint")
                if let hinge = UKHinge.frame, scroll.window != nil {
                    for card in cards {
                        XCTAssertFalse(scroll.convert(card.frame, to: nil).insetBy(dx: 0.5, dy: 0).intersects(hinge), "No card straddles the hinge")
                    }
                }
                HostedPage.hideTracked()
                continue
            }
            let columns = RecipeGrid.columnCount(width: place.width, accessibilitySize: scroll.traitCollection.ukIsAccessibilitySize)
            let each = (place.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            XCTAssertEqual(controller.gridCardWidth, each, accuracy: 0.5, "Card width at \(size.width)")
            for card in cards {
                XCTAssertEqual(card.frame.width, each, accuracy: 0.5, "Every card is \(each) wide at \(size.width)")
                let track = (card.frame.minX - place.leading) / (each + spacing)
                XCTAssertEqual(track, track.rounded(), accuracy: 0.01, "Cards sit on the tracks at \(size.width)")
                XCTAssertLessThan(Int(track.rounded()), columns)
            }
            XCTAssertEqual(Set(cards.map { $0.frame.minX.rounded() }).count, min(columns, cards.count))
            XCTAssertEqual(cards.map(\.frame.minY).min() ?? -1, place.padding.top, accuracy: 0.5, "The first row starts at the body's top padding")
            let rows = Set(cards.map { $0.frame.minY.rounded() }).sorted()
            if rows.count > 1, let first = cards.first(where: { $0.frame.minY.rounded() == rows[0] }) {
                XCTAssertEqual(rows[1] - rows[0], first.frame.height + spacing, accuracy: 1, "Rows are one spacing apart")
            }
            HostedPage.hideTracked()
        }
    }



    // MARK: Reuse, prefetch and paging

    func testRecipeCellsAreReusedWhileScrollingAHundredAndTwentyCards() throws {
        for size in Self.sizes {
            let source = ServerUIRecordFixtureSource(recipes: true, recipeCount: 120)
            let (_, page, collection, window) = try host(source, template: "recipes", size: size)
            defer { window.isHidden = true }
            let controller = try XCTUnwrap(collection.recordController)
            XCTAssertTrue(HostedPage.until { !controller.visibleKeys.isEmpty })
            let scroll = try XCTUnwrap(page.pageScroll as? UICollectionView)
            XCTAssertLessThan(controller.visibleKeys.count, 40, "Only the cards near the viewport exist at \(size.width)")
            var cells = Set<ObjectIdentifier>(), cards = Set<ObjectIdentifier>(), keys = Set<String>()
            func sample() {
                scroll.layoutIfNeeded()
                for case let cell as UKRecordCardCell in scroll.visibleCells {
                    cells.insert(ObjectIdentifier(cell))
                    if let hosted = cell.hosted { cards.insert(ObjectIdentifier(hosted)) }
                    if let key = cell.key { keys.insert(key) }
                }
            }
            sample()
            let travel = max(0, scroll.contentSize.height - scroll.bounds.height)
            for step in 1...12 {
                scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top + travel * CGFloat(step) / 12), animated: false)
                HostedPage.wait(0.05)
                sample()
            }
            XCTAssertGreaterThan(keys.count, 40, "Scrolling reached many different cards")
            XCTAssertLessThan(cells.count, keys.count, "Cells are reused rather than made per card at \(size.width)")
            XCTAssertLessThan(cells.count, 60)
            XCTAssertEqual(cards.count, cells.count, "Each reused cell keeps its own card view")
            HostedPage.hideTracked()
        }
    }

    func testTheViewportPagesTheGridAndTheFooterShowsOnlyWhileLoading() throws {
        for size in Self.sizes {
            let source = ServerUIRecordFixtureSource(recipes: true, recipeCount: 60)
            let (_, page, _, window) = try host(source, template: "recipes", size: size)
            defer { window.isHidden = true }
            let scroll = try XCTUnwrap(page.pageScroll as? UICollectionView)
            func bottom() { scroll.setContentOffset(CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: false) }
            XCTAssertTrue(HostedPage.until { source.displayed > 0 }, "A card on screen asks the model about paging, with no button")
            bottom()
            HostedPage.wait(0.2)
            XCTAssertEqual(source.loadMoreCalls, 0, "Nothing calls loadMore from a button")
            XCTAssertNil(Self.find(in: scroll) { ($0 as? UIButton)?.configuration?.title == "Load More" || ($0 as? UILabel)?.text == "Load More" })
            XCTAssertNil(Self.find(in: scroll) { $0.accessibilityLabel == "Loading More Recipes" })
            source.loadingMoreValue = true
            XCTAssertTrue(HostedPage.until {
                bottom()
                return Self.find(in: scroll) { $0.accessibilityLabel == "Loading More Recipes" } != nil
            }, "The next page shows the footer spinner")
            source.loadingMoreValue = false
            XCTAssertTrue(HostedPage.until { Self.find(in: scroll) { $0.accessibilityLabel == "Loading More Recipes" } == nil })
            HostedPage.hideTracked()
        }
    }

    func testGridPrefetchesImagesThroughTheController() throws {
        let (_, page, collection, window) = try host(ServerUIRecordFixtureSource(recipes: true, recipeCount: 60), template: "recipes",
                                                    size: Self.sizes[0])
        defer { window.isHidden = true }
        let controller = try XCTUnwrap(collection.recordController)
        let scroll = try XCTUnwrap(page.pageScroll as? UICollectionView)
        XCTAssertTrue(scroll.prefetchDataSource === controller, "The grid prefetches through the controller")
        XCTAssertTrue(scroll.isPrefetchingEnabled)
        XCTAssertTrue(scroll.delegate === controller)
    }

    // MARK: Only changed rows



    // MARK: Helpers

    /// A matching view that is on screen: a cell the collection has queued for reuse stays a hidden subview, which is not shown.
    private static func find(in view: UIView, where match: (UIView) -> Bool) -> UIView? {
        HostedPage.descendants(of: view).first { candidate in
            guard match(candidate) else { return false }
            var current: UIView? = candidate
            while let node = current, node !== view {
                if node.isHidden { return false }
                current = node.superview
            }
            return true
        }
    }
}
