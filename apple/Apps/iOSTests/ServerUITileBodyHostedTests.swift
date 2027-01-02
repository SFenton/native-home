import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

// MARK: - A tile whose body runs a button

/// Hosted checks for `sh.tile-body@1` over the Studio's own corpus case: a tap on the tile runs its button, the button keeps its arc for as
/// long as the state is in progress (whoever began it, and after the call that began it has answered), and the title follows the viewer.
/// Placeholder entity ids only; each test runs at the iPhone, iPhone Duo and iPad widths.
@MainActor
final class ServerUITileBodyHostedTests: XCTestCase {
    private static let widths: [CGFloat] = [390, 744, 1024]
    private static let entity = "input_text.demo_stage"
    private var store = EntityStore()

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    // MARK: Fixture

    private func tile(_ file: String = "all", state: String, width: CGFloat = 390, caller: HostedCaller = HostedCaller(),
                      viewer: String? = nil) throws -> (UKServerUIRenderer, UKServerUIPage, UKGlassTileView) {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/tile-body-\(file).json")
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: XCTUnwrap(pages[2]["components"]))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: XCTUnwrap(pages[0]["components"]))
        store = EntityStore()
        store.replaceAll([stage(state)])
        let host = try UKServerUIRenderer(publication: .decode(JSONEncoder().encode(json)), context: UKContext(store: store, caller: caller),
                                          backdrop: ServerUIRendererFixture.backdrop(), viewerResidentId: { viewer })
        _ = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 1180)))
        HostedPage.wait(0.1)
        let root = try ServerUIRendererFixture.root(host)
        root.view.layoutIfNeeded()
        return try (host, root, XCTUnwrap(root.nodes["stage-tile"]?.view as? UKGlassTileView, "width \(width)"))
    }

    private func stage(_ state: String) -> EntityState { EntityState(entityId: Self.entity, state: state) }

    private func item(_ tile: UKGlassTileView, _ id: String = "disc:start") throws -> TileActionItem {
        try XCTUnwrap(tile.model.actions.first { $0.id == id })
    }

    // MARK: Progress

    func testTheArcFollowsAStateChangedElsewhereAndBlocksTheTapAtEveryFamilyWidth() throws {
        for width in Self.widths {
            let caller = HostedCaller()
            let (_, _, tile) = try tile(state: "Idle", width: width, caller: caller)
            XCTAssertFalse(try item(tile).showsProgress, "width \(width)")
            XCTAssertTrue(tile.isEnabled)
            store.apply([stage("Starting")])
            XCTAssertTrue(HostedPage.until(2) { tile.model.actions.first?.showsProgress == true }, "width \(width)")
            XCTAssertEqual(tile.model.look?.stateClass, .inProgress)
            XCTAssertFalse(tile.isEnabled, "the tile waits with its button")
            XCTAssertFalse(try item(tile, "disc:other").showsProgress, "a button that does not hold progress draws no arc")
            XCTAssertEqual(try item(tile, "disc:other").phase, .ready, "and stays usable")
            store.apply([stage("Running")])
            XCTAssertTrue(HostedPage.until(2) { tile.model.actions.first?.showsProgress == false && tile.isEnabled }, "width \(width)")
            XCTAssertTrue(tile.model.isActive)
            XCTAssertTrue(caller.calls.isEmpty)
            HostedPage.hideTracked()
        }
    }

    func testAButtonWithoutTheFieldKeepsTodaysBehaviour() throws {
        let (_, _, tile) = try tile("absent-needs-no-capability", state: "Starting")
        XCTAssertFalse(try item(tile).showsProgress)
        XCTAssertEqual(try item(tile).phase, .ready)
        XCTAssertEqual(tile.model.behavior, .inert, "the body runs nothing")
    }

    // MARK: The tap

    func testATapOnTheTileRunsTheButtonAndTheArcOutlastsTheCall() async throws {
        let caller = HostedCaller()
        let (host, _, body) = try tile(state: "Idle", caller: caller)
        XCTAssertEqual(body.model.behavior, .perform("disc:start"))
        XCTAssertTrue(body.accessibilityActivate())
        let sent = await HostedPage.settle { caller.calls == ["input_button.press"] && body.model.actions.first?.showsProgress == true }
        XCTAssertTrue(sent, "\(caller.calls)")
        await host.callRunner.waitForCalls()
        // The declared state shows after the call has answered, and Home Assistant's own then takes over with no gap.
        XCTAssertTrue(try item(body).showsProgress)
        store.apply([stage("Starting")])
        let holds = await HostedPage.settle { body.model.look?.stateClass == .inProgress && !body.isEnabled }
        XCTAssertTrue(holds)
        XCTAssertFalse(body.accessibilityActivate(), "no second call while it starts")
        store.apply([stage("Running")])
        let done = await HostedPage.settle { body.isEnabled && body.model.isActive }
        XCTAssertTrue(done)
        XCTAssertEqual(caller.calls, ["input_button.press"])
    }

    func testAButtonChosenByRuleRunsTheActionForTheStateItShows() async throws {
        for (state, target) in [("Idle", "input_button.demo_start"), ("Running", "input_button.demo_stop")] {
            let caller = HostedCaller()
            let (_, _, body) = try tile("runs-an-action-by-rule", state: state, caller: caller)
            XCTAssertTrue(body.accessibilityActivate(), state)
            let sent = await HostedPage.settle { caller.calls == ["input_button.press"] }
            XCTAssertTrue(sent, "\(state): \(caller.calls)")
            XCTAssertTrue(String(describing: caller.data.first?["entity_id"]).contains(target), "\(state): \(caller.data)")
            HostedPage.hideTracked()
        }
    }

    // MARK: The title

    func testTheTitleFollowsTheViewerAtEveryFamilyWidth() throws {
        for width in Self.widths {
            for (viewer, title) in [("demo-resident", "Your Machine"), ("demo-other", "Alex’s Machine"), (nil, "stage-tile")] {
                let (_, _, tile) = try tile(state: "Idle", width: width, viewer: viewer)
                XCTAssertEqual(tile.model.title, title, "width \(width)")
                let spoken = [tile.accessibilityLabel] + (tile.accessibilityElements ?? []).map { ($0 as? NSObject)?.accessibilityLabel }
                XCTAssertTrue(spoken.contains(title), "\(spoken)")
                XCTAssertTrue(spoken.contains("Start \(title)"), "the button names the tile as the viewer reads it: \(spoken)")
                HostedPage.hideTracked()
            }
        }
    }

    func testTheTilesControlsKeepTheirSizeAtTheLargestTextSize() throws {
        for width in Self.widths {
            let (_, root, tile) = try tile(state: "Starting", width: width, viewer: "demo-resident")
            root.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.wait(0.1)
            root.view.layoutIfNeeded()
            let discs = HostedPage.descendants(of: tile).compactMap { $0 as? UKTileActionDisc }
            XCTAssertEqual(discs.count, 2)
            for disc in discs {
                XCTAssertGreaterThanOrEqual(min(disc.bounds.width, disc.bounds.height), 44, "width \(width)")
                XCTAssertTrue(tile.bounds.insetBy(dx: -1, dy: -1).contains(disc.convert(disc.bounds, to: tile)), "width \(width)")
            }
            HostedPage.hideTracked()
        }
    }
}
