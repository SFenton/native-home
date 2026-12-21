@testable import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

private struct HostedWeatherFixtureError: Error {}

@MainActor
struct HostedWeatherCollectionPage {
    let renderer: UKServerUIRenderer
    let page: UKServerUIPage
    let collection: UKServerUICollectionView
    let scroll: UIScrollView
    let atmosphere: UKWeatherAtmosphereView
    let window: UIWindow

    static func show(size: CGSize = CGSize(width: 393, height: 852)) throws -> HostedWeatherCollectionPage {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var root = try ServerUIRendererFixture.json()
        let records = try JSONDecoder().decode(
            JSONValue.self,
            from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIRecordsFixture.json"))
        )
        guard case .object(var collectionJSON) = try XCTUnwrap(records["components"]?.array?.first),
              case .object(var props) = collectionJSON["props"] else {
            throw HostedWeatherFixtureError()
        }
        props["template"] = .string("recipes")
        collectionJSON["props"] = .object(props)
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        sources.append(.object([
            "id": .string("source-weather-ground"), "kind": .string("model"), "model": .string("home-weather@1"),
            "inputs": .object([
                "weatherEntityId": .object(["type": .string("literal"), "value": .string("weather.demo_home")]),
                "sunEntityId": .object(["type": .string("literal"), "value": .string("sun.demo_sun")]),
                "units": .string("source@1"),
            ]),
        ]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        root = try ServerUIRendererFixture.changing(
            root, path: "/document/modals/0/layout/ground",
            to: .object(["type": .string("scene"), "preset": .string("weather-atmosphere@1"), "sourceId": .string("source-weather-ground")])
        )
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals/0/presentation/appearance", to: .string("dark"))
        root = try ServerUIRendererFixture.changing(
            root, path: "/document/modals/0/components", to: .array([.object(collectionJSON)])
        )
        let capabilities = Set(
            try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string)
                + ["sh.collection@1", "sh.home-weather@1", "sh.surface-ground@1"]
        )
        root = try ServerUIRendererFixture.changing(
            root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string))
        )
        let publication = try ServerUIRendererFixture.publication(root)
        let store = EntityStore()
        store.replaceAll([
            EntityState(entityId: "weather.demo_home", state: "rainy"),
            EntityState(entityId: "sun.demo_sun", state: "above_horizon"),
        ])
        let source = ServerUIRecordFixtureSource(recipes: true, recipeCount: 12)
        let reader = ServerUIWeatherReader(entityIds: ["weather.demo_home"]) { entity, _ in
            .object([entity: .object(["forecast": .array([])])])
        }
        let renderer = try UKServerUIRenderer(
            publication: publication,
            context: UKContext(store: store),
            backdrop: ServerUIRendererFixture.backdrop(),
            records: UKServerUIRecords(collections: ["demo-items": source]),
            weatherReader: reader
        )
        let window = HostedPage.show(renderer, size: HostedPage.inScene(size))
        let rootPage = try ServerUIRendererFixture.root(renderer)
        try renderer.perform(.present(modalId: "modal-swatch", arguments: .init(), ifPresented: .reject), from: rootPage)
        guard HostedPage.until(6, {
            renderer.modal?.topViewController is UKServerUIPage && renderer.modal?.transitionCoordinator == nil
        }) else { throw HostedWeatherFixtureError() }
        let page = try XCTUnwrap(renderer.modal?.topViewController as? UKServerUIPage)
        let collection = try XCTUnwrap(page.nodes["record-list"]?.view as? UKServerUICollectionView)
        let scroll = try XCTUnwrap(collection.scrollerView)
        guard page.pageScroll === scroll, HostedPage.until(5, { scroll.window != nil }) else {
            throw HostedWeatherFixtureError()
        }
        return try HostedWeatherCollectionPage(
            renderer: renderer,
            page: page,
            collection: collection,
            scroll: scroll,
            atmosphere: XCTUnwrap(page.weatherAtmosphere),
            window: window
        )
    }
}

/// The weather card's small drawn parts: the gauge rail that glides to a new range, the wind compass that turns the short way round,
/// and the measuring of the chart, gauge, arc and tile the sheet lays out.
@MainActor
final class UKHostedSharedWeatherViewsTests: XCTestCase {
    private func hosted(_ view: UIView, size: CGSize = CGSize(width: 300, height: 200)) -> UIWindow {
        let host = UIViewController()
        host.view.addSubview(view)
        view.frame = CGRect(origin: .zero, size: size)
        let window = HostedPage.show(host, size: size)
        host.view.layoutIfNeeded()
        return window
    }

    func testTheAtmosphereIsAXHiddenNoninteractiveAndUpdatesItsLayerInPlace() throws {
        let atmosphere = UKWeatherAtmosphereView(scene: .sunny)
        let gradient = try XCTUnwrap(atmosphere.layer.sublayers?.first as? CAGradientLayer)
        let window = hosted(atmosphere, size: CGSize(width: 320, height: 640))
        defer { window.isHidden = true }

        XCTAssertFalse(atmosphere.isAccessibilityElement)
        XCTAssertTrue(atmosphere.accessibilityElementsHidden)
        XCTAssertFalse(atmosphere.isUserInteractionEnabled)
        XCTAssertNil(atmosphere.hitTest(CGPoint(x: 160, y: 320), with: nil))
        XCTAssertEqual(atmosphere.baseColor, UIColor(WeatherAtmosphereStyle.palette(for: .sunny).bottom))
        XCTAssertEqual((gradient.colors as? [CGColor])?.first, UIColor(WeatherAtmosphereStyle.palette(for: .sunny).top).cgColor)

        atmosphere.configure(scene: .night)
        XCTAssertEqual(atmosphere.scene, .night)
        XCTAssertTrue(atmosphere.layer.sublayers?.first === gradient)
        XCTAssertEqual(atmosphere.baseColor, UIColor(WeatherAtmosphereStyle.palette(for: .night).bottom))
        XCTAssertEqual((gradient.colors as? [CGColor])?.first, UIColor(WeatherAtmosphereStyle.palette(for: .night).top).cgColor)
    }

    /// The authored glow remains visible, fades toward its radius, and stays inside the stock ellipse instead of painting the
    /// rectangular corner of a `CAGradientLayer`.
    func testSunnyAtmosphereGlowHasAVisibleFalloffAndAnEllipticalEdge() throws {
        let size = CGSize(width: 320, height: 640)
        let atmosphere = UKWeatherAtmosphereView(scene: .sunny)
        let window = hosted(atmosphere, size: size)
        defer { window.isHidden = true }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let base = try luminance(in: image, at: CGPoint(x: 20, y: 20))
        let core = try luminance(in: image, at: CGPoint(x: 310, y: 20)) - base
        let falloff = try luminance(in: image, at: CGPoint(x: 270, y: 20)) - base

        XCTAssertGreaterThan(core, 12, "the glow is present rather than merely avoiding the seam")
        XCTAssertGreaterThan(falloff, 4, "the inner part of the glow still lightens the sky")
        XCTAssertGreaterThan(core, falloff, "the glow fades away from its center")

        let seamPoints = [CGPoint(x: 178, y: 5), CGPoint(x: 178, y: 10), CGPoint(x: 178, y: 16)]
        let seam = try seamPoints.map { try luminance(in: image, at: $0) }.reduce(0, +) / Double(seamPoints.count)
        let seamReference = try seamPoints.map { try luminance(in: image, at: CGPoint(x: 20, y: $0.y)) }
            .reduce(0, +) / Double(seamPoints.count)
        XCTAssertLessThan(abs(seam - seamReference), 1, "the elliptical clip leaves its rectangular corner at the base color")
    }

    func testRainWithPausedContinuousMotionKeepsFiveStaticCompositorPaths() throws {
        let previous = UKDesign.animationsPaused
        UKDesign.animationsPaused = true
        defer { UKDesign.animationsPaused = previous }

        let atmosphere = UKWeatherAtmosphereView(scene: .rain)
        let window = hosted(atmosphere, size: CGSize(width: 320, height: 640))
        defer { window.isHidden = true }
        let decoration = try XCTUnwrap(atmosphere.subviews.first)

        XCTAssertFalse(decoration.isHidden)
        let falls = decoration.layer.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        XCTAssertEqual(falls.count, 5)
        XCTAssertTrue(falls.allSatisfy { $0.path != nil && $0.animation(forKey: "fall") == nil })
    }

    func testHostedCollectionScrollLifecyclePausesRainAndResumesAfterReappearance() throws {
        let previousPause = UKDesign.animationsPaused
        let previousReduce = UKMotion.reduceMotionOverride
        UKDesign.animationsPaused = false
        UKMotion.reduceMotionOverride = false
        defer {
            UKDesign.animationsPaused = previousPause
            UKMotion.reduceMotionOverride = previousReduce
        }

        let hosted = try HostedWeatherCollectionPage.show()
        defer { hosted.window.isHidden = true }
        let decoration = try XCTUnwrap(hosted.atmosphere.subviews.first)
        func rainPaths() -> [CAShapeLayer] {
            decoration.layer.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        }
        let falls = rainPaths()
        let delegate = try XCTUnwrap(hosted.scroll.delegate)
        let recordController = try XCTUnwrap(hosted.collection.recordController)
        XCTAssertTrue(delegate === recordController, "the collection keeps its selection, prefetch and reuse delegate")
        XCTAssertTrue(hosted.page.pageScroll === hosted.scroll, "the page follows the collection's real scroller")

        XCTAssertEqual(falls.count, 5)
        XCTAssertTrue(HostedPage.until { falls.allSatisfy { $0.animation(forKey: "fall") != nil } })
        let initialDraws = decoration.layer.sublayers?.count
        delegate.scrollViewWillBeginDragging?(hosted.scroll)
        XCTAssertTrue(falls.allSatisfy { $0.animation(forKey: "fall") == nil }, "the scroll lifecycle pauses all compositor paths")
        XCTAssertEqual(decoration.layer.sublayers?.count, initialDraws, "scrolling changes no layers")

        delegate.scrollViewDidEndDragging?(hosted.scroll, willDecelerate: false)
        XCTAssertTrue(falls.allSatisfy { $0.animation(forKey: "fall") != nil }, "idle scroll resumes the same paths")

        delegate.scrollViewWillBeginDragging?(hosted.scroll)
        try hosted.renderer.perform(
            .push(.init(pageId: "page-echo", arguments: .init(), origin: .sender, duplicate: .reuseNearest)),
            from: hosted.page
        )
        XCTAssertTrue(HostedPage.until(6, {
            (hosted.renderer.modal?.topViewController as? UKServerUIPage)?.surfaceID == "page-echo"
                && hosted.atmosphere.isHidden
        }), "the weather page detaches behind the pushed page")
        XCTAssertTrue(falls.allSatisfy { $0.animation(forKey: "fall") == nil }, "the detached ground is still")

        delegate.scrollViewDidEndDecelerating?(hosted.scroll)
        XCTAssertTrue(hosted.atmosphere.isHidden)
        XCTAssertTrue(falls.allSatisfy { $0.animation(forKey: "fall") == nil }, "a late end event cannot resume a detached ground")

        let detail = try XCTUnwrap(hosted.renderer.modal?.topViewController as? UKServerUIPage)
        try hosted.renderer.perform(.back, from: detail)
        XCTAssertTrue(HostedPage.until(6, {
            // Going off-screen clears decoration; check the paths that are installed now.
            let visiblePaths = rainPaths()
            return hosted.renderer.modal?.topViewController === hosted.page
                && !hosted.atmosphere.isHidden
                && visiblePaths.count == 5
                && visiblePaths.allSatisfy { $0.animation(forKey: "fall") != nil }
        }), "the same page resumes when it reappears and the real scroller is idle")
    }

    func testReduceMotionKeepsRainStatic() throws {
        let previous = UKMotion.reduceMotionOverride
        UKMotion.reduceMotionOverride = true
        defer { UKMotion.reduceMotionOverride = previous }

        let atmosphere = UKWeatherAtmosphereView(scene: .snow)
        let window = hosted(atmosphere, size: CGSize(width: 320, height: 640))
        defer { window.isHidden = true }
        let decoration = try XCTUnwrap(atmosphere.subviews.first)
        let falls = decoration.layer.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []

        XCTAssertEqual(falls.count, 5)
        XCTAssertTrue(falls.allSatisfy { $0.path != nil && $0.animation(forKey: "fall") == nil })
    }

    private func luminance(in image: UIImage, at point: CGPoint) throws -> Double {
        let cgImage = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(
            cgImage,
            in: CGRect(
                x: -point.x,
                y: point.y - CGFloat(cgImage.height),
                width: CGFloat(cgImage.width),
                height: CGFloat(cgImage.height)
            )
        )
        return 0.2126 * Double(pixel[0]) + 0.7152 * Double(pixel[1]) + 0.0722 * Double(pixel[2])
    }

    func testTheRailMovesItsMarkerWhenTheRangeChangesAndSnapsWhenMotionIsReduced() {
        let rail = UKWeatherRailView(tone: .temperature, range: WeatherRailRange(markerPercent: 10, rangeSizePercent: 20, rangeStartPercent: 30))
        let window = hosted(rail, size: CGSize(width: 200, height: 12))
        defer { window.isHidden = true }
        let marker = rail.subviews.last!
        let before = marker.frame.midX
        rail.update(WeatherRailRange(markerPercent: 90, rangeSizePercent: 20, rangeStartPercent: 30))
        HostedPage.wait(0.5)
        XCTAssertGreaterThan(marker.frame.midX, before + 50, "the marker glides to 90 percent")
        let detached = UKWeatherRailView(tone: .uv, range: WeatherRailRange(markerPercent: 90, rangeSizePercent: 20, rangeStartPercent: 30))
        detached.frame = CGRect(x: 0, y: 0, width: 200, height: 12)
        detached.layoutIfNeeded()
        let detachedMarker = detached.subviews.last!
        detached.update(WeatherRailRange(markerPercent: 5, rangeSizePercent: 0, rangeStartPercent: 0))
        XCTAssertLessThan(detachedMarker.frame.midX, 40, "a rail that is not on screen is placed at once")
        XCTAssertEqual(rail.intrinsicContentSize, CGSize(width: 48, height: 12))
    }

    func testTheCompassHidesItsNeedleWithoutADirectionAndTurnsTheShortWayRound() throws {
        let compass = UKWeatherCompassView(sourceDegrees: 350)
        let window = hosted(compass, size: CGSize(width: 140, height: 140))
        defer { window.isHidden = true }
        let dial = compass.face
        XCTAssertTrue(dial.isNeedleShown)
        XCTAssertEqual(dial.shownLetters, ["N", "E", "S", "W"])
        compass.update(sourceDegrees: 10)
        HostedPage.wait(0.4)
        XCTAssertEqual(dial.needleDegrees, 10, accuracy: 1.5, "350 to 10 turns 20 degrees, ending at 10")
        XCTAssertEqual(try XCTUnwrap(dial.turned), 370, accuracy: 0.01, "unwrapped: 20 on, not 340 back")
        let off = UKWeatherCompassView(sourceDegrees: 20)
        off.frame = CGRect(x: 0, y: 0, width: 140, height: 140)
        off.layoutIfNeeded()
        off.update(sourceDegrees: 200)
        XCTAssertEqual(abs(off.face.needleDegrees), 160, accuracy: 1.5, "off screen the needle is placed at once, the short way")
        XCTAssertEqual(off.face.animatedTurns, 0)
        compass.update(sourceDegrees: nil)
        XCTAssertFalse(dial.isNeedleShown, "no direction hides the needle")
        XCTAssertEqual(dial.shownLetters, ["N", "S"], "and drops E and W")
        compass.update(sourceDegrees: nil)
        XCTAssertFalse(dial.isNeedleShown)
    }

    func testTheCompassIsTheScaledSizeAndTheSameDialAnAuthorWouldWrite() {
        let compass = UKWeatherCompassView(sourceDegrees: 90)
        let window = hosted(compass, size: CGSize(width: 300, height: 200))
        defer { window.isHidden = true }
        XCTAssertEqual(compass.intrinsicContentSize, CGSize(width: 104, height: 104), "104 pt at the default text size")
        XCTAssertEqual(compass.face.dial, WeatherDialSpecs.compass())
        XCTAssertEqual(compass.face.dialFrame.width, 104, accuracy: 0.5)
        let needle = compass.face.placed?.needle
        XCTAssertEqual(needle?.rotation, 90)
        XCTAssertEqual(needle?.angle, 0)
        XCTAssertTrue(compass.sizeThatFits(CGSize(width: 300, height: 300)).width >= 104)
    }

    func testTheChartGaugeArcAndTileMeasureThemselvesForTheirGrid() {
        let chart = UKWeatherBarChartView(values: [10, nil, 40], domain: 50, axisLabels: ("50%", "25%", "0%"), hourLabels: ["1p", "2p", "3p"], tint: .systemBlue)
        let chartHeight = chart.gridHeight(forWidth: 280)
        XCTAssertGreaterThan(chartHeight, 76, "the plot plus its hour row")
        XCTAssertEqual(chart.sizeThatFits(CGSize(width: 280, height: 0)), CGSize(width: 280, height: chartHeight))

        let arc = UKWeatherSunArcView(percent: 40)
        XCTAssertEqual(arc.gridHeight(forWidth: 300), 96, "capped at 200 pt wide, 100:48")
        XCTAssertEqual(arc.sizeThatFits(CGSize(width: 300, height: 0)), CGSize(width: 200, height: 96))

        let gauge = UKWeatherPressureGaugeView(percent: 40, value: "1013", unit: "hPa")
        XCTAssertEqual(gauge.gridHeight(forWidth: 140), 100, accuracy: 0.001, "1.4 : 1")
        XCTAssertEqual(gauge.sizeThatFits(CGSize(width: 140, height: 0)).height, 100, accuracy: 0.001)

        gauge.heightAnchor.constraint(equalToConstant: 100).isActive = true
        let tile = UKWeatherTileView(title: "Pressure", symbol: "gauge", label: "Pressure", identifier: "t", value: "1013 hPa", content: gauge)
        XCTAssertEqual(tile.accessibilityLabel, "Pressure")
        XCTAssertEqual(tile.accessibilityValue, "1013 hPa")
        XCTAssertGreaterThan(tile.gridHeight(forWidth: 180), 100)
        XCTAssertEqual(tile.sizeThatFits(CGSize(width: 180, height: 0)).height, tile.gridHeight(forWidth: 180))
    }

    func testTheBarometerDrawsThroughTheDialWithItsValueAndUnitWhereTheHandBuiltViewPutThem() {
        let gauge = UKWeatherPressureGaugeView(percent: 40, value: "1013", unit: "hPa")
        let window = hosted(gauge, size: CGSize(width: 140, height: 100))
        defer { window.isHidden = true }
        let dial = gauge.face
        XCTAssertEqual(dial.dial, WeatherDialSpecs.barometer(hasUnit: true))
        XCTAssertEqual(dial.placed?.ticks.count, 49)
        XCTAssertNotNil(dial.placed?.lit)
        XCTAssertEqual(dial.centerLines.map(\.accessibilityLabel), ["1013", "hPa"])
        let block = dial.centerLines[0].frame.minY ... dial.centerLines[1].frame.maxY
        XCTAssertEqual((block.lowerBound + block.upperBound) / 2, 100 / 2 + 4, accuracy: 0.01, "half the height down and 4 pt: production's place, not the ring's 0.56")
        let bare = UKWeatherPressureGaugeView(percent: 40, value: "30.1", unit: nil)
        let bareWindow = hosted(bare, size: CGSize(width: 140, height: 100))
        defer { bareWindow.isHidden = true }
        XCTAssertEqual(bare.face.centerLines.count, 1, "no unit, no second line")
    }

    /// Production's arithmetic, `top = (height - total) / 2 + 4` with each line's height rounded up, at two widths and an accessibility text size.
    func testTheBarometerTextTopIsProductionsAtTwoWidthsAndAnAccessibilitySize() {
        for (width, category) in [(93.0, UIContentSizeCategory.large), (140, .large), (140, .accessibilityExtraExtraExtraLarge)] {
            let gauge = UKWeatherPressureGaugeView(percent: 40, value: "1013", unit: "hPa")
            gauge.traitOverrides.preferredContentSizeCategory = category
            let height = width / 1.4
            let window = hosted(gauge, size: CGSize(width: width, height: height))
            defer { window.isHidden = true }
            gauge.layoutIfNeeded()
            gauge.face.layoutIfNeeded()
            let lines = gauge.face.centerLines
            let heights = lines.map { ceil($0.gridHeight(forWidth: width)) }
            let total = heights.reduce(0, +)
            XCTAssertEqual(lines[0].frame.minY, (height - total) / 2 + 4, accuracy: 0.01, "width \(width), \(category.rawValue)")
            XCTAssertEqual(lines[1].frame.minY, lines[0].frame.minY + heights[0], accuracy: 0.01)
        }
    }

    /// The value and unit are drawn in the fonts, and take the heights, the hand-built labels had (`UILabel.uk`), at the default and an accessibility size.
    func testTheBarometerLinesAreProductionsFontsAndHeights() {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraLarge] {
            let gauge = UKWeatherPressureGaugeView(percent: 40, value: "1013", unit: "hPa")
            gauge.traitOverrides.preferredContentSizeCategory = category
            let window = hosted(gauge, size: CGSize(width: 338, height: 229.3))
            defer { window.isHidden = true }
            let value = UILabel.uk(.title3, weight: .bold, monospacedDigit: true, ink: .white, lines: 1, alignment: .center)
            let unit = UILabel.uk(.caption1, ink: .white, lines: 1, alignment: .center)
            value.text = "1013"
            unit.text = "hPa"
            gauge.addSubview(value)
            gauge.addSubview(unit)
            gauge.layoutIfNeeded()
            let lines = gauge.face.centerLines
            XCTAssertEqual(lines[0].drawnFont.pointSize, value.font.pointSize, accuracy: 0.01, "value font at \(category.rawValue)")
            XCTAssertEqual(lines[1].drawnFont.pointSize, unit.font.pointSize, accuracy: 0.01, "unit font at \(category.rawValue)")
            XCTAssertEqual(ceil(lines[0].gridHeight(forWidth: 338)), ceil(value.sizeThatFits(CGSize(width: 338, height: 200)).height), "value height at \(category.rawValue)")
            XCTAssertEqual(ceil(lines[1].gridHeight(forWidth: 338)), ceil(unit.sizeThatFits(CGSize(width: 338, height: 200)).height), "unit height at \(category.rawValue)")
        }
    }

    func testTheBarometerRingFitsATileTallerThanItsShapeAsTheHandBuiltViewDid() {
        let gauge = UKWeatherPressureGaugeView(percent: 40, value: "1013", unit: "hPa")
        let window = hosted(gauge, size: CGSize(width: 402, height: 229.3))
        defer { window.isHidden = true }
        gauge.layoutIfNeeded()
        XCTAssertEqual(gauge.face.dialFrame.width, 1.4 * 229.3, accuracy: 0.5, "no wider than 1.4 times the tile's height")
        XCTAssertEqual(gauge.face.dialFrame.height, 229.3, accuracy: 0.5, "and so it does not clip at the bottom")
        XCTAssertEqual(gauge.face.dialFrame.minY + CGFloat(gauge.face.placed?.cy ?? 0), 0.56 * 229.3, accuracy: 0.3)
    }

    func testTheSunArcDrawsThroughTheArcTrackAndHidesItsMarkerWithoutProgress() {
        let arc = UKWeatherSunArcView(percent: 50)
        let window = hosted(arc, size: CGSize(width: 300, height: 96))
        defer { window.isHidden = true }
        arc.track.setNeedsDisplay()
        HostedPage.wait(0.2)
        XCTAssertEqual(arc.track.arc, WeatherDialSpecs.sunArc())
        XCTAssertEqual(arc.track.placed?.width, 200)
        XCTAssertEqual(arc.track.placed?.marker?.x, 100, "the middle of the day is the middle of the curve")
        let night = UKWeatherSunArcView(percent: nil)
        let nightWindow = hosted(night, size: CGSize(width: 300, height: 96))
        defer { nightWindow.isHidden = true }
        night.track.setNeedsDisplay()
        HostedPage.wait(0.2)
        XCTAssertNil(night.track.placed?.marker, "the sun is below the horizon: no marker")
    }
}
