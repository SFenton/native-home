import HassCore
import UIKit
import XCTest
@testable import HassUI

// MARK: - Synthetic provider and publication

@MainActor
private enum RemoteRendererFixture {
    static func json(_ file: String = "ServerUIRemoteFixture.json") throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/\(file)")))
    }

    static func config() -> MediaRemoteConfig {
        let key = MediaRemoteButton("Demo", icon: "", action: .service("remote", "send_command", target: "remote.demo_unit", data: ["command": "UP"]))
        let hue = HueSyncConfig(powerEntityId: "switch.demo_power", lightSyncEntityId: "switch.demo_sync", syncModeEntityId: "select.demo_mode",
                                intensityEntityId: "select.demo_intensity", brightnessEntityId: "number.demo_brightness",
                                hdmiInputEntityId: "select.demo_input", hdmiStatusEntityIds: ["sensor.demo_input"])
        return .init(id: "demo-provider", title: "Demo", roomTitle: "Demo", remoteTitle: "Demo",
                     mediaEntityId: "media_player.demo_unit", controlEntityId: "media_player.demo_unit",
                     power: key, up: key, left: key, select: key, right: key, down: key, back: key, home: key,
                     keyboard: .init("Text", icon: "", action: .command(.textPrompt(targetEntityId: "media_player.demo_unit"))),
                     pause: key, play: key, volumeTitle: "Speaker", volumeEntityId: "media_player.demo_speaker",
                     volumeDown: key, volumeMute: key, volumeUp: key,
                     apps: [.init("Demo app", action: .service("script", "demo_app"),
                                  stateEntityId: "media_player.demo_unit", activeStates: ["playing"])],
                     devices: [.init("Demo player", entityId: "media_player.demo_unit", icon: "", semantics: .state, stateLabels: ["playing": "Now Playing"])], lightSync: hue)
    }

    static func host(size: CGSize, caller: any HassServiceCalling, value: JSONValue? = nil,
                     exactWidth: Bool = false) throws -> (UKServerUIRenderer, UKServerUIPage, ServerUIRemoteSession, UIWindow) {
        let store = EntityStore()
        store.replaceAll([.init(entityId: "media_player.demo_unit", state: "playing"),
                          .init(entityId: "media_player.demo_speaker", state: "on", attributes: ["volume_level": .number(0.2)])])
        let session = ServerUIRemoteSession(controller: .init(config: config(), store: store, caller: caller))
        let publication = try ServerUIRendererFixture.publication(value ?? json())
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: caller),
                                          backdrop: ServerUIRendererFixture.backdrop(), remoteProviders: ["demo-provider": session],
                                          viewerResidentId: { "demo-resident" })
        let window = HostedPage.show(host, size: exactWidth ? size : HostedPage.inScene(size))
        HostedPage.wait(0.1)
        let page = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)
        page.loadViewIfNeeded()
        return (host, page, session, window)
    }
}

@MainActor
private final class RemoteRendererDelayedCaller: HassServiceCalling {
    private var completion: CheckedContinuation<Void, Error>?
    private var started: CheckedContinuation<Void, Never>?
    struct Failure: Error {}
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        try await withCheckedThrowingContinuation {
            completion = $0
            started?.resume()
            started = nil
        }
    }
    func waitForStart() async {
        if completion != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func reject() { completion?.resume(throwing: Failure()); completion = nil }
}

// MARK: - Native regression evidence authored for parent execution

@MainActor
final class ServerUIRemoteRendererTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    /// The node's own state words win, then the ones the remote's configuration gives the device; the fallback is for a state neither names.
    func testADeviceWithNoStateWordsOfItsOwnReadsTheConfiguredOnes() throws {
        let index = 5
        let authored = try XCTUnwrap(RemoteRendererFixture.json()["document"]?["pages"]?.array?.first?["components"]?.array?[index]["props"]?["states"])
        for (states, text) in [(authored, authored.array?.first { $0["value"]?.string == "playing" }?["label"]?.string), (JSONValue.array([]), "Now Playing")] {
            let value = try ServerUIRendererFixture.changing(RemoteRendererFixture.json(), path: "/document/pages/0/components/\(index)/props/states", to: states)
            let (_, page, _, window) = try RemoteRendererFixture.host(size: CGSize(width: 390, height: 900), caller: HostedCaller(), value: value)
            defer { window.isHidden = true }
            let atom = try XCTUnwrap(page.nodes["demo-device"]?.view)
            let words = HostedPage.descendants(of: atom).compactMap { ($0 as? UILabel)?.text }
            XCTAssertTrue(try words.contains(XCTUnwrap(text)), "\(words)")
        }
    }

    func testRemoteRowsContainTheirContentAtFamilyWidthsAndAccessibilitySize() throws {
        let title = "Reading room media player with captions and a second display at the far end of the room"
        let value = try ServerUIRendererFixture.changing(RemoteRendererFixture.json(), path: "/document/pages/0/components/5/title", to: .string(title))
        var standard: [CGFloat] = [], accessible: [CGFloat] = []
        for width: CGFloat in [355, 466, 834] {
            let caller = HostedCaller()
            let (_, page, _, window) = try RemoteRendererFixture.host(size: CGSize(width: width, height: 900), caller: caller, value: value, exactWidth: true)
            defer { window.isHidden = true }
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                page.traitOverrides.preferredContentSizeCategory = category
                HostedPage.wait(0.1)
                HostedPage.layoutTracked()
                for id in ["demo-device", "demo-hue-power", "demo-hue-mode", "demo-hue-brightness", "demo-hue-input"] {
                    let atom = try XCTUnwrap(page.nodes[id]?.view as? UKServerUIRemoteAtom)
                    let row = try XCTUnwrap(HostedPage.descendants(of: atom).first { $0.accessibilityIdentifier == id + ".control" })
                    XCTAssertGreaterThan(row.bounds.height, 0, id)
                    XCTAssertGreaterThan(row.bounds.width, 0, id)
                    XCTAssertTrue(atom.bounds.insetBy(dx: -1, dy: -1).contains(row.convert(row.bounds, to: atom)), id)
                    if id == "demo-device" {
                        let label = try XCTUnwrap(HostedPage.descendants(of: row).compactMap { $0 as? UILabel }.first { $0.text == title })
                        XCTAssertEqual(label.traitCollection.preferredContentSizeCategory, category)
                        XCTAssertGreaterThanOrEqual(label.bounds.height + 1, label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height)
                        XCTAssertTrue(row.bounds.insetBy(dx: -1, dy: -1).contains(label.convert(label.bounds, to: row)))
                        if category == .large { standard.append(row.bounds.height) } else { accessible.append(row.bounds.height) }
                        let bounds = row.bounds
                        let fitted = atom.gridHeight(forWidth: bounds.width)
                        XCTAssertGreaterThan(atom.gridHeight(forWidth: bounds.width / 2), fitted)
                        XCTAssertEqual(row.bounds, bounds)
                        XCTAssertEqual(atom.gridHeight(forWidth: bounds.width), fitted, accuracy: 1)
                    } else if id == "demo-hue-brightness" {
                        let slider = try XCTUnwrap((row as? UKRemoteHueBrightnessRow)?.bodyView as? UISlider)
                        XCTAssertGreaterThan(slider.bounds.height, 0)
                        XCTAssertTrue(row.bounds.insetBy(dx: -1, dy: -1).contains(slider.convert(slider.bounds, to: row)))
                    } else if id == "demo-hue-input" {
                        let input = try XCTUnwrap(row as? UKRemoteHdmiRow)
                        XCTAssertFalse(input.isEnabled, "An unavailable input still occupies its fitted row.")
                    }
                }
            }
            XCTAssertTrue(caller.calls.isEmpty)
        }
        XCTAssertGreaterThan(try XCTUnwrap(standard.first), try XCTUnwrap(standard.last))
        XCTAssertGreaterThan(try XCTUnwrap(accessible.first), try XCTUnwrap(accessible.last))
        XCTAssertGreaterThan(try XCTUnwrap(accessible.first), try XCTUnwrap(standard.first))
    }

    func testChoiceFitsOnlyTheVisibleFaceAndHiddenContentTakesNoSpace() async throws {
        let feedback = Array(repeating: "No options are currently available.", count: 5).joined(separator: " ")
        let value = try ServerUIRendererFixture.changing(RemoteRendererFixture.json(), path: "/document/pages/0/components/7/props/unavailableText", to: .string(feedback))
        let caller = HostedCaller()
        let (_, page, session, window) = try RemoteRendererFixture.host(size: CGSize(width: 355, height: 850), caller: caller, value: value, exactWidth: true)
        defer { window.isHidden = true }
        let atom = try XCTUnwrap(page.nodes["demo-hue-mode"]?.view as? UKServerUIRemoteAtom)
        let row = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKRemoteHueChoiceRow }.first)
        let label = try XCTUnwrap(row.subviews.compactMap { $0 as? UILabel }.first { $0.text == feedback })
        XCTAssertFalse(label.isHidden)
        let width = row.bounds.width, missing = row.bounds.height
        XCTAssertGreaterThan(width, 0)
        session.controller.store.apply([.init(entityId: "select.demo_mode", state: "game",
                                              attributes: ["options": .array([.string("game"), .string("video")])])])
        let resized = await HostedPage.settle { label.isHidden && row.bounds.height > 0 && row.bounds.height < missing }
        XCTAssertTrue(resized)
        let available = row.bounds.height
        row.isHidden = true
        XCTAssertEqual(atom.gridHeight(forWidth: width), 0)
        row.isHidden = false
        XCTAssertEqual(atom.gridHeight(forWidth: width), available, accuracy: 1)
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testAuthoredPageDeviceTileMeasuresAndRetainsIdentityAtAllFamilyWidths() throws {
        var value = try RemoteRendererFixture.json()
        let components = try XCTUnwrap(value["document"]?["pages"]?.array?[0]["components"]?.array)
        let index = try XCTUnwrap(components.firstIndex { $0["props"]?["kind"] == .string("device") })
        let id = try XCTUnwrap(components[index]["id"]?.string)
        value = try ServerUIRendererFixture.changing(value, path: "/document/pages/0/components/\(index)/props/presentation", to: "tile")
        value = try ServerUIRendererFixture.changing(value, path: "/document/pages/0/components/\(index)/props/personalization",
            to: .object(["residentId": "demo-resident", "ownTitle": "Your PC", "otherTitle": "Demo PC"]))
        for width: CGFloat in [355, 390, 768, 1024] {
            let (host, page, _, window) = try RemoteRendererFixture.host(size: CGSize(width: width, height: 900), caller: HostedCaller(), value: value)
            defer { window.isHidden = true }
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.layoutTracked()
            let wrapper = try XCTUnwrap(page.nodes[id]?.view)
            let tile = try XCTUnwrap(HostedPage.descendants(of: wrapper).compactMap { $0 as? UKGlassTileView }.first)
            XCTAssertGreaterThan(tile.sizeThatFits(CGSize(width: width - 32, height: .greatestFiniteMagnitude)).height, 0)
            XCTAssertEqual(tile.model.behavior, .inert)
            XCTAssertEqual(tile.model.title, "Your PC")
            let next = try ServerUIRendererFixture.changing(value, path: "/revision", to: .number(2))
            try host.apply(publication: ServerUIRendererFixture.publication(next), backdrop: ServerUIRendererFixture.backdrop())
            XCTAssertTrue(page.nodes[id]?.view === wrapper)
        }
    }

    func testMissingProviderAndUnknownAppAreRejectedBeforeNativeAcceptance() throws {
        let publication = try ServerUIRendererFixture.publication(RemoteRendererFixture.json())
        XCTAssertThrowsError(try UKServerUIRenderer.preflight(publication)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .unavailableSource)
        }
        let caller = HostedCaller(), store = EntityStore()
        let session = ServerUIRemoteSession(controller: .init(config: RemoteRendererFixture.config(), store: store, caller: caller))
        let wrong = try ServerUIRendererFixture.changing(RemoteRendererFixture.json(),
                                                       path: "/document/pages/0/components/4/props/key", to: .string("Missing demo app"))
        XCTAssertThrowsError(try UKServerUIRenderer.preflight(ServerUIRendererFixture.publication(wrong),
                                                             remoteProviders: ["demo-provider": session], store: store)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.pointer, "/document/pages/0/components/4/props")
        }
    }

    func testGenericAppActionTileRetainsItsFaceAndUsesTheTypedProviderAtFamilyWidths() async throws {
        let value = try RemoteRendererFixture.json("ContractCorpus/accept/app-launch-tile.json")
        for width: CGFloat in [390, 466, 951, 1024] {
            let caller = HostedCaller()
            let (host, page, session, window) = try RemoteRendererFixture.host(
                size: CGSize(width: width, height: 900), caller: caller, value: value, exactWidth: true
            )
            defer { window.isHidden = true }
            XCTAssertEqual(window.bounds.width, width)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.layoutTracked()
            let wrapper = try XCTUnwrap(page.nodes["demo-app"]?.view)
            let tile = try XCTUnwrap(HostedPage.descendants(of: wrapper).compactMap { $0 as? UKAppTileView }.first)
            XCTAssertEqual(tile.accessibilityIdentifier, "demo-app.control")
            XCTAssertEqual(tile.accessibilityLabel, "Demo app")
            XCTAssertEqual(tile.accessibilityValue, "On screen")
            XCTAssertTrue(tile.accessibilityTraits.contains(.button))
            XCTAssertGreaterThanOrEqual(tile.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(tile.bounds.height, 44)
            let tap = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: window)
            XCTAssertTrue(window.hitTest(tap, with: nil) === tile)

            let wrong = try ServerUIRendererFixture.changing(value,
                path: "/document/pages/0/components/0/props/appFace/key", to: .string("Missing demo app"))
            XCTAssertThrowsError(try UKServerUIRenderer.preflight(ServerUIRendererFixture.publication(wrong),
                remoteProviders: ["demo-provider": session], store: host.pageContext.store)) {
                XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .unavailableSource)
            }
            let alert = try XCTUnwrap(HostedPage.descendants(of: wrapper).compactMap { $0 as? UKInlineAlertView }.first)
            XCTAssertTrue(alert.isHidden)
            caller.fails = true
            tile.sendActions(for: .touchUpInside)
            let failed = await HostedPage.settle { !alert.isHidden && caller.calls.count == 1 }
            XCTAssertTrue(failed)
            XCTAssertTrue(HostedPage.descendants(of: alert).compactMap { $0 as? UILabel }.contains { $0.text == "Command rejected" })
            XCTAssertEqual(caller.calls, ["script.demo_app"])
            XCTAssertEqual(caller.data.first?.count, 0)

            host.pageContext.store.apply([.init(entityId: "media_player.demo_unit", state: "unavailable")])
            let unavailable = await HostedPage.settle { !tile.isEnabled }
            XCTAssertTrue(unavailable)
            XCTAssertTrue(tile.accessibilityTraits.contains(.notEnabled))
            tile.sendActions(for: .touchUpInside)
            XCTAssertEqual(caller.calls, ["script.demo_app"])
            let next = try ServerUIRendererFixture.changing(value, path: "/revision", to: .number(26))
            try host.apply(publication: ServerUIRendererFixture.publication(next), backdrop: ServerUIRendererFixture.backdrop())
            XCTAssertTrue(page.nodes["demo-app"]?.view === wrapper)
            XCTAssertTrue(HostedPage.descendants(of: wrapper).contains { $0 === tile })
        }
    }

    func testKeyboardRejectionPreservesFieldFocusDraftAndPublicationGuard() async throws {
        let caller = RemoteRendererDelayedCaller()
        let (host, page, session, window) = try RemoteRendererFixture.host(size: CGSize(width: 390, height: 844), caller: caller)
        defer { window.isHidden = true }
        try session.press(.keyboard)
        await HostedPage.pump(passes: 3)
        let form = try XCTUnwrap(page.nodes["demo-keyboard"]?.view)
        let field = try XCTUnwrap(HostedPage.descendants(of: form).compactMap { $0 as? UITextField }.first)
        field.becomeFirstResponder()
        field.text = "a retained draft"
        field.sendActions(for: .editingChanged)
        let send = try XCTUnwrap(HostedPage.descendants(of: form).first { $0.accessibilityIdentifier == "demo-keyboard.send" } as? UIButton)
        send.sendActions(for: .touchUpInside)
        await caller.waitForStart()
        XCTAssertTrue(field.isFirstResponder, "Pending submission does not dismiss the native keyboard.")
        let changed = try ServerUIRendererFixture.changing(RemoteRendererFixture.json(),
                                                         path: "/document/pages/0/components/3/title", to: .string("Retargeted field"))
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication(changed))) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        caller.reject()
        let failed = await FeatureHost.settleAsync(until: { session.keyboardFailed })
        XCTAssertTrue(failed)
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertEqual(field.text, "a retained draft")
        XCTAssertTrue(page.nodes["demo-keyboard"]?.view === form)
    }

    func testActualNonoptimisticCommandAndSliderGesturePinAttachments() async throws {
        let caller = RemoteRendererDelayedCaller()
        let (host, page, session, window) = try RemoteRendererFixture.host(size: CGSize(width: 744, height: 1133), caller: caller)
        defer { window.isHidden = true }
        try session.press(.up)
        await caller.waitForStart()
        let changed = try ServerUIRendererFixture.changing(RemoteRendererFixture.json(),
                                                         path: "/document/pages/0/components/0/title", to: .string("Replaced pad"))
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication(changed)))
        caller.reject()
        await session.controller.waitForCalls()
        let card = try XCTUnwrap(page.nodes["demo-volume"]?.view)
        let slider = try XCTUnwrap(HostedPage.descendants(of: card).compactMap { $0 as? UKRemoteSlider }.first)
        slider.sendActions(for: .touchDown)
        XCTAssertTrue(session.hasInteraction)
        slider.sendActions(for: .touchCancel)
        XCTAssertFalse(session.hasInteraction)
        XCTAssertTrue(session.editingControls.isEmpty)
        XCTAssertEqual(session.controller.pendingCallCount, 0, "Cancellation must not send a volume command")
    }

    /// Run on each family; the width matrix also exercises phone, Duo and tablet geometric constraints.
    func testUXKeepsControlsAndDraftAcrossTraitsAndCompatiblePublicationAtAllFamilyWidths() throws {
        for size in [CGSize(width: 390, height: 844), CGSize(width: 744, height: 1133), CGSize(width: 1024, height: 1366)] {
            let (host, page, session, window) = try RemoteRendererFixture.host(size: size, caller: HostedCaller())
            defer { window.isHidden = true }
            let pad = try XCTUnwrap(page.nodes["demo-pad"]?.view)
            let form = try XCTUnwrap(page.nodes["demo-keyboard"]?.view)
            try session.press(.keyboard)
            session.keyboardText = "width-independent draft"
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let updated = try ServerUIRendererFixture.changing(RemoteRendererFixture.json(), path: "/revision", to: .number(2))
            let backdrop = try ServerUIRendererFixture.backdrop()
            try host.apply(publication: ServerUIRendererFixture.publication(updated), backdrop: backdrop)
            XCTAssertTrue(page.nodes["demo-pad"]?.view === pad)
            XCTAssertTrue(page.nodes["demo-keyboard"]?.view === form)
            XCTAssertEqual(session.keyboardText, "width-independent draft")
            try session.cancelKeyboard()
        }
    }

    func testAXAuthoredLabelsPowerFirstReadOnlySemanticsAndTargetsAtAllFamilyWidths() throws {
        for size in [CGSize(width: 390, height: 844), CGSize(width: 744, height: 1133), CGSize(width: 1024, height: 1366)] {
            let (_, page, session, window) = try RemoteRendererFixture.host(size: size, caller: HostedCaller())
            defer { window.isHidden = true }
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            page.view.layoutIfNeeded()
            let pad = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKRemoteDPadView }.first)
            let keys = try XCTUnwrap(pad.accessibilityElements as? [UKRemoteRoundButton])
            XCTAssertEqual(keys.first?.accessibilityLabel, "Power")
            for key in keys {
                XCTAssertGreaterThanOrEqual(key.bounds.width, 44)
                XCTAssertGreaterThanOrEqual(key.bounds.height, 44)
                XCTAssertFalse(key.accessibilityLabel?.isEmpty ?? true)
            }
            let device = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKRemoteDeviceRow }.first)
            XCTAssertFalse(device.accessibilityTraits.contains(.button), "Read-only devices never acquire command semantics.")
            let field = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UITextField }.first)
            XCTAssertEqual(field.accessibilityLabel, "Text for demo TV")
            session.controller.store.replaceAll([
                .init(entityId: "media_player.demo_unit", state: "playing"),
                .init(entityId: "select.demo_mode", state: "unavailable",
                      attributes: ["options": .array([.string("game"), .string("video")])])
            ])
            HostedPage.wait(0.1)
            let mode = try XCTUnwrap(page.nodes["demo-hue-mode"]?.view)
            let unavailable = try XCTUnwrap(HostedPage.descendants(of: mode).compactMap { $0 as? UILabel }
                .first { $0.accessibilityValue == "Modes unavailable" })
            XCTAssertFalse(unavailable.isHidden, "Cached options must not hide authored unavailable feedback.")
        }
    }
}
