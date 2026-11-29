@testable import HassCore
import UIKit
import XCTest
@testable import HassUI

// MARK: - Injected settings controls

@MainActor
final class ServerUISettingsRendererTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private func publication(kind: String = "household-toggle", item: String = "lamp", title: String = "Alpha",
                             domain: String = "household", controlTitle: String = "Demo Lamp",
                             subtitle: String = "",
                             pageIndex: Int = 0, columns: Bool = false, systemRoute: Bool = false,
                             grouped: Bool = false) throws -> ServerUICompositionPublication {
        var json = try ServerUIRendererFixture.json()
        json = try ServerUIRendererFixture.changing(json, path: "capabilities",
            to: .array((ServerUICompositionPublication.firstSliceCapabilities + ["sh.settings-controls@1"]
                + (grouped ? ["sh.section@1", "sh.module-settings-rows@1"] : [])
                + (columns ? ["sh.navigation-columns@1"] : [])
                + (systemRoute ? ["sh.native-extensions@1"] : [])).sorted().map(JSONValue.string)))
        let sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "document/dataSources", to: .array(sources + [
            .object(["id": .string("settings"), "kind": .string("model"), "model": .string("settings-provider@1"),
                     "inputs": .object(["providerId": .string("private-settings"), "domain": .string(domain)])]),
        ]))
        let control: JSONValue = .object([
            "id": .string("test-control"), "title": .string(controlTitle), "type": .string("settings-control"),
            "layout": .object(["span": .number(1)]),
            "icon": .object(["type": .string("sf-symbol"), "name": .string("lightbulb"),
                             "rendering": .string("canonical"), "unavailable": .string("reject")]),
            "props": .object(["sourceId": .string("settings"), "kind": .string(kind), "item": .string(item), "subtitle": .string(subtitle)]),
        ])
        let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
        if systemRoute {
            let pageID = try XCTUnwrap(pages.first?["id"]?.string)
            let tabID = try XCTUnwrap(json["document"]?["navigation"]?["tabs"]?.array?.first?["id"]?.string)
            json = try ServerUIRendererFixture.changing(json, path: "document/extensions", to: .object([
                "type": "native-extensions@1", "watch": "stub@1", "cameras": .array([]),
                "routes": .array([.object(["id": "home-link", "path": "home", "pageId": .string(pageID),
                    "tabId": .string(tabID), "title": "Home", "summary": "Your house", "icon": "house.fill"])]),
            ]))
        }
        let components = try XCTUnwrap(pages[pageIndex]["components"]?.array)
        let component: JSONValue = grouped ? .object([
            "id": "test-section", "title": "Server", "type": "section", "layout": .object(["span": .number(1)]),
            "props": .object(["header": "Server", "footer": "", "style": "module-list", "density": "thin",
                              "hasGlyphs": .bool(true), "spacing": .object(["type": "token", "name": "m"])]),
            "children": .array([control]),
        ]) : control
        json = try ServerUIRendererFixture.changing(json, path: "document/pages/\(pageIndex)/components",
                                                   to: .array(components + [component]))
        if columns {
            for index in pages.indices {
                json = try ServerUIRendererFixture.changing(json, path: "document/pages/\(index)/navigation", to: .object([
                    "type": .string("navigation-columns"), "placeholder": .string("Select an Item"), "standalone": .bool(false),
                ]))
            }
        }
        json = try ServerUIRendererFixture.changing(json, path: "document/pages/0/title", to: .string(title))
        return try ServerUIRendererFixture.publication(json)
    }

    func testNativeBackAndWideExitUseTheRealFeedbackDraftGuard() async throws {
        for wide in [false, true] {
            let model = FeedbackFormModel(kind: .bug, services: FeedbackServices(filer: FeedbackFixtureFiler()))
            let provider = UKServerUIFeedbackProvider(id: "private-settings", model: model, platform: .ios,
                isCurrentSession: { true }) { _ in
                FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                    homeAssistant: "Fixture", accessibility: "Default", locale: "en")
            }
            let publication = try publication(kind: "feedback-field", item: "description", domain: "feedback",
                                              controlTitle: "Description", pageIndex: 1, columns: wide, systemRoute: true)
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
                backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
            let window = HostedPage.show(host, size: wide ? HostedPage.splitSize : HostedPage.inScene(CGSize(width: 390, height: 844)))
            defer { window.isHidden = true }
            if wide { host.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: .regular), forChild: host.tabController) }
            await FeatureHost.settleAsync(0.1)
            let root = try ServerUIRendererFixture.root(host)
            try host.perform(.push(.init(pageId: publication.document.pages[1].id, arguments: .init(),
                                        origin: .sender, duplicate: .reuseNearest)), from: root)
            let stack = try XCTUnwrap(host.stacks[root.root])
            let settled = await FeatureHost.settleAsync(until: {
                host.tabController.view.isUserInteractionEnabled && stack.transitionCoordinator == nil
                    && root.columns?.isTransitioning != true
            })
            XCTAssertTrue(settled, "The push must finish before testing an exit.")
            let detail = try XCTUnwrap((wide ? root.columns?.entries.last?.controller : stack.topViewController) as? UKServerUIPage)
            model.descriptionText = "Keep this feedback until explicitly discarded."
            let beforeRoute = host.navigation.snapshot
            XCTAssertThrowsError(try host.openSystemRoute(RouteRequest(path: "home")))
            XCTAssertEqual(host.navigation.snapshot, beforeRoute, "A system route must not bypass a dirty native exit guard.")
            var wideApproved = false
            if wide {
                XCTAssertTrue(try XCTUnwrap(root.columns).isWide)
                XCTAssertEqual(host.nativeExitGate?.blocksExit(root), true, "The root must discover its wide detail's provider.")
                detail.requestColumnExit { wideApproved = true }
            } else {
                XCTAssertNil(stack.popViewController(animated: false))
                XCTAssertTrue(stack.topViewController === detail)
            }
            let confirmed = await FeatureHost.settleAsync(until: {
                guard let alert = FeatureHost.alert(on: host) else { return false }
                return !alert.isBeingPresented && alert.transitionCoordinator == nil
            })
            XCTAssertTrue(confirmed, "A dirty feedback draft must present a discard decision.")
            XCTAssertTrue(model.hasUnsavedInput)
            XCTAssertFalse(wideApproved)
            let alert = try XCTUnwrap(FeatureHost.alert(on: host))
            XCTAssertTrue(FeatureHost.answer(alert, "Discard Changes", dismissing: false))
            let exited = await FeatureHost.settleAsync(until: {
                wide ? wideApproved : stack.topViewController === root
            })
            XCTAssertTrue(exited, "Discard must finish the originally requested \(wide ? "column" : "native Back") exit.")
            XCTAssertFalse(model.hasUnsavedInput)
            if wide { XCTAssertTrue(wideApproved) }
            else { XCTAssertTrue(stack.topViewController === root) }
            HostedPage.hideTracked()
        }
    }

    func testMissingTargetAndExpiredSessionRejectBeforeRendering() throws {
        let publication = try publication()
        let context = UKContext(store: EntityStore(), caller: HostedCaller())
        XCTAssertThrowsError(try UKServerUIRenderer(publication: publication, context: context,
                                                    backdrop: ServerUIRendererFixture.backdrop()))
        let empty = UKServerUIHouseholdProvider(id: "private-settings", targets: [:], isCurrentSession: { true })
        XCTAssertThrowsError(try UKServerUIRenderer(publication: publication, context: context,
                                                    backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": empty]))
        let stale = UKServerUIHouseholdProvider(id: "private-settings", targets: [:], isCurrentSession: { false })
        XCTAssertThrowsError(try UKServerUISettingsProviders.validate(publication.document, providers: ["private-settings": stale]))
    }

    /// The read-only Server and Account rows keep the grouped form's content inset, including when values stack at AX5.
    func testHomeAssistantValueKeepsFormInsetsAndAccessibleValue() async throws {
        let address = "replay.example"
        let publication = try publication(kind: "ha-value", item: "address", domain: "profile", controlTitle: "Address", grouped: true)
        for width in [402.0, 466.0, 834.0] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let provider = UKServerUIProfileProvider(
                    id: "private-settings", location: nil, people: [:], isCurrentSession: { true },
                    signOut: {}, homeAssistant: { _ in }, homeAssistantSnapshot: {
                        .init(address: address, connection: "Connected", version: nil,
                              houseLayout: .init(hasDocument: true, status: .ready, missing: []),
                              account: "Replay", role: "User", canAdminister: false)
                    })
                let renderer = try UKServerUIRenderer(
                    publication: publication, context: UKContext(store: EntityStore()),
                    backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
                let window = HostedPage.show(renderer, size: CGSize(width: width, height: 840), inScene: false)
                defer { window.isHidden = true }
                window.traitOverrides.preferredContentSizeCategory = category
                let page = try ServerUIRendererFixture.root(renderer)
                await HostedPage.pump()
                let row = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKRowView }
                    .first { $0.accessibilityIdentifier == "test-control" })
                let children = HostedPage.descendants(of: row)
                let labels = children.compactMap { $0 as? UILabel }
                let title = try XCTUnwrap(labels.first { $0.text == "Address" })
                let value = try XCTUnwrap(labels.first { $0.text == address })
                let titleFrame = title.convert(title.bounds, to: row)
                let valueFrame = value.convert(value.bounds, to: row)
                let context = "\(width) pt \(category.rawValue)"
                XCTAssertEqual(titleFrame.minX, 16, accuracy: 0.5, context)
                if category == .large {
                    XCTAssertEqual(valueFrame.maxX, row.bounds.width - 16, accuracy: 0.5, context)
                } else {
                    XCTAssertEqual(valueFrame.minX, 16, accuracy: 0.5, context)
                    XCTAssertGreaterThanOrEqual(valueFrame.minY, titleFrame.maxY, context)
                }
                let element = try XCTUnwrap(children.first { $0.isAccessibilityElement && $0.accessibilityLabel == "Address" })
                XCTAssertEqual(element.accessibilityValue, address)
                XCTAssertTrue(element.accessibilityTraits.contains(.staticText))
            }
        }
    }

    /// The authored description is visible and wraps inside the one actionable row, not a duplicate accessibility hint.
    func testHomeAssistantWebLinkDrawsAndSpeaksAuthoredDescription() async throws {
        let subtitle = "Manage language, theme, security, and notification preferences for this account."
        let publication = try publication(kind: "ha-web", item: "profile", domain: "profile",
                                          controlTitle: "Profile", subtitle: subtitle, grouped: true)
        for width in [402.0, 466.0, 834.0] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let provider = UKServerUIProfileProvider(
                    id: "private-settings", location: nil, people: [:], isCurrentSession: { true },
                    signOut: {}, homeAssistant: { _ in }, homeAssistantSnapshot: {
                        .init(address: "replay.example", connection: "Connected", version: nil,
                              houseLayout: .init(hasDocument: true, status: .ready, missing: []),
                              account: "Replay", role: "User", canAdminister: false)
                    }, openHomeAssistantWeb: { _, _, _ in })
                let renderer = try UKServerUIRenderer(
                    publication: publication, context: UKContext(store: EntityStore()),
                    backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
                let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900), inScene: false)
                defer { window.isHidden = true }
                window.traitOverrides.preferredContentSizeCategory = category
                let page = try ServerUIRendererFixture.root(renderer)
                await HostedPage.pump()
                let button = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKRowButton }
                    .first { $0.accessibilityIdentifier == "test-control" })
                let description = try XCTUnwrap(HostedPage.descendants(of: button).compactMap { $0 as? UILabel }
                    .first { $0.text == subtitle })
                let allocated = description.convert(description.bounds, to: button)
                let needed = description.sizeThatFits(CGSize(width: allocated.width, height: .greatestFiniteMagnitude)).height
                let context = "\(width) pt \(category.rawValue)"
                XCTAssertFalse(description.isHidden, context)
                XCTAssertGreaterThanOrEqual(allocated.height + 1, needed, context)
                XCTAssertLessThanOrEqual(allocated.maxY, button.bounds.height + 0.5, context)
                if category.isAccessibilityCategory {
                    XCTAssertGreaterThan(allocated.height, description.font.lineHeight, context)
                }
                XCTAssertGreaterThanOrEqual(button.bounds.height, 44, context)
                XCTAssertTrue(button.isAccessibilityElement && button.accessibilityTraits.contains(.button), context)
                XCTAssertEqual(button.accessibilityLabel, "Profile, \(subtitle)", context)
                XCTAssertNil(button.accessibilityHint, context)
            }
        }
    }

    func testHomeAssistantWebBackKeepsTheFormButCloseGuardsItsDraft() async throws {
        var fixture = try ServerUIRendererFixture.json()
        let link: JSONValue = .object([
            "id": "test-web-link", "title": "Profile", "type": "settings-control", "layout": .object(["span": .number(1)]),
            "icon": .object(["type": "sf-symbol", "name": "person.crop.circle", "rendering": "canonical", "unavailable": "reject"]),
            "props": .object(["sourceId": "web-profile", "kind": "ha-web", "item": "profile", "subtitle": "Your account"]),
        ])
        let note: JSONValue = .object([
            "id": "test-note", "title": "Description", "type": "settings-control", "layout": .object(["span": .number(1)]),
            "icon": .object(["type": "sf-symbol", "name": "note.text", "rendering": "canonical", "unavailable": "reject"]),
            "props": .object(["sourceId": "web-feedback", "kind": "feedback-field", "item": "description", "subtitle": ""]),
        ])
        let sources = try XCTUnwrap(fixture["document"]?["dataSources"]?.array)
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/dataSources", to: .array(sources + [
            .object(["id": "web-profile", "kind": "model", "model": "settings-provider@1",
                     "inputs": .object(["providerId": "web-profile", "domain": "profile"])]),
            .object(["id": "web-feedback", "kind": "model", "model": "settings-provider@1",
                     "inputs": .object(["providerId": "web-feedback", "domain": "feedback"])]),
        ]))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/components", to: .array([link, note]))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/presentation/fullScreen", to: .bool(true))
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities
            + ["sh.full-screen-modal@1", "sh.settings-controls@1"]
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(fixture)
        let compatible = try ServerUIRendererFixture.publication(ServerUIRendererFixture.changing(
            fixture, path: "/document/modals/0/title", to: "Settings Detail"))
        let changed = try ServerUIRendererFixture.publication(ServerUIRendererFixture.changing(
            fixture, path: "/document/modals/0/components/0/props/subtitle", to: "Updated account link"))

        let session = AppSession(tokenStore: InMemoryTokenStore())
        let store = EntityStore()
        let connection = HassConnection(server: .example, tokens: TokenManager(store: InMemoryTokenStore()), store: store)
        let context = UKContext(store: store)
        for width in [402.0, 466.0, 834.0] {
            let model = FeedbackFormModel(kind: .bug, services: FeedbackServices(filer: FeedbackFixtureFiler()))
            let feedback = UKServerUIFeedbackProvider(id: "web-feedback", model: model, platform: .ios,
                isCurrentSession: { true }) { _ in
                FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                    homeAssistant: "Fixture", accessibility: "Default", locale: "en")
            }
            let profile = UKServerUIProfileProvider(
                id: "web-profile", location: nil, people: [:], isCurrentSession: { true },
                signOut: {}, homeAssistant: { _ in }, homeAssistantSnapshot: {
                    .init(address: "replay.example", connection: "Connected", version: nil,
                          houseLayout: .init(hasDocument: true, status: .ready, missing: []),
                          account: "Replay", role: "User", canAdminister: false)
                }, openHomeAssistantWeb: { destination, control, owner in
                    let renderer = try XCTUnwrap(owner.renderer)
                    XCTAssertTrue(try renderer.pushHomeAssistantWeb(control, from: owner) { close in
                        UKHomeAssistantWebPageViewController(page: destination, session: session, connection: connection, close: close)
                    })
                })
            let backdrop = try ServerUIRendererFixture.backdrop()
            let renderer = try UKServerUIRenderer(publication: publication, context: context, backdrop: backdrop,
                settingsProviders: ["web-profile": profile, "web-feedback": feedback])
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            defer { window.isHidden = true }
            let root = try ServerUIRendererFixture.root(renderer)
            try renderer.perform(.present(modalId: publication.document.modals[0].id, arguments: .init(), ifPresented: .reject), from: root)
            let shown = await FeatureHost.settleAsync(until: { renderer.modal?.view.window != nil && renderer.modal?.transitionCoordinator == nil })
            XCTAssertTrue(shown)
            let modal = try XCTUnwrap(renderer.modal)
            let form = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
            let snapshot = renderer.navigation.snapshot

            func linkButton() throws -> UKRowButton {
                try XCTUnwrap(HostedPage.descendants(of: form.view).compactMap { $0 as? UKRowButton }
                    .first { $0.accessibilityIdentifier == "test-web-link" })
            }

            func openWeb() async throws -> UKHomeAssistantWebPageViewController {
                try linkButton().sendActions(for: .touchUpInside)
                let pushed = await FeatureHost.settleAsync(until: {
                    modal.topViewController is UKHomeAssistantWebPageViewController && modal.transitionCoordinator == nil
                })
                XCTAssertTrue(pushed)
                let web = try XCTUnwrap(modal.topViewController as? UKHomeAssistantWebPageViewController)
                XCTAssertNil(modal.presentedViewController)
                XCTAssertTrue(modal.viewControllers.first === form)
                XCTAssertEqual(renderer.navigation.snapshot, snapshot)
                XCTAssertFalse(web.navigationItem.hidesBackButton)
                XCTAssertEqual(web.navigationItem.rightBarButtonItems?.first?.accessibilityIdentifier, "haSettings.done")
                XCTAssertNotNil(FeatureHost.barItem("haWeb.reload", on: web))
                return web
            }

            let web = try await openWeb()
            try renderer.apply(publication: compatible, backdrop: backdrop)
            XCTAssertTrue(modal.topViewController === web, "Unrelated form copy must not reload the mounted WebView.")
            try renderer.apply(publication: changed, backdrop: backdrop)
            XCTAssertTrue(modal.topViewController === form, "An edited link must retire its old native detail.")
            XCTAssertEqual(renderer.navigation.snapshot, snapshot)

            let retainedButton = try linkButton()
            let draft = "Keep this feedback until explicitly discarded."
            model.descriptionText = draft
            let draftWeb = try await openWeb()
            XCTAssertTrue(modal.popViewController(animated: false) === draftWeb)
            XCTAssertTrue(modal.topViewController === form)
            XCTAssertTrue(try linkButton() === retainedButton)
            XCTAssertEqual(renderer.navigation.snapshot, snapshot)
            XCTAssertEqual(model.descriptionText, draft)

            let closeWeb = try await openWeb()
            let close = try XCTUnwrap(FeatureHost.barItem("haSettings.done", on: closeWeb))
            XCTAssertTrue(FeatureHost.press(close))
            let asked = await FeatureHost.settleAsync(until: {
                guard let alert = FeatureHost.alert(on: renderer) else { return false }
                return !alert.isBeingPresented && alert.transitionCoordinator == nil
            })
            XCTAssertTrue(asked)
            XCTAssertEqual(model.descriptionText, draft)
            XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: renderer)), "Discard Changes", dismissing: false))
            let closed = await FeatureHost.settleAsync(until: { renderer.modal == nil })
            XCTAssertTrue(closed)
            XCTAssertFalse(model.hasUnsavedInput)
            XCTAssertTrue(renderer.navigation.snapshot.presentations.isEmpty)
            window.isHidden = true
        }
    }

    func testFeedbackFieldMeasuresRequestedWidthBeforeItsFrameCatchesUp() throws {
        let model = FeedbackFormModel(kind: .bug, services: FeedbackServices(filer: FeedbackFixtureFiler()))
        model.descriptionText = String(repeating: "This description must wrap without clipping or losing text. ", count: 16)
        let provider = UKServerUIFeedbackProvider(id: "private-settings", model: model, platform: .ios,
                                                 isCurrentSession: { true }) { _ in
            FeedbackDiagnostics(app: "Test", system: "iOS", device: "Fixture", window: "Fixture",
                                homeAssistant: "Fixture", accessibility: "AX5", locale: "en")
        }
        let renderer = try UKServerUIRenderer(
            publication: publication(kind: "feedback-field", item: "description", domain: "feedback", controlTitle: "Description"),
            context: UKContext(store: EntityStore(), caller: HostedCaller()),
            backdrop: ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
        var heights: [CGFloat] = []
        for width in [390.0, 744.0, 1024.0] {
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            let page = try ServerUIRendererFixture.root(renderer)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            page.view.setNeedsLayout()
            page.view.layoutIfNeeded()
            let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
            let field = try XCTUnwrap(atom.content as? UKFeedbackTextView)
            field.bounds.size.width = 320
            let available = width - 32
            let measured = atom.gridHeight(forWidth: available)
            let expected = ceil(field.sizeThatFits(CGSize(width: available, height: .greatestFiniteMagnitude)).height)
            XCTAssertEqual(measured, expected, accuracy: 1)
            XCTAssertGreaterThan(measured, field.minimumHeight)
            XCTAssertEqual(field.accessibilityLabel, "Description")
            XCTAssertEqual(field.text, model.descriptionText)
            heights.append(measured)
            window.isHidden = true
        }
        XCTAssertGreaterThan(heights[0], heights[2])
    }

    func testCanonicalTileFitsAllFamiliesAndRetainsIdentityAcrossCompatiblePublication() throws {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off"), EntityState(entityId: "lock.demo_car", state: "locked")])
        let caller = HostedCaller()
        let target = try HouseholdSettingsTarget(kind: .toggle, entityId: "switch.demo_lamp", title: "Demo Lamp")
        let adapter = HouseholdSettingsTargetAdapter(target: target, store: store, caller: caller)
        let car = HouseholdSettingsTargetAdapter(target: try .init(kind: .readOnly, entityId: "lock.demo_car", title: "Car Doors"), store: store, caller: caller)
        let provider = UKServerUIHouseholdProvider(id: "private-settings", targets: ["lamp": adapter, "car": car], isCurrentSession: { true })
        let backdrop = try ServerUIRendererFixture.backdrop()
        let renderer = try UKServerUIRenderer(publication: publication(), context: UKContext(store: store, caller: caller),
                                               backdrop: backdrop, settingsProviders: ["private-settings": provider])
        for width in [390.0, 744.0, 1024.0] {
            let window = HostedPage.show(renderer, size: CGSize(width: width, height: 900))
            let page = try ServerUIRendererFixture.root(renderer)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            page.view.setNeedsLayout()
            page.view.layoutIfNeeded()
            let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
            XCTAssertGreaterThan(atom.gridHeight(forWidth: width - 32), 44)
            XCTAssertTrue(atom.content is UKGlassTileView)
            let content = atom.content
            XCTAssertNoThrow(try renderer.apply(publication: publication(title: "Updated"), backdrop: backdrop))
            XCTAssertTrue(atom.content === content)
            window.isHidden = true
        }
        let page = try ServerUIRendererFixture.root(renderer)
        let old = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
        try renderer.apply(publication: publication(kind: "household-read-only", item: "car"), backdrop: backdrop)
        let replacement = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
        XCTAssertFalse(old === replacement)
        try adapter.flip(expected: adapter.controller.toggle(target.entityId))
        XCTAssertTrue(provider.protectsPublication)
        XCTAssertThrowsError(try renderer.apply(publication: publication(title: "Changed"), backdrop: backdrop))
    }

    /// With every house-configuration household list empty, a toggle the document places still acts with its authored glyph, and a
    /// reading the document places stays a flat state tile.
    func testToggleWithNoHouseConfigListsStillActsAndAReadingStaysFlat() throws {
        let source = HouseConfigSource()
        try HouseConfigSource.$scoped.withValue(source) {
            XCTAssertTrue(HouseholdSettingsConfig.Admin.securityTiles.isEmpty && HouseholdSettingsConfig.Admin.relayTiles.isEmpty
                && HouseholdSettingsConfig.Admin.showSpecificTiles.isEmpty && HouseholdSettingsConfig.Admin.autoResetTiles.isEmpty)
            let store = EntityStore()
            store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off"), EntityState(entityId: "sensor.demo_car", state: "on")])
            let caller = HostedCaller()
            let lamp = HouseholdSettingsTargetAdapter(target: try .init(kind: .toggle, entityId: "switch.demo_lamp", title: "Demo Lamp"),
                                                      store: store, caller: caller)
            let car = HouseholdSettingsTargetAdapter(target: try .init(kind: .readOnly, entityId: "sensor.demo_car", title: "Car"),
                                                     store: store, caller: caller)
            let provider = UKServerUIHouseholdProvider(id: "private-settings", targets: ["lamp": lamp, "car": car], isCurrentSession: { true })
            let backdrop = try ServerUIRendererFixture.backdrop()
            for (kind, item) in [("household-toggle", "lamp"), ("household-read-only", "car")] {
                let renderer = try UKServerUIRenderer(publication: publication(kind: kind, item: item),
                                                       context: UKContext(store: store, caller: caller), backdrop: backdrop,
                                                       settingsProviders: ["private-settings": provider])
                let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 900))
                let page = try ServerUIRendererFixture.root(renderer)
                page.view.layoutIfNeeded()
                let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
                let tile = try XCTUnwrap(atom.content as? UKGlassTileView)
                if kind == "household-toggle" {
                    XCTAssertEqual(tile.model.behavior, .perform(PowerToggleActions.actionId), "A toggle with no house lists is still a working toggle.")
                    XCTAssertEqual(tile.model.actions.first?.symbol, "power", "The disc draws the action glyph.")
                    XCTAssertEqual(tile.model.symbol, "lightbulb", "The face keeps the authored icon.")
                } else {
                    XCTAssertEqual(tile.model.behavior, .inert, "A reading stays state only.")
                    XCTAssertTrue(tile.model.actions.isEmpty)
                }
                window.isHidden = true
            }
        }
    }

    /// The Auto-Lock role names only the disc glyph: the lock it controls, open while off.
    func testAutoLockRoleDrawsTheLockOnTheDisc() async throws {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off")])
        let caller = HostedCaller()
        let lamp = HouseholdSettingsTargetAdapter(target: try .init(kind: .toggle, entityId: "switch.demo_lamp", title: "Demo Lamp"),
                                                  store: store, caller: caller)
        let provider = UKServerUIHouseholdProvider(id: "private-settings", targets: ["lamp": lamp], autoLock: ["lamp"], isCurrentSession: { true })
        let renderer = try UKServerUIRenderer(publication: publication(), context: UKContext(store: store, caller: caller),
                                               backdrop: try ServerUIRendererFixture.backdrop(), settingsProviders: ["private-settings": provider])
        let window = HostedPage.show(renderer, size: CGSize(width: 390, height: 900))
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(renderer)
        page.view.layoutIfNeeded()
        let atom = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKServerUISettingsAtom }.first)
        let tile = try XCTUnwrap(atom.content as? UKGlassTileView)
        XCTAssertEqual(tile.model.actions.first?.symbol, "lock.open")
        store.apply([EntityState(entityId: "switch.demo_lamp", state: "on")])
        // Suspend between checks so the redraw, which rides on a MainActor task, can run.
        let end = Date().addingTimeInterval(5)
        func shown() -> String? { (atom.content as? UKGlassTileView)?.model.actions.first?.symbol }
        while shown() != "lock.fill", Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(shown(), "lock.fill")
    }
}
