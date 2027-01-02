import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedCarouselTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked(); HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private final class HeightView: UIView, UKGridMeasuring {
        var height: CGFloat = 40
        func gridHeight(forWidth width: CGFloat) -> CGFloat { height }
    }

    private func track(_ presentation: ServerUICarouselPresentation, _ items: [UKCarouselView.Item], width: CGFloat = 370, gap: CGFloat = 8) -> UKCarouselView {
        let track = UKCarouselView()
        track.configure(presentation, spacing: gap)
        track.apply(items)
        track.frame = .init(x: 0, y: 0, width: width, height: 250)
        track.layoutIfNeeded()
        return track
    }

    func testHeterogeneousLiveHeightAndVisibilityReflow() {
        let first = HeightView(), second = HeightView()
        second.height = 120
        let items = [UKCarouselView.Item(id: "first", view: first), .init(id: "second", view: second)]
        let track = track(.init(sizing: .page, snap: .page, peek: 32), items)
        XCTAssertEqual(track.gridHeight(forWidth: 370), 120)
        second.height = 180
        track.invalidateFit()
        XCTAssertEqual(track.gridHeight(forWidth: 370), 180)
        track.show(page: 1, animated: false)
        XCTAssertEqual(track.currentPage, 1)
        track.apply([items[0]])
        track.show(page: 0, animated: false)
        XCTAssertEqual(track.gridHeight(forWidth: 370), 40)
        track.apply([])
        XCTAssertEqual(track.gridHeight(forWidth: 370), 0)
    }

    func testPeekStrideSnapKeyboardAndReduceMotion() {
        let items = (0..<3).map { UKCarouselView.Item(id: "\($0)", view: HeightView()) }
        let track = track(.init(sizing: .page, snap: .page, peek: 32), items)
        XCTAssertEqual(track.geometry?.itemWidth, 330)
        XCTAssertEqual(track.geometry?.pageStops, [0, 338, 676])
        XCTAssertFalse(track.isPagingEnabled)
        XCTAssertEqual(track.decelerationRate, .fast)
        UKMotion.reduceMotionOverride = true
        track.show(page: 2)
        XCTAssertEqual(track.currentPage, 2)
        XCTAssertEqual(track.contentOffset.x, 676)
        XCTAssertTrue(track.keyCommands?.count == 4)
        let item = self.track(.init(sizing: .width(minItemWidth: 44, maxItemWidth: 44), snap: .item, peek: 32), items, width: 150, gap: 16)
        XCTAssertEqual(item.geometry?.pageStops, [0, 14, 14])
        XCTAssertEqual(item.geometry?.snapStops, [0, 14, 14])
        XCTAssertEqual(item.geometry?.currentPage(offset: 14), 2)
    }

    func testKeyedRowsUpdateInPlaceAndAnchorAcrossReflow() {
        let strip = UKServerUIRepeatCarousel()
        var props = ServerUIRepeatCollection(layout: .horizontalCarousel)
        props.carousel = .init(sizing: .count(compact: 2, regular: 2), snap: .page)
        strip.configure(props) { _ in HeightView() }
        let rows = (0..<8).map { ServerUIRepeatEvaluation.Row(row: .object(["id": .string("\($0)")]), key: "s:\($0)", index: $0, baseIndex: $0) }
        strip.apply(rows); strip.frame = .init(x: 0, y: 0, width: 370, height: 100); strip.layoutIfNeeded()
        let first = strip.scroller.subviews.compactMap { $0 as? UKServerUICellHost }.first
        strip.apply(rows); strip.layoutIfNeeded()
        XCTAssertTrue(first === strip.scroller.subviews.compactMap { $0 as? UKServerUICellHost }.first)
        strip.scroll(to: 2)
        strip.apply(Array(rows.dropFirst()))
        strip.layoutIfNeeded()
        XCTAssertLessThanOrEqual(strip.page, 2)
    }

    func testEdgeButtonsFlankTheInsetScrollTrackWithoutOverlap() throws {
        let items = (0..<24).map { UKCarouselView.Item(id: "\($0)", view: HeightView()) }
        let track = track(.init(sizing: .count(compact: 6, regular: 9), snap: .page, indicator: .pillDots,
            buttons: .regularWidth, buttonPlacement: .edges), items, width: 744, gap: 0)
        let controller = UIViewController()
        controller.view.addSubview(track)
        let window = HostedPage.show(controller, size: .init(width: 744, height: 900))
        window.traitOverrides.horizontalSizeClass = .regular
        track.traitOverrides.horizontalSizeClass = .regular
        track.layoutIfNeeded()
        let leading = try XCTUnwrap(track.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "repeat.previous" })
        let trailing = try XCTUnwrap(track.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "repeat.next" })
        XCTAssertEqual(track.geometry?.edgeInset, 52)
        XCTAssertEqual(track.scrollView.frame.minX, 52)
        XCTAssertEqual(track.scrollView.frame.width, 640)
        XCTAssertTrue(track.scrollView.clipsToBounds)
        XCTAssertGreaterThanOrEqual(track.scrollView.frame.minX, leading.frame.maxX + 7.5)
        XCTAssertGreaterThanOrEqual(trailing.frame.minX, track.scrollView.frame.maxX + 7.5)
    }

    func testStaticVisiblePagesPreserveIdsAndRTLKeyboard() {
        let wrapper = UKServerUICarousel()
        let node = ServerUICompositionDocument.Node(id: "pages", title: "Pages", span: 1)
        let definition = ServerUICarousel(node: node, presentation: .init(sizing: .page, snap: .page), spacing: .token(.s), children: [])
        let a = HeightView(), b = HeightView(), c = HeightView()
        b.height = 120
        wrapper.apply(definition, children: [("a", a, true), ("b", b, true), ("c", c, true)])
        wrapper.frame = .init(x: 0, y: 0, width: 370, height: 140); wrapper.layoutIfNeeded()
        let track = wrapper.subviews.compactMap { $0 as? UKCarouselView }.first!
        track.show(page: 1, animated: false)
        wrapper.apply(definition, children: [("a", a, true), ("b", b, false), ("c", c, true)])
        XCTAssertEqual(track.currentPage, 0)
        XCTAssertEqual(wrapper.gridHeight(forWidth: 370), 40)
        wrapper.apply(definition, children: [("a", a, false), ("b", b, false), ("c", c, false)])
        XCTAssertEqual(wrapper.gridHeight(forWidth: 370), 0)
        let rtl = self.track(.init(sizing: .page, snap: .page), (0..<3).map { .init(id: "\($0)", view: HeightView()) })
        rtl.semanticContentAttribute = .forceRightToLeft
        rtl.layoutIfNeeded(); rtl.show(page: 1, animated: false)
        XCTAssertEqual(rtl.contentOffset.x, 378)
        XCTAssertEqual(rtl.keyCommands?.count, 4)
    }

    func testAllSeventeenMulticolorSymbolsAndWindInk() throws {
        let insets: [String: CGFloat] = ["cloud.bolt.fill": 0.075, "cloud.bolt.rain.fill": 0.075, "cloud.fill": 0.075, "cloud.fog.fill": 0.075, "cloud.hail.fill": 0.075, "cloud.heavyrain.fill": 0.075, "cloud.moon.fill": 0.059375, "cloud.moon.rain.fill": 0.059375, "cloud.rain.fill": 0.075, "cloud.sleet.fill": 0.075, "cloud.snow.fill": 0.075, "cloud.sun.fill": 0.05625, "exclamationmark.triangle.fill": 0.1, "moon.stars.fill": 0.125, "smoke.fill": 0.05, "sun.max.fill": 0.075, "wind": 0.128125]
        XCTAssertEqual(insets.count, 17)
        for name in insets.keys.sorted() {
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let bytes = try Data(contentsOf: root.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/grammar-visible-when-in-carousel.json"))
            var json = try JSONDecoder().decode(JSONValue.self, from: bytes)
            let node = JSONValue.object(["id": .string("glyph"), "type": .string("symbol"), "title": .string("Symbol"), "layout": .object(["span": .number(1)]), "a11y": .object(["element": .string("hidden")]), "props": .object([
                "name": .object(["type": .string("sf-symbol"), "name": .string(name), "rendering": .string("canonical"), "unavailable": .string("fallback")]),
                "size": .object(["points": .number(40)]), "rendering": .string("multicolor"), "trim": .string("leading")])])
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: .array([node]))
            let caps = (json["capabilities"]?.array ?? []).compactMap(\.string).filter { $0 != "sh.visible-when@1" && $0 != "sh.carousel@1" }
            json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(Set(caps + ["sh.symbol-part@1", "sh.text-style@1"]).sorted().map(JSONValue.string)))
            let publication = try ServerUIRendererFixture.publication(json)
            guard case .symbol(let part) = publication.document.pages[2].surface.components[0] else { XCTFail(name); continue }
            let view = UKSymbolPartView()
            view.apply(part, label: nil); view.show(name: name)
            view.frame = .init(x: 0, y: 0, width: 50, height: 50); view.layoutIfNeeded()
            let image = try XCTUnwrap(UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 40)))
            XCTAssertNotNil(UIImage(systemName: name), name)
            XCTAssertEqual(view.intrinsicContentSize.height, 40, name)
            XCTAssertLessThanOrEqual(abs(UKSymbolInk.leadingInset(of: image, name: name, points: 40) - (insets[name] ?? 0) * 40), 0.5, name)
            if name == "wind" {
                let imageView = try XCTUnwrap(view.subviews.compactMap { $0 as? UIImageView }.first)
                for style in [UIUserInterfaceStyle.dark, .light] {
                    view.overrideUserInterfaceStyle = style
                    XCTAssertEqual(imageView.tintColor?.resolvedColor(with: view.traitCollection), UIColor.label.resolvedColor(with: view.traitCollection))
                }
            }

        }
    }

    func testLightMulticolorContrastKeepsPaleCloudsVisibleAndWindInheritsInk() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/grammar-visible-when-in-carousel.json"))
        for name in ["cloud.fill", "moon.stars.fill", "smoke.fill", "sun.max.fill", "cloud.rain.fill", "wind"] {
            var json = try JSONDecoder().decode(JSONValue.self, from: data)
            let node = JSONValue.object(["id": .string("glyph"), "type": .string("symbol"), "title": .string("Symbol"), "layout": .object(["span": .number(1)]), "a11y": .object(["element": .string("hidden")]), "props": .object([
                "name": .object(["type": .string("sf-symbol"), "name": .string(name), "rendering": .string("canonical"), "unavailable": .string("fallback")]),
                "size": .object(["points": .number(40)]), "rendering": .string("multicolor")])])
            json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: .array([node]))
            let caps = (json["capabilities"]?.array ?? []).compactMap(\.string).filter { $0 != "sh.visible-when@1" && $0 != "sh.carousel@1" }
            json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(Set(caps + ["sh.symbol-part@1", "sh.text-style@1"]).sorted().map(JSONValue.string)))
            guard case .symbol(let part) = try ServerUIRendererFixture.publication(json).document.pages[2].surface.components[0] else { XCTFail(name); continue }
            let view = UKSymbolPartView(); view.apply(part, label: nil); view.show(name: name)
            let controller = UIViewController(); controller.view.addSubview(view)
            let window = HostedPage.show(controller, size: .init(width: 100, height: 100))
            window.overrideUserInterfaceStyle = .light; view.overrideUserInterfaceStyle = .light
            view.frame = .init(x: 20, y: 20, width: 50, height: 50); view.layoutIfNeeded()
            let images = view.subviews.compactMap { $0 as? UIImageView }
            XCTAssertEqual(images.count, 2)
            XCTAssertEqual(images[1].isHidden, name == "wind", name)
            if name != "wind" { XCTAssertNotNil(images[1].image); XCTAssertEqual(images[1].tintColor?.cgColor.alpha, 0.20) }
            let light = try XCTUnwrap(images[0].image)
            let lightPixels = pixels(light).filter { $0.a > 0.94 }
            XCTAssertFalse(lightPixels.isEmpty, name)
            if name == "cloud.fill" {
                let mean = lightPixels.reduce(0) { $0 + 0.2126 * $1.r + 0.7152 * $1.g + 0.0722 * $1.b } / CGFloat(lightPixels.count)
                XCTAssertLessThanOrEqual(mean, 0.56, name)
                XCTAssertTrue(lightPixels.contains { $0.r < 0.50 && $0.g < 0.57 && $0.b < 0.67 }, name)
            }
            if name == "sun.max.fill" {
                XCTAssertTrue(lightPixels.contains { $0.r > 0.82 && $0.r < 0.95 && $0.g < 0.65 && $0.b < 0.15 }, name)
            }
            if name == "cloud.rain.fill" { XCTAssertTrue(lightPixels.contains { $0.b - $0.r > 0.2 && $0.b - $0.g > 0.05 }, name) }
            if name == "wind" {
                XCTAssertEqual(images[0].image?.renderingMode, .alwaysTemplate)
                XCTAssertEqual(images[0].tintColor?.resolvedColor(with: view.traitCollection), UIColor.label.resolvedColor(with: view.traitCollection))
            }
            window.overrideUserInterfaceStyle = .dark; view.overrideUserInterfaceStyle = .dark; view.layoutIfNeeded()
            XCTAssertTrue(images[1].isHidden, name)
            if name == "cloud.fill" {
                let dark = try XCTUnwrap(images[0].image)
                let opaque = pixels(dark).filter { $0.a > 0.94 }
                let mean = opaque.reduce(0) { $0 + 0.2126 * $1.r + 0.7152 * $1.g + 0.0722 * $1.b } / CGFloat(opaque.count)
                XCTAssertGreaterThan(mean, 0.95, name)
            }
            if name == "sun.max.fill" {
                let dark = try XCTUnwrap(images[0].image)
                XCTAssertTrue(pixels(dark).contains { $0.a > 0.94 && $0.r > 0.95 && $0.g > 0.65 && $0.b < 0.2 }, name)
            }
            if name == "wind" { XCTAssertEqual(images[0].tintColor?.resolvedColor(with: view.traitCollection), UIColor.label.resolvedColor(with: view.traitCollection)) }
            HostedPage.hideTracked()
        }
    }

    private func pixels(_ image: UIImage) -> [(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)] {
        let format = UIGraphicsImageRendererFormat(); format.scale = 4; format.opaque = false; format.preferredRange = .standard
        let raster = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
        guard let cg = raster.cgImage else { return [] }
        let width = Int(ceil(image.size.width * 4)), height = Int(ceil(image.size.height * 4))
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var result: [(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)] = []
        for y in 0..<height {
            for x in 0..<width {
                let i = y * context.bytesPerRow + x * 4, a = CGFloat(data[i + 3]) / 255
                if a > 0 {
                    result.append((CGFloat(data[i]) / (255 * a), CGFloat(data[i + 1]) / (255 * a), CGFloat(data[i + 2]) / (255 * a), a))
                }
            }
        }
        return result
    }


    func testConditionalSymbolsArePreflighted() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/grammar-visible-when-in-carousel.json"))
        var json = try JSONDecoder().decode(JSONValue.self, from: data)
        let node = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"id":"condition","type":"symbol","title":"Symbol","layout":{"span":1},"a11y":{"element":"hidden"},"props":{"name":{"type":"conditional","cases":[{"when":{"type":"state","sourceId":"source-entity","path":["state"],"in":["on"]},"then":{"type":"sf-symbol","name":"wind","rendering":"canonical","unavailable":"fallback"}}],"otherwise":{"type":"sf-symbol","name":"cloud.fill","rendering":"canonical","unavailable":"fallback"}},"size":{"points":40},"rendering":"multicolor","trim":"leading"}}"#.utf8))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: .array([node]))
        let caps = (json["capabilities"]?.array ?? []).compactMap(\.string).filter { $0 != "sh.visible-when@1" && $0 != "sh.carousel@1" }
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(Set(caps + ["sh.symbol-part@1", "sh.text-style@1", "sh.rules@1"]).sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(json)
        UKServerUIPreflight.override = .init(hasGlass: false, supportsPriority: false, supportsHorizontalOnlyRail: false, drawsSymbol: { $0 != "wind" })
        defer { UKServerUIPreflight.override = nil }
        let found = try UKServerUIPreflight.validate(publication)
        XCTAssertTrue(found.contains { $0.pointer.contains("cases/0/then") })
    }
}
