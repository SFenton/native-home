import HassCore
import HassTelemetry
import UIKit
import XCTest
@testable import HassUI

// MARK: - Configured camera fixtures

@MainActor
enum ServerUICameraHostedFixture {
    static func json() throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let camera = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUICameraFixture.json")))
        var root = try ServerUIRendererFixture.json()
        let sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources + [try XCTUnwrap(camera["source"])]))
        let nodes = try XCTUnwrap(root["document"]?["pages"]?.array?[0]["components"]?.array)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(nodes + [try XCTUnwrap(camera["tile"])]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals/0/components", to: .array([try XCTUnwrap(camera["viewer"])]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals/0/presentation/width", to: .string("page"))
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals/0/presentation/appearance", to: .string("dark"))
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array((ServerUICompositionPublication.firstSliceCapabilities
            + ["sh.camera-stream@1", "sh.camera-tile@1", "sh.camera-video@1", "sh.camera-controls@1", "sh.camera-viewer@1"]).sorted().map(JSONValue.string)))
        return root
    }

    static func publication(_ json: JSONValue? = nil) throws -> ServerUICompositionPublication {
        try ServerUIRendererFixture.publication(json ?? self.json())
    }

    static func inertPool() -> CameraStreamPool {
        CameraStreamPool(modes: [], observesApp: false, census: ResourceCensus())
    }

    static func authored(_ json: JSONValue) throws -> ServerUICompositionPublication {
        let components = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array)
        guard case .object(var tile) = try XCTUnwrap(components.last),
              case .object(var props) = try XCTUnwrap(tile["props"]) else {
            throw NSError(domain: "SyntheticCameraFixture", code: 2)
        }
        tile["type"] = .string("state-tile")
        tile["binding"] = .object(["sourceId": try XCTUnwrap(props.removeValue(forKey: "sourceId")),
                                   "projection": .string("camera-preview@1")])
        tile["props"] = .object(props)
        var changed = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/\(components.count - 1)", to: .object(tile))
        guard case .object(var video) = try XCTUnwrap(json["document"]?["modals"]?.array?[0]["components"]?.array?[0]),
              case .object(var videoProps) = try XCTUnwrap(video["props"]) else {
            throw NSError(domain: "SyntheticCameraFixture", code: 3)
        }
        video["type"] = "video"
        video["binding"] = .object(["sourceId": try XCTUnwrap(videoProps.removeValue(forKey: "sourceId")), "projection": "camera-live@1"])
        video["props"] = .object(videoProps)
        changed = try ServerUIRendererFixture.changing(changed, path: "/document/modals/0/components/0", to: .object(video))
        changed = try ServerUIRendererFixture.changing(changed, path: "/revision", to: .number(2))
        let capabilities = try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string)
            .map { id in
                switch id {
                case "sh.camera-tile@1": "sh.camera-tile-face@1"
                case "sh.camera-viewer@1": "sh.video-camera-source@1"
                default: id
                }
            }.sorted()
        return try publication(ServerUIRendererFixture.changing(changed, path: "/capabilities", to: .array(capabilities.map(JSONValue.string))))
    }

    static func descriptor() throws -> ServerUICameraDescriptor {
        guard case .camera(_, let configuration) = try publication().document.dataSources.last else {
            throw NSError(domain: "SyntheticCameraFixture", code: 1)
        }
        return configuration
    }

    static func store() -> EntityStore {
        let store = EntityStore()
        store.replaceAll([
            EntityState(entityId: "camera.demo_entry", state: "idle"),
            EntityState(entityId: "input_boolean.demo_recording", state: "off")
        ])
        return store
    }

    static func reader() throws -> UKCameraReadProvider {
        UKCameraReadProvider(descriptors: [try descriptor()], appear: { _ in }, disappear: { _ in },
                             retry: { _ in }, snapshotURL: { _ in nil }, offline: { false })
    }
}

// MARK: - Command lifetime, privacy and permission

@MainActor
final class ServerUICameraIntentTests: XCTestCase {
    func testScopedReaderRejectsUnknownStreamsSnapshotsAndPublicationRetargeting() throws {
        let descriptor = try ServerUICameraHostedFixture.descriptor()
        var leases: [Bool] = [], retries = 0, snapshots: [String] = []
        var offline = false
        let reader = UKCameraReadProvider(descriptors: [descriptor], appear: { _ in leases.append(true) },
            disappear: { _ in leases.append(false) }, retry: { _ in retries += 1 },
            snapshotURL: { id in snapshots.append(id); return URL(string: "https://example.invalid/snapshot") },
            offline: { offline })
        let camera = descriptor.camera(title: "Demo")
        reader.setVisible(camera, true)
        reader.setVisible(camera, false)
        reader.retry(camera)
        XCTAssertNotNil(reader.snapshotURL(descriptor.snapshotEntityId))
        let unapproved = HomeConfig.Camera(title: "Other", entityId: camera.entityId, rtcStreamId: "unapproved", aspectRatio: 1)
        reader.setVisible(unapproved, true)
        reader.retry(unapproved)
        XCTAssertNil(reader.snapshotURL("camera.demo_not_approved"))
        XCTAssertEqual(leases, [true, false])
        XCTAssertEqual(retries, 1)
        XCTAssertEqual(snapshots, [descriptor.snapshotEntityId])
        offline = true
        XCTAssertTrue(reader.isOffline)

        let publication = try ServerUICameraHostedFixture.publication()
        let context = UKContext(store: ServerUICameraHostedFixture.store())
        XCTAssertThrowsError(try UKServerUIRenderer(publication: publication, context: context,
            backdrop: ServerUIRendererFixture.backdrop())) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .unavailableSource)
        }
        let host = try UKServerUIRenderer(publication: publication, context: context,
            backdrop: ServerUIRendererFixture.backdrop(), cameraPool: ServerUICameraHostedFixture.inertPool(), cameraReader: reader)
        let index = publication.document.dataSources.count - 1
        let changed = try ServerUIRendererFixture.changing(ServerUICameraHostedFixture.json(),
            path: "/document/dataSources/\(index)/inputs/rtcStreamId", to: .string("unapproved"))
        XCTAssertThrowsError(try host.validateUpdate(ServerUICameraHostedFixture.publication(changed)))
        XCTAssertEqual(host.publication, publication)
        XCTAssertNil(host.pageContext.connection)
    }

    private final class DelayedCaller: HassServiceCalling {
        struct Failure: Error {}
        var targets: [String?] = []
        var commands: [String] = []
        private var continuation: CheckedContinuation<Void, Error>?
        private var waiting: CheckedContinuation<Void, Never>?
        func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
            commands.append("\(domain).\(service)")
            targets.append(data["entity_id"] as? String)
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                waiting?.resume()
                waiting = nil
            }
        }
        func waitForStart() async {
            if continuation != nil { return }
            await withCheckedContinuation { waiting = $0 }
        }
        func complete() { continuation?.resume(); continuation = nil }
        func fail() { continuation?.resume(throwing: Failure()); continuation = nil }
    }

    @MainActor
    private final class HeldSnapshotSaver {
        private var results: [CheckedContinuation<CameraSnapshotSaver.Result, Never>] = []
        private var starts: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
        private(set) var calls = 0

        func save() async -> CameraSnapshotSaver.Result {
            await withCheckedContinuation { result in
                results.append(result)
                calls += 1
                let ready = starts.filter { calls >= $0.count }
                starts.removeAll { calls >= $0.count }
                ready.forEach { $0.continuation.resume() }
            }
        }

        func waitForStart(_ count: Int) async {
            if calls >= count { return }
            await withCheckedContinuation { starts.append((count, $0)) }
        }

        func complete(_ result: CameraSnapshotSaver.Result) {
            results.removeFirst().resume(returning: result)
        }
    }

    @MainActor
    private final class CameraAvailability {
        var hidden = false
        var offline = false
    }

    private func authoredControls() throws -> ServerUICompositionDocument.CameraControls {
        var json = try ServerUICameraHostedFixture.json()
        let root = "/document/modals/0/components/0/props/controls"
        for (path, value) in [
            ("\(root)/0/title", "Take still"),
            ("\(root)/0/busyTitle", "Saving still"),
            ("\(root)/0/failureTitle", "Snapshot failed"),
            ("\(root)/1/title", "Silent"),
            ("\(root)/1/activeTitle", "Audible"),
            ("\(root)/2/title", "Start clip"),
            ("\(root)/2/activeTitle", "Capturing"),
            ("\(root)/2/busyTitle", "Changing clip"),
            ("\(root)/2/failureTitle", "Clip failed")
        ] {
            json = try ServerUIRendererFixture.changing(json, path: path, to: .string(value))
        }
        let publication = try ServerUICameraHostedFixture.publication(json)
        guard case .cameraViewer(let controls) = publication.document.modals[0].surface.components[0] else {
            throw XCTSkip("Camera viewer fixture is unavailable")
        }
        return controls
    }

    private func controlHosts(controls: ServerUICompositionDocument.CameraControls, source: UKServerUICameraSource,
                              size: CGSize) -> (roots: [UIView], windows: [UIWindow]) {
        let standalone = UKServerUICameraControls(controls: controls, source: source, presenter: { nil },
                                                  error: { _ in XCTFail("No gesture") })
        let viewerControls = UKServerUICameraControls(controls: controls, source: source, presenter: { nil },
                                                      error: { _ in XCTFail("No gesture") })
        let viewer = UKServerUICameraViewerContent(video: UIView(), controls: viewerControls, aspect: 16 / 9)
        let standaloneController = UIViewController()
        standaloneController.view = standalone
        let viewerController = UIViewController()
        viewerController.view = viewer
        return ([standalone, viewer], [
            HostedPage.show(standaloneController, size: HostedPage.inScene(size)),
            HostedPage.show(viewerController, size: HostedPage.inScene(size))
        ])
    }

    private func buttons(in root: UIView) -> [UKCameraControlButton] {
        ["snapshot", "sound", "record"].compactMap { intent in
            HostedPage.descendants(of: root).first { $0.accessibilityIdentifier == "demo-camera-viewer.\(intent)" }
                as? UKCameraControlButton
        }
    }

    private func assertValues(_ values: [String?], in roots: [UIView], file: StaticString = #filePath,
                              line: UInt = #line) {
        for root in roots {
            XCTAssertEqual(buttons(in: root).map(\.accessibilityValue), values, file: file, line: line)
        }
    }

    func testRecordingPinsActualCallEvenAfterEarlyStateConfirmationAndBlocksSourceReplacement() async throws {
        let publication = try ServerUICameraHostedFixture.publication()
        let caller = DelayedCaller(), store = ServerUICameraHostedFixture.store()
        defer { caller.complete() }
        let pool = ServerUICameraHostedFixture.inertPool()
        let bindings = UKServerUIBindings(sources: publication.document.dataSources, context: UKContext(store: store, caller: caller), cameraPool: pool)
        let source = try XCTUnwrap(bindings.cameras["demo-camera-source"])
        try source.perform(.record)
        await caller.waitForStart()
        store.apply([EntityState(entityId: "input_boolean.demo_recording", state: "on")])
        XCTAssertTrue(source.hasPendingIntent, "A confirmation must not unpin the still-running call.")
        XCTAssertThrowsError(try bindings.validateReplacement([]))
        XCTAssertEqual(caller.commands, ["script.turn_on"])
        XCTAssertEqual(caller.targets, ["script.demo_recording"])
        caller.complete()
        await source.actions?.waitForCalls()
    }

    func testPrivacyAndUnavailableStatesRevalidateBeforeAnyIntent() throws {
        for hidden in [true, false] {
            let store = ServerUICameraHostedFixture.store(), caller = HostedCaller()
            if !hidden { store.apply([EntityState(entityId: "camera.demo_entry", state: "unavailable")]) }
            let source = UKServerUICameraSource(configuration: try ServerUICameraHostedFixture.descriptor(),
                                                context: UKContext(store: store, caller: caller),
                                                pool: ServerUICameraHostedFixture.inertPool(), privacy: { hidden },
                                                saveSnapshot: { _, _ in XCTFail("Unavailable/private cameras must prevent the saver"); return .failed })
            XCTAssertEqual(source.status, hidden ? "Private camera" : "Camera unavailable")
            for intent in [ServerUICompositionDocument.CameraIntent.record, .snapshot, .sound] {
                XCTAssertThrowsError(try source.perform(intent))
            }
            XCTAssertTrue(caller.calls.isEmpty)
        }
    }

    func testDeniedSnapshotStaysExplicitAndPinnedUntilAcknowledgedWithoutCallingPhotos() async throws {
        let source = UKServerUICameraSource(configuration: try ServerUICameraHostedFixture.descriptor(),
                                            context: UKContext(store: ServerUICameraHostedFixture.store()),
                                            pool: ServerUICameraHostedFixture.inertPool(),
                                            saveSnapshot: { _, _ in .denied })
        try source.perform(.snapshot)
        XCTAssertTrue(source.hasPendingIntent)
        await source.waitForSnapshot()
        XCTAssertTrue(source.photosDenied)
        XCTAssertTrue(source.hasPendingIntent)
        source.acknowledgePhotosDenied()
        XCTAssertFalse(source.hasPendingIntent)
    }

    func testSnapshotResultsAndSoundUseInjectedNativePathsWithoutStartingAStream() async throws {
        for result in [CameraSnapshotSaver.Result.saved, .failed] {
            let pool = ServerUICameraHostedFixture.inertPool()
            let source = UKServerUICameraSource(configuration: try ServerUICameraHostedFixture.descriptor(),
                                                context: UKContext(store: ServerUICameraHostedFixture.store()), pool: pool,
                                                saveSnapshot: { _, _ in result })
            try source.perform(.sound)
            XCTAssertFalse(source.model.isMuted)
            try source.perform(.sound)
            XCTAssertTrue(source.model.isMuted)
            try source.perform(.snapshot)
            XCTAssertEqual(source.snapshot, .saving)
            XCTAssertFalse(source.canPerform(.snapshot))
            await source.waitForSnapshot()
            XCTAssertEqual(source.snapshot, result == .saved ? .saved : .failed)
            XCTAssertFalse(source.hasPendingIntent)
            XCTAssertFalse(pool.shouldRun(source.camera))
        }
    }

    func testPendingRecordingPinsControlRemovalOrderAndParentAttachmentWithoutLoadingUI() async throws {
        let json = try ServerUICameraHostedFixture.json()
        let publication = try ServerUICameraHostedFixture.publication(json)
        let caller = DelayedCaller()
        defer { caller.complete() }
        let host = try UKServerUIRenderer(publication: publication,
                                          context: UKContext(store: ServerUICameraHostedFixture.store(), caller: caller),
                                          backdrop: ServerUIRendererFixture.backdrop(),
                                          cameraPool: ServerUICameraHostedFixture.inertPool(),
                                          cameraReader: ServerUICameraHostedFixture.reader())
        let source = try XCTUnwrap(host.bindings.cameras["demo-camera-source"])
        try source.perform(.record)
        await caller.waitForStart()
        let controls = try XCTUnwrap(json["document"]?["modals"]?.array?[0]["components"]?.array?[0]["props"]?["controls"]?.array)
        let viewer = try XCTUnwrap(json["document"]?["modals"]?.array?[0]["components"]?.array?[0])
        var grid = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array?[0])
        grid = try ServerUIRendererFixture.changing(grid, path: "/id", to: .string("demo-viewer-grid"))
        grid = try ServerUIRendererFixture.changing(grid, path: "/children", to: .array([viewer]))
        for (path, replacement) in [
            ("/document/modals/0/components/0/props/controls", JSONValue.array(Array(controls.reversed()))),
            ("/document/modals/0/components/0/props/controls", .array(Array(controls.dropFirst()))),
            ("/document/modals/0/components", .array([grid]))
        ] {
            let changed = try ServerUIRendererFixture.changing(json, path: path, to: replacement)
            let candidate = try ServerUICameraHostedFixture.publication(changed)
            XCTAssertThrowsError(try host.validateUpdate(candidate)) {
                XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
            }
        }
        XCTAssertFalse(host.isViewLoaded)
        XCTAssertEqual(host.publication, publication)
        caller.complete()
        await source.actions?.waitForCalls()
    }

    func testPoolRejectsStreamRetargetingWithoutCreatingAnotherModel() throws {
        let pool = ServerUICameraHostedFixture.inertPool()
        let source = UKServerUICameraSource(configuration: try ServerUICameraHostedFixture.descriptor(),
                                            context: UKContext(store: ServerUICameraHostedFixture.store()), pool: pool)
        let conflicting = HomeConfig.Camera(title: "Entry", entityId: source.camera.entityId, rtcStreamId: "demo_other",
                                            aspectRatio: source.camera.aspectRatio)
        XCTAssertFalse(pool.accepts(conflicting))
        XCTAssertTrue(pool.accepts(source.camera))
        XCTAssertEqual(pool.liveResources["CameraPool.models"], 1)
        XCTAssertFalse(pool.shouldRun(source.camera))
    }

    func testAllFamilyPresentationsKeepStableAccessibleControlsAtAX5WithoutStartingStreams() throws {
        let controls = try authoredControls()
        for width: CGFloat in [320, 390, 540, 768, 1024] {
            let pool = ServerUICameraHostedFixture.inertPool()
            let source = UKServerUICameraSource(configuration: try ServerUICameraHostedFixture.descriptor(),
                                                context: UKContext(store: ServerUICameraHostedFixture.store(),
                                                                   caller: HostedCaller()), pool: pool)
            let hosts = controlHosts(controls: controls, source: source,
                                     size: CGSize(width: width, height: 900))
            defer { hosts.windows.forEach { $0.isHidden = true } }
            for root in hosts.roots {
                root.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
                root.updateTraitsIfNeeded()
                root.layoutIfNeeded()
                let buttons = buttons(in: root)
                XCTAssertEqual(buttons.count, 3)
                guard buttons.count == 3 else { continue }
                XCTAssertEqual(buttons.map(\.accessibilityIdentifier),
                               ["demo-camera-viewer.snapshot", "demo-camera-viewer.sound", "demo-camera-viewer.record"])
                XCTAssertEqual(buttons.map(\.accessibilityLabel), ["Snapshot", "Sound", "Record"])
                XCTAssertEqual(buttons.map(\.accessibilityValue), [nil, "Off", "Not recording"])
                XCTAssertEqual(buttons.map(\.accessibilityUserInputLabels), [
                    ["Snapshot", "Take still"],
                    ["Sound", "Silent"],
                    ["Record", "Start clip"]
                ])
                XCTAssertTrue(buttons.allSatisfy(\.isAccessibilityElement))
                XCTAssertTrue(buttons.allSatisfy { $0.accessibilityTraits.contains(.button) && $0.isEnabled })
                XCTAssertFalse(buttons[0].accessibilityTraits.contains(.toggleButton))
                XCTAssertTrue(buttons.dropFirst().allSatisfy { $0.accessibilityTraits.contains(.toggleButton) })
                XCTAssertTrue(buttons.allSatisfy { $0.bounds.height >= 44 && $0.bounds.width > 0 })
                let frames = buttons.map { $0.convert($0.bounds, to: root) }
                XCTAssertTrue(zip(frames, frames.dropFirst()).allSatisfy { !$0.intersects($1) })
                XCTAssertTrue(HostedPage.labels(in: root).contains("Take still"))
                XCTAssertTrue(HostedPage.labels(in: root).contains("Silent"))
                XCTAssertTrue(HostedPage.labels(in: root).contains("Start clip"))
            }
            XCTAssertTrue(source.model === pool.model(for: source.camera))
            XCTAssertFalse(pool.shouldRun(source.camera))
        }
    }

    func testBothPresentationsExposeActualBusyRefusalAndUnavailableStateWithoutStaleValues() async throws {
        let controls = try authoredControls()
        let store = ServerUICameraHostedFixture.store()
        let caller = DelayedCaller()
        let saver = HeldSnapshotSaver()
        let availability = CameraAvailability()
        let descriptor = try ServerUICameraHostedFixture.descriptor()
        let reader = UKCameraReadProvider(descriptors: [descriptor], appear: { _ in }, disappear: { _ in },
                                         retry: { _ in }, snapshotURL: { _ in nil }, offline: { availability.offline })
        let source = UKServerUICameraSource(
            configuration: descriptor,
            context: UKContext(store: store, caller: caller),
            pool: CameraStreamPool(modes: [.webRTC], observesApp: false), reader: reader,
            privacy: { availability.hidden },
            saveSnapshot: { _, _ in await saver.save() })
        let hosts = controlHosts(controls: controls, source: source, size: CGSize(width: 390, height: 844))
        defer { hosts.windows.forEach { $0.isHidden = true } }
        let standaloneButtons = buttons(in: hosts.roots[0])
        let viewerButtons = buttons(in: hosts.roots[1])
        guard standaloneButtons.count == 3, viewerButtons.count == 3 else {
            return XCTFail("Both camera control presentations must contain one button per intent")
        }
        let snapshotButton = standaloneButtons[0]
        let standaloneSound = standaloneButtons[1]
        let viewerSound = viewerButtons[1]
        let recordButton = standaloneButtons[2]
        assertValues([nil, "Off", "Not recording"], in: hosts.roots)

        standaloneSound.sendActions(for: .touchUpInside)
        await FeatureHost.settleAsync()
        assertValues([nil, "On", "Not recording"], in: hosts.roots)
        XCTAssertTrue(HostedPage.labels(in: hosts.roots[0]).contains("Audible"))
        viewerSound.sendActions(for: .touchUpInside)
        await FeatureHost.settleAsync()
        assertValues([nil, "Off", "Not recording"], in: hosts.roots)
        XCTAssertTrue(caller.commands.isEmpty, "sound remains local")

        snapshotButton.sendActions(for: .touchUpInside)
        await saver.waitForStart(1)
        await FeatureHost.settleAsync()
        assertValues(["Saving", "Off", "Not recording"], in: hosts.roots)
        XCTAssertTrue(snapshotButton.accessibilityTraits.contains(.notEnabled))
        saver.complete(.saved)
        await source.waitForSnapshot()
        await FeatureHost.settleAsync()
        assertValues(["Saved to Photos", "Off", "Not recording"], in: hosts.roots)

        snapshotButton.sendActions(for: .touchUpInside)
        await saver.waitForStart(2)
        saver.complete(.failed)
        await source.waitForSnapshot()
        await FeatureHost.settleAsync()
        assertValues(["Couldn't save the snapshot", "Off", "Not recording"], in: hosts.roots)

        snapshotButton.sendActions(for: .touchUpInside)
        await saver.waitForStart(3)
        saver.complete(.denied)
        await source.waitForSnapshot()
        await FeatureHost.settleAsync()
        assertValues(["Allow Photos Access", "Off", "Not recording"], in: hosts.roots)
        XCTAssertTrue(snapshotButton.accessibilityTraits.contains(.notEnabled))
        source.acknowledgePhotosDenied()
        await FeatureHost.settleAsync()
        assertValues([nil, "Off", "Not recording"], in: hosts.roots)

        recordButton.sendActions(for: .touchUpInside)
        await caller.waitForStart()
        await FeatureHost.settleAsync()
        assertValues([nil, "Off", "Changing recording"], in: hosts.roots)
        XCTAssertTrue(recordButton.accessibilityTraits.contains(.notEnabled))
        caller.complete()
        await source.actions?.waitForCalls()
        await FeatureHost.settleAsync()
        assertValues([nil, "Off", "Recording"], in: hosts.roots)
        XCTAssertTrue(HostedPage.labels(in: hosts.roots[0]).contains("Capturing"))

        store.apply([EntityState(entityId: "input_boolean.demo_recording", state: "on")])
        await FeatureHost.settleAsync()
        recordButton.sendActions(for: .touchUpInside)
        await caller.waitForStart()
        await FeatureHost.settleAsync()
        assertValues([nil, "Off", "Changing recording"], in: hosts.roots)
        caller.fail()
        await source.actions?.waitForCalls()
        await FeatureHost.settleAsync()
        assertValues([nil, "Off", "Recording"], in: hosts.roots)
        XCTAssertTrue(HostedPage.labels(in: hosts.roots[0]).contains("Clip failed"))
        XCTAssertTrue(HostedPage.labels(in: hosts.roots[0]).contains("Could not change recording."))

        availability.hidden = true
        store.apply([EntityState(entityId: "camera.demo_entry", state: "streaming")])
        await FeatureHost.settleAsync()
        assertValues(["Private camera", "Private camera", "Private camera"], in: hosts.roots)
        XCTAssertTrue(buttons(in: hosts.roots[0]).allSatisfy { !$0.isEnabled })
        XCTAssertFalse(HostedPage.labels(in: hosts.roots[0]).contains("Could not change recording."))

        availability.hidden = false
        source.model.firstFrame(.webRTC)
        availability.offline = true
        store.apply([EntityState(entityId: "camera.demo_entry", state: "idle")])
        await FeatureHost.settleAsync()
        assertValues(["Camera unavailable", "Camera unavailable", "Camera unavailable"], in: hosts.roots)
        XCTAssertEqual(source.status, "Live", "retained video status is independent of control eligibility")

        availability.offline = false
        store.apply([EntityState(entityId: "camera.demo_entry", state: "unavailable")])
        await FeatureHost.settleAsync()
        assertValues(["Camera unavailable", "Camera unavailable", "Camera unavailable"], in: hosts.roots)

        store.apply([
            EntityState(entityId: "camera.demo_entry", state: "idle"),
            EntityState(entityId: "input_boolean.demo_recording", state: "unknown")
        ])
        await FeatureHost.settleAsync()
        assertValues([nil, "Off", "Unavailable"], in: hosts.roots)
        XCTAssertTrue(recordButton.accessibilityTraits.contains(.notEnabled))
        XCTAssertEqual(caller.commands, ["script.turn_on", "script.turn_on"])
        XCTAssertEqual(caller.targets, ["script.demo_recording", "script.demo_recording"])
    }

    func testAllFamilyConfiguredTileKeepsAuthoredAccessibilityContract() throws {
        for width: CGFloat in [320, 390, 540, 768, 1024] {
            var json = try ServerUICameraHostedFixture.json()
            let components = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array)
            let tilePath = "/document/pages/0/components/\(components.count - 1)"
            json = try ServerUIRendererFixture.changing(json, path: "\(tilePath)/title", to: .string("Front Door"))
            json = try ServerUIRendererFixture.changing(json, path: "\(tilePath)/props/openHint",
                                                        to: .string("Opens the front door camera"))
            let pool = ServerUICameraHostedFixture.inertPool()
            let host = try UKServerUIRenderer(publication: ServerUICameraHostedFixture.publication(json),
                                              context: UKContext(store: ServerUICameraHostedFixture.store()),
                                              backdrop: ServerUIRendererFixture.backdrop(), cameraPool: pool,
                                              cameraReader: ServerUICameraHostedFixture.reader())
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 900)))
            defer { window.isHidden = true }
            let root = try ServerUIRendererFixture.root(host)
            let tileHost = try XCTUnwrap(root.nodes["demo-camera-tile"]?.view)
            let tile = try XCTUnwrap(tileHost.subviews.compactMap { $0 as? UKCameraTileView }.first)

            XCTAssertTrue(HostedPage.labels(in: tile).contains("Front Door"), "the authored visible title stays at \(width)")
            XCTAssertEqual(tile.accessibilityLabel, "Front Door camera", "camera context stays in the spoken label at \(width)")
            XCTAssertEqual(tile.accessibilityHint, "Opens the front door camera", "the authored hint stays at \(width)")
            XCTAssertEqual(tile.accessibilityValue, "Snapshot", "the authored status remains the spoken value at \(width)")
            XCTAssertTrue(tile.accessibilityTraits.contains(.button))
            XCTAssertTrue(tile.isEnabled, "the configured camera action stays enabled at \(width)")
            var activated = false
            tile.onOpen = { activated = $0 === tile }
            XCTAssertTrue(tile.accessibilityActivate(), "VoiceOver can open the camera at \(width)")
            XCTAssertTrue(activated)
        }
    }
}

// MARK: - Parent-run all-family journey

/// Synthetic journey definitions only; the parent owns device execution and visual/AX evidence.
@MainActor
final class ServerUICameraJourneyTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    func testAllFamilyTileViewerReturnKeepsIdentityFullHeightAndMutedAudio() throws {
        for size in [CGSize(width: 390, height: 844), CGSize(width: 540, height: 720),
                     CGSize(width: 1024, height: 720), CGSize(width: 768, height: 1024)] {
            let json = try ServerUICameraHostedFixture.json()
            let publication = try ServerUICameraHostedFixture.publication(json)
            let authored = try ServerUICameraHostedFixture.authored(json)
            XCTAssertEqual(authored.document, publication.document)
            let pool = ServerUICameraHostedFixture.inertPool()
            let backdrop = try ServerUIRendererFixture.backdrop()
            let host = try UKServerUIRenderer(publication: publication,
                                              context: UKContext(store: ServerUICameraHostedFixture.store()),
                                              backdrop: backdrop, cameraPool: pool,
                                              cameraReader: ServerUICameraHostedFixture.reader())
            let window = HostedPage.show(host, size: HostedPage.inScene(size))
            defer { window.isHidden = true }
            let root = try ServerUIRendererFixture.root(host)
            let tileHost = try XCTUnwrap(root.nodes["demo-camera-tile"]?.view)
            let tile = try XCTUnwrap(tileHost.subviews.compactMap { $0 as? UKCameraTileView }.first)
            let source = try XCTUnwrap(host.bindings.cameras["demo-camera-source"])
            let frame = tile.frame
            let spoken = [tile.accessibilityLabel, tile.accessibilityValue, tile.accessibilityHint]
            try host.apply(publication: authored, backdrop: backdrop)
            root.view.layoutIfNeeded()
            XCTAssertTrue(root.nodes["demo-camera-tile"]?.view === tileHost)
            XCTAssertTrue(tile.superview === tileHost)
            XCTAssertEqual(tile.frame, frame)
            XCTAssertEqual([tile.accessibilityLabel, tile.accessibilityValue, tile.accessibilityHint], spoken)
            XCTAssertTrue(tile.accessibilityTraits.contains(.button))
            tile.sendActions(for: .touchUpInside)
            HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil }
            let modal = try XCTUnwrap(host.modal)
            let viewer = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
            XCTAssertEqual(modal.options.height, .full)
            XCTAssertEqual(modal.options.width, .page)
            if #available(iOS 18.0, *) { XCTAssertNil(modal.preferredTransition) }
            XCTAssertTrue(viewer.nodes["demo-camera-viewer"]?.view is UKServerUICameraView)
            let controls = HostedPage.descendants(of: viewer.view).compactMap { $0 as? UKCameraControlButton }
            XCTAssertEqual(controls.map(\.accessibilityLabel), ["Snapshot", "Sound", "Record"])
            XCTAssertEqual(controls.map(\.accessibilityValue), [nil, "Off", "Unavailable"])
            XCTAssertEqual(controls.map(\.isEnabled), [true, true, false])
            try source.perform(.sound)
            XCTAssertFalse(source.model.isMuted)
            try host.perform(.dismiss(scope: .currentModal), from: viewer)
            HostedPage.until { host.modal == nil }
            XCTAssertTrue(source.model.isMuted)
            XCTAssertTrue(root.nodes["demo-camera-tile"]?.view === tileHost)
            XCTAssertTrue(host.bindings.cameras["demo-camera-source"] === source)
            XCTAssertFalse(pool.shouldRun(source.camera), "A context without a connection must never acquire a stream lease.")
        }
    }
}
