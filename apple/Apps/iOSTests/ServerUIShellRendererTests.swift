@testable import HassCore
import HassDesign
import Observation
import UIKit
import XCTest
@testable import HassUI

// MARK: - Shared shell journeys

@MainActor @Observable
private final class ShellPresentationState {
    var title = "Guest Summary"
    var header = "Checklist"
    var footer = ""
    var detail = "1 of 3"
    var visible = true
    var enabled = false
    var busy = false
}

@MainActor
private final class EmbeddedFormOpenGate {
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

/// Hosted, synthetic-only journeys; run unchanged on the parent's iPhone, Duo and iPad destinations.
@MainActor
final class ServerUIShellRendererTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    private func fixture(pinned: Bool = false, header: Bool = false, atoms: Bool = false, coordinated: Bool = false) throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shell = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIShellFixture.json")))
        var root = try ServerUIRendererFixture.json()
        root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/chrome/groups/1/items/0/priority", to: .string("normal"))
        root = try ServerUIRendererFixture.changing(root, path: "/document/localState", to: XCTUnwrap(shell["localState"]))
        let original = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        var components = try XCTUnwrap(shell["components"]?.array)
        if pinned {
            guard case .object(var section) = components[0], case .array(let children)? = section["children"],
                  case .object(var tabs) = children[5], case .object(var props)? = tabs["props"],
                  case .array(let panels)? = tabs["tabs"] else { throw ServerUIRecordFailure.invalidField }
            props["pinned"] = .bool(true); props["resetOnPresentation"] = .bool(true)
            tabs["props"] = .object(props)
            tabs["tabs"] = .array(try panels.map { panel in
                guard case .object(var panel) = panel else { throw ServerUIRecordFailure.invalidField }
                panel["icon"] = root["document"]?["pages"]?.array?.first?["icon"]
                return .object(panel)
            })
            section["children"] = .array(Array(children.prefix(5)) + Array(children.dropFirst(6)))
            components = [.object(section), .object(tabs)]
        }
        if atoms {
            let values = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIShellAtomsFixture.json")))
            components += try XCTUnwrap(values.array)
        }
        if coordinated {
            let addition = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIPresentationFixture.json")))
            components += try XCTUnwrap(addition["components"]?.array)
            let state = try XCTUnwrap(shell["localState"]?.array) + XCTUnwrap(addition["localState"]?.array)
            root = try ServerUIRendererFixture.changing(root, path: "/document/localState", to: .array(state))
            root = try ServerUIRendererFixture.changing(root, path: "/document/modals/0/presentation/fullScreen", to: .bool(true))
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(original + components))
        if header {
            let modalID = try XCTUnwrap(root["document"]?["modals"]?.array?.first?["id"])
            let action = JSONValue.object(["type": .string("present"), "modalId": modalID, "arguments": .object([:]), "ifPresented": .string("reject")])
            root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/chrome/groups/1/items",
                to: .array([.object(["id": .string("native-header"), "type": .string("shell-header"), "visibility": .string("always"),
                                    "leading": .array([.object(["id": .string("quickLinks.open"), "label": .string("Quick Links"), "menuLabel": .string("Quick Links"), "icon": .object(["type": .string("sf-symbol"), "name": .string("square.grid.2x2"), "rendering": .string("canonical"), "unavailable": .string("fallback")]), "action": action])]), "trailing": .array([]), "profile": .object(["label": .string("Profile"), "menuLabel": .string("Your Summary"), "action": action])])]))
        }
        let capabilities = ServerUICompositionPublication.firstSliceCapabilities + [
            "sh.section@1", "sh.rows@1", "sh.local-tabs@1", "sh.local-state@1",
            "sh.local-controls@1", "sh.primary-button@1", "sh.row-collection@1"
        ] + (pinned ? ["sh.pinned-tabs@1"] : []) + (header ? ["sh.shell-header@2", "sh.shell-profile@1"] : [])
          + (atoms ? ["sh.info-box@1", "sh.status-pill@1", "sh.carousel@1"] : [])
          + (coordinated ? ["sh.presentation-providers@1", "sh.section-grid@1", "sh.pinned-form-actions@1",
                             "sh.pinned-actions@1", "sh.collection@1", "sh.full-screen-modal@1",
                             "sh.settings-link@1", "sh.module-settings-rows@1"] : [])
        return try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
    }

    func testReconnectPrecedesLeadingProfileAndTrailingInHorizontalOrder() {
        let header = UKShellHeaderItems(openQuickLinks: {}, openAccount: {})
        let icon = ServerUICompositionDocument.Symbol(name: "circle", rendering: .canonical, unavailable: .fallback)
        func slot(_ id: String) -> ServerUICompositionDocument.ShellHeader.HeaderAction { .init(id: id, label: id, menuLabel: id, icon: icon, action: .back) }
        var definition = ServerUICompositionDocument.ShellHeader(id: "header", visibility: .always, leading: [slot("leading")], trailing: [slot("trailing")])
        definition.profile = .init(look: .photo); definition.profile?.action = .back
        header.definition = definition
        let state = UKShellHeaderItems.State(profileName: "Viewer", reconnectingPresent: true, inVerticalBar: false)
        let ids = header.items(for: state).reversed().map { $0.accessibilityIdentifier ?? ($0.customView is UKReconnectingArcView ? "arc" : "unknown") }
        XCTAssertEqual(ids, ["arc", "leading", "nav.profile", "trailing"])
    }

    func testNativeBackAndAncestorMenuWaitForSingleUseApproval() {
        let root = UIViewController(), detail = UIViewController(), leaf = UIViewController()
        let nav = UKNativeExitNavigationController(rootViewController: root)
        nav.setViewControllers([root, detail, leaf], animated: false)
        var approval: (() -> Void)?
        var leaving: [UIViewController] = []
        nav.requestPop = { leaving = $0; approval = $1 }
        XCTAssertNil(nav.popViewController(animated: false))
        XCTAssertTrue(nav.topViewController === leaf)
        XCTAssertEqual(leaving, [leaf])
        let firstApproval = approval
        approval?()
        XCTAssertTrue(nav.topViewController === detail)
        approval?()
        XCTAssertTrue(nav.topViewController === detail)
        XCTAssertNil(nav.popToRootViewController(animated: false))
        XCTAssertEqual(leaving, [detail])
        XCTAssertTrue(nav.topViewController === detail)
        approval?()
        XCTAssertTrue(nav.topViewController === root)
        nav.setViewControllers([root, detail], animated: false)
        XCTAssertNil(nav.popViewController(animated: false))
        nav.setViewControllers([root, detail, leaf], animated: false)
        approval?()
        XCTAssertTrue(nav.topViewController === leaf, "An old approval must not remove a newly pushed page")
        firstApproval?()
        XCTAssertTrue(nav.topViewController === leaf, "A used approval cannot pop the same controller after it is pushed again")
        XCTAssertNil(nav.popToRootViewController(animated: false))
        XCTAssertEqual(leaving, [detail, leaf], "Ancestor admission includes every page being removed")
    }

    func testSupportingSectionHeaderIsOneHeadingAndReuseRestoresTrailingDetail() throws {
        let section = UKServerUISection()
        let editor = UITextView()
        editor.accessibilityHint = "Edit this sample"
        let guidance = "Read this separate line before editing."
        var value = ServerUICompositionDocument.Section(node: .init(id: "sample", title: "Entry", span: 1),
            header: "Entry", headerDetail: guidance, footer: "", style: .plain, density: .thin,
            hasGlyphs: false, spacing: .points(8), children: [])
        section.apply(value, children: [editor], surface: .sheet)
        let column = try XCTUnwrap(section.subviews.compactMap { $0 as? UKColumnView }.first)
        let header = try XCTUnwrap(column.views.first as? UKPageSectionHeaderView)
        let labels = header.subviews.compactMap { $0 as? UILabel }
        let title = try XCTUnwrap(labels.first { $0.text == "Entry" })
        let detail = try XCTUnwrap(labels.first { $0.text == guidance })
        XCTAssertTrue(header.isAccessibilityElement && header.accessibilityTraits.contains(.header))
        XCTAssertEqual(header.accessibilityLabel, "Entry, \(guidance)")
        XCTAssertFalse(title.isAccessibilityElement || detail.isAccessibilityElement)
        XCTAssertTrue(editor.isDescendant(of: section) && !editor.isDescendant(of: header))
        XCTAssertEqual(editor.accessibilityHint, "Edit this sample")
        for width: CGFloat in [350, 390, 744] {
            header.frame = CGRect(x: 0, y: 0, width: width, height: header.gridHeight(forWidth: width))
            header.layoutIfNeeded()
            XCTAssertEqual(detail.frame.minY, title.frame.maxY + 2, accuracy: 0.01)
            XCTAssertEqual(detail.frame.width, width)
        }

        value.headerDetail = nil
        section.apply(value, children: [editor], surface: .sheet, state: .init(detail: "1 of 3"))
        XCTAssertNil(header.accessibilityLabel)
        XCTAssertFalse(header.isAccessibilityElement)
        XCTAssertTrue(title.isAccessibilityElement && title.accessibilityTraits.contains(.header))
        XCTAssertTrue(detail.isAccessibilityElement)
        XCTAssertEqual(detail.text, "1 of 3")
        XCTAssertEqual(editor.accessibilityHint, "Edit this sample")
    }

    func testScopedGuestPanelsDoNotRequireOrMountPersonalProvidersAndKeepLiveFormFocus() async throws {
        for width in [390.0, 744.0, 1024.0] {
            let state = ShellPresentationState()
            let records = UKServerUIRecords(
                sections: ["live-section": { .init(header: state.header, footer: state.footer, detail: state.detail, visible: state.visible) }],
                tabScopes: ["summary": .init(allowedTabIDs: ["profile"], initialTabID: "profile", title: { state.title })],
                actionStates: ["save-state": { .init(enabled: state.enabled, busy: state.busy) }])
            let publication = try ServerUIRendererFixture.publication(fixture(coordinated: true))
            let rows = ServerUIRowCollection()
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
                backdrop: ServerUIRendererFixture.backdrop(), collections: ["sample-items": rows], records: records)
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 900)))
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            XCTAssertEqual(host.localState.values["summary-panel"], .string("profile"))
            XCTAssertNil(page.nodes["personal-items"], "A guest must never mount a personal task provider")
            XCTAssertEqual(page.title, "Guest Summary")
            let pinnedHeight = page.additionalSafeAreaInsets.bottom
            XCTAssertGreaterThan(pinnedHeight, 0)
            XCTAssertLessThan(pinnedHeight, page.view.bounds.height)
            for _ in 0..<3 {
                page.view.setNeedsLayout()
                page.view.layoutIfNeeded()
                XCTAssertEqual(page.additionalSafeAreaInsets.bottom, pinnedHeight, accuracy: 0.5,
                               "A pinned form must not measure its own safe-area inset as content.")
            }
            let section = try XCTUnwrap(page.nodes["live-section"]?.view)
            let grid = try XCTUnwrap(page.nodes["section-grid"]?.view as? UKDynamicGridView)
            page.view.layoutIfNeeded()
            grid.layoutIfNeeded()
            let minimum = UKFont.scaled(340, relativeTo: .body, traits: grid.traitCollection)
            if grid.bounds.width >= minimum * 2 + HassTokens.Spacing.xl {
                XCTAssertEqual(grid.items.count, 2)
                for item in grid.items { XCTAssertGreaterThanOrEqual(item.view.bounds.width, minimum - 0.5) }
                XCTAssertEqual(grid.items[0].view.frame.minY, grid.items[1].view.frame.minY, accuracy: 0.5)
            } else {
                XCTAssertGreaterThan(grid.items[1].view.frame.minY, grid.items[0].view.frame.minY)
            }
            let control = try XCTUnwrap(page.nodes["shell-name"]?.view)
            let field = try XCTUnwrap(HostedPage.descendants(of: control).compactMap { $0 as? UITextField }.first)
            field.becomeFirstResponder()
            let save = try XCTUnwrap(HostedPage.descendants(of: page.view).first { $0.accessibilityIdentifier == "form-save" } as? UKPrimaryButton)
            XCTAssertFalse(save.isEnabled)
            state.header = "Updated Checklist"; state.footer = "Updated Footer"; state.detail = "2 of 3"
            state.enabled = true
            for _ in 0..<4 { await Task.yield() }
            XCTAssertTrue(save.isEnabled)
            XCTAssertTrue(field.isFirstResponder)
            let text = HostedPage.descendants(of: section).compactMap { ($0 as? UILabel)?.text }
            XCTAssertTrue(text.contains("Updated Checklist") && text.contains("Updated Footer") && text.contains("2 of 3"))
            state.busy = true; state.visible = false
            for _ in 0..<4 { await Task.yield() }
            XCTAssertFalse(save.isEnabled)
            XCTAssertTrue(save.isBusy)
            XCTAssertFalse(grid.items.contains { $0.view === section })
            state.visible = true
            for _ in 0..<4 { await Task.yield() }
            XCTAssertTrue(grid.items.contains { $0.view === section })
            XCTAssertTrue(page.nodes["live-section"]?.view === section)
            HostedPage.hideTracked()
        }
    }

    func testWideColumnExitUsesTheDomainAdmissionRatherThanDiscardingItDirectly() throws {
        let (host, page, _) = try host()
        var dirty = true, canDiscard = true, requested = false, exited = false
        var approval: (() -> Void)?
        host.nativeExitGate = .init(blocksExit: { _ in dirty }, request: { _, completion in
            requested = true; approval = completion
        }, canDiscard: { _ in canDiscard })
        XCTAssertEqual(page.columnPopDecision, .confirmDiscard)
        page.requestColumnExit { exited = true }
        XCTAssertTrue(requested)
        XCTAssertFalse(exited)
        canDiscard = false
        XCTAssertEqual(page.columnPopDecision, .block)
        dirty = false
        approval?()
        XCTAssertTrue(exited)
    }

    private func host() throws -> (UKServerUIRenderer, UKServerUIPage, ServerUIRowCollection) {
        let rows = ServerUIRowCollection()
        try rows.apply([.init(id: "first", title: "First", value: "Ready")], phase: .ready)
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(fixture()),
                                          context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(),
                                          collections: ["sample-items": rows])
        _ = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        return (host, try ServerUIRendererFixture.root(host), rows)
    }

    func testNativePreflightRejectsUnregisteredCollectionsRatherThanDrawingAPlaceholder() throws {
        let publication = try ServerUIRendererFixture.publication(fixture())
        XCTAssertThrowsError(try UKServerUIRenderer.preflight(publication)) { error in
            XCTAssertEqual((error as? UKServerUIRendererError)?.code, .unavailableSource)
        }
    }

    func testLocalEditsAndLastGoodCollectionSurviveCompatiblePublicationWithoutReplacingNodes() throws {
        let (host, page, rows) = try host()
        let rowNode = try XCTUnwrap(page.nodes["shell-rows"]?.view as? UKServerUIRowCollection)
        let first = try XCTUnwrap(rowNode.rows["first"])
        try host.perform(.setLocal(stateId: "enabled", value: .boolean(true)), from: page)
        try rows.apply(nil, phase: .failed)
        HostedPage.wait(0.05)
        XCTAssertTrue(rowNode.rows["first"] === first)
        var candidate = try fixture()
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/revision", to: .number(2))
        try host.apply(publication: ServerUIRendererFixture.publication(candidate), backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertEqual(host.localState.values["enabled"], .boolean(true))
        XCTAssertTrue(page.nodes["shell-rows"]?.view === rowNode)
        XCTAssertTrue(rowNode.rows["first"] === first)
    }

    func testAccessibilityAndFocusGuardAtAX5AndRTL() throws {
        let (host, page, _) = try host()
        host.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge),
                                        forChild: host.tabController)
        page.view.traitOverrides.layoutDirection = .rightToLeft
        page.view.semanticContentAttribute = .forceRightToLeft
        page.view.layoutIfNeeded()
        let toggle = try XCTUnwrap(find(UISwitch.self, in: XCTUnwrap(page.nodes["shell-toggle"]?.view)))
        XCTAssertEqual(toggle.accessibilityLabel, "Enabled")
        let stepper = try XCTUnwrap(find(UKControllerStepper.self, in: XCTUnwrap(page.nodes["shell-stepper"]?.view)))
        let actions = HostedPage.descendants(of: stepper).compactMap { $0 as? UIButton }
        let decrement = try XCTUnwrap(actions.first { $0.accessibilityIdentifier == "Decrement" })
        let increment = try XCTUnwrap(actions.first { $0.accessibilityIdentifier == "Increment" })
        XCTAssertEqual(decrement.accessibilityLabel, "Count, Decrement")
        XCTAssertEqual(increment.accessibilityLabel, "Count, Increment")
        XCTAssertEqual(Double(decrement.accessibilityValue ?? ""), 2)
        XCTAssertEqual(Double(increment.accessibilityValue ?? ""), 2)
        XCTAssertEqual(stepper.traitCollection.layoutDirection, .rightToLeft)
        XCTAssertLessThan(increment.convert(increment.bounds, to: stepper).minX, decrement.convert(decrement.bounds, to: stepper).minX)
        let button = try XCTUnwrap((page.nodes["shell-button"]?.view as? UKServerUIPrimaryButton)?.button)
        XCTAssertEqual(button.accessibilityLabel, "Enable sample")
        XCTAssertEqual(button.accessibilityIdentifier, "shell-button")
        XCTAssertTrue(button.accessibilityTraits.contains(.button))
        let field = try XCTUnwrap(find(UITextField.self, in: XCTUnwrap(page.nodes["shell-name"]?.view)))
        XCTAssertEqual(field.accessibilityLabel, "Name")
        XCTAssertTrue(field.becomeFirstResponder())
        XCTAssertThrowsError(try host.validateUpdate(host.publication)) { error in
            XCTAssertEqual((error as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        XCTAssertTrue(field.isFirstResponder)
        field.resignFirstResponder()
    }

    func testLocalStepperWritesAnAcceptedValueBeforeTheNextAction() throws {
        let (host, page, _) = try host()
        let stepper = try XCTUnwrap(find(UKControllerStepper.self, in: XCTUnwrap(page.nodes["shell-stepper"]?.view)))
        let actions = HostedPage.descendants(of: stepper).compactMap { $0 as? UIButton }
        let decrement = try XCTUnwrap(actions.first { $0.accessibilityIdentifier == "Decrement" })
        let increment = try XCTUnwrap(actions.first { $0.accessibilityIdentifier == "Increment" })

        decrement.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(host.localState.values["count"], .number(0))
        XCTAssertFalse(decrement.isEnabled)
        XCTAssertEqual(Double(increment.accessibilityValue ?? ""), 0)

        increment.sendActions(for: .primaryActionTriggered)
        increment.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(host.localState.values["count"], .number(4))
        XCTAssertTrue(decrement.isEnabled)
        XCTAssertEqual(Double(decrement.accessibilityValue ?? ""), 4)
    }

    func testLocalTabSwapRetainsNodesAndExcludesHiddenPanelsFromAccessibility() throws {
        let (host, page, _) = try host()
        let panels = try XCTUnwrap(page.nodes["shell-panels"]?.view as? UKServerUILocalTabs)
        let swap = try XCTUnwrap(find(UKSmoothContentSwapView<String>.self, in: panels))
        swap.timing.fadeOut = 0
        swap.timing.fadeIn = 0
        let details = try XCTUnwrap(page.nodes["shell-details"]?.view)
        let choice = try XCTUnwrap(page.nodes["shell-choice"]?.view)
        XCTAssertNotNil(details.window)
        XCTAssertNil(choice.window)
        XCTAssertGreaterThan(panels.gridHeight(forWidth: 320), 44)
        try host.perform(.setLocal(stateId: "panel", value: .string("options")), from: page)
        HostedPage.wait(0.1)
        XCTAssertNil(details.window)
        XCTAssertNotNil(choice.window)
        XCTAssertTrue(page.nodes["shell-details"]?.view === details)
        XCTAssertTrue(page.nodes["shell-choice"]?.view === choice)
    }

    func testPinnedTabMenuRetainsSelectionAndAccessibleHeightAtAllFamilyWidths() throws {
        for width in [390.0, 744.0, 1024.0] {
            let rows = ServerUIRowCollection()
            try rows.apply([], phase: .ready)
            let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(fixture(pinned: true)),
                context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(), collections: ["sample-items": rows])
            _ = HostedPage.show(host, size: .init(width: width, height: 1180))
            let page = try ServerUIRendererFixture.root(host)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            page.view.layoutIfNeeded()
            func menu(in view: UIView) -> UIView? {
                if view.accessibilityIdentifier == "shell-panels.tabs" { return view }
                return view.subviews.lazy.compactMap { menu(in: $0) }.first
            }
            let bar = try XCTUnwrap(menu(in: page.view))
            XCTAssertGreaterThanOrEqual(bar.bounds.height, 44)
            try host.perform(.setLocal(stateId: "panel", value: .string("options")), from: page)
            HostedPage.wait(0.1)
            XCTAssertEqual(host.localState.values["panel"], .string("options"))
            XCTAssertEqual(bar.accessibilityValue, "Options")
            let menuButton = try XCTUnwrap(bar as? UIButton)
            XCTAssertEqual(menuButton.configuration?.title, "Options")
            XCTAssertEqual(menuButton.menu?.children.compactMap { $0 as? UIAction }
                .filter { $0.state == .on }.map(\.title), ["Options"])
            XCTAssertTrue(HostedPage.until(2) { page.nodes["shell-choice"]?.view.window != nil })
            HostedPage.hideTracked()
        }
    }

    func testPinnedTabPaddingLetsAVisibleControlReceiveTouchesWithoutCoveringTheTabs() throws {
        for width in [390.0, 744.0, 1024.0] {
            let rows = ServerUIRowCollection()
            try rows.apply([], phase: .ready)
            let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(fixture(pinned: true)),
                context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(), collections: ["sample-items": rows])
            _ = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 844)))
            let page = try ServerUIRendererFixture.root(host)
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                page.view.traitOverrides.preferredContentSizeCategory = category
                page.view.layoutIfNeeded()
                let control = try XCTUnwrap(FeatureHost.view("shell-panels.tabs", in: page.view))
                var wrapper = control
                while let parent = wrapper.superview, parent !== page.view { wrapper = parent }
                XCTAssertTrue(wrapper.superview === page.view)
                let capsule = try XCTUnwrap(wrapper.subviews.first)
                let capsuleFrame = capsule.convert(capsule.bounds, to: page.view)
                let padPoint = CGPoint(x: capsuleFrame.midX, y: capsuleFrame.minY - 1)
                XCTAssertTrue(wrapper.frame.contains(padPoint), "The probe must be in the pinned bar's transparent padding")

                let underlying = UIButton(type: .system)
                underlying.frame = CGRect(x: padPoint.x - 22, y: padPoint.y - 42, width: 44, height: 44)
                page.view.insertSubview(underlying, belowSubview: wrapper)
                XCTAssertTrue(page.view.hitTest(padPoint, with: nil) === underlying, "Clear padding must not swallow a tap")
                let center = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: page.view)
                XCTAssertTrue(page.view.hitTest(center, with: nil)?.isDescendant(of: control) == true, "The native tab control still owns its face")
                underlying.removeFromSuperview()
            }
            HostedPage.hideTracked()
        }
    }

    func testNativeShellHeaderRequiresReadProviderAndUpdatesCountAndReconnectState() throws {
        let publication = try ServerUIRendererFixture.publication(fixture(header: true))
        let rows = ServerUIRowCollection()
        try rows.apply([], phase: .ready)
        XCTAssertThrowsError(try UKServerUIRenderer.preflight(publication, collections: ["sample-items": rows]))
        let state = ShellRecordSource()
        let source = UKServerUIShellHeaderSource(state: {
            .init(profileName: "Example Person", badgeText: state.items.isEmpty ? nil : String(state.items.count), isOffline: state.failure != nil,
                  reconnectingPresent: state.failure != nil, reconnectingLit: state.failure != nil)
        })
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
            backdrop: ServerUIRendererFixture.backdrop(), collections: ["sample-items": rows], shellHeader: source)
        _ = HostedPage.show(host, size: .init(width: 390, height: 844))
        let page = try ServerUIRendererFixture.root(host)
        func trailingItems() -> [UIBarButtonItem] {
            let grouped = page.navigationItem.trailingItemGroups.flatMap(\.barButtonItems)
            return grouped.isEmpty ? page.navigationItem.rightBarButtonItems ?? [] : grouped
        }
        let before = trailingItems().count
        let profile = try XCTUnwrap(trailingItems().first {
            $0.customView is UKProfileButtonView || $0.accessibilityIdentifier == "nav.profile"
        })
        // VoiceOver reads the profile button inside the bar item's view (the view itself is not an element).
        func spokenValue() -> String? {
            (profile.customView?.accessibilityElements?.first as? UIView)?.accessibilityValue
                ?? profile.customView?.accessibilityValue ?? profile.accessibilityValue
        }
        let beforeValue = spokenValue()
        XCTAssertNotNil(beforeValue)
        state.items = []
        state.failure = "Offline"
        HostedPage.wait(0.1)
        XCTAssertGreaterThan(trailingItems().count, before)
        XCTAssertNotEqual(spokenValue(), beforeValue)
        XCTAssertTrue(spokenValue()?.contains("Offline") == true, "VoiceOver hears the reconnect state")
    }

    /// The Duo's vertical bar takes an explicit group as a unit, so the arc, which stays in the page header, must never share a group
    /// with Quick Links and Profile: connecting used to move both into the header with it.
    func testTheReconnectingArcLeavesQuickLinksAndProfileTogetherInTheRail() throws {
        UKDeviceSignals.verticalBarOverride = { _ in true }
        defer { UKDeviceSignals.verticalBarOverride = nil }
        let state = ShellRecordSource()
        let source = UKServerUIShellHeaderSource(state: {
            .init(profileName: "Example Person", reconnectingPresent: state.failure != nil, reconnectingLit: state.failure != nil)
        })
        let rows = ServerUIRowCollection()
        try rows.apply([], phase: .ready)
        let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(fixture(header: true)),
            context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(),
            collections: ["sample-items": rows], shellHeader: source)
        _ = HostedPage.show(host, size: .init(width: 466, height: 678))
        let page = try ServerUIRendererFixture.root(host)
        HostedPage.wait(0.1)
        func groups() -> [[String?]] { page.navigationItem.trailingItemGroups.map { $0.barButtonItems.map(\.accessibilityIdentifier) } }
        let rail = ["quickLinks.open", "nav.profile"]
        XCTAssertEqual(groups(), [rail])
        state.failure = "Connecting"
        HostedPage.wait(0.1)
        XCTAssertEqual(groups().last, rail, "connecting does not regroup the rail")
        XCTAssertEqual(page.navigationItem.trailingItemGroups.count, 2)
        XCTAssertTrue(page.navigationItem.trailingItemGroups.first?.barButtonItems.map(\.customView).first is UKReconnectingArcView)
        state.failure = nil
        HostedPage.wait(0.1)
        XCTAssertEqual(groups(), [rail])
    }

    /// The same rule for an authored button: `rail: horizontal` keeps that button in the header and nothing else.
    func testAHorizontalOnlyButtonDoesNotTakeItsGroupOffTheRail() throws {
        #if !FENTON_IOS_SDK_BEFORE_27_1
        guard #available(iOS 27.1, *) else { throw XCTSkip("Axis behaviour is iOS 27.1") }
        let items = ["a", "b", "c"].map { UIBarButtonItem(title: $0) }
        items[1].axisBehavior = .horizontalOnly
        XCTAssertEqual(UIBarButtonItemGroup.rail(items).map { $0.barButtonItems.map(\.title) }, [["b"], ["a", "c"]])
        XCTAssertTrue(UIBarButtonItemGroup.rail([]).isEmpty)
        #endif
    }

    func testExternalRouteUsesTheAuthoredCatalogAndRejectsAnUnknownPage() throws {
        let (host, _, _) = try host()
        let tab = try XCTUnwrap(host.publication.document.navigation.tabs.first)
        let destination = host.publication.document.pages[1].id
        try host.routeExternal(tabID: tab.id, pageID: destination)
        XCTAssertEqual(host.navigation.snapshot.stacks[.tab(tab.id)]?.last, destination)
        XCTAssertThrowsError(try host.routeExternal(tabID: tab.id, pageID: "not-in-the-publication"))
    }

    func testNativePagingNoticesAndStatusRemainMeasuredAccessibleAndRetained() throws {
        for width in [390.0, 744.0, 1024.0] {
            let rows = ServerUIRowCollection()
            try rows.apply([], phase: .ready)
            let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(fixture(atoms: true)),
                context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(), collections: ["sample-items": rows])
            _ = HostedPage.show(host, size: .init(width: width, height: 1180))
            let page = try ServerUIRendererFixture.root(host)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let pager = try XCTUnwrap(page.nodes["shell-pages"]?.view as? UKServerUICarousel)
            XCTAssertGreaterThan(pager.gridHeight(forWidth: width - 32), 44)
            page.view.layoutIfNeeded()
            let row = try XCTUnwrap(find(UKCarouselView.self, in: pager))
            XCTAssertEqual(row.geometry?.perPage, 1)
            let notice = try XCTUnwrap(page.nodes["shell-notice"]?.view as? UKServerUIInfoBox)
            XCTAssertGreaterThan(notice.gridHeight(forWidth: width - 32), 44)
            let pill = try XCTUnwrap(page.nodes["shell-pill-a"]?.view as? UKStatusPillView)
            XCTAssertEqual(pill.accessibilityLabel, "Controller")
            XCTAssertEqual(pill.accessibilityValue, "Ready")
            var updated = try fixture(atoms: true)
            updated = try ServerUIRendererFixture.changing(updated, path: "/revision", to: .number(2))
            try host.apply(publication: ServerUIRendererFixture.publication(updated), backdrop: ServerUIRendererFixture.backdrop())
            XCTAssertTrue(find(UKCarouselView.self, in: pager) === row)
            XCTAssertTrue(page.nodes["shell-pill-a"]?.view === pill)
            let components = try XCTUnwrap(updated["document"]?["pages"]?.array?.first?["components"]?.array)
            let index = try XCTUnwrap(components.firstIndex { $0["id"]?.string == "shell-pages" })
            let children = try XCTUnwrap(components[index]["children"]?.array)
            updated = try ServerUIRendererFixture.changing(updated, path: "/document/pages/0/components/\(index)/children",
                to: .array(Array(children.reversed())))
            updated = try ServerUIRendererFixture.changing(updated, path: "/revision", to: .number(3))
            try host.apply(publication: ServerUIRendererFixture.publication(updated), backdrop: ServerUIRendererFixture.backdrop())
            XCTAssertEqual(find(UKCarouselView.self, in: pager)?.currentPage, 1)
            XCTAssertTrue(page.nodes["shell-pill-a"]?.view === pill)
            HostedPage.hideTracked()
        }
    }

    func testScheduleDraftUsesNativeBoundedPickersAtAllFamilyWidths() async throws {
        for width in [390.0, 744.0, 1024.0] {
            var fixture = try recordFixture()
            let fields: [JSONValue] = ["start", "end"].map { .object([
                "key": .string($0), "label": .string($0.capitalized), "control": .string("schedule-date-time"),
            ]) }
            fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/pages/0/components/1/props/fields", to: .array(fields))
            let capabilities = try XCTUnwrap(fixture["capabilities"]?.array)
            fixture = try ServerUIRendererFixture.changing(fixture, path: "/capabilities",
                to: .array((capabilities.compactMap(\.string) + ["sh.schedule-date-fields@1"]).sorted().map(JSONValue.string)))
            var end = ServerUIFormValue.number("end", "End", 1_800_000_060, minimum: 1_700_000_000, maximum: 1_900_000_000, control: .scheduleDateTime)
            end.enabled = false
            let session = try ServerUIValueForm(identity: .init(ownerId: "schedule", recordId: "range"), fields: [
                .number("start", "Start", 1_800_000_000, minimum: 1_700_000_000, maximum: 1_900_000_000, control: .scheduleDateTime), end,
            ]) { _ in }
            let records = UKServerUIRecords(collections: ["demo-items": ShellRecordSource()], forms: [
                "demo-edit": .init(fields: ["start": .scheduleDateTime, "end": .scheduleDateTime], selectionOnly: false, open: { session }),
            ])
            let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(fixture), context: UKContext(store: EntityStore()),
                backdrop: ServerUIRendererFixture.backdrop(), records: records)
            _ = HostedPage.show(host, size: .init(width: width, height: 1180))
            for _ in 0..<10 { await Task.yield() }
            let page = try ServerUIRendererFixture.root(host)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let form = try XCTUnwrap(page.formView)
            XCTAssertGreaterThan(form.gridHeight(forWidth: width - 32), 44)
            let picker = try XCTUnwrap(find(UIDatePicker.self, in: form))
            XCTAssertEqual(picker.minimumDate, Date(timeIntervalSince1970: 1_700_000_000))
            XCTAssertEqual(picker.maximumDate, Date(timeIntervalSince1970: 1_900_000_000))
            try session.set(.number(1_800_000_120), group: "range", field: "start")
            XCTAssertTrue(session.hasChanges)
            XCTAssertEqual(session.values["end"], .number(1_800_000_060))
            HostedPage.hideTracked()
        }
    }

    func testRealFormDraftCollectionIdentityAndAccessibilityAtAllFamilyWidths() async throws {
        for width in [390.0, 744.0, 1024.0] {
            let source = ShellRecordSource()
            let form = try ServerUIValueForm(identity: .init(ownerId: "demo", recordId: "item"),
                fields: [.text("name", "Name", "Original", required: true), .toggle("enabled", "Enabled", false)]) { _ in }
            let records = UKServerUIRecords(collections: ["demo-items": source], forms: [
                "demo-edit": .init(fields: ["name": .text, "enabled": .toggle], selectionOnly: false, open: { form }),
            ])
            let host = try UKServerUIRenderer(publication: ServerUIRendererFixture.publication(recordFixture()),
                context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop(), records: records)
            _ = HostedPage.show(host, size: .init(width: width, height: 1180))
            for _ in 0..<10 { await Task.yield() }
            let page = try ServerUIRendererFixture.root(host)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            page.view.layoutIfNeeded()
            let nativeForm = try XCTUnwrap(page.formView)
            XCTAssertTrue(nativeForm.session === form)
            var replacedFactory = records
            replacedFactory.forms["demo-edit"] = .init(fields: ["name": .text, "enabled": .toggle], selectionOnly: false) {
                throw ServerUIRecordFailure.staleSelection
            }
            XCTAssertThrowsError(try host.validateUpdate(host.publication, records: replacedFactory),
                                 "Even a pristine open form keeps the exact factory and target it opened.")
            XCTAssertTrue(host.records.collections["demo-items"] === source)
            XCTAssertTrue(nativeForm.session === form)
            XCTAssertGreaterThan(nativeForm.gridHeight(forWidth: width - 32), 44)
            let field = try XCTUnwrap(find(UITextField.self, in: nativeForm))
            XCTAssertEqual(field.accessibilityLabel, "Name")
            XCTAssertGreaterThan(field.bounds.height, 0)
            let collection = try XCTUnwrap(page.nodes["record-list"]?.view as? UKServerUICollectionView)
            let first = try XCTUnwrap(collection.rows["first"])
            source.items.reverse()
            await HostedPage.pump(passes: 3)
            XCTAssertTrue(collection.rows["first"] === first)
            source.failure = "Offline"
            source.items = []
            await HostedPage.pump(passes: 3)
            XCTAssertTrue(collection.rows["first"] === first)
            try form.set(.string("Unsaved"), group: "item", field: "name")
            XCTAssertThrowsError(try host.validateUpdate(host.publication))
            XCTAssertThrowsError(try host.perform(.selectTab(tabId: "tab-home"), from: page))
            XCTAssertThrowsError(try host.routeExternal(tabID: "tab-home"))
            XCTAssertEqual(form.values["name"], .string("Unsaved"))
            try form.discard()
            HostedPage.hideTracked()
        }
    }

    func testFormFactoryMismatchFailsClosedBeforeOpeningControls() async throws {
        let publication = try ServerUIRendererFixture.publication(recordFixture())
        XCTAssertThrowsError(try UKServerUIRenderer.preflight(publication))
        let source = ShellRecordSource()
        let bad = UKServerUIRecords(collections: ["demo-items": source], forms: [
            "demo-edit": .init(fields: ["name": .number], selectionOnly: false, open: {
                throw ServerUIRecordFailure.missingProvider
            }),
        ])
        XCTAssertThrowsError(try UKServerUIRenderer.preflight(publication, records: bad))
    }

    func testRecordRegistryReplacementIsAtomicAndKeepsTheCollectionHost() throws {
        var json = try recordFixture()
        let components = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array)
            .filter { $0["type"]?.string != "form" }
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components))
        let capabilities = try XCTUnwrap(json["capabilities"]?.array).filter { $0.string != "sh.form@1" }
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(capabilities))
        let publication = try ServerUIRendererFixture.publication(json)
        let original = ShellRecordSource()
        let records = UKServerUIRecords(collections: ["demo-items": original])
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
            backdrop: ServerUIRendererFixture.backdrop(), records: records)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let collection = try XCTUnwrap(page.nodes["record-list"]?.view as? UKServerUICollectionView)
        let incoming = ShellRecordSource()
        incoming.items = [.init(id: "new", title: "Replacement")]
        var replacement = records
        replacement.collections["demo-items"] = incoming
        original.hasPendingIntent = true
        XCTAssertThrowsError(try host.apply(publication: publication, backdrop: ServerUIRendererFixture.backdrop(), records: replacement))
        XCTAssertTrue(host.records.collections["demo-items"] === original)
        XCTAssertNotNil(collection.rows["first"])
        original.hasPendingIntent = false
        try host.apply(publication: publication, backdrop: ServerUIRendererFixture.backdrop(), records: replacement)
        XCTAssertTrue(host.records.collections["demo-items"] === incoming)
        XCTAssertTrue(page.nodes["record-list"]?.view === collection)
        XCTAssertNil(collection.rows["first"])
        XCTAssertNotNil(collection.rows["new"])
    }

    func testChangedSummaryScopeRetainsAllowedSelectionAndDropsRevokedPanel() throws {
        let publication = try ServerUIRendererFixture.publication(fixture(coordinated: true))
        let state = try ServerUILocalState(fields: publication.document.localState)
        let tabs = UKServerUILocalTabs()
        let definition = try XCTUnwrap(publication.document.pages.first?.surface.components.compactMap { component -> ServerUICompositionDocument.LocalTabs? in
            if case .localTabs(let value) = component, value.scopeProviderId == "summary" { return value }
            return nil
        }.first)
        let resident = UKServerUITabScope(allowedTabIDs: ["profile", "personal"], initialTabID: "profile")
        try tabs.prepareScope(resident, stateID: "summary-panel", state: state)
        XCTAssertEqual(state.values["summary-panel"], .string("profile"))
        try state.set(.string("personal"), for: "summary-panel")
        XCTAssertEqual(try tabs.resolveSelection(resident, stored: "personal", value: definition), "personal")
        try tabs.prepareScope(resident, stateID: "summary-panel", state: state)
        XCTAssertEqual(state.values["summary-panel"], .string("personal"))
        let guest = UKServerUITabScope(allowedTabIDs: ["profile"], initialTabID: "profile")
        try tabs.prepareScope(guest, stateID: "summary-panel", state: state)
        XCTAssertEqual(state.values["summary-panel"], .string("profile"))
        XCTAssertEqual(try tabs.resolveSelection(guest, stored: "profile", value: definition), "profile")
    }

    func testInventoryUsesCanonicalGroupsAndDefaultResetWithoutWritingLivePreferences() async throws {
        let server = EverShelfFixtureServer.sample()
        server.latency = .zero
        let model = InventoryListModel(space: .pantry, client: EverShelfClient(caller: server))
        await model.load()
        let provider = try InventoryCompositionProvider(sourceID: "demo-inventory", space: .pantry, model: model)
        let source = UKServerUIInventoryCollection(provider)
        let draft = try await source.preferencesFactory(sort: true).open()
        try draft.set(.string(InventorySortMode.expiry.rawValue), group: "sort", field: "sort")
        XCTAssertEqual(model.sortMode, .title)
        try await draft.save()
        XCTAssertEqual(model.sortMode, .expiry)
        XCTAssertEqual(source.sections.map(\.title), InventorySections.make(provider.items, sort: .expiry, calendar: model.calendar).map(\.title))
        let reset = try await source.preferencesFactory(sort: true).open()
        try reset.reset()
        XCTAssertEqual(model.sortMode, .expiry)
        XCTAssertTrue(reset.hasChanges)
        try await reset.save()
        XCTAssertEqual(model.sortMode, .title)
    }

    func testColumnRoutesKeepTheSamePagesAndPathWhenTheWindowNarrows() async throws {
        var fixture = try ServerUIRendererFixture.json()
        let pages = try XCTUnwrap(fixture["document"]?["pages"]?.array)
        for index in pages.indices {
            fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/pages/\(index)/navigation", to: .object([
                "type": .string("navigation-columns"), "placeholder": .string("Select an Item"), "standalone": .bool(false),
            ]))
        }
        let capabilities = try XCTUnwrap(fixture["capabilities"]?.array)
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/capabilities",
            to: .array((capabilities.compactMap(\.string) + ["sh.navigation-columns@1"]).sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(fixture)
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
            backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host, size: HostedPage.splitSize)
        host.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: .regular), forChild: host.tabController)
        await FeatureHost.settleAsync(0.1)
        let root = try ServerUIRendererFixture.root(host)
        let destination = try XCTUnwrap(publication.document.pages.first { $0.id != root.surfaceID }?.id)
        try host.perform(.push(.init(pageId: destination, arguments: .init(), origin: .sender, duplicate: .reuseNearest)), from: root)
        await FeatureHost.settleAsync(0.5)
        let columns = try XCTUnwrap(root.columns)
        XCTAssertTrue(columns.isWide)
        let detail = try XCTUnwrap(columns.entries.last?.controller as? UKServerUIPage)
        let snapshot = host.navigation.snapshot
        window.frame.size = HostedPage.inScene(.init(width: 744, height: 1100))
        host.view.setNeedsLayout()
        window.layoutIfNeeded()
        await FeatureHost.settleAsync(0.2)
        host.columnGeometryChanged()
        XCTAssertFalse(columns.isWide, "window \(window.bounds.size), renderer \(host.view.bounds.size), navigation \(String(describing: host.stacks[root.root]?.view.bounds.size))")
        XCTAssertEqual(host.navigation.snapshot, snapshot)
        XCTAssertTrue(host.stacks[root.root]?.topViewController === detail)
    }

    func testSharedCreateBarUsesTheVisiblePageForWideAndNarrowPresentations() async throws {
        for wide in [true, false] {
            let publication = try ServerUIRendererFixture.publication(columnCreateFixture())
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
                backdrop: ServerUIRendererFixture.backdrop())
            let size = wide ? HostedPage.splitSize : HostedPage.inScene(.init(width: 390, height: 844))
            let window = HostedPage.show(host, size: size)
            if wide {
                host.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: .regular), forChild: host.tabController)
                await FeatureHost.settleAsync(0.1)
            }
            let root = try ServerUIRendererFixture.root(host)
            try host.perform(.push(.init(pageId: "page-echo", arguments: .init(),
                origin: .sender, duplicate: .reuseNearest)), from: root)
            let detailOpened = await FeatureHost.settleAsync(until: {
                if wide { return root.columns?.entries.last?.controller is UKServerUIPage }
                return host.stacks[root.root]?.topViewController is UKServerUIPage
            })
            XCTAssertTrue(detailOpened)
            if wide { host.columnGeometryChanged() }

            func exposed(_ view: UIView) -> Bool {
                guard view.window != nil else { return false }
                var ancestor: UIView? = view
                while let current = ancestor {
                    if current.isHidden || current.alpha < 0.01 || current.accessibilityElementsHidden { return false }
                    ancestor = current.superview
                }
                return true
            }
            let identifiers = { HostedPage.descendants(of: host.view)
                .filter { exposed($0) && $0.accessibilityIdentifier?.hasPrefix("fab.") == true }
                .compactMap(\.accessibilityIdentifier) }
            let settledBar = await FeatureHost.settleAsync(until: { identifiers() == ["fab.detail-add"] })
            XCTAssertTrue(settledBar, "wide \(wide), identifiers \(identifiers())")
            XCTAssertEqual(identifiers(), ["fab.detail-add"])

            let detail = try XCTUnwrap(
                wide ? root.columns?.entries.last?.controller as? UKServerUIPage : host.stacks[root.root]?.topViewController as? UKServerUIPage)
            XCTAssertEqual(detail.surfaceID, "page-echo")
            let control = try XCTUnwrap(HostedPage.descendants(of: host.view)
                .first { exposed($0) && $0.accessibilityIdentifier == "fab.detail-add" } as? UKBarGlassControl)
            XCTAssertTrue(control.accessibilityActivate())
            let presented = await FeatureHost.settleAsync(until: {
                (host.modal?.topViewController as? UKServerUIPage)?.surfaceID == "modal-detail"
            })
            XCTAssertTrue(presented, "The visible page, not the columns host, owns the Add/Edit presentation")
            XCTAssertNotNil(host.modal, "Canonical placement stays a UIKit sheet rather than an adaptive column")
            if wide {
                XCTAssertTrue(root.columns?.entries.last?.controller === detail,
                              "The trailing page remains mounted while the leading sheet is presented")
            }
            window.isHidden = true
        }
    }

    func testAdaptiveFormKeepsItsDraftAndInstanceAcrossSheetAndColumnHandoff() async throws {
        var fixture = try recordFixture()
        let components = try XCTUnwrap(fixture["document"]?["pages"]?.array?.first?["components"]?.array)
        var form = try XCTUnwrap(components.first { $0["type"]?.string == "form" })
        form = try ServerUIRendererFixture.changing(form, path: "/success", to: .object([
            "type": .string("dismiss"), "scope": .string("current-modal"),
        ]))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/pages/0/components",
            to: .array(components.filter { $0["type"]?.string != "form" }))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/pages/0/navigation", to: .object([
            "type": .string("navigation-columns"), "placeholder": .string("Select an Item"),
            "standalone": .bool(false), "onDemand": .bool(true),
        ]))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/components", to: .array([form]))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/presentation/adaptive", to: .bool(true))
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/capabilities",
            to: .array(((try XCTUnwrap(fixture["capabilities"]?.array)).compactMap(\.string)
                + ["sh.navigation-columns@1", "sh.adaptive-presentation@1"]).sorted().map(JSONValue.string)))
        let draft = try ServerUIValueForm(identity: .init(ownerId: "demo", recordId: "item"),
            fields: [.text("name", "Name", "Original", required: true), .toggle("enabled", "Enabled", false)]) { _ in }
        let records = UKServerUIRecords(collections: ["demo-items": ShellRecordSource()], forms: [
            "demo-edit": .init(fields: ["name": .text, "enabled": .toggle], selectionOnly: false, open: { draft }),
        ])
        let publication = try ServerUIRendererFixture.publication(fixture)
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
            backdrop: ServerUIRendererFixture.backdrop(), records: records)
        let window = HostedPage.show(host, size: HostedPage.splitSize)
        host.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: .regular), forChild: host.tabController)
        await FeatureHost.settleAsync(0.1)
        host.columnGeometryChanged()
        let root = try ServerUIRendererFixture.root(host)
        XCTAssertFalse(root.columns?.isWide == true)
        try host.perform(.present(modalId: publication.document.modals[0].id, arguments: .init(), ifPresented: .reject), from: root)
        let opened = await FeatureHost.settleAsync(until: {
            (root.columns?.entries.last?.controller as? UKServerUIPage)?.formView?.session === draft
        })
        XCTAssertTrue(opened, "Adaptive editor must finish opening before the geometry handoff.")
        let detail = try XCTUnwrap(root.columns?.entries.last?.controller as? UKServerUIPage)
        XCTAssertTrue(detail.formView?.session === draft)
        let instance = try XCTUnwrap(host.navigation.snapshot.presentations.first?.id)
        let stack = try XCTUnwrap(host.stacks[root.root])
        try draft.set(.string("Retained"), group: "item", field: "name")
        for size in [HostedPage.inScene(CGSize(width: 390, height: 844)), HostedPage.splitSize] {
            if size.width > size.height {
                let sheet = try XCTUnwrap(host.modal)
                // The stack gets landscape geometry before the page underneath the presented sheet.
                stack.view.bounds.size = size
                XCTAssertFalse(root.wantsColumns)
                host.columnGeometryChanged()
                XCTAssertTrue(root.columns?.isWide == true)
                XCTAssertTrue(sheet.isBeingDismissed || sheet.presentingViewController == nil,
                              "The sheet should start handing off before the owner view lays out.")
            }
            window.frame.size = size
            host.view.setNeedsLayout()
            window.layoutIfNeeded()
            host.columnGeometryChanged()
            let placed = await FeatureHost.settleAsync(until: {
                if size.width < size.height { return host.modal?.topViewController === detail }
                return host.modal == nil && root.columns?.entries.last?.controller === detail
            }, timeout: 3)
            XCTAssertTrue(placed, "window \(window.bounds.size), renderer \(host.view.bounds.size), navigation \(String(describing: host.stacks[root.root]?.view.bounds.size)), page \(root.view.bounds.size), wants columns \(root.wantsColumns), wide \(String(describing: root.columns?.isWide)), class \(root.traitCollection.horizontalSizeClass.rawValue)")
            XCTAssertTrue(detail.formView?.session === draft)
            XCTAssertEqual(draft.values["name"], .string("Retained"))
            XCTAssertEqual(host.navigation.snapshot.presentations.first?.id, instance)
            if size.width < size.height {
                let modal = try XCTUnwrap(host.modal)
                XCTAssertTrue(modal.topViewController === detail)
                try host.perform(.push(.init(pageId: "page-echo", arguments: .init(),
                    origin: .sender, duplicate: .reuseNearest)), from: detail)
                let pushed = await FeatureHost.settleAsync(until: {
                    guard let page = modal.topViewController as? UKServerUIPage else { return false }
                    return page.surfaceID == "page-echo" && host.isEnabled(.back, from: page)
                })
                XCTAssertTrue(pushed)
                XCTAssertNotNil(modal.popViewController(animated: true))
                let popped = await FeatureHost.settleAsync(until: {
                    modal.topViewController === detail && host.navigation.snapshot.presentations.first?.pages.isEmpty == true
                })
                XCTAssertTrue(popped, "A completed native modal pop must not return as a column on rotation.")
            }
            else { XCTAssertNil(host.modal); XCTAssertTrue(root.columns?.entries.last?.controller === detail) }
        }
        XCTAssertThrowsError(try host.perform(.dismiss(scope: .currentModal), from: detail))
        try draft.discard()
        try host.perform(.dismiss(scope: .currentModal), from: detail)
        let closed = await FeatureHost.settleAsync(until: { host.navigation.snapshot.presentations.isEmpty })
        XCTAssertTrue(closed)
        XCTAssertTrue(host.navigation.snapshot.presentations.isEmpty)
        XCTAssertFalse(root.columns?.isWide == true)
    }

    func testEmbeddedFormSupplementariesKeepTheGroupedSizingInsideNativeChrome() async throws {
        let longFooter = "A wrapped explanation that stays readable when the pane is narrow, the draft contains several lines, and the system text size grows."
        let sections = [
            UKFormSection(id: "details", header: "Task Details", footer: longFooter, headerStyle: .system,
                          rows: [UKFormRow(id: "name", .text(placeholder: "Task Name", text: "Clean the kitchen") { _ in }),
                                 UKFormRow(id: "description", .text(placeholder: "Description", text: "") { _ in })]),
            UKFormSection(id: "people", header: "People", footer: longFooter, headerStyle: .system,
                          rows: [UKFormRow(id: "assignee", .text(placeholder: "Assignee", text: "Alex") { _ in })]),
        ]

        func supplementarySizes(_ controller: UKFormViewController) throws -> [(header: CGFloat, footer: CGFloat)] {
            controller.view.layoutIfNeeded()
            return try (0..<controller.collectionView.numberOfSections).map { section in
                let header = try XCTUnwrap(controller.collectionView.collectionViewLayout.layoutAttributesForSupplementaryView(
                    ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section)))
                let footer = try XCTUnwrap(controller.collectionView.collectionViewLayout.layoutAttributesForSupplementaryView(
                    ofKind: UICollectionView.elementKindSectionFooter, at: IndexPath(item: 0, section: section)))
                return (header.size.height, footer.size.height)
            }
        }

        var ordinaryWidth: CGFloat?
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            var fixture = try recordFixture()
            let components = try XCTUnwrap(fixture["document"]?["pages"]?.array?.first?["components"]?.array)
            var form = try XCTUnwrap(components.first { $0["type"]?.string == "form" })
            form = try ServerUIRendererFixture.changing(form, path: "/props/fields", to: .array([
                .object(["key": .string("name"), "label": .string("Task Name"), "control": .string("text")]),
                .object(["key": .string("description"), "label": .string("Description"), "control": .string("multiline")]),
                .object(["key": .string("assignee"), "label": .string("Assignee"), "control": .string("text")]),
            ]))
            form = try ServerUIRendererFixture.changing(form, path: "/success", to: .object([
                "type": .string("dismiss"), "scope": .string("current-modal"),
            ]))
            fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/pages/0/components",
                to: .array(components.filter { $0["type"]?.string != "form" }))
            fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/pages/0/navigation", to: .object([
                "type": .string("navigation-columns"), "placeholder": .string("Select an Item"),
                "standalone": .bool(false), "onDemand": .bool(true),
            ]))
            fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/components", to: .array([form]))
            fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/presentation/adaptive", to: .bool(true))
            fixture = try ServerUIRendererFixture.changing(fixture, path: "/capabilities",
                to: .array(((try XCTUnwrap(fixture["capabilities"]?.array)).compactMap(\.string)
                    + ["sh.navigation-columns@1", "sh.adaptive-presentation@1"]).sorted().map(JSONValue.string)))
            let draft = try ServerUIValueForm(identity: .init(ownerId: "demo", recordId: "item"), fields: [
                .text("name", "Task Name", "Clean the kitchen", required: true),
                .text("description", "Description", "Wipe the counters\nSweep the floor\nPut the dishes away.", multiline: true),
                .text("assignee", "Assignee", "Alex"),
            ], grouping: { fields in
                [
                    .init(id: "details", title: "Task Details", footer: longFooter,
                          fields: fields.filter { $0.key != "assignee" }),
                    .init(id: "people", title: "People", footer: longFooter,
                          fields: fields.filter { $0.key == "assignee" }),
                ]
            }) { _ in }
            let gate = EmbeddedFormOpenGate()
            let records = UKServerUIRecords(collections: ["demo-items": ShellRecordSource()], forms: [
                "demo-edit": .init(fields: ["name": .text, "description": .multiline, "assignee": .text],
                                   selectionOnly: false, open: { await gate.wait(); return draft }),
            ])
            let publication = try ServerUIRendererFixture.publication(fixture)
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
                backdrop: ServerUIRendererFixture.backdrop(), records: records)
            host.traitOverrides.preferredContentSizeCategory = category
            let window = HostedPage.show(host, size: HostedPage.splitSize)
            host.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: .regular), forChild: host.tabController)
            await FeatureHost.settleAsync(0.1)
            host.columnGeometryChanged()
            let root = try ServerUIRendererFixture.root(host)
            try host.perform(.present(modalId: publication.document.modals[0].id, arguments: .init(), ifPresented: .reject), from: root)
            let mounted = await FeatureHost.settleAsync(until: {
                guard let page = root.columns?.entries.last?.controller as? UKServerUIPage,
                      let form = page.formView, form.opening,
                      page.children.contains(where: { $0 is UKFormViewController }) else { return false }
                return true
            })
            XCTAssertTrue(mounted)
            let page = try XCTUnwrap(root.columns?.entries.last?.controller as? UKServerUIPage)
            let nativeForm = try XCTUnwrap(page.formView)
            let formController = try XCTUnwrap(page.children.compactMap { $0 as? UKFormViewController }.first)
            let collection = formController.collectionView!
            formController.view.bounds.size.height = 1
            formController.view.layoutIfNeeded()
            gate.release()
            let opened = await FeatureHost.settleAsync(until: { nativeForm.session === draft })
            XCTAssertTrue(opened)
            XCTAssertFalse(collection.isScrollEnabled)
            XCTAssertEqual(collection.contentInsetAdjustmentBehavior, .never)
            XCTAssertTrue(page.contentScrollView !== collection)
            XCTAssertGreaterThan(page.view.safeAreaInsets.top, 0)
            XCTAssertGreaterThan(page.view.safeAreaInsets.bottom, 0)
            XCTAssertEqual(HostedPage.descendants(of: page.view).compactMap { $0 as? UKColumnTitleHeader }.first?.text, page.title)
            XCTAssertEqual(ServerUIRendererFixture.barItems(root).first {
                $0.accessibilityIdentifier == "split.close"
            }?.accessibilityLabel, "Close")

            let reference = UKFormViewController(context: UKGalleryChrome.context())
            reference.traitOverrides.preferredContentSizeCategory = category
            reference.setSections(sections)
            let measuredWidth = collection.bounds.width
            XCTAssertGreaterThan(measuredWidth, 1)
            let referenceWindow = HostedPage.show(reference,
                size: CGSize(width: measuredWidth, height: 1_800), inScene: false)
            await HostedPage.pump(passes: 5)
            let firstFit = try supplementarySizes(formController)
            XCTAssertEqual(collection.bounds.width, reference.collectionView.bounds.width, accuracy: 0.5)
            ordinaryWidth = ordinaryWidth ?? collection.bounds.width
            XCTAssertEqual(collection.bounds.width, try XCTUnwrap(ordinaryWidth), accuracy: 0.5,
                           "Changing text size must keep the pane's fitting width stable")

            let embedded = try supplementarySizes(formController)
            let system = try supplementarySizes(reference)
            for section in 0..<embedded.count {
                let scenario = "\(category), section \(section)"
                XCTAssertEqual(firstFit[section].header, system[section].header, accuracy: 0.5,
                               "\(scenario): first-fit header embedded \(firstFit[section].header), system \(system[section].header)")
                XCTAssertEqual(firstFit[section].footer, system[section].footer, accuracy: 0.5,
                               "\(scenario): first-fit footer embedded \(firstFit[section].footer), system \(system[section].footer)")
                let header = try XCTUnwrap(collection.supplementaryView(
                    forElementKind: UICollectionView.elementKindSectionHeader,
                    at: IndexPath(item: 0, section: section)), scenario)
                let footer = try XCTUnwrap(collection.supplementaryView(
                    forElementKind: UICollectionView.elementKindSectionFooter,
                    at: IndexPath(item: 0, section: section)), scenario)
                for (kind, supplementary) in [
                    (UICollectionView.elementKindSectionHeader, header),
                    (UICollectionView.elementKindSectionFooter, footer),
                ] {
                    let embeddedCell = try XCTUnwrap(supplementary as? UICollectionViewListCell, scenario)
                    let referenceCell = try XCTUnwrap(reference.collectionView.supplementaryView(
                        forElementKind: kind, at: IndexPath(item: 0, section: section)) as? UICollectionViewListCell, scenario)
                    XCTAssertFalse(embeddedCell.contentView.insetsLayoutMarginsFromSafeArea, scenario)
                    XCTAssertTrue(referenceCell.contentView.insetsLayoutMarginsFromSafeArea, scenario)
                    let label = try XCTUnwrap(HostedPage.descendants(of: supplementary)
                        .compactMap { $0 as? UILabel }
                        .first { $0.text?.isEmpty == false }, scenario)
                    let fitted = label.sizeThatFits(
                        CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                    XCTAssertLessThanOrEqual(fitted.height, label.bounds.height + 1, scenario)
                }
                let footerLabel = try XCTUnwrap(HostedPage.descendants(of: footer).compactMap { $0 as? UILabel }
                    .first { $0.text == longFooter }, scenario)
                XCTAssertGreaterThan(footerLabel.bounds.height, footerLabel.font.lineHeight, scenario)
            }
            let settled = try supplementarySizes(formController)
            for section in 0..<settled.count {
                XCTAssertEqual(settled[section].header, system[section].header, accuracy: 0.5,
                               "\(category), section \(section): settled header")
                XCTAssertEqual(settled[section].footer, system[section].footer, accuracy: 0.5,
                               "\(category), section \(section): settled footer")
            }

            let fields = HostedPage.descendants(of: nativeForm).compactMap { $0 as? UITextField }
            let task = try XCTUnwrap(fields.first { $0.accessibilityIdentifier?.hasSuffix(".name") == true })
            let assignee = try XCTUnwrap(fields.first { $0.accessibilityIdentifier?.hasSuffix(".assignee") == true })
            let taskFrame = collection.convert(task.bounds, from: task)
            let assigneeFrame = collection.convert(assignee.bounds, from: assignee)
            XCTAssertEqual(taskFrame.minX, assigneeFrame.minX, accuracy: 0.5)
            XCTAssertEqual(taskFrame.width, assigneeFrame.width, accuracy: 0.5)
            let multiline = try XCTUnwrap(HostedPage.descendants(of: nativeForm).compactMap { $0 as? UITextView }.first)
            XCTAssertTrue(multiline.text.contains("\n"))
            XCTAssertGreaterThan(multiline.bounds.height, multiline.font?.lineHeight ?? 0)
            try draft.discard()
            referenceWindow.isHidden = true
            referenceWindow.rootViewController = nil
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func recordFixture() throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fragment = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIRecordsFixture.json")))
        let components = try XCTUnwrap(fragment["components"]?.array).filter { $0["type"]?.string != "recipe-part" }
        var root = try ServerUIRendererFixture.json()
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components))
        root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/chrome/groups/1/items/0/priority", to: .string("normal"))
        return try ServerUIRendererFixture.changing(root, path: "/capabilities",
            to: .array((ServerUICompositionPublication.firstSliceCapabilities.filter { $0 != "sh.grid@1" }
                + ["sh.collection@1", "sh.form@1", "sh.pinned-actions@1"]).sorted().map(JSONValue.string)))
    }

    private func columnCreateFixture() throws -> JSONValue {
        func bar(_ itemID: String, modalID: String) -> JSONValue {
            .object([
                "id": .string(itemID + "-bar"), "title": .string("List actions"),
                "layout": .object(["span": .number(1)]), "type": .string("pinned-actions"),
                "props": .object([
                    "searchPrompt": .string("Search Tasks"),
                    "items": .array([.object([
                        "id": .string(itemID), "title": .string(itemID == "root-add" ? "Add Task" : "Add Item"),
                        "icon": .object(["type": .string("sf-symbol"), "name": .string("plus"),
                                         "rendering": .string("canonical"), "unavailable": .string("fallback")]),
                        "prominent": .bool(true), "showsTitle": .bool(true), "role": .string("create"),
                        "action": .object(["type": .string("present"), "modalId": .string(modalID),
                                           "arguments": .object([:]), "ifPresented": .string("reject")]),
                    ])]),
                ]),
            ])
        }
        var root = try ServerUIRendererFixture.json()
        let navigation = JSONValue.object([
            "type": .string("navigation-columns"), "placeholder": .string("Select an Item"), "standalone": .bool(false),
        ])
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/navigation", to: navigation)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components",
                                                    to: .array([bar("root-add", modalID: "modal-swatch")]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/2/navigation", to: navigation)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/2/components",
                                                    to: .array([bar("detail-add", modalID: "modal-detail")]))
        var modals = try XCTUnwrap(root["document"]?["modals"]?.array)
        let original = try XCTUnwrap(modals.first)
        var detail = try ServerUIRendererFixture.changing(
            original, path: "/id", to: .string("modal-detail"))
        let copy = try XCTUnwrap(original["components"]?.array?.first)
        let detailCopy = try ServerUIRendererFixture.changing(copy, path: "/id", to: .string("detail-copy"))
        detail = try ServerUIRendererFixture.changing(detail, path: "/components", to: .array([detailCopy]))
        modals.append(detail)
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals", to: .array(modals))
        let capabilities = Set(try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string).filter { $0 != "sh.grid@1" }
            + ["sh.navigation-columns@1", "sh.pinned-actions@1", "sh.pinned-create-actions@1"])
        return try ServerUIRendererFixture.changing(root, path: "/capabilities",
            to: .array(capabilities.sorted().map(JSONValue.string)))
    }

    private func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        (view as? T) ?? view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    @MainActor @Observable
    final class ShellRecordSource: UKServerUICollectionSource {
        let template = ServerUICompositionDocument.Collection.Template.rows
        var items = [ServerUIRowItem(id: "first", title: "First"), ServerUIRowItem(id: "second", title: "Second")]
        var failure: String?
        var searchText = ""
        var records: [UKServerUIRecord] { items.map(UKServerUIRecord.row) }
        var loading: Bool { false }
        var error: String? { failure }
        var hasPendingIntent = false
        var hasMore: Bool { false }
        func load() async throws {}
        func loadMore() async throws {}
        func select(_ record: UKServerUIRecord) throws {}
    }
}
