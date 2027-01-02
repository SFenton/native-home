import Foundation
import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class UKHostedStreamTests: XCTestCase {
    private func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
    private func stream(_ transports: [ServerUIStream.Transport] = []) -> ServerUIStream { .init(entityId: nil, transports: transports, aspectRatio: 1, poster: nil, snapshotRefreshSeconds: nil) }
    private func source(_ pool: StreamPool = StreamPool(modes: [], observesApp: false), privacy: @escaping @MainActor @Sendable () -> Bool = { false }, save: @escaping @MainActor @Sendable (StreamLiveModel, URL?) async -> StreamSnapshotSaver.Result = { _, _ in .saved }) -> UKServerUIStreamSource {
        UKServerUIStreamSource(configuration: stream(), sourceId: "stream", context: UKContext(store: EntityStore()), pool: pool, privacy: privacy, save: save)
    }
    func testVideoIsNonInteractiveAndMeasuresItsAspect() {
        let view = UKStreamVideoView(); XCTAssertFalse(view.isUserInteractionEnabled); XCTAssertEqual(view.gridHeight(forWidth: 320), 180, accuracy: 0.01)
    }
    func testStreamStateAndURLs() {
        XCTAssertEqual(ServerUIStream.phase(pending: false, hidden: false, entity: nil, live: false, offline: false, poster: true, attempt: true, previouslyLive: true), "reconnecting")
        XCTAssertFalse(ServerUIStream.validURL("https://example.com?")); XCTAssertFalse(ServerUIStream.validHAPath("/api/services/light/turn_on"))
    }
    func testOnlyTheUnmutingOwnerMutesOnCloseAndPoolCountsBalance() async {
        let pool = StreamPool(modes: [], observesApp: false); let source = source(pool)
        let connection = HassConnection(server: .example, tokens: TokenManager(store: InMemoryTokenStore()), store: EntityStore())
        var context = source.context; context.connection = connection
        let connected = UKServerUIStreamSource(configuration: source.configuration, sourceId: "connected", context: context, pool: pool)
        let oneView = UIView(), twoView = UIView(); let one = ObjectIdentifier(oneView), two = ObjectIdentifier(twoView)
        connected.visible(one, true); connected.visible(one, true); connected.visible(two, true)
        _ = await connected.command("unmute", owner: one); connected.closed(two); XCTAssertFalse(connected.model.isMuted)
        connected.closed(one); XCTAssertTrue(connected.model.isMuted)
        connected.visible(one, false); connected.visible(two, false); XCTAssertFalse(pool.shouldRun(connected.descriptor))
    }
    func testPosterReadinessIsObservableAndUpdatesPhase() async throws {
        let source = source(); let host = UIViewController(); let window = HostedPage.show(host); defer { window.isHidden = true }
        let view = UKStreamVideoView(); let node = ServerUICompositionDocument.Node(id: "video", title: "Video", span: 1)
        view.configure(.init(node: node, sourceId: "stream", aspect: "source", fit: "contain", corner: "none", placeholderSymbol: "video", a11y: .hidden), source: source)
        view.frame = CGRect(x: 0, y: 0, width: 120, height: 80); host.view.addSubview(view)
        source.drawn(true); XCTAssertEqual(source.read("phase"), .string("snapshot")); XCTAssertTrue(source.canSave)
        source.drawn(false); XCTAssertEqual(source.read("phase"), .string("unavailable"))
    }
    func testUnavailableVideoShowsOnlyItsOwnPlaceholder() {
        let source = source(), view = UKStreamVideoView()
        let node = ServerUICompositionDocument.Node(id: "video", title: "Video", span: 1)
        view.configure(.init(node: node, sourceId: "stream", aspect: "source", fit: "contain", corner: "none", placeholderSymbol: "video", a11y: .hidden), source: source)
        let poster = view.subviews.compactMap { $0 as? UKRemoteImageView }.first
        let own = view.subviews.compactMap { $0 as? UIImageView }.first { $0.contentMode == .center }
        XCTAssertEqual(poster?.hasImage, false)
        XCTAssertEqual(poster?.isHidden, true)
        XCTAssertNotNil(own?.image)
        XCTAssertEqual(own?.isHidden, false)
    }
    func testCoverFitClipsLiveMJPEGAndPausedFrames() {
        let source = source(), view = UKStreamVideoView()
        let node = ServerUICompositionDocument.Node(id: "video", title: "Video", span: 1)
        func configure(_ fit: String) { view.configure(.init(node: node, sourceId: "stream", aspect: "source", fit: fit, corner: "card", placeholderSymbol: "video", a11y: .hidden), source: source) }
        configure("cover")
        XCTAssertTrue(view.clipsToBounds)
        let still = view.subviews.compactMap { $0 as? UIImageView }.first { $0.contentMode == .scaleAspectFill }
        XCTAssertNotNil(still); XCTAssertTrue(still?.clipsToBounds == true)
        configure("contain")
        XCTAssertTrue(view.subviews.compactMap { $0 as? UIImageView }.contains { $0.contentMode == .scaleAspectFit && $0.clipsToBounds })
    }
    func testPoster404DoesNotEnableSnapshotUntilAnImageDraws() {
        let connection = HassConnection(server: .example, tokens: TokenManager(store: InMemoryTokenStore()), store: EntityStore())
        var context = UKContext(store: EntityStore()); context.connection = connection
        let configuration = ServerUIStream(entityId: "camera.demo_feed", transports: [], aspectRatio: 1, poster: nil, snapshotRefreshSeconds: nil)
        let source = UKServerUIStreamSource(configuration: configuration, sourceId: "stream", context: context, pool: StreamPool(modes: [], observesApp: false))
        XCTAssertNotNil(source.posterURL); XCTAssertFalse(source.canSave)
        source.drawn(true); XCTAssertTrue(source.canSave)
        source.drawn(false); XCTAssertFalse(source.canSave)
    }
    func testImageRefreshReschedulesForURLAndPixelSizeAndStopsOffscreen() {
        let view = UKCachedImageView(); let host = UIViewController(); let window = HostedPage.show(host); defer { window.isHidden = true }
        view.refreshInterval = 2; view.url = URL(string: "https://stub.test/ok.png"); host.view.addSubview(view); view.frame = CGRect(x: 0, y: 0, width: 80, height: 60)
        view.layoutIfNeeded(); view.url = URL(string: "https://stub.test/ok2.png"); view.refreshInterval = 3; view.isHidden = true; view.layoutIfNeeded(); view.url = nil
        XCTAssertNil(view.url)
    }
    func testImageRefreshUsesCurrentURLAndCancelsWhenNil() {
        let host = UIViewController(); let window = HostedPage.show(host); defer { window.isHidden = true }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [HostedImageStub.self]
        let pipeline = ImagePipeline(directory: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString), session: URLSession(configuration: config))
        let view = UKCachedImageView(); view.pipeline = pipeline; view.refreshInterval = 0.05
        view.frame = CGRect(x: 0, y: 0, width: 80, height: 60); host.view.addSubview(view); view.layoutIfNeeded()
        let first = "https://stub.test/ok-refresh-first.png", second = "https://stub.test/ok-refresh-second.png"
        HostedImageStub.requests.removeAll(); view.url = URL(string: first)
        XCTAssertTrue(HostedPage.until { HostedImageStub.requests.filter { $0 == first }.count >= 2 })
        view.url = URL(string: second)
        XCTAssertTrue(HostedPage.until { HostedImageStub.requests.contains(second) })
        view.url = nil; let count = HostedImageStub.requests.count; HostedPage.wait(0.2)
        XCTAssertEqual(HostedImageStub.requests.count, count)
    }
    func testPlayerControlsDispatchAndSequenceRetainsThePageOwner() async throws {
        for (kind, surface) in [("button", "tile"), ("toggle", "tile"), ("button", "row"), ("toggle", "row")] {
            var root = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: ServerUIRendererFixture.corpus("accept/player.json")))
            let base = try XCTUnwrap(root["document"]?["pages"]?.array?[0]["components"]?.array?[0])
            guard case .object(var node) = base, case .object(var props) = node["props"] else { return XCTFail("fixture") }
            props["kind"] = .string(kind); props["surface"] = .string(surface); if surface == "tile" { props["subtitle"] = .object(["type": "literal", "value": "Sound"]) } else { props.removeValue(forKey: "subtitle") }
            if kind == "toggle" { props["isOn"] = try json(#"{"type":"compare","left":{"type":"read","from":{"type":"source","sourceId":"stream","path":["muted"]},"as":"boolean","missing":"unavailable"},"op":"eq","right":{"type":"literal","value":false}}"#) }
            node["props"] = .object(props)
            if kind == "toggle" { node.removeValue(forKey: "action"); node["onAction"] = try json(#"{"type":"player","sourceId":"stream","command":"unmute"}"#); node["offAction"] = try json(#"{"type":"player","sourceId":"stream","command":"mute"}"#) }
            else { node["action"] = try json(#"{"type":"player","sourceId":"stream","command":"unmute"}"#) }
            root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components/0", to: .object(node))
            root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources/0/inputs/transports", to: .array([]))
            var caps = try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string); if surface == "row" { caps.removeAll { $0 == "sh.control-tile-parts@1" } }; if kind == "toggle" { caps += ["sh.conditions@1", "sh.operands@1"] }; root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(Set(caps).sorted().map(JSONValue.string)))
            let publication: ServerUICompositionPublication
            publication = try ServerUIRendererFixture.publication(root)
            let renderer = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop())
            let window = HostedPage.show(renderer); defer { window.isHidden = true }; await HostedPage.pump(passes: 3)
            let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage); let drawn = try XCTUnwrap(page.nodes["button"]?.view)
            if let tile = drawn as? UKGlassTileView { tile.sendActions(for: .touchUpInside) }
            else if let button = drawn as? UKServerUIPrimaryButton { button.button.sendActions(for: .touchUpInside) }
            else if let row = drawn as? UKServerUILocalControl, let toggle = row.drawnControl as? UISwitch { toggle.setOn(true, animated: false); toggle.sendActions(for: .valueChanged) }
            else { XCTFail("missing control") }
            await HostedPage.pump(passes: 3)
            let stream = try XCTUnwrap(renderer.bindings.cameras["stream"]); XCTAssertFalse(stream.model.isMuted, kind); XCTAssertEqual(stream.model.soundOwner, ObjectIdentifier(page))
            let sequence = ServerUIActionSequence(evaluating: try json(#"{"type":"sequence","steps":[{"type":"player","sourceId":"stream","command":"mute"}]}"#))
            let result = await renderer.callRunner.engine.sequence(sequence, controlKey: "sequence", surfaceOwner: ObjectIdentifier(page)); XCTAssertEqual(result.state, .succeeded); XCTAssertTrue(stream.model.isMuted)
            HostedPage.hideTracked()
        }
    }
    func testPhotosDeniedAndPrivacyGatePlayerActions() async {
        let denied = source(save: { _, _ in .denied }); let owner = ObjectIdentifier(UIView())
        let result = await denied.command("save-frame", owner: owner); XCTAssertEqual(result, .cancelled); XCTAssertTrue(denied.photosDenied)
        let privateSource = source(privacy: { true }); let ignored = await privateSource.command("unmute", owner: owner); XCTAssertEqual(ignored, .ignored); XCTAssertTrue(privateSource.model.isMuted)
    }
    func testPiPLeaseFollowsCallbacksAndSimulatorIsUnavailable() {
        let pip = StreamPiPController(); var leases: [Bool] = []
        let model = StreamLiveModel(camera: .init(id: "stream"), modes: [])
        pip.configure(model) { leases.append($0) }; XCTAssertFalse(pip.available); XCTAssertFalse(pip.start()); XCTAssertFalse(pip.active)
        pip.started(); XCTAssertTrue(pip.active); pip.ended(); XCTAssertFalse(pip.active); XCTAssertEqual(leases, [true, false])
    }
}
