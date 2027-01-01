import CryptoKit
import HassDesign
import UIKit
import XCTest
@testable import HassCore
@testable import HassUI

// MARK: - Family-compatible hosted regressions (no device certification claim)

@MainActor
private final class HeldRoomDevicePublicationTransport: ServerUIPublicationTransport {
    private(set) var handler: (@Sendable (Result<Data, any Error>) -> Void)?

    func subscribe(capabilities: [String], handler: @escaping @Sendable (Result<Data, any Error>) -> Void) -> @Sendable () -> Void {
        self.handler = handler
        return {}
    }
}

@MainActor
final class ServerUIRoomDeviceAtomTests: XCTestCase {
    func testPassiveGrillDetailSpeaksItsAuthoredOfflineTextAndRestoresTheReading() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/family-grill.json")
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: url))
        guard case .roomDevice(_, let descriptor)? = publication.document.dataSources.first,
              case .roomDeviceControl(let detail)? = publication.document.pages.first?.surface.components.first else {
            return XCTFail("Expected the configured grill detail")
        }
        let id = try XCTUnwrap(detail.detailEntityId)
        for width: CGFloat in [390, 466, 834] {
            let store = EntityStore(), caller = HostedCaller(), atom = UKServerUIRoomDeviceAtom()
            store.replaceAll([EntityState(entityId: id, state: "unknown", attributes: ["unit_of_measurement": "°F"])])
            let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
            atom.update(detail, source: source, context: UKContext(store: store, caller: caller))
            atom.frame = CGRect(x: 0, y: 0, width: width, height: atom.gridHeight(forWidth: width))
            atom.layoutIfNeeded()
            let tile = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKGlassTileView }.first)
            XCTAssertTrue(tile.model.isUnavailable, "width \(width)")
            XCTAssertEqual(tile.model.subtitle, "Device offline", "width \(width)")
            XCTAssertEqual(tile.accessibilityValue, "Device offline", "width \(width)")
            store.apply([EntityState(entityId: id, state: "83", attributes: ["unit_of_measurement": "°F"])])
            let restored = await HostedPage.settle { tile.accessibilityValue == "83 °F" && !tile.model.isUnavailable }
            XCTAssertTrue(restored, "width \(width)")
            XCTAssertEqual(tile.model.subtitle, "83 °F", "width \(width)")
            XCTAssertTrue(tile.model.actions.isEmpty, "width \(width)")
            XCTAssertTrue(caller.calls.isEmpty, "width \(width)")
        }
    }

    private func publication(roomTile: Bool = false, initialMinutes: Int = 10) throws -> ServerUICompositionPublication {
        try ServerUIRendererFixture.publication(fixture(roomTile ? "fan-room" : "fan-timer", initialMinutes: initialMinutes))
    }

    /// The renderer fixture with one fan atom, last on its first page.
    private func fixture(_ control: String, initialMinutes: Int = 10) throws -> JSONValue {
        func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        var root = try ServerUIRendererFixture.json()
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        sources.append(try json("""
            {"id":"source-device","kind":"model","model":"bathroom-fan@1","inputs":{
              "id":"synthetic-fan","roomTitle":"Synthetic Room","autoUnlockEntityId":"input_boolean.demo_auto",
              "deadlineEntityId":"input_datetime.demo_deadline","lockEntityId":"input_boolean.demo_lock",
              "pendingEntityId":"input_boolean.demo_pending","powerEntityId":"switch.demo_fan",
              "scriptService":"demo_fan_command","timerEntityId":"timer.demo_fan"}}
            """))
        var components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        components.append(try json("""
            {"id":"authored-countdown","title":"My Fan Timer","type":"room-device-control","layout":{"span":1},
              "icon":{"type":"sf-symbol","name":"timer","rendering":"canonical","unavailable":"reject"},
              "binding":{"sourceId":"source-device"},"props":{"control":"fan-timer","family":"air","initialMinutes":\(initialMinutes),
              "options":[{"value":"10","label":"Ten minutes","actionLabel":"Stop after ten minutes"},
                         {"value":"30","label":"Half an hour","actionLabel":"Stop after half an hour"}],
              "labels":{"loading":"Reading fan","unavailable":"Fan offline","failed":"No fan response",
                        "on":"Enabled","off":"Disabled","action":"Start timer","cancel":"Clear timer","footnote":"My timer help"}}}
            """))
        if control != "fan-timer" {
            guard case .object(var component) = components.removeLast(),
                  case .object(var props) = component["props"],
                  let modalId = root["document"]?["modals"]?.array?.first?["id"] else { throw DeviceFixtureError() }
            props["control"] = .string(control)
            props["initialMinutes"] = nil
            props["options"] = .array([])
            props["modalId"] = control == "fan-room" ? modalId : nil
            props["fanRail"] = control != "fan-room" ? nil : try json("""
                {"order":["lock","power"],"powerIcon":{"type":"sf-symbol","name":"power","rendering":"canonical","unavailable":"reject"},
                 "lockedIcon":{"type":"sf-symbol","name":"lock.fill","rendering":"canonical","unavailable":"reject"},
                 "unlockedIcon":{"type":"sf-symbol","name":"lock.open","rendering":"canonical","unavailable":"reject"},
                 "powerOn":"Start fan","powerOff":"Stop fan","lock":"Hold fan","unlock":"Release fan","locked":"Held"}
                """)
            component["props"] = .object(props)
            components.append(.object(component))
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components))
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities",
            to: .array((ServerUICompositionPublication.firstSliceCapabilities + ["sh.bathroom-fan@1"]).sorted().map(JSONValue.string)))
        return root
    }

    private struct DeviceFixtureError: Error {}

    func testTimerAuthoringIdentityAXAndReachableControlsAcrossFamilyWidths() throws {
        let publication = try publication()
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = publication.document.dataSources.last else { return XCTFail("Expected domain contract") }
        for (family, size) in [("iPhone", CGSize(width: 390, height: 844)), ("Duo", CGSize(width: 540, height: 720)),
                               ("iPad", CGSize(width: 834, height: 1194))] {
            let store = EntityStore()
            store.replaceAll([
                EntityState(entityId: "switch.demo_fan", state: "off"),
                EntityState(entityId: "input_boolean.demo_lock", state: "off"),
                EntityState(entityId: "input_boolean.demo_pending", state: "off"),
                EntityState(entityId: "input_boolean.demo_auto", state: "off")
            ])
            let caller = HostedCaller(), context = UKContext(store: store, caller: caller)
            let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
            let atom = UKServerUIRoomDeviceAtom()
            atom.update(control, source: source, context: context)
            let controller = UIViewController()
            controller.view.addSubview(atom)
            let window = HostedPage.show(controller, size: HostedPage.inScene(size))
            defer { window.isHidden = true }
            controller.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let height = atom.gridHeight(forWidth: size.width - 32)
            atom.frame = CGRect(x: 16, y: 30, width: size.width - 32, height: height)
            atom.layoutIfNeeded()
            let ten = try XCTUnwrap(FeatureHost.view("authored-countdown.timerOption.10", in: atom) as? UIControl, family)
            XCTAssertEqual(ten.accessibilityLabel, "Ten minutes", family)
            XCTAssertTrue(ten.accessibilityTraits.contains(.selected), family)
            XCTAssertGreaterThanOrEqual(ten.bounds.height, 44, family)
            let start = try XCTUnwrap(FeatureHost.view("authored-countdown.setTimer", in: atom) as? UIControl, family)
            XCTAssertTrue(start.isEnabled, family)
            XCTAssertNotNil(FeatureHost.view("authored-countdown.timerOption.30", in: atom), family)
            atom.update(control, source: source, context: context)
            XCTAssertTrue(ten === FeatureHost.view("authored-countdown.timerOption.10", in: atom), "Compatible updates retain native focus identity: \(family)")
            guard case .roomDeviceControl(let replacement)? = try self.publication(initialMinutes: 30).document.pages[0].surface.components.last else {
                return XCTFail("Expected updated timer")
            }
            atom.update(replacement, source: source, context: context)
            let thirty = try XCTUnwrap(FeatureHost.view("authored-countdown.timerOption.30", in: atom))
            XCTAssertTrue(thirty.accessibilityTraits.contains(.selected), "An unedited default follows accepted authoring changes: \(family)")
            XCTAssertFalse(atom.hasLocalEdits, family)
        }
    }

    func testPendingSourceAndEditedTimerCannotBeRetargetedByPublication() throws {
        let publication = try publication()
        let (host, window, _) = try ServerUIRendererFixture.host(publication: publication)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let atom = try XCTUnwrap(page.nodes["authored-countdown"]?.view as? UKServerUIRoomDeviceAtom)
        let option = try XCTUnwrap(FeatureHost.view("authored-countdown.timerOption.30", in: atom) as? UIControl)
        option.sendActions(for: .touchUpInside)
        XCTAssertTrue(atom.hasLocalEdits)
        // The canonical first-slice publication would remove the edited timer and its descriptor.
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication())) { error in
            XCTAssertEqual((error as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
    }

    func testCachedHostRetriesADeferredRoomDeviceRebindOnNavigationWithoutRelayout() async throws {
        try await checkDeferredRoomDeviceRebind(mountSheet: false)
    }

    func testCachedHostKeepsTheOldBindingUntilTheAuthoredSheetCloses() async throws {
        try await checkDeferredRoomDeviceRebind(mountSheet: true)
    }

    private func checkDeferredRoomDeviceRebind(mountSheet: Bool) async throws {
        func reply(_ control: String, revision: Int) throws -> Data {
            let change = ServerUIRendererFixture.changing
            var json = try fixture(control)
            let atom = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array?.last)
            var page = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array)
            page.removeLast()
            json = try change(json, "/document/pages/0/components", .array(page))
            let modal = try XCTUnwrap(json["document"]?["modals"]?.array?.first?["components"]?.array)
            json = try change(json, "/document/modals/0/components", .array(modal + [atom]))
            json = try change(json, "/document/assets", .array([]))
            json = try change(json, "/document/theme/background", .object(["type": .string("solid"), "token": .string("shell-base@1")]))
            let caps = try XCTUnwrap(json["capabilities"]?.array).filter { $0 != .string("sh.assets.publisher@1") }
            json = try change(json, "/capabilities", .array(caps))
            let emptyAssets = SHA256.hash(data: Data("[]".utf8)).map { String(format: "%02x", $0) }.joined()
            json = try change(json, "/assetManifestSha256", .string(emptyAssets))
            json = try change(json, "/revision", .number(Double(revision)))
            let bytes = try JSONEncoder().encode(json)
            let envelope = try JSONSerialization.jsonObject(with: bytes)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            return try JSONSerialization.data(withJSONObject: [
                "state": "published", "epoch": "room-rebind", "revision": revision, "envelopeSha256": digest, "envelope": envelope,
            ] as [String: Any])
        }
        let nextReply = try reply("fan-power", revision: 2)
        let first = ServerUIPublicationEvent.judge(.success(try reply("fan-lock", revision: 1)))
        let next = ServerUIPublicationEvent.judge(.success(nextReply))
        guard case let .published(initial) = first, case let .published(replacement) = next else {
            return XCTFail("Both fixture publications must compile: \(first), \(next)")
        }
        let directory = URL.temporaryDirectory.appendingPathComponent("room-rebind-\(UUID())")
        let session = AppSession(tokenStore: InMemoryTokenStore(),
            snapshotCache: EntitySnapshotCache(fileURL: directory.appendingPathComponent("entities")),
            houseConfigCache: HouseConfigCache(fileURL: directory.appendingPathComponent("house")),
            buildDefault: nil, launchArguments: [])
        defer { session.signOut(); try? FileManager.default.removeItem(at: directory) }
        let server = HassServer(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:1")))
        try session.didSignIn(server: server, tokens: .init(accessToken: "synthetic", expiresAt: .distantFuture, refreshToken: "synthetic"))
        guard case .signedIn(let connection, _) = session.phase else { return XCTFail("Expected synthetic session") }
        let partition = try ServerUIPublicationPartition(server: server)
        let cache = partition.storageDirectory(in: directory)
        let seed = ServerUIPublicationStore<Int>(partition: partition, cacheDirectory: cache,
            prepare: { _, _ in 1 }, discard: { _, _ in })
        await seed.bind(userID: "ha-user-1")
        await seed.apply(first)
        // The fan drops an optimistic value on any live change, so its states are in place before the source first reads them.
        connection.store.replaceAll([
            .init(entityId: "input_boolean.demo_lock", state: "off"),
            .init(entityId: "switch.demo_fan", state: "on"),
            .init(entityId: "input_boolean.demo_pending", state: "off"),
        ])
        let transport = HeldRoomDevicePublicationTransport()
        let runtime = UKServerUIProductionRuntime(session: session, connection: connection, privateRoot: directory,
                                                  transport: transport)
        defer { runtime.endSession() }
        let publicationStore = try XCTUnwrap(runtime.store)
        XCTAssertEqual(publicationStore.current, initial.publication)
        let host = UKServerUIProductionHost(runtime: runtime, session: session, connection: connection,
                                            environment: UKShellEnvironment())
        let window: UIWindow?
        if mountSheet {
            window = HostedPage.show(host, size: HostedPage.inScene(HostedPage.phoneSize))
        } else {
            // Give the cached renderer initial geometry without a window that could perform another layout pass.
            host.view.frame = CGRect(origin: .zero, size: HostedPage.phoneSize)
            host.viewDidLayoutSubviews()
            window = nil
        }
        defer { window?.isHidden = true; host.didMove(toParent: nil) }
        let renderer = try XCTUnwrap(host.renderer)
        let modalID = initial.publication.document.modals[0].id
        let source = try XCTUnwrap(renderer.bindings.devices["source-device"])
        guard case let .fan(config) = source.descriptor else { return XCTFail("Expected the fan") }
        let root = try ServerUIRendererFixture.root(renderer)
        let present = ServerUICompositionDocument.Action.present(modalId: modalID, arguments: .init(), ifPresented: .reject)
        let dismiss = ServerUICompositionDocument.Action.dismiss(scope: .currentModal)
        let page: UKServerUIPage?
        if mountSheet {
            try renderer.perform(present, from: root)
            let mounted = await FeatureHost.settleAsync(until: {
                guard let modal = renderer.modal, modal.presentingViewController != nil,
                      let page = modal.topViewController as? UKServerUIPage else { return false }
                return renderer.isEnabled(dismiss, from: page)
            })
            XCTAssertTrue(mounted)
            page = try XCTUnwrap(renderer.modal?.topViewController as? UKServerUIPage)
        } else {
            page = nil
        }
        XCTAssertNotNil(source.commands.overlay.commit(config.lockEntityId, value: "on", live: "off", revertAfter: .seconds(30)))
        if !mountSheet {
            XCTAssertThrowsError(try renderer.validateUpdate(replacement.publication)) {
                XCTAssertEqual(($0 as? UKServerUIRendererError)?.pointer, "/document/dataSources")
            }
        }
        try XCTUnwrap(transport.handler)(.success(nextReply))
        let deferred = await FeatureHost.settleAsync(until: { publicationStore.hasDeferredCandidate }, timeout: 2)
        XCTAssertTrue(deferred, "The same subscribed event reached the store and was held")
        XCTAssertEqual(publicationStore.current, initial.publication)

        connection.store.apply([.init(entityId: config.lockEntityId, state: "on")])
        let settled = await FeatureHost.settleAsync(until: { !source.hasPendingIntent })
        XCTAssertTrue(settled)
        if let page {
            let atom = try XCTUnwrap(page.nodes["authored-countdown"]?.view as? UKServerUIRoomDeviceAtom)
            XCTAssertEqual(atom.definition?.control, .fanLock)
            XCTAssertThrowsError(try renderer.validateUpdate(replacement.publication)) {
                XCTAssertEqual(($0 as? UKServerUIRendererError)?.pointer, "/document/localState")
            }
            try renderer.perform(dismiss, from: page)
        } else {
            XCTAssertNoThrow(try renderer.validateUpdate(replacement.publication))
            XCTAssertTrue(publicationStore.hasDeferredCandidate)
            // Change the navigation model without a UIKit transition or a request to lay out the host.
            try renderer.navigation.selectTab("tab-beta")
        }
        let adopted = await FeatureHost.settleAsync(until: { publicationStore.current == replacement.publication && renderer.modal == nil }, timeout: 3)
        XCTAssertTrue(adopted, "The navigation boundary must retry without another publication")
        XCTAssertFalse(publicationStore.hasDeferredCandidate)
        XCTAssertTrue(host.renderer === renderer)
        XCTAssertTrue(try ServerUIRendererFixture.root(renderer) === root)
        if mountSheet {
            let canReopen = await FeatureHost.settleAsync(until: { renderer.isEnabled(present, from: root) })
            XCTAssertTrue(canReopen)
            try renderer.perform(present, from: root)
            let reopened = try XCTUnwrap(renderer.modal?.topViewController as? UKServerUIPage)
            let rebound = try XCTUnwrap(reopened.nodes["authored-countdown"]?.view as? UKServerUIRoomDeviceAtom)
            XCTAssertEqual(rebound.definition?.control, .fanPower)
        } else {
            XCTAssertEqual(renderer.navigation.snapshot.selection, .tab("tab-beta"))
        }
    }

    func testRoomBodyAndBothNativeRailsAreIndependentAcrossFamilyWidths() async throws {
        let publication = try publication(roomTile: true)
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = publication.document.dataSources.last else { return XCTFail("Expected fan room atom") }
        for width in [390.0, 540.0, 834.0] {
            let store = EntityStore(), caller = HostedCaller()
            store.replaceAll([
                EntityState(entityId: "switch.demo_fan", state: "off"),
                EntityState(entityId: "input_boolean.demo_lock", state: "off"),
                EntityState(entityId: "input_boolean.demo_pending", state: "off")
            ])
            let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
            let atom = UKServerUIRoomDeviceAtom()
            atom.update(control, source: source, context: UKContext(store: store, caller: caller))
            atom.frame = CGRect(x: 0, y: 0, width: width, height: atom.gridHeight(forWidth: width))
            atom.layoutIfNeeded()
            let lock = try XCTUnwrap(FeatureHost.view("authored-countdown.action.lock", in: atom) as? UIControl)
            let power = try XCTUnwrap(FeatureHost.view("authored-countdown.action.power", in: atom) as? UIControl)
            XCTAssertTrue(lock.accessibilityLabel?.contains("Hold fan") == true)
            XCTAssertTrue(power.accessibilityLabel?.contains("Start fan") == true)
            var navigation: ServerUICompositionDocument.Action?
            atom.onNavigate = { action, _ in navigation = action }
            let body = try XCTUnwrap(FeatureHost.view("authored-countdown", in: atom) as? UIControl)
            body.sendActions(for: .touchUpInside)
            XCTAssertEqual(navigation, control.navigationAction)
            XCTAssertTrue(caller.calls.isEmpty, "Opening the sheet cannot toggle power")
            lock.sendActions(for: .touchUpInside)
            await source.commands.waitForCalls()
            XCTAssertEqual(caller.calls, ["script.demo_fan_command"])
            XCTAssertEqual(caller.data.last?["command"] as? String, "lock")
            XCTAssertEqual(caller.data.last?["locked"] as? Bool, true)
        }
    }
}
