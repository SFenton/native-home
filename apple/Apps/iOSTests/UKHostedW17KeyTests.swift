import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedW17KeyTests: XCTestCase {
    func testArtworkScrimClipsToTheTileCorners() throws {
        var model = UKGlassTileModel(title: "App", symbol: "app", isActive: false, kind: .command)
        model.artwork = .init(placement: .fill, fit: .cover, url: nil, isLocal: false, background: nil)
        let tile = UKGlassTileView(model: model)
        tile.frame = CGRect(x: 0, y: 0, width: 160, height: 96)
        tile.layoutIfNeeded()
        let scrim = try XCTUnwrap(tile.layer.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        XCTAssertTrue(scrim.masksToBounds)
        XCTAssertEqual(scrim.cornerRadius, HassTokens.Radius.tile)
        XCTAssertEqual(scrim.cornerCurve, .continuous)
        XCTAssertEqual(scrim.frame, tile.bounds)
        model.artwork = .init(placement: .icon, fit: .contain, url: nil, isLocal: false, background: nil)
        tile.configure(model, animated: false)
        tile.layoutIfNeeded()
        XCTAssertEqual(scrim.cornerRadius, 0)
    }

    func testFillArtworkOnLightSheetDrawsWhiteInkOverDarkScrim() throws {
        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let url = documents.appendingPathComponent("w17-artwork-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        try XCTUnwrap(image.pngData()).write(to: url)
        let action = TileActionItem(id: "launch", verb: "Launch", symbol: "play.fill")
        var model = UKGlassTileModel(title: "Movies", subtitle: "On", symbol: "play.fill", isActive: false, behavior: .inert, actions: [action])
        model.artwork = .init(placement: .fill, fit: .cover, url: url, isLocal: true, background: nil)
        var environment = UKTileEnvironment()
        environment.surface = .sheet
        environment.inkDefault = .primary
        let host = UIViewController()
        // The root controller owns its children's traits; a window-only override after hosting leaves them dark.
        host.overrideUserInterfaceStyle = .light
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let tile = UKGlassTileView(model: model, environment: environment)
        let music = UKGlassTileView(model: .init(title: "Music", subtitle: "On", symbol: "music.note", isActive: false,
                                                  behavior: .inert, actions: [action]), environment: environment)
        host.view.addSubview(tile)
        host.view.addSubview(music)
        tile.frame = CGRect(x: 10, y: 100, width: 160, height: 96)
        music.frame = CGRect(x: 180, y: 100, width: 160, height: 96)
        tile.layoutIfNeeded()
        music.layoutIfNeeded()

        let scrim = try XCTUnwrap(tile.layer.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        XCTAssertEqual(tile.traitCollection.userInterfaceStyle, .light)
        XCTAssertFalse(scrim.isHidden)
        XCTAssertEqual(scrim.startPoint, CGPoint(x: 0.5, y: 0))
        XCTAssertEqual(scrim.endPoint, CGPoint(x: 0.5, y: 1))
        XCTAssertEqual(scrim.locations, [0, 0.5, 1])
        let stops = try XCTUnwrap(scrim.colors as? [CGColor]).map { UIColor(cgColor: $0).ukRGBA }
        XCTAssertEqual(stops.count, 3)
        for (stop, opacity) in zip(stops, [0.12, 0.60, 0.72]) {
            XCTAssertEqual(stop.r, 0, accuracy: 0.001)
            XCTAssertEqual(stop.g, 0, accuracy: 0.001)
            XCTAssertEqual(stop.b, 0, accuracy: 0.001)
            XCTAssertEqual(stop.a, opacity, accuracy: 0.001)
        }
        XCTAssertTrue(scrim.masksToBounds)
        XCTAssertEqual(scrim.cornerRadius, HassTokens.Radius.tile)
        XCTAssertEqual(scrim.cornerCurve, .continuous)
        XCTAssertEqual(scrim.frame, tile.bounds)
        let artwork = try XCTUnwrap(tile.subviews.compactMap { $0 as? UIImageView }.first { $0.image != nil })
        XCTAssertFalse(artwork.isHidden)
        XCTAssertTrue(artwork.clipsToBounds)
        XCTAssertEqual(artwork.layer.cornerRadius, HassTokens.Radius.tile)
        XCTAssertEqual(artwork.layer.cornerCurve, .continuous)

        let disc = try XCTUnwrap(tile.subviews.compactMap { $0 as? UKTileActionStrip }.first?.discs.first)
        let musicDisc = try XCTUnwrap(music.subviews.compactMap { $0 as? UKTileActionStrip }.first?.discs.first)
        func rgba(_ color: UIColor, in view: UIView) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
            color.resolvedColor(with: view.traitCollection).ukRGBA
        }
        for color in [tile.face.drawnTitleColor, tile.face.drawnStateLineColor, tile.face.drawnGlyphColor, disc.drawnGlyphColor] {
            let ink = rgba(color, in: tile)
            XCTAssertEqual(ink.r, 1, accuracy: 0.001)
            XCTAssertEqual(ink.g, 1, accuracy: 0.001)
            XCTAssertEqual(ink.b, 1, accuracy: 0.001)
            XCTAssertEqual(ink.a, 1, accuracy: 0.001)
        }
        let discGround = try XCTUnwrap(disc.backgroundColor).resolvedColor(with: disc.traitCollection).ukRGBA
        XCTAssertEqual(discGround.r, 0, accuracy: 0.001)
        XCTAssertEqual(discGround.g, 0, accuracy: 0.001)
        XCTAssertEqual(discGround.b, 0, accuracy: 0.001)
        XCTAssertEqual(discGround.a, 0.18, accuracy: 0.001)
        XCTAssertEqual(rgba(music.face.drawnTitleColor, in: music).r, 0, accuracy: 0.001)
        XCTAssertEqual(rgba(music.face.drawnStateLineColor, in: music).r, 0, accuracy: 0.001)
        XCTAssertEqual(rgba(musicDisc.drawnGlyphColor, in: musicDisc).r, 0.11, accuracy: 0.01)
        XCTAssertEqual(rgba(try XCTUnwrap(musicDisc.backgroundColor), in: musicDisc).a, 0.10, accuracy: 0.001)

        model.artwork = nil
        tile.configure(model, animated: false)
        tile.layoutIfNeeded()
        XCTAssertTrue(scrim.isHidden)
        XCTAssertEqual(rgba(tile.face.drawnTitleColor, in: tile).r, rgba(music.face.drawnTitleColor, in: music).r, accuracy: 0.001)
        XCTAssertEqual(rgba(tile.face.drawnStateLineColor, in: tile).r, rgba(music.face.drawnStateLineColor, in: music).r, accuracy: 0.001)
        XCTAssertEqual(rgba(disc.drawnGlyphColor, in: disc).r, rgba(musicDisc.drawnGlyphColor, in: musicDisc).r, accuracy: 0.001)
        XCTAssertEqual(rgba(try XCTUnwrap(disc.backgroundColor), in: disc).a, 0.10, accuracy: 0.001)
    }

    func testStaticArtworkNeverReceivesBearer() async throws {
        let origin = try XCTUnwrap(URL(string: "https://example.com"))
        let tokens = TokenManager(store: InMemoryTokenStore(), initial: .init(accessToken: "synthetic-token", expiresAt: .distantFuture, refreshToken: "synthetic-refresh"))
        let authorizer = UKServerUIHttpAuthorizer(origin: origin, user: "user", tokens: tokens)
        let url = try XCTUnwrap(ServerUIStaticArtworkURL.make(server: HassServer(baseURL: origin), path: "/local/images/example.png"))
        XCTAssertNil(authorizer.cacheScope(for: url))
        let request = try await authorizer.authorize(URLRequest(url: url), forceRefresh: false)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }
    func testKeyGeometryAndAccessibilityStates() {
        let key = UKKeyButton()
        XCTAssertEqual(key.gridHeight(forWidth: 100), 56)
        key.size = .compact
        XCTAssertEqual(key.gridHeight(forWidth: 100), 44)
        key.configure(title: "Play", symbol: "play.fill", toggle: true, active: false, activeLabel: "Pause")
        XCTAssertEqual(key.accessibilityLabel, "Play")
        XCTAssertTrue(key.accessibilityTraits.contains(.button))
        key.configure(title: "Play", symbol: "play.fill", toggle: true, active: true, activeLabel: "Pause")
        XCTAssertEqual(key.accessibilityLabel, "Pause")
        key.configure(title: "Power", symbol: "power", toggle: true, active: true)
        XCTAssertTrue(key.accessibilityTraits.contains(.toggleButton))
        XCTAssertEqual(key.accessibilityValue, "On")
        key.isEnabled = false
        XCTAssertTrue(key.accessibilityTraits.contains(.notEnabled))
    }

    func testHoldReuseUpdatesCadenceAndUninstalls() {
        let button = UKKeyButton()
        let host = UIViewController(), window = HostedPage.show(host)
        defer { window.isHidden = true }
        host.view.addSubview(button)
        button.frame = CGRect(x: 10, y: 10, width: 56, height: 56)
        var calls = 0
        let first = UKHoldRepeat.install(button, initial: 0.2, interval: 0.3) { calls += 1; $0(true) }
        let second = UKHoldRepeat.install(button, initial: 0.01, interval: 0.02) { calls += 1; $0(true) }
        XCTAssertTrue(first === second)
        second.begin()
        HostedPage.wait(0.08)
        XCTAssertGreaterThan(calls, 1)
        UKHoldRepeat.uninstall(button)
        let old = calls
        button.sendActions(for: .touchDown)
        HostedPage.wait(0.05)
        XCTAssertEqual(calls, old)
    }

    func testTileHoldSuppressesNormalTapAndAccessibilityActivatesOnce() {
        let host = UIViewController(), window = HostedPage.show(host)
        defer { window.isHidden = true }
        var taps = 0
        let tile = UKGlassTileView(model: .init(title: "Key", symbol: "play", isActive: false, kind: .command)) { taps += 1 }
        host.view.addSubview(tile); tile.frame = CGRect(x: 10, y: 10, width: 150, height: 80)
        tile.holdRepeating = true; tile.suppressTap = true
        let hold = UKHoldRepeat.install(tile, initial: 0.02, interval: 0.02) { done in taps += 1; done(true) }
        tile.sendActions(for: .touchDown); HostedPage.wait(0.07); tile.sendActions(for: .touchUpInside)
        XCTAssertGreaterThan(taps, 1)
        UKHoldRepeat.uninstall(tile); tile.holdRepeating = false; tile.suppressTap = false
        let previous = taps
        XCTAssertTrue(tile.accessibilityActivate())
        XCTAssertEqual(taps, previous + 1)
        hold.cancel()
    }

    func testTextSubmitKeepsDraftOnFailure() throws {
        var sent: [String] = []
        var completion: (@MainActor @Sendable (Bool) -> Void)?
        let row = UKTextSubmitRow(title: "Text", label: "Send", placeholder: nil, identifier: "text", clearOnSubmit: true) { value, done in sent.append(value); completion = done }
        let field = try XCTUnwrap(row.arrangedSubviews.first as? UITextField)
        field.text = "draft"
        let button = try XCTUnwrap(row.arrangedSubviews.last as? UIButton)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(sent, ["draft"])
        completion?(false)
        XCTAssertEqual(field.text, "draft")
    }

    func testTextSubmitWithoutValueIsEnabledAndDraftSurvivesRerender() throws {
        var json = try ServerUIRendererFixture.json()
        let children = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[0]["children"]?.array)
        let node = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"id":"w17-text","title":"Text","type":"bound-control","layout":{"span":1},
             "props":{"kind":"text-submit","unavailableText":"Unavailable","input":{"submitLabel":"Send","maxLength":100}},
             "action":{"type":"call-service","domain":"script","service":"demo","data":{"type":"object","fields":{"text":{"type":"control"}}}}}
            """.utf8))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/children", to: .array(children + [node]))
        var caps = (json["capabilities"]?.array ?? []).compactMap(\.string)
        for cap in ["sh.bound-control@1", "sh.bound-input@1", "sh.call-service@1", "sh.operands@1"] where !caps.contains(cap) { caps.append(cap) }
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(caps.sorted().map(JSONValue.string)))
        let (renderer, window, _) = try ServerUIRendererFixture.host(publication: ServerUIRendererFixture.publication(json))
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(renderer)
        let wrapper = try XCTUnwrap(FeatureHost.view("w17-text", in: page.view) as? UKServerUILocalControl)
        XCTAssertTrue(wrapper.isUserInteractionEnabled)
        let row = try XCTUnwrap(wrapper.drawnControl as? UKTextSubmitRow)
        let field = try XCTUnwrap(row.arrangedSubviews.first as? UITextField)
        field.text = "draft"
        renderer.callRunner.recordFailure("w17-text")
        HostedPage.wait(0.1)
        XCTAssertEqual(field.text, "draft")
    }
}
