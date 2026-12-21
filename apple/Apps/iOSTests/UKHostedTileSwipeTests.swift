import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

/// A pan recognizer that reports what the test says.
final class ScriptedSwipePan: UIPanGestureRecognizer {
    var scriptedState: UIGestureRecognizer.State = .possible
    var point = CGPoint.zero
    var speed = CGPoint(x: 120, y: 0)
    /// How far the finger has travelled since it went down; a stroke that begins sideways by default.
    var travel = CGPoint(x: 30, y: 0)
    override var state: UIGestureRecognizer.State {
        get { scriptedState }
        set {}
    }
    override func location(in view: UIView?) -> CGPoint { point }
    override func translation(in view: UIView?) -> CGPoint { travel }
    override func velocity(in view: UIView?) -> CGPoint { speed }
}

// MARK: - Swipe to adjust, UX and accessibility

/// Hosted UX and accessibility checks for swipe to adjust (`sh.tile-swipe@1`, `.agents/patterns/tile-swipe.md`), the state words
/// (`sh.state-words@1`) and the default tile ink (`sh.tile-ink-default@1`) on a tile.
///
/// Each test runs at the tile widths of the three families: the folded iPhone Duo (170 pt), the iPhone (179 pt) and the iPad (192 pt), the
/// widths the design computes from the grid rule (`tile-swipe.md` section 1).
@MainActor
final class UKHostedTileSwipeTests: XCTestCase {
    private static let widths: [CGFloat] = [170, 179, 192]

    override func tearDown() async throws {
        UKMotion.reduceMotionOverride = nil
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    // MARK: Fixtures

    private func lightTile(width: CGFloat, percent: Int = 40, swipe: UKTileSwipeConfig? = .brightness, unavailable: Bool = false,
                           words: UKLightWords = UKLightWords()) -> (view: UKBrightnessTileView, tile: UKGlassTileView, window: UIWindow) {
        let host = UIViewController()
        let window = HostedPage.show(host)
        let view = UKBrightnessTileView(title: "Lamp", tint: .systemYellow, percent: percent, isUnavailable: unavailable)
        view.swipe = swipe
        view.words = words
        view.frame = CGRect(x: 20, y: 120, width: width, height: 90)
        host.view.addSubview(view)
        view.layoutIfNeeded()
        let tile = HostedPage.descendants(of: view).compactMap { $0 as? UKGlassTileView }.first!
        return (view, tile, window)
    }

    /// Plays `fractions` of the tile's width as one touch: began, changed for the rest, then `end`.
    private func drag(_ controller: UKTileSwipeController, tile: UIView, _ fractions: [Double], end: UIGestureRecognizer.State = .ended,
                      speed: CGPoint = CGPoint(x: 120, y: 0)) {
        let pan = ScriptedSwipePan()
        pan.speed = speed
        let selector = NSSelectorFromString("panned:")
        for (index, fraction) in fractions.enumerated() {
            pan.scriptedState = index == 0 ? .began : .changed
            pan.point = CGPoint(x: tile.bounds.width * fraction, y: 40)
            controller.perform(selector, with: pan)
        }
        pan.scriptedState = end
        controller.perform(selector, with: pan)
    }

    private func element(of tile: UKGlassTileView) -> NSObject? { tile.accessibilityElements?.first as? NSObject }

    private func traits(of tile: UKGlassTileView) -> UIAccessibilityTraits { element(of: tile)?.accessibilityTraits ?? tile.accessibilityTraits }

    // MARK: UX: the drag

    func testASwipeSetsTheLevelUnderTheFingerAndSendsOneCallOnReleaseAtEveryWidth() throws {
        for width in Self.widths {
            let (view, tile, window) = lightTile(width: width)
            defer { window.isHidden = true }
            var levels: [Int] = []
            view.onBrightness = { levels.append($0) }
            let controller = try XCTUnwrap(tile.swipe)
            drag(controller, tile: tile, [0.2, 0.4, 0.6], end: .possible)
            XCTAssertEqual(levels, [], "nothing is sent while the finger is down (width \(width))")
            XCTAssertEqual(controller.dragValue, 60)
            drag(controller, tile: tile, [0.2, 0.6])
            XCTAssertEqual(levels, [60], "one call on release with the snapped value (width \(width))")
        }
    }

    func testTheBandAndTheBubbleFollowTheFingerWithNoConfigureAndNoCall() throws {
        for width in Self.widths {
            let (view, tile, window) = lightTile(width: width)
            defer { window.isHidden = true }
            var calls = 0
            view.onBrightness = { _ in calls += 1 }
            let configures = tile.configureCount
            let controller = try XCTUnwrap(tile.swipe)
            drag(controller, tile: tile, [0.3, 0.5, 0.7], end: .possible)
            XCTAssertEqual(try XCTUnwrap(tile.face.content.level), 0.7, accuracy: 0.001, "the band is where the finger is (width \(width))")
            XCTAssertEqual(tile.face.content.subtitle, "70%", "the state line follows the drag")
            XCTAssertEqual(HostedPage.labels(in: controller.bubble), ["70%"])
            XCTAssertEqual(controller.bubble.alpha, 1)
            XCTAssertEqual(tile.configureCount, configures, "a drag does not rebuild the tile (C8)")
            XCTAssertEqual(calls, 0)
            XCTAssertGreaterThanOrEqual(controller.sampleCount, 3)
            XCTAssertTrue(view.hasActiveInteraction, "a republish does not replace a dragging tile")
        }
    }

    func testAReleaseAtTheShownValueSendsNothing() throws {
        let (view, tile, window) = lightTile(width: 179, percent: 60)
        defer { window.isHidden = true }
        var levels: [Int] = []
        view.onBrightness = { levels.append($0) }
        drag(try XCTUnwrap(tile.swipe), tile: tile, [0.3, 0.6])
        XCTAssertEqual(levels, [])
    }

    func testACancelledDragSendsNothingAndRestoresTheBand() throws {
        for width in Self.widths {
            let (view, tile, window) = lightTile(width: width)
            defer { window.isHidden = true }
            var levels: [Int] = []
            view.onBrightness = { levels.append($0) }
            let controller = try XCTUnwrap(tile.swipe)
            drag(controller, tile: tile, [0.3, 0.9], end: .cancelled)
            XCTAssertEqual(levels, [])
            XCTAssertNil(controller.dragValue)
            XCTAssertEqual(try XCTUnwrap(tile.face.content.level), 0.4, accuracy: 0.001, "the band returns to the live value (width \(width))")
            XCTAssertEqual(tile.face.content.subtitle, "40%")
        }
    }

    func testAVerticalStartNeverBegins() throws {
        let (_, tile, window) = lightTile(width: 179)
        defer { window.isHidden = true }
        let controller = try XCTUnwrap(tile.swipe)
        let pan = ScriptedSwipePan()
        pan.speed = CGPoint(x: 10, y: 120)
        XCTAssertFalse(controller.gestureRecognizerShouldBegin(pan), "a vertical start is the page's scroll (C1)")
        pan.speed = CGPoint(x: 120, y: 10)
        XCTAssertTrue(controller.gestureRecognizerShouldBegin(pan))
    }

    func testAnEdgePanIsNotBlockedByATileButTheTilesPanWaitsForIt() throws {
        let (_, tile, window) = lightTile(width: 179)
        defer { window.isHidden = true }
        let controller = try XCTUnwrap(tile.swipe)
        let pan = try XCTUnwrap(tile.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer }.first)
        XCTAssertTrue(controller.gestureRecognizer(pan, shouldRequireFailureOf: UIScreenEdgePanGestureRecognizer()), "the edge swipe wins (C2)")
        XCTAssertFalse(controller.gestureRecognizer(pan, shouldRequireFailureOf: UITapGestureRecognizer()))
    }

    func testATileInAHorizontalScrollerTakesNoPanButKeepsItsValue() throws {
        let host = UIViewController()
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let scroller = UIScrollView(frame: CGRect(x: 0, y: 100, width: 393, height: 120))
        scroller.contentSize = CGSize(width: 800, height: 120)
        host.view.addSubview(scroller)
        let view = UKBrightnessTileView(title: "Lamp", tint: .systemYellow, percent: 40)
        view.frame = CGRect(x: 10, y: 10, width: 179, height: 90)
        scroller.addSubview(view)
        view.layoutIfNeeded()
        let tile = try XCTUnwrap(HostedPage.descendants(of: view).compactMap { $0 as? UKGlassTileView }.first)
        XCTAssertFalse(try XCTUnwrap(tile.swipe).gestureRecognizerShouldBegin(ScriptedSwipePan()), "the scroller above wins (C3)")
        XCTAssertTrue(traits(of: tile).contains(.adjustable), "the value is still settable by VoiceOver there")
    }

    func testOnlyOneTileDragsAtATime() throws {
        let (_, first, window) = lightTile(width: 179)
        defer { window.isHidden = true }
        let (_, second, window2) = lightTile(width: 179)
        defer { window2.isHidden = true }
        drag(try XCTUnwrap(first.swipe), tile: first, [0.2, 0.5], end: .possible)
        XCTAssertFalse(try XCTUnwrap(second.swipe).gestureRecognizerShouldBegin(ScriptedSwipePan()), "a second tile does not begin during a drag (C6)")
        try XCTUnwrap(first.swipe).cancel()
        XCTAssertTrue(try XCTUnwrap(second.swipe).gestureRecognizerShouldBegin(ScriptedSwipePan()))
    }

    func testRightToLeftMirrorsTheMapAndTheBubbleKeepsItsDigits() throws {
        let (view, tile, window) = lightTile(width: 179)
        defer { window.isHidden = true }
        tile.semanticContentAttribute = .forceRightToLeft
        var levels: [Int] = []
        view.onBrightness = { levels.append($0) }
        drag(try XCTUnwrap(tile.swipe), tile: tile, [0.1, 0.25])
        XCTAssertEqual(levels, [75], "the minimum stays on the leading edge, so the right is low in a right to left layout")
    }

    func testTheLiftScalesTheTileUnlessReduceMotionIsOn() throws {
        let (_, tile, window) = lightTile(width: 179)
        defer { window.isHidden = true }
        let controller = try XCTUnwrap(tile.swipe)
        drag(controller, tile: tile, [0.3, 0.5], end: .possible)
        XCTAssertEqual(tile.transform.a, 1.03, accuracy: 0.001)
        controller.cancel()
        UKMotion.reduceMotionOverride = true
        drag(controller, tile: tile, [0.3, 0.5], end: .possible)
        XCTAssertEqual(tile.transform, .identity, "Reduce Motion: no scale")
        XCTAssertEqual(try XCTUnwrap(tile.face.content.level), 0.5, accuracy: 0.001, "the band still tracks")
        XCTAssertEqual(controller.bubble.alpha, 1)
        controller.cancel()
    }

    func testTheBubbleStaysInsideTheTileAtTheMinimumAndTheMaximum() throws {
        for width in Self.widths {
            let (_, tile, window) = lightTile(width: width)
            defer { window.isHidden = true }
            let controller = try XCTUnwrap(tile.swipe)
            drag(controller, tile: tile, [0.5, 0], end: .possible)
            XCTAssertEqual(controller.bubble.frame.minX, 0, accuracy: 0.5, "flush with the leading edge at the minimum (width \(width))")
            XCTAssertEqual(controller.bubble.frame.width, 60, accuracy: 0.5)
            XCTAssertEqual(controller.bubble.frame.height, 32, accuracy: 0.5)
            XCTAssertEqual(HostedPage.labels(in: controller.bubble), ["Off"])
            drag(controller, tile: tile, [0.5, 1.2], end: .possible)
            XCTAssertEqual(controller.bubble.frame.maxX, tile.bounds.width, accuracy: 0.5, "flush with the trailing edge at the maximum")
            XCTAssertEqual(controller.bubble.frame.maxY, -8, accuracy: 0.5, "8 pt clear above the tile")
            controller.cancel()
        }
    }

    func testTheBubbleComesDownNearTheTopOfTheScroller() throws {
        let host = UIViewController()
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let scroller = UIScrollView(frame: CGRect(x: 0, y: 100, width: 393, height: 400))
        scroller.contentSize = CGSize(width: 393, height: 1200)
        host.view.addSubview(scroller)
        let view = UKBrightnessTileView(title: "Lamp", tint: .systemYellow, percent: 40)
        view.frame = CGRect(x: 10, y: 10, width: 179, height: 90)
        scroller.addSubview(view)
        view.layoutIfNeeded()
        let tile = try XCTUnwrap(HostedPage.descendants(of: view).compactMap { $0 as? UKGlassTileView }.first)
        let controller = try XCTUnwrap(tile.swipe)
        drag(controller, tile: tile, [0.3, 0.5], end: .possible)
        XCTAssertEqual(controller.bubble.frame.minY + view.frame.minY, 4, accuracy: 2, "4 pt inside the top of the scroller, never below the tile")
        controller.cancel()
    }

    // MARK: Off by default

    func testATileWithNoSwipeHasNoPanNoTraitAndNoHint() throws {
        for width in Self.widths {
            let (_, tile, window) = lightTile(width: width, swipe: nil)
            defer { window.isHidden = true }
            XCTAssertNil(tile.swipe)
            XCTAssertTrue(tile.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer }.isEmpty ?? true, "no recogniser (width \(width))")
            XCTAssertFalse(traits(of: tile).contains(.adjustable))
            XCTAssertEqual(element(of: tile)?.accessibilityHint, "Double-tap to turn off.")
            XCTAssertNil(element(of: tile)?.accessibilityCustomActions)
            XCTAssertNil(tile.onAdjust)
        }
    }

    // MARK: Accessibility

    func testASwipedTileIsAdjustableWithItsValueHintAndNamedActions() throws {
        for width in Self.widths {
            let (_, tile, window) = lightTile(width: width, percent: 45)
            defer { window.isHidden = true }
            let body = try XCTUnwrap(element(of: tile))
            XCTAssertTrue(body.accessibilityTraits.contains(.adjustable), "width \(width)")
            XCTAssertEqual(body.accessibilityValue, "45%")
            XCTAssertEqual(body.accessibilityHint, "Double-tap to turn off. Swipe up or down to adjust brightness.")
            XCTAssertEqual(body.accessibilityCustomActions?.map(\.name), ["Increase Brightness", "Decrease Brightness"])
        }
    }

    func testIncrementAndDecrementEachSendOneCallWithTheSteppedValueAndStopAtTheEnds() throws {
        let (view, tile, window) = lightTile(width: 179, percent: 95)
        defer { window.isHidden = true }
        var levels: [Int] = []
        view.onBrightness = { levels.append($0) }
        let body = try XCTUnwrap(element(of: tile))
        body.accessibilityIncrement()
        XCTAssertEqual(levels, [100])
        body.accessibilityIncrement()
        XCTAssertEqual(levels, [100], "the maximum is the end: no second call")
        body.accessibilityDecrement()
        XCTAssertEqual(levels, [100, 90])
        let actions = try XCTUnwrap(body.accessibilityCustomActions)
        _ = actions[1].actionHandler?(actions[1])
        XCTAssertEqual(levels, [100, 90, 80], "the named action does what decrement does")
        let (low, lowTile, window2) = lightTile(width: 179, percent: 4)
        defer { window2.isHidden = true }
        var lowLevels: [Int] = []
        low.onBrightness = { lowLevels.append($0) }
        try XCTUnwrap(element(of: lowTile)).accessibilityDecrement()
        XCTAssertEqual(lowLevels, [0])
        try XCTUnwrap(element(of: lowTile)).accessibilityDecrement()
        XCTAssertEqual(lowLevels, [0], "the minimum is the end")
    }

    func testAnUnavailableTileHasNoTraitNoHintAndNoActions() throws {
        let (_, tile, window) = lightTile(width: 179, unavailable: true)
        defer { window.isHidden = true }
        XCTAssertFalse(traits(of: tile).contains(.adjustable))
        XCTAssertNil(element(of: tile)?.accessibilityCustomActions)
        XCTAssertFalse((element(of: tile)?.accessibilityHint ?? "").contains("Swipe"))
        XCTAssertFalse(try XCTUnwrap(tile.swipe).gestureRecognizerShouldBegin(ScriptedSwipePan()), "an unavailable tile takes no drag")
    }

    func testTheBubbleIsNotAnAccessibilityElement() throws {
        let (_, tile, window) = lightTile(width: 179)
        defer { window.isHidden = true }
        let controller = try XCTUnwrap(tile.swipe)
        drag(controller, tile: tile, [0.3, 0.5], end: .possible)
        XCTAssertFalse(controller.bubble.isAccessibilityElement)
        XCTAssertTrue(controller.bubble.accessibilityElementsHidden)
        controller.cancel()
    }

    func testTheBubbleIsLargerAtAccessibilityTextSizes() throws {
        let (_, tile, window) = lightTile(width: 192)
        defer { window.isHidden = true }
        let controller = try XCTUnwrap(tile.swipe)
        tile.overrideUserInterfaceStyle = .dark
        let large = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        controller.bubble.show("100%", metrics: TileSwipeBubble.metrics(isAccessibilitySize: large.preferredContentSizeCategory.isAccessibilityCategory), traits: large)
        XCTAssertEqual(controller.bubble.size(maxWidth: 192).height, 44)
        XCTAssertGreaterThanOrEqual(controller.bubble.size(maxWidth: 192).width, 84)
    }

    // MARK: Words

    func testTheStateLineAndTheSpokenValueSayTheAuthoredWords() throws {
        for width in Self.widths {
            let words = UKLightWords(on: "Lit", off: "Dark", unavailable: "No Answer", level: "{value} percent")
            let (view, tile, window) = lightTile(width: width, percent: 45, words: words)
            defer { window.isHidden = true }
            XCTAssertEqual(tile.face.content.subtitle, "45 percent", "width \(width)")
            XCTAssertEqual(element(of: tile)?.accessibilityValue, "45 percent")
            view.update(fillTint: nil, percent: 0, isUnavailable: false)
            XCTAssertEqual(tile.face.content.subtitle, "Dark")
            XCTAssertEqual(element(of: tile)?.accessibilityValue, "Dark")
            view.update(fillTint: nil, percent: 0, isUnavailable: true)
            XCTAssertEqual(tile.face.content.subtitle, "No Answer")
        }
    }

    func testWithNoWordsTheTileSaysProductionsText() throws {
        let (view, tile, window) = lightTile(width: 179, percent: 45)
        defer { window.isHidden = true }
        XCTAssertEqual(tile.face.content.subtitle, "45%")
        view.update(fillTint: nil, percent: 0, isUnavailable: false)
        XCTAssertEqual(tile.face.content.subtitle, "Off")
        view.update(fillTint: nil, percent: 0, isUnavailable: true)
        XCTAssertEqual(tile.face.content.subtitle, "Unavailable")
    }

    // MARK: What a release draws (`.agents/patterns/tile-swipe.md`)

    /// The controller's order on a release, with a fake host: a release that sends the value commits first, drops the held configure unrun and
    /// keeps the frame; a release that sends nothing, and a cancel, clear the frame and run the held configure once.
    func testTheControllerCommitsBeforeAnyRedrawAndDropsTheHeldConfigureOnlyWhenItSendsTheValue() throws {
        let host = UIViewController()
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let view = UIView(frame: CGRect(x: 20, y: 120, width: 170, height: 90))
        host.view.addSubview(view)
        func rig(shown: Double, holds: Bool) -> (UKTileSwipeController, () -> [String], () -> Int) {
            var events: [String] = []
            var held = 0
            let controller = UKTileSwipeController(host: view, config: .brightness)
            controller.shownValue = { shown }
            controller.onFrame = { events.append($0 == nil ? "frame cleared" : "frame") }
            controller.onCommit = { _ in events.append("commit") }
            controller.holdsCommittedFrame = { holds }
            controller.onFrameHold = { events.append("frame kept") }
            drag(controller, tile: view, [0.2, 0.6], end: .possible)
            XCTAssertTrue(controller.hold { held += 1 })
            events.removeAll()
            return (controller, { events }, { held })
        }
        let (kept, keptEvents, keptHeld) = rig(shown: 40, holds: true)
        drag(kept, tile: view, [0.6], end: .ended)
        XCTAssertEqual(keptEvents(), ["frame", "commit", "frame kept"], "the call first, the frame kept")
        XCTAssertEqual(keptHeld(), 0, "the held configure is dropped, never run")
        XCTAssertFalse(kept.isDragging)
        kept.detach()

        let (bare, bareEvents, bareHeld) = rig(shown: 40, holds: false)
        drag(bare, tile: view, [0.6], end: .ended)
        XCTAssertEqual(bareEvents(), ["frame", "commit", "frame cleared"], "no value behind the call: the frame goes back in the same turn")
        XCTAssertEqual(bareHeld(), 0)
        bare.detach()

        let (same, sameEvents, sameHeld) = rig(shown: 60, holds: true)
        drag(same, tile: view, [0.6], end: .ended)
        XCTAssertEqual(sameEvents(), ["frame", "frame cleared"], "a release at the shown value sends nothing")
        XCTAssertEqual(sameHeld(), 1, "and the held configure runs once")
        same.detach()

        let (cancelled, cancelEvents, cancelHeld) = rig(shown: 40, holds: true)
        drag(cancelled, tile: view, [0.6], end: .cancelled)
        XCTAssertEqual(cancelEvents(), ["frame", "frame cleared"])
        XCTAssertEqual(cancelHeld(), 1)
        cancelled.detach()
    }

    func testContinuousEnginePacesQueuesAndKeepsTheLastSubmittedValueOnCancel() {
        var calls: [Double] = []
        var done: (@MainActor (Bool) -> Void)?
        let engine = UKServerUIContinuousCommit(policy: .live(intervalMs: 100, every: .step, minDelta: nil),
                                                min: 0, max: 100, step: 1, hasAction: true,
                                                primary: { value, _, completion in calls.append(value); done = completion })
        engine.begin(40)
        engine.move(50)
        engine.move(60)
        engine.end(60)
        XCTAssertEqual(calls, [50])
        XCTAssertEqual(engine.displayed(40), 60)
        done?(false)
        XCTAssertEqual(calls, [50, 60], "a final queued value is sent after a failed mid-drag call")
        engine.cancel()
        XCTAssertEqual(engine.displayed(40), 60, "only an actually submitted value is held")
    }

    /// The light group tile shares the controller: a live change held under the finger never draws between the drag and the commit.
    func testALightsCommittedBandNeverLeavesTheCommittedValueAfterAHeldLiveChange() throws {
        for width in Self.widths {
            let (view, tile, window) = lightTile(width: width, percent: 40)
            defer { window.isHidden = true }
            tile.tracesBand = true
            var levels: [Int] = []
            view.onBrightness = { levels.append($0) }
            let controller = try XCTUnwrap(tile.swipe)
            drag(controller, tile: tile, [0.2, 0.6], end: .possible)
            view.update(fillTint: nil, percent: 20, isUnavailable: false)
            let traced = tile.bandTrace.count
            drag(controller, tile: tile, [0.6])
            HostedPage.wait(0.5)
            XCTAssertEqual(levels, [60], "width \(width)")
            var collapsed: [Double] = []
            for level in tile.bandTrace.dropFirst(traced) {
                let value = ((level ?? -1) * 1000).rounded() / 1000
                if collapsed.last != value { collapsed.append(value) }
            }
            XCTAssertEqual(collapsed, [0.6], "the band is 60 from the lift on, never the held 20 or the old 40")
        }
    }

    // MARK: Ink

    private func inkTile(_ ink: TileInkDefault, surface: TileSurface, style: UIUserInterfaceStyle, family: ColorFamily? = .neutral,
                         unavailable: Bool = false, kind: GlassTileKind = .toggle, warning: Bool = false) -> (UKGlassTileView, UIWindow) {
        var environment = UKTileEnvironment()
        environment.surface = surface
        environment.inkDefault = ink
        var model = UKGlassTileModel(title: "Fan", subtitle: "Off", symbol: "fan", family: family, isActive: false, isUnavailable: unavailable, kind: kind)
        model.isWarning = warning
        let tile = UKGlassTileView(model: model, environment: environment)
        let host = UIViewController()
        host.view.addSubview(tile)
        let window = HostedPage.show(host)
        window.overrideUserInterfaceStyle = style
        tile.frame = CGRect(x: 10, y: 100, width: 179, height: tile.gridHeight(forWidth: 179))
        HostedPage.wait(0.1)
        tile.layoutIfNeeded()
        return (tile, window)
    }

    private func packed(_ color: UIColor, in view: UIView) -> UInt32 {
        let c = color.resolvedColor(with: view.traitCollection)
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
    }

    func testAnIdleIconAndItsStateLineDrawThePrimaryInkOnADarkAndALightSheet() throws {
        let (dark, w1) = inkTile(.primary, surface: .sheet, style: .dark)
        defer { w1.isHidden = true }
        XCTAssertEqual(packed(dark.face.drawnGlyphColor, in: dark), 0xFFFFFF, "white on a dark sheet")
        XCTAssertEqual(packed(dark.face.drawnStateLineColor, in: dark), 0xFFFFFF)
        let (light, w2) = inkTile(.primary, surface: .sheet, style: .light)
        defer { w2.isHidden = true }
        XCTAssertEqual(packed(light.face.drawnGlyphColor, in: light), 0x000000, "black on a light sheet")
        XCTAssertEqual(packed(light.face.drawnStateLineColor, in: light), 0x000000)
    }

    func testADocumentThatDoesNotDeclareTheInkDrawsTodaysGrey() throws {
        let (dark, w1) = inkTile(.muted, surface: .sheet, style: .dark)
        defer { w1.isHidden = true }
        XCTAssertNotEqual(packed(dark.face.drawnGlyphColor, in: dark), 0xFFFFFF, "the muted grey, not the primary ink")
        XCTAssertNotEqual(packed(dark.face.drawnStateLineColor, in: dark), 0xFFFFFF)
    }

    func testAnIdleIconWithAFamilyKeepsItsTintAndAnUnavailableTileStaysGrey() throws {
        let (family, w1) = inkTile(.primary, surface: .sheet, style: .dark, family: .climate)
        defer { w1.isHidden = true }
        let (muted, w2) = inkTile(.muted, surface: .sheet, style: .dark, family: .climate)
        defer { w2.isHidden = true }
        XCTAssertEqual(packed(family.face.drawnGlyphColor, in: family), packed(muted.face.drawnGlyphColor, in: muted))
        let (unavailable, w3) = inkTile(.primary, surface: .sheet, style: .dark, unavailable: true)
        defer { w3.isHidden = true }
        XCTAssertNotEqual(packed(unavailable.face.drawnGlyphColor, in: unavailable), 0xFFFFFF, "the grey, not the primary ink")
        XCTAssertEqual(unavailable.face.drawnGlyphAlpha, 0.5, accuracy: 0.001, "unavailable draws the grey at 50%")
    }

    func testAnUnavailableStateTileDrawsGreyAndGroupsAsUnavailableLikeAnyOtherTile() throws {
        for style in [UIUserInterfaceStyle.dark, .light] {
            let (state, w1) = inkTile(.primary, surface: style == .dark ? .page : .sheet, style: style, unavailable: true, kind: .state)
            defer { w1.isHidden = true }
            let (button, w2) = inkTile(.primary, surface: style == .dark ? .page : .sheet, style: style, unavailable: true, kind: .toggle)
            defer { w2.isHidden = true }
            XCTAssertTrue(state.model.isInert, "a state tile is read-only")
            XCTAssertNotEqual(packed(state.face.drawnGlyphColor, in: state), style == .dark ? 0xFFFFFF : 0x000000, "the grey, not the primary ink (\(style.rawValue))")
            XCTAssertEqual(packed(state.face.drawnGlyphColor, in: state), packed(button.face.drawnGlyphColor, in: button), "the same grey as a button tile")
            XCTAssertEqual(packed(state.face.drawnStateLineColor, in: state), packed(button.face.drawnStateLineColor, in: button))
            XCTAssertEqual(state.face.drawnGlyphAlpha, 0.5, accuracy: 0.001, "at 50%")
            XCTAssertEqual(state.gridFace, .unavailable, "it groups with the unavailable tiles")
            XCTAssertTrue(state.isEnabled, "the control itself is still never dimmed as disabled")
        }
    }

    func testAnAvailableStateTileKeepsThePrimaryInkAndItsFace() throws {
        for kind in [GlassTileKind.state, .toggle] {
            let (tile, w) = inkTile(.primary, surface: .sheet, style: .dark, kind: kind)
            defer { w.isHidden = true }
            XCTAssertEqual(packed(tile.face.drawnGlyphColor, in: tile), 0xFFFFFF, "\(kind)")
            XCTAssertEqual(tile.gridFace, .idle)
        }
    }

    func testAWarningStateLineIsPrimaryOnADarkFaceAndItsIconKeepsTheAmber() throws {
        for kind in [GlassTileKind.state, .toggle] {
            let (tile, w) = inkTile(.primary, surface: .page, style: .dark, kind: kind, warning: true)
            defer { w.isHidden = true }
            XCTAssertEqual(packed(tile.face.drawnStateLineColor, in: tile), 0xFFFFFF, "state line primary (\(kind))")
            XCTAssertNotEqual(packed(tile.face.drawnGlyphColor, in: tile), 0xFFFFFF, "the icon still carries the warning")
            let (muted, w2) = inkTile(.muted, surface: .page, style: .dark, kind: kind, warning: true)
            defer { w2.isHidden = true }
            XCTAssertNotEqual(packed(muted.face.drawnStateLineColor, in: muted), 0xFFFFFF, "a document without the id keeps today's amber")
        }
    }

    // MARK: Minimum width (`n-lgt-minwidth`)

    /// The Studio's `lightTileWidths(title, false).minimum` (`src/preview2/nodes/tile-minimum.ts`): two 12 pt paddings, the 42 pt glyph column, the
    /// title (9.2 pt a character, 96 pt at least), and the 52 pt strip of the one power disc.
    private func studioMinimum(_ title: String) -> CGFloat { 24 + 42 + max((CGFloat(title.count) * 9.2).rounded(.up), 96) + 52 }

    private func groupTile(_ title: String) -> UKGlassTileView {
        var model = UKGlassTileModel(title: title, subtitle: "Off", symbol: "lightbulb", isActive: false, behavior: .perform("power"),
                                     actions: [TileActionItem(id: "power", verb: "Toggle", symbol: "power", phase: .ready, feedback: .momentary)],
                                     identifier: "tile")
        model.keepsLeadingGlyph = true
        model.stateCandidates = ["Off", "100%"]
        var environment = UKTileEnvironment()
        environment.layout = .row
        return UKGlassTileView(model: model, environment: environment)
    }

    func testGenericTileRailAndLeadingGlyphKeepTheirOwnLayout() {
        for leading in [false, true] {
            var model = UKGlassTileModel(title: "Generic", subtitle: "40", symbol: "circle", isActive: true, kind: .state)
            model.keepsLeadingGlyph = leading
            model.showsSwipeGrabber = true
            model.progress = 0.4
            let tile = UKGlassTileView(model: model)
            tile.frame = CGRect(x: 0, y: 0, width: 179, height: 90)
            tile.layoutIfNeeded()
            XCTAssertTrue(tile.face.content.showsSwipeGrabber)
            XCTAssertEqual(tile.face.content.level, 0.4)
        }
    }

    func testGenericSwipeGrabberAndZeroWordAreIndependentOfTheLightDefaults() throws {
        let config = UKTileSwipeConfig(swipe: TileSwipe(min: 0, max: 50, step: 5, detent: 10),
                                       format: "{value} units", zeroWord: "Minimum", showsBand: true, ticks: false, label: "position")
        let tile = UKGlassTileView(model: .init(title: "Generic", symbol: "circle", isActive: false, kind: .state))
        let controller = UKTileSwipeController(host: tile, config: config)
        tile.swipe = controller
        tile.frame = CGRect(x: 0, y: 0, width: 179, height: 90)
        tile.layoutIfNeeded()
        controller.shownValue = { 25 }
        var committed: [Double] = []
        controller.onCommit = { committed.append($0) }
        XCTAssertEqual(controller.text(0), "Minimum")
        XCTAssertEqual(controller.text(25), "25 units")
        XCTAssertEqual(controller.adjustHint, "Swipe up or down to adjust position.")
        XCTAssertEqual(controller.actionNoun, "Position")
        drag(controller, tile: tile, [0.5, 0.8])
        XCTAssertEqual(committed, [40])
    }

    func testGrabberDragRestoresSizeImmediatelyOnHoldWithoutConfiguring() throws {
        var model = UKGlassTileModel(title: "Generic", symbol: "circle", isActive: false, kind: .state)
        model.showsSwipeGrabber = true
        let tile = UKGlassTileView(model: model)
        tile.frame = CGRect(x: 0, y: 0, width: 370, height: 72)
        tile.layoutIfNeeded()
        let before = tile.configureCount
        XCTAssertEqual(try XCTUnwrap(tile.face.drawnSwipeGrabberFrame).size, CGSize(width: 11, height: 30))
        tile.showSwipeFrame(level: 0.5)
        XCTAssertTrue(tile.face.content.isSwiping)
        XCTAssertEqual(try XCTUnwrap(tile.face.drawnSwipeGrabberFrame).size, CGSize(width: 13, height: 36))
        XCTAssertEqual(tile.face.drawnSwipeGrabberAlpha, 1, accuracy: 0.01)
        tile.holdSwipeFrameUntilConfigure()
        XCTAssertFalse(tile.face.content.isSwiping)
        XCTAssertEqual(tile.face.drawnSwipeGrabberAlpha, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(tile.face.drawnSwipeGrabberFrame).size, CGSize(width: 11, height: 30))
        XCTAssertEqual(tile.face.drawnSwipeGrabberFrame?.minX, 169)
        XCTAssertEqual(tile.configureCount, before)
        tile.configure(model, animated: false)
        XCTAssertNil(tile.face.content.level)
    }

    /// The native minimum is two 12 pt paddings, the title measured at its 17 pt semibold (96 pt at least) and the 52 pt strip of the power disc:
    /// the disc carries the glyph, so there is no 42 pt glyph column. The Studio's `lightTileWidths` adds that column and estimates the title at
    /// 9.2 pt a character, so it asks for more than the app needs (a Studio finding, not a native one): it never asks for less.
    func testALightGroupTileReportsTheMinimumWidthItDrawsBy() throws {
        let short = groupTile("Lamp"), long = groupTile("Demo Long Generic Tile Name")
        XCTAssertGreaterThan(long.gridMinimumWidth, short.gridMinimumWidth)
        XCTAssertEqual(short.gridMinimumWidth, 24 + 42 + 96 + 52, accuracy: 1)
    }
}

@MainActor
final class UKGlassTileFaceViewTests: XCTestCase {
    private func face(width: CGFloat = 370, height: CGFloat = 72, trailing: CGFloat = 0, bottom: CGFloat = 0,
                      chevron: Bool = false, rtl: Bool = false, title: String = "Generic tile", subtitle: String? = "40%",
                      symbol: String = "lightbulb", hidesGlyph: Bool = false) -> UKGlassTileFaceView {
        var content = UKTileFaceContent(title: title, subtitle: subtitle, symbol: symbol, isActive: false)
        content.showsSwipeGrabber = true
        content.trailingInset = trailing
        content.bottomInset = bottom
        content.showsChevron = chevron
        content.hidesGlyph = hidesGlyph
        let face = UKGlassTileFaceView(content: content)
        face.semanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
        face.frame = CGRect(x: 0, y: 0, width: width, height: height)
        face.layoutIfNeeded()
        return face
    }

    private func level(_ level: Double?, on face: UKGlassTileFaceView) {
        var content = face.content
        content.level = level
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
    }

    func testGrabberFramesAtOffHalfAndFullMirrorAtEveryWidth() throws {
        for width: CGFloat in [170, 370] {
            for rtl in [false, true] {
                let face = face(width: width, trailing: 52, rtl: rtl)
                for (value, x) in [(0.0, 9.0), (0.5, width == 170 ? 38.5 : 138.5), (1.0, width - 81)] {
                    level(value, on: face)
                    let frame = try XCTUnwrap(face.drawnSwipeGrabberFrame)
                    XCTAssertEqual(frame.minX, rtl ? width - x - 11 : x, accuracy: 0.01)
                    XCTAssertEqual(frame.width, 11)
                    XCTAssertEqual(frame.height, 30)
                    XCTAssertEqual(frame.minY, 21)
                    XCTAssertEqual(frame.maxY, 51)
                }
            }
        }
    }

    func testConceptDTrackBoundsForInlineControlsChevronBelowAndRTL() {
        for (trailing, chevron, inset) in [(CGFloat(0), false, CGFloat(3)), (52, false, 64), (104, false, 116),
                                           (0, true, 40), (52, true, 84)] {
            for rtl in [false, true] {
                let face = face(trailing: trailing, chevron: chevron, rtl: rtl)
                let expected = CGRect(x: rtl ? inset : 3, y: 3, width: 370 - 3 - inset, height: 66)
                XCTAssertEqual(face.drawnSwipeTrackRect, expected)
            }
        }
        let below = face(bottom: 52)
        XCTAssertEqual(below.drawnSwipeTrackRect, CGRect(x: 3, y: 3, width: 364, height: 17))
        let narrow = face(width: 12, trailing: 104, rtl: true)
        XCTAssertEqual(narrow.drawnSwipeTrackRect, CGRect(x: 9, y: 3, width: 0, height: 66))
    }

    func testChevronOnlyAndBelowAccessoryKeepTheirSafeBounds() throws {
        let chevron = face(chevron: true)
        level(1, on: chevron)
        XCTAssertEqual(try XCTUnwrap(chevron.drawnSwipeGrabberFrame).minX, 313)
        let below = face(bottom: 52)
        level(1, on: below)
        let frame = try XCTUnwrap(below.drawnSwipeGrabberFrame)
        XCTAssertEqual(frame.minX, 350)
        XCTAssertEqual(frame.minY, 3.5)
        XCTAssertEqual(frame.height, 16)
        let narrow = face(width: 12)
        XCTAssertNil(narrow.drawnSwipeGrabberFrame)
    }

    func testTextKeepsNormalClearanceWithDiscAndWithChevronOnly() throws {
        for (trailing, chevron) in [(CGFloat(52), false), (0, true)] {
            let face = face(trailing: trailing, chevron: chevron)
            let title = try XCTUnwrap(HostedPage.descendants(of: face).compactMap { $0 as? UILabel }.first { $0.text == "Generic tile" })
            let with = title.frame.maxX
            var content = face.content
            content.showsSwipeGrabber = false
            face.apply(content, environment: face.environment, animated: false)
            face.layoutIfNeeded()
            XCTAssertEqual(title.frame.maxX - with, 0, accuracy: 0.01)
        }
    }

    func testGrabberHidesWhenUnavailableAndUsesHighContrastDragAlpha() throws {
        let face = face()
        let host = UIViewController()
        host.view.addSubview(face)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        host.view.traitOverrides.accessibilityContrast = .high
        XCTAssertTrue(HostedPage.until { face.traitCollection.accessibilityContrast == .high })
        level(0, on: face)
        XCTAssertTrue(face.drawnSwipeGrabberFrostedVisible)
        XCTAssertEqual(face.drawnSwipeGrabberFrostedAlpha, 0.16, accuracy: 0.01)
        XCTAssertEqual((face.swipeGrabberSprites[0].contents as! CGImage).width, (face.swipeGrabberSprites[1].contents as! CGImage).width)
        var content = face.content
        content.isSwiping = true
        face.apply(content, environment: face.environment, animated: false)
        XCTAssertEqual(face.drawnSwipeGrabberFrostedAlpha, 0.22, accuracy: 0.01)
        content.isUnavailable = true
        face.apply(content, environment: face.environment, animated: false)
        XCTAssertNil(face.drawnSwipeGrabberFrame)
    }

    func testGrabberHidesWhenNotAuthoredAndUsesTheRegularTileHeight() throws {
        let face = face(height: 72)
        var content = face.content
        content.showsSwipeGrabber = false
        face.apply(content, environment: face.environment, animated: false)
        XCTAssertNil(face.drawnSwipeGrabberFrame)
        content.showsSwipeGrabber = true
        face.apply(content, environment: face.environment, animated: false)
        let frame = try XCTUnwrap(face.drawnSwipeGrabberFrame)
        XCTAssertEqual(frame.height, 30)
        XCTAssertEqual(frame.minY, 21)
        XCTAssertEqual(frame.maxY, 51)
    }

    func testBandMirrorsAndTextWidthReservesTheSameClearance() {
        let rtl = face(rtl: true)
        let ltr = face()
        level(0.5, on: rtl)
        level(0.5, on: ltr)
        XCTAssertEqual(rtl.drawnBandFrame.minX, 185)
        XCTAssertEqual(ltr.drawnBandFrame.minX, 3)
        for chevron in [false, true] {
            var model = UKGlassTileModel(title: "Generic", symbol: "circle", isActive: false, behavior: chevron ? .navigate : .perform("power"),
                                         actions: chevron ? [] : [TileActionItem(id: "power", verb: "Toggle", symbol: "power", phase: .ready, feedback: .momentary)])
            model.stateCandidates = ["Off"]
            let plain = UKGlassTileView(model: model)
            model.showsSwipeGrabber = true
            let grabber = UKGlassTileView(model: model)
            XCTAssertEqual(grabber.gridMinimumWidth - plain.gridMinimumWidth, 0, accuracy: 0.01)
        }
    }

    func testInsetBandCornersAndSplitInkUseTheSamePhysicalEdge() throws {
        for rtl in [false, true] {
            let face = face(trailing: 52, rtl: rtl)
            var content = face.content
            content.family = .lights
            content.isActive = true
            face.apply(content, environment: face.environment, animated: false)
            level(0.5, on: face)
            let track = face.drawnSwipeTrackRect
            let band = face.drawnBandFrame
            let scale = face.traitCollection.displayScale
            let fill = (track.width / 2 * scale).rounded() / scale
            func rect(_ actual: CGRect?, _ expected: CGRect) {
                guard let actual else { XCTFail("missing frame"); return }
                XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.01)
                XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.01)
                XCTAssertEqual(actual.width, expected.width, accuracy: 0.01)
                XCTAssertEqual(actual.height, expected.height, accuracy: 0.01)
            }
            rect(band, CGRect(x: rtl ? track.maxX - fill : track.minX, y: 3, width: fill, height: 66))
            XCTAssertEqual(face.swipeBandCornerRadius, 19)
            XCTAssertEqual(face.swipeBandCornerCurve, .continuous)
            XCTAssertEqual(face.swipeBandMaskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner])
            XCTAssertFalse(face.swipeBandClipMasksToBounds)
            let edge = rtl ? band.minX : band.maxX
            let ink = face.swipeInkClipFrames
            rect(ink.band, CGRect(x: rtl ? edge : 0, y: 0, width: rtl ? 370 - edge : edge, height: 72))
            rect(ink.remainder, CGRect(x: rtl ? 0 : edge, y: 0, width: rtl ? edge : 370 - edge, height: 72))
            rect(ink.bandContent, CGRect(x: rtl ? -edge : 0, y: 0, width: 370, height: 72))
            rect(ink.remainderContent, CGRect(x: rtl ? 0 : -edge, y: 0, width: 370, height: 72))
            let clips = face.swipeGrabberClips
            let layers = try XCTUnwrap(face.layer.sublayers)
            for host in face.swipeInkHosts {
                for clip in clips { XCTAssertLessThan(try XCTUnwrap(layers.firstIndex { $0 === clip }), try XCTUnwrap(layers.firstIndex { $0 === host.layer })) }
            }
        }
        let plain = face()
        var content = plain.content
        content.showsSwipeGrabber = false
        content.family = .lights
        content.isActive = true
        content.level = 0.5
        plain.apply(content, environment: plain.environment, animated: false)
        plain.layoutIfNeeded()
        XCTAssertTrue(plain.swipeBandClipMasksToBounds)
        XCTAssertEqual(plain.drawnBandFrame, CGRect(x: 0, y: 0, width: 185, height: 72))
    }

    func testDynamicInkAndThreeGrabberRegimesUseRectangularScissors() throws {
        let face = face(title: "Generic tile", subtitle: "A longer subtitle", hidesGlyph: false)
        let zone = try XCTUnwrap(face.drawnContentInkRange)
        let title = try XCTUnwrap(HostedPage.descendants(of: face).compactMap { $0 as? UILabel }.first { $0.text == "Generic tile" })
        let subtitle = try XCTUnwrap(HostedPage.descendants(of: face).compactMap { $0 as? UILabel }.first { $0.text == "A longer subtitle" })
        let titleWidth = ceil(title.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: title.bounds.height)).width)
        let subtitleWidth = ceil(subtitle.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: subtitle.bounds.height)).width)
        XCTAssertEqual(zone.upperBound, title.frame.minX + max(titleWidth, subtitleWidth) + 6, accuracy: 0.01)
        func position(_ x: CGFloat) { level(Double((x - 3 + 16) / 364), on: face) }
        position(65)
        XCTAssertTrue(face.drawnSwipeGrabberFrostedVisible)
        XCTAssertFalse(face.drawnSwipeGrabberSharpVisible)
        XCTAssertFalse(face.drawnSwipeGrabberSplitActive)
        position(zone.upperBound - 4)
        XCTAssertTrue(face.drawnSwipeGrabberFrostedVisible)
        XCTAssertTrue(face.drawnSwipeGrabberSharpVisible)
        XCTAssertTrue(face.drawnSwipeGrabberSplitActive)
        let clips = face.swipeGrabberClips
        XCTAssertTrue(clips.allSatisfy { $0.masksToBounds && $0.cornerRadius == 0 && $0.mask == nil })
        XCTAssertEqual(clips[1].frame, CGRect(x: zone.lowerBound, y: 0, width: zone.upperBound - zone.lowerBound, height: 72))
        XCTAssertEqual(clips[0].frame, CGRect(x: zone.upperBound, y: 0, width: 370 - zone.upperBound, height: 72))
        position(zone.upperBound + 25)
        XCTAssertTrue(face.drawnSwipeGrabberSharpVisible)
        XCTAssertFalse(face.drawnSwipeGrabberFrostedVisible)
        XCTAssertFalse(face.drawnSwipeGrabberSplitActive)
        XCTAssertFalse(clips[0].masksToBounds)
        let ticker = UKTickerLabel("A very long generic ticker title", textStyle: .subheadline)
        ticker.frame = CGRect(x: 0, y: 0, width: 35, height: 20)
        ticker.layoutIfNeeded()
        XCTAssertEqual(ticker.renderedTextWidth, 35)
        ticker.text = "I"
        ticker.layoutIfNeeded()
        XCTAssertLessThan(ticker.renderedTextWidth, 35)
        ticker.frame = .zero
        XCTAssertEqual(ticker.renderedTextWidth, 0)
    }

    func testDragKeepsMeasuredInkUntilTheReleaseLayout() throws {
        let face = face(title: "", subtitle: "I", hidesGlyph: true)
        let rest = try XCTUnwrap(face.drawnContentInkRange)
        var content = face.content
        content.isSwiping = true
        content.subtitle = "A much longer subtitle"
        content.level = 0.2
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertEqual(face.drawnContentInkRange, rest)
        content.isSwiping = false
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertGreaterThan(try XCTUnwrap(face.drawnContentInkRange).upperBound, rest.upperBound)
    }

    func testGrabberPolarityAndNoLiveTileEffects() throws {
        let dark = face()
        level(0.2, on: dark)
        XCTAssertTrue(dark.drawnSwipeGrabberFrostedVisible)
        XCTAssertLessThanOrEqual(dark.drawnSwipeGrabberFrostedAlpha, 0.30)
        var content = dark.content
        content.isSwiping = true
        dark.apply(content, environment: dark.environment, animated: false)
        dark.layoutIfNeeded()
        XCTAssertEqual(dark.drawnSwipeGrabberFrostedAlpha, 0.30, accuracy: 0.01)
        let warm = face()
        var warmContent = warm.content
        warmContent.family = .lights
        warmContent.isActive = true
        warmContent.level = 0.3
        warm.apply(warmContent, environment: warm.environment, animated: false)
        warm.layoutIfNeeded()
        XCTAssertTrue(warm.drawnSwipeGrabberFrostedVisible)
        XCTAssertGreaterThanOrEqual(warm.drawnSwipeGrabberFrostedAlpha, 0.55)
        warmContent.isSwiping = true
        warm.apply(warmContent, environment: warm.environment, animated: false)
        warm.layoutIfNeeded()
        XCTAssertEqual(warm.drawnSwipeGrabberFrostedAlpha, 0.72, accuracy: 0.01)
        let light = face()
        let host = UIViewController()
        host.view.addSubview(light)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        window.overrideUserInterfaceStyle = .light
        XCTAssertTrue(HostedPage.until { light.traitCollection.userInterfaceStyle == .light })
        var environment = light.environment
        environment.surface = .sheet
        light.apply(light.content, environment: environment, animated: false)
        light.layoutIfNeeded()
        level(0.2, on: light)
        XCTAssertEqual(light.drawnSwipeGrabberFrostedAlpha, 0.62, accuracy: 0.01)
        func inspect(_ layer: CALayer) {
            XCTAssertNil(layer.mask)
            XCTAssertFalse(layer.shouldRasterize)
            XCTAssertEqual(layer.shadowOpacity, 0)
            XCTAssertNotEqual(String(describing: type(of: layer)), "CABackdropLayer")
            for child in layer.sublayers ?? [] { inspect(child) }
        }
        inspect(light.layer)
        XCTAssertFalse(HostedPage.descendants(of: light).contains { $0 is UIVisualEffectView })
    }

    func testTwentyPercentLitRemainderUsesDisjointInkAndGround() throws {
        for rtl in [false, true] {
            let face = face(rtl: rtl)
            var content = face.content
            content.family = .lights
            content.isActive = true
            content.level = 0.2
            face.apply(content, environment: face.environment, animated: false)
            face.layoutIfNeeded()
            XCTAssertTrue(face.isSplitInkActive)
            let host = try XCTUnwrap(face.bandInkHostFrame)
            let scale = face.traitCollection.displayScale
            let fill = (face.drawnSwipeTrackRect.width * 0.2 * scale).rounded() / scale
            XCTAssertEqual(host.width, 3 + fill, accuracy: 0.01)
            XCTAssertEqual(host.minX, rtl ? 370 - 3 - fill : 0, accuracy: 0.01)
            XCTAssertNotNil(face.drawnGroundColor)
            XCTAssertNotNil(face.drawnBandColor)
            XCTAssertEqual(face.drawnSwipeGrabberAlpha, 0.62, accuracy: 0.01)
            content.isDisabled = true
            face.apply(content, environment: face.environment, animated: false)
            face.layoutIfNeeded()
            XCTAssertFalse(face.isSplitInkActive)
            XCTAssertNil(face.drawnBandColor)
            XCTAssertNil(face.drawnSwipeGrabberFrame)
            XCTAssertEqual(face.drawnGlyphAlpha, 0.5, accuracy: 0.01)
        }
    }

    func testCustomGroundAndDisabledGroundNeverLeakIntoAnError() {
        let face = face()
        var content = face.content
        content.offFill = AppearanceFill(0xD1D1D6)
        content.disabledFill = AppearanceFill(0x3A3A3C)
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        let off = face.drawnGroundColor
        content.isDisabled = true
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertNotEqual(face.drawnGroundColor, off)
        content.isError = true
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertNotEqual(face.drawnGroundColor, off)
        XCTAssertNil(face.drawnBandColor)
    }

    func testPartialLitArcUsesRestInkAndFullLitArcUsesTheBandInk() throws {
        var model = UKGlassTileModel(title: "Lamp", symbol: "lightbulb", family: .lights, isActive: true, behavior: .perform("power"),
                                     actions: [TileActionItem(id: "power", verb: "Toggle", symbol: "power", phase: .ready, feedback: .momentary)])
        model.progress = 0.2
        let tile = UKGlassTileView(model: model)
        let disc = try XCTUnwrap(HostedPage.descendants(of: tile).compactMap { $0 as? UKTileActionDisc }.first)
        XCTAssertEqual(disc.arcTint, UIColor(HassRGB.white))
        tile.showSwipeFrame(level: 1)
        XCTAssertEqual(disc.arcTint, UIColor(LitTile.inkToken))
        tile.showSwipeFrame(level: 0.2)
        XCTAssertEqual(disc.arcTint, UIColor(HassRGB.white))
    }

    func testSwipeableInlineDiscsStayOnTheRestingGround() throws {
        for swipe in [false, true] {
            var model = UKGlassTileModel(title: "Generic", symbol: "lightbulb", family: .lights, isActive: true,
                                         behavior: .perform("power"), actions: [TileActionItem(id: "power", verb: "Toggle", symbol: "power", phase: .ready, feedback: .momentary)])
            model.progress = 0.5
            model.showsSwipeGrabber = swipe
            let tile = UKGlassTileView(model: model)
            tile.frame = CGRect(x: 0, y: 0, width: 370, height: 72)
            tile.layoutIfNeeded()
            let disc = try XCTUnwrap(HostedPage.descendants(of: tile).compactMap { $0 as? UKTileActionDisc }.first)
            let expected = TileActionInk.resolveTokens(face: swipe ? .dark : .lit, isOn: false, family: .lights)
            XCTAssertEqual(disc.backgroundColor, UIColor(expected.disc))
            tile.showSwipeFrame(level: 1)
            XCTAssertEqual(disc.backgroundColor, UIColor(expected.disc))
        }
    }

    func testDragFromZeroPositionsNewlyCreatedBandInkViewsAndKeepsBoundedFullChevronOnRestInk() throws {
        let face = face(trailing: 0, chevron: true, title: "Generic", subtitle: nil)
        var content = face.content
        content.family = .lights
        content.isActive = true
        content.level = 0
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertFalse(face.isSplitInkActive)
        XCTAssertEqual(face.subtitleFrame.height, 0, accuracy: 0.5)
        let restZone = try XCTUnwrap(face.drawnContentInkRange)
        // Enter a drag directly from 0% introducing a much wider subtitle (`nil -> non-empty`) so both `ensureBandInk()` and subtitle layout run while `isSwiping == true`.
        content.isSwiping = true
        content.subtitle = "A much longer drag subtitle"
        content.level = 0.4
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertTrue(face.isSplitInkActive)
        XCTAssertGreaterThan(face.subtitleFrame.height, 0)
        XCTAssertEqual(face.drawnContentInkRange, restZone)
        let bandHost = try XCTUnwrap(face.swipeInkHosts.last)
        let bandLabels = HostedPage.descendants(of: bandHost).compactMap { $0 as? UILabel }
        XCTAssertEqual(bandLabels.count, 2)
        for label in bandLabels { XCTAssertGreaterThan(label.frame.width, 0) }
        // Releasing with the exact same subtitle must still refresh the deferred ink range.
        content.isSwiping = false
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertGreaterThan(try XCTUnwrap(face.drawnContentInkRange).upperBound, restZone.upperBound)
        // At 100% fill on a bounded track with a chevron, split ink remains active at `track.maxX` so the chevron outside stays on resting ink.
        content.subtitle = "100%"
        content.level = 1.0
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertTrue(face.isSplitInkActive)
        let bandClip = try XCTUnwrap(face.bandInkHostFrame)
        XCTAssertEqual(bandClip.maxX, face.drawnSwipeTrackRect.maxX, accuracy: 0.5)
        let restHost = try XCTUnwrap(face.swipeInkHosts.first)
        let restChevron = try XCTUnwrap(HostedPage.descendants(of: restHost).compactMap { $0 as? UIImageView }.last)
        XCTAssertGreaterThan(restChevron.tintColor?.ukRGBA.r ?? 0, 0.85)
    }

    func testPartialToFullLevelAnimationKeepsBandInkVisibleUntilCompletion() {
        UKMotion.reduceMotionOverride = false
        defer { UKMotion.reduceMotionOverride = nil }
        let face = face()
        let host = UIViewController()
        host.view.addSubview(face)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        window.overrideUserInterfaceStyle = .dark
        var content = face.content
        content.family = .lights
        content.isActive = true
        content.level = 0.2
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertNotNil(face.bandInkHostFrame)
        content.level = 1.0
        face.apply(content, environment: face.environment, animated: true)
        XCTAssertNotNil(face.bandInkHostFrame, "band ink stays visible while partial-to-full level animation runs")
        XCTAssertTrue(HostedPage.until { face.bandInkHostFrame == nil }, "band ink hides once animation finishes")
    }

    func testNonFilledTintedBandOverLightCustomGroundUsesNeutralBandInk() throws {
        let face = face()
        let host = UIViewController()
        host.view.addSubview(face)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        window.overrideUserInterfaceStyle = .dark
        var content = face.content
        content.isActive = true
        content.family = nil
        content.tint = .systemBlue
        content.offFill = AppearanceFill(0xF4F4F6)
        content.level = 0.5
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertTrue(face.isSplitInkActive)
        XCTAssertEqual(face.drawnTitleColor, UIColor(LitTile.inkToken))
        XCTAssertEqual(try XCTUnwrap(face.drawnBandTitleColor), UIColor(HassRGB.white))
        content.level = 1.0
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        XCTAssertFalse(face.isSplitInkActive)
        XCTAssertEqual(face.drawnTitleColor, UIColor(HassRGB.white))
    }

    func testSoftFillInkOnPartialColoredTileLeavesLightRemainderDark() throws {
        let face = face()
        let host = UIViewController()
        host.view.addSubview(face)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        window.overrideUserInterfaceStyle = .light
        XCTAssertTrue(HostedPage.until { face.traitCollection.userInterfaceStyle == .light })
        var env = face.environment
        env.surface = .sheet
        var content = face.content
        content.isActive = true
        content.fillRGB = 0x3B82F6
        content.softFillInk = true
        content.level = 0.2
        face.apply(content, environment: env, animated: false)
        face.layoutIfNeeded()
        XCTAssertTrue(face.isSplitInkActive)
        let remainder = face.drawnStateLineColor.resolvedColor(with: face.traitCollection).ukRGBA
        XCTAssertLessThan(remainder.r, 0.5, "remainder subtitle stays dark on a light sheet")
        let bandLine = try XCTUnwrap(face.drawnBandStateLineColor).resolvedColor(with: face.traitCollection).ukRGBA
        XCTAssertGreaterThan(bandLine.r, 0.9, "band subtitle keeps soft white ink over the colored fill")
        XCTAssertEqual(bandLine.a, AuthoredTileInk.softFillInkOpacity, accuracy: 0.02)
    }

    func testExternalLevelGlideSpansBothInkEdgesAndSurvivesScheduledLayout() throws {
        UKMotion.reduceMotionOverride = false
        defer { UKMotion.reduceMotionOverride = nil }
        // Empty symbol leaves leading space (`x = 54`) before the short title so `0% -> 100%` crosses BOTH ink-zone edges.
        let face = face(title: "Hi", subtitle: nil, symbol: "", hidesGlyph: false)
        let host = UIViewController()
        host.view.addSubview(face)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        var content = face.content
        content.family = .lights
        content.isActive = true
        content.level = 0.05
        face.apply(content, environment: face.environment, animated: false)
        face.layoutIfNeeded()
        let zone = try XCTUnwrap(face.drawnContentInkRange)
        XCTAssertGreaterThan(zone.lowerBound, 14)
        XCTAssertLessThan(zone.upperBound, 200)
        // Trigger an animated external level change spanning both ink edges, then immediately run a scheduled layout pass.
        content.level = 0.95
        face.apply(content, environment: face.environment, animated: true)
        face.setNeedsLayout()
        face.layoutIfNeeded()
        let leadingSharp = try XCTUnwrap(face.layer.sublayers?.first { $0.name == "swipe-grabber-sharp-leading" })
        XCTAssertFalse(leadingSharp.isHidden, "leading sharp clip stays active during double-edge glide even after scheduled layout")
        XCTAssertEqual(leadingSharp.frame, CGRect(x: 0, y: 0, width: zone.lowerBound, height: 72))
        XCTAssertTrue(face.drawnSwipeGrabberSharpVisible)
        XCTAssertTrue(face.drawnSwipeGrabberFrostedVisible)
        XCTAssertEqual(face.swipeGrabberClips[1].frame, CGRect(x: zone.lowerBound, y: 0, width: zone.upperBound - zone.lowerBound, height: 72))
        XCTAssertEqual(face.swipeGrabberClips[0].frame, CGRect(x: zone.upperBound, y: 0, width: 370 - zone.upperBound, height: 72))
        // Once the glide completes, resting 1-layer optimization hides the leading sharp clip and frosted clip.
        XCTAssertTrue(HostedPage.until { leadingSharp.isHidden && !face.drawnSwipeGrabberFrostedVisible && face.drawnSwipeGrabberSharpVisible })
    }
}

extension UKHostedTileSwipeTests {
    func testTwoLongNamedLightGroupTilesDoNotWrapOnAnyFamilyWidth() throws {
        for width in [364.0, 393.0, 834.0] {
            let host = UIViewController()
            let window = HostedPage.show(host)
            defer { window.isHidden = true }
            let grid = UKDynamicGridView()
            host.view.addSubview(grid)
            let names = ["Demo Long Generic Tile Name", "Another Demo Generic Tile"]
            let tiles = names.map(groupTile)
            grid.regroupItems(tiles.map { UKGridItem($0) })
            grid.frame = CGRect(x: 0, y: 100, width: width, height: grid.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
            grid.layoutIfNeeded()
            let single = groupTile("Lamp").gridHeight(forWidth: 300)
            for tile in tiles {
                XCTAssertGreaterThanOrEqual(tile.frame.width + 0.5, tile.gridMinimumWidth, "the grid gave the tile the width it asked for (\(width))")
                XCTAssertEqual(tile.gridHeight(forWidth: tile.frame.width), single, accuracy: 1, "the name stays on one line (\(width))")
            }
        }
    }
}
