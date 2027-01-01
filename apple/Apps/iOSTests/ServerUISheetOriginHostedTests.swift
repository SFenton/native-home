import HassDesign
@testable import HassCore
import Observation
import UIKit
import XCTest
@testable import HassUI

// MARK: - A page link in a sheet closes the sheet

/// Hosted, synthetic-only checks of the global-chrome sheet rule (`sh.sheet-levels@1`, owner 2026-11-18): a `push` to a page, activated from inside a
/// sheet, closes every level of the sheet and lands on the section stack, where Quick Links and Profile draw; a push to a level stays in the sheet.
/// Run unchanged on iPhone, iPhone Duo and iPad.
@MainActor
final class ServerUISheetOriginHostedTests: XCTestCase {
    /// What the renderer reported through `onError` since the fixture built it.
    private var reported: [UKServerUIRendererError] = []
    /// The speed of the hosted window's layer tree (1 is real time): below 1 every animation, including an alert's presentation and dismissal, takes proportionally longer.
    private var animationSpeed: Float = 1

    override func tearDown() async throws {
        reported = []
        animationSpeed = 1
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    // MARK: Fixture

    private static let modal = "modal-swatch"
    private static let echo = "page-echo"
    private static let tab = ServerUINavigationState.Root.tab("tab-alpha")

    /// The corpus' two-level sheet, with a Quick Links and Profile header on the app's trailing group.
    ///
    /// `homed` maps a page to the tab its authored route names (`extensions.routes[].tabId`); `hideBeta` hides `tab-beta` behind a rule that is false.
    private func fixture(adaptive: Bool = false, form: Bool = false, homed: [String: String] = [:], hideBeta: Bool = false) throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = apple.appendingPathComponent("Tests/HassCoreTests/GlobalChromeCorpus/accept/global-chrome-levels-two-levels.json")
        var root = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))
        let present = JSONValue.object(["type": .string("present"), "modalId": .string(Self.modal), "arguments": .object([:]), "ifPresented": .string("reject")])
        root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/chrome/groups/1/items", to: .array([.object([
            "id": .string("native-header"), "type": .string("shell-header"), "visibility": .string("always"),
            "quickLinksAction": present, "profileAction": present])]))
        var capabilities = try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string) + ["sh.shell-header@1"]
        if adaptive {
            for index in try XCTUnwrap(root["document"]?["pages"]?.array).indices {
                root = try ServerUIRendererFixture.changing(root, path: "/document/pages/\(index)/navigation", to: .object([
                    "type": .string("navigation-columns"), "placeholder": .string("Select an Item"), "standalone": .bool(false), "onDemand": .bool(true)]))
            }
            root = try ServerUIRendererFixture.changing(root, path: "/document/modals/0/presentation/adaptive", to: .bool(true))
            capabilities += ["sh.navigation-columns@1", "sh.adaptive-presentation@1"]
        }
        if !homed.isEmpty {
            let routes = homed.sorted { $0.key < $1.key }.map { page, tab in
                JSONValue.object(["id": .string("route-\(page)"), "path": .string(page), "pageId": .string(page), "tabId": .string(tab),
                                  "title": .string(page), "summary": .string("Opens \(page)"), "icon": .string("house.fill")])
            }
            root = try ServerUIRendererFixture.changing(root, path: "/document/extensions", to: .object([
                "type": .string("native-extensions@1"), "watch": .string("stub@1"), "routes": .array(routes), "cameras": .array([])]))
            capabilities.append("sh.native-extensions@1")
        }
        if hideBeta {
            let rule = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"type":"viewer","isAdmin":true}"#.utf8))
            root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/tabs/1/visibleWhen", to: rule)
            root = try ServerUIRendererFixture.changing(root, path: "/document/navigation/tabs/1/whenUnknown", to: .string("hide"))
            capabilities.append("sh.visible-when@1")
        }
        return try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(Set(capabilities).sorted().map(JSONValue.string)))
    }

    private func publication(adaptive: Bool = false, homed: [String: String] = [:], hideBeta: Bool = false) throws -> ServerUICompositionPublication {
        try publication(try fixture(adaptive: adaptive, homed: homed, hideBeta: hideBeta))
    }

    private func publication(_ json: JSONValue) throws -> ServerUICompositionPublication {
        do { return try ServerUIGlobalChrome.$understood.withValue(true) { try ServerUIRendererFixture.publication(json) } }
        catch let error as ServerUICompositionError where error.code == .capabilityManifestMismatch {
            // Replacing the corpus' Alerts button with the header drops the only badge, and with it the badges and operands capabilities.
            let kept = try XCTUnwrap(json["capabilities"]?.array).filter { $0.string != "sh.badges@1" && $0.string != "sh.operands@1" }
            let trimmed = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(kept))
            return try ServerUIGlobalChrome.$understood.withValue(true) { try ServerUIRendererFixture.publication(trimmed) }
        }
    }

    private func withSheetSubtitle(_ subtitle: JSONValue, in original: JSONValue? = nil) throws -> JSONValue {
        var json: JSONValue
        if let original { json = original } else { json = try fixture() }
        json = try ServerUIRendererFixture.changing(json, path: "/document/modals/0/presentation/subtitle", to: subtitle)
        var capabilities = Set(try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string))
        capabilities.insert("sh.sheet-subtitle@1")
        if subtitle["type"]?.string == "expr" || subtitle["fallback"] != nil { capabilities.insert("sh.rules@1") }
        if subtitle["whenUnavailable"] != nil { capabilities.insert("sh.text-keep@1") }
        return try ServerUIRendererFixture.changing(json, path: "/capabilities",
                                                   to: .array(capabilities.sorted().map(JSONValue.string)))
    }

    private func host(adaptive: Bool = false, homed: [String: String] = [:], hideBeta: Bool = false) throws -> (UKServerUIRenderer, UIWindow) {
        try mount(publication(adaptive: adaptive, homed: homed, hideBeta: hideBeta),
                  context: UKContext(store: EntityStore()), adaptive: adaptive)
    }

    private func mount(_ publication: ServerUICompositionPublication, context: UKContext,
                       adaptive: Bool = false) throws -> (UKServerUIRenderer, UIWindow) {
        let source = UKServerUIShellHeaderSource(state: {
            .init(profileName: "Example Person", attentionCount: 0, isOffline: false, reconnectingPresent: false, reconnectingLit: false)
        })
        let renderer = try UKServerUIRenderer(publication: publication, context: context,
            backdrop: ServerUIRendererFixture.backdrop(), shellHeader: source)
        let window = HostedPage.show(renderer, size: adaptive ? HostedPage.splitSize : nil)
        if adaptive { renderer.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: .regular), forChild: renderer.tabController) }
        HostedPage.wait(0.1)
        return (renderer, window)
    }

    private func push(_ id: String) -> ServerUICompositionDocument.Action {
        .push(.init(pageId: id, arguments: .init(), origin: .sender, duplicate: .reuseNearest))
    }

    private func hasHeader(_ page: UKServerUIPage) -> Bool {
        let items = ServerUIRendererFixture.barItems(page)
        return items.contains { $0.accessibilityIdentifier == "quickLinks.open" }
            && items.contains { $0.customView is UKProfileButtonView || $0.accessibilityIdentifier == "nav.profile" }
    }

    /// Whether the page draws Quick Links and Profile once its bar is built. A hosted window does not run the push transition that loads the
    /// pushed page's view (the journey does, on a device), so the view is loaded here.
    private func drawsHeader(_ page: UKServerUIPage) -> Bool {
        page.loadViewIfNeeded()
        return spin({ self.hasHeader(page) })
    }

    private func hasNoHeader(_ page: UKServerUIPage) -> Bool {
        !ServerUIRendererFixture.barItems(page).contains {
            $0.accessibilityIdentifier == "quickLinks.open" || $0.accessibilityIdentifier == "nav.profile" || $0.customView is UKProfileButtonView
        }
    }

    /// Spins the main run loop until `condition` holds: the pushes and dismissals here complete on it, as in the other renderer hosted tests.
    private func spin(_ condition: () -> Bool) -> Bool { HostedPage.until(8, condition) }

    private func openSheet(_ host: UKServerUIRenderer, from page: UKServerUIPage) throws -> UKServerUIPage {
        try host.perform(.present(modalId: Self.modal, arguments: .init(), ifPresented: .reject), from: page)
        let opened = spin({ host.modal?.topViewController is UKServerUIPage })
        XCTAssertTrue(opened)
        return try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
    }

    private func topOfStack(_ host: UKServerUIRenderer) -> UKServerUIPage? {
        host.stacks[Self.tab]?.topViewController as? UKServerUIPage
    }

    private func settledOnPage(_ host: UKServerUIRenderer, _ id: String) -> Bool {
        spin({
            host.modal == nil && host.navigation.snapshot.presentations.isEmpty && self.topOfStack(host)?.surfaceID == id
        })
    }

    // MARK: Depth 0

    func testWrappedNativePageCancelPopsBackToTheAuthoredSheet() throws {
        let (host, _) = try host()
        let opener = try ServerUIRendererFixture.root(host)
        let sheet = try openSheet(host, from: opener)
        let modal = try XCTUnwrap(host.modal)
        XCTAssertTrue(spin({ modal.transitionCoordinator == nil }))
        let detail = WrappedNativePage()
        modal.pushViewController(detail, animated: false)
        let wrapper = try XCTUnwrap(modal.topViewController as? UKPageHost)
        XCTAssertTrue(wrapper.child === detail)
        wrapper.loadViewIfNeeded()
        let cancel = try XCTUnwrap(wrapper.navigationItem.leftBarButtonItem)
        XCTAssertNotNil(cancel.action)
        XCTAssertTrue(cancel.target as? WrappedNativePage === detail)
        detail.close()
        XCTAssertTrue(spin({ modal.topViewController === sheet }))
        XCTAssertTrue(reported.isEmpty)
    }

    private final class WrappedNativePage: UIViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(close))
        }
        @objc func close() { navigationController?.popViewController(animated: false) }
    }

    func testRootAuthoredSubtitleReconcilesInPlaceAndNeverInheritsOnPush() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("System navigation subtitles require iOS 26") }
        let read = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"type":"read","from":{"type":"source","sourceId":"source-entity","path":["state"]},
             "as":"string","missing":"unavailable","fallback":"Unavailable","whenUnavailable":"keep"}
            """.utf8))
        let withoutSubtitle = try fixture()
        let original = try withSheetSubtitle(read, in: withoutSubtitle)
        let store = EntityStore()
        var context = UKContext(store: store)
        context.valuesPending = true
        let (host, _) = try mount(publication(original), context: context)
        let opener = try ServerUIRendererFixture.root(host)
        let sheet = try openSheet(host, from: opener)
        let modal = try XCTUnwrap(host.modal)
        XCTAssertTrue(spin({ modal.viewIfLoaded?.window != nil && modal.transitionCoordinator == nil }))
        XCTAssertEqual(sheet.navigationItem.title, sheet.definition.title)
        XCTAssertNil(sheet.navigationItem.titleView)
        let bodyTitleCopies = HostedPage.descendants(of: sheet.view).compactMap { ($0 as? UILabel)?.text }
            .filter { $0 == sheet.definition.title }
        XCTAssertTrue(bodyTitleCopies.isEmpty, "The body does not repeat the navigation title")
        XCTAssertNil(sheet.navigationItem.subtitle)

        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "on")])
        XCTAssertTrue(spin({ sheet.navigationItem.subtitle == "on" }))
        store.apply([EntityState(entityId: "switch.demo_lamp", state: "unavailable")])
        HostedPage.wait(0.1)
        XCTAssertEqual(sheet.navigationItem.subtitle, "on", "A keep slot retains its own last answer while unavailable")
        store.reset()
        HostedPage.wait(0.1)
        XCTAssertEqual(sheet.navigationItem.subtitle, "on", "The same binding holds its answer through loading")
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "on")])

        let replacedRead = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"type":"read","from":{"type":"source","sourceId":"source-power","path":["stateText"]},
             "as":"string","missing":"unavailable","fallback":"Unavailable"}
            """.utf8))
        try host.perform(push("level-one"), from: sheet)
        XCTAssertTrue(spin({ modal.viewControllers.count == 2 && modal.transitionCoordinator == nil }))
        let level = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
        XCTAssertNil(level.navigationItem.subtitle)
        store.apply([EntityState(entityId: "switch.demo_lamp", state: "off")])
        HostedPage.wait(0.1)
        XCTAssertEqual(sheet.navigationItem.subtitle, "on", "The offscreen root does no subtitle work")
        XCTAssertNil(level.navigationItem.subtitle)
        try host.perform(.back, from: level)
        XCTAssertTrue(spin({ modal.topViewController === sheet && modal.transitionCoordinator == nil }))
        XCTAssertEqual(sheet.navigationItem.subtitle, "off")

        let replacement = try publication(withSheetSubtitle(replacedRead, in: withoutSubtitle))
        XCTAssertThrowsError(try host.validateUpdate(replacement)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked,
                           "The mounted sheet still protects the publication")
        }
        // Exercise the page's reconciliation without bypassing the renderer's publication guard.
        let definition = try XCTUnwrap(replacement.document.modals.first)
        store.reset()
        sheet.update(definition.surface, inheritedGroups: [], close: definition.presentation.close,
                     authoredSheetSubtitle: definition.presentation.subtitle)
        XCTAssertNil(sheet.navigationItem.subtitle, "A new binding cannot inherit the previous binding's loading text")
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "on")])
        XCTAssertTrue(spin({ sheet.navigationItem.subtitle == "On" }))
        sheet.update(definition.surface, inheritedGroups: [], close: definition.presentation.close, authoredSheetSubtitle: nil)
        XCTAssertNil(sheet.navigationItem.subtitle)

        try host.perform(.dismiss(scope: .currentModal), from: sheet)
        XCTAssertTrue(settledOnPage(host, opener.surfaceID))
        try host.apply(publication: replacement, backdrop: ServerUIRendererFixture.backdrop())
        let reopened = try openSheet(host, from: opener)
        XCTAssertFalse(reopened === sheet)
        XCTAssertTrue(spin({ reopened.navigationItem.subtitle == "On" }))
    }

    func testNavigationSubtitlePrecedenceIncludesExplicitClears() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("System navigation subtitles require iOS 26") }
        let json = try withSheetSubtitle(.object([
            "type": .string("literal"), "value": .string("Authored"),
        ]))
        let (host, _) = try mount(publication(json), context: UKContext(store: EntityStore()))
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        XCTAssertEqual(sheet.navigationItem.subtitle, "Authored")

        sheet.setNavigationSubtitleOverride("Coverage", for: .recordCoverage)
        XCTAssertEqual(sheet.navigationItem.subtitle, "Coverage")
        sheet.setNavigationSubtitleOverride("Progress", for: .form)
        XCTAssertEqual(sheet.navigationItem.subtitle, "Progress")
        sheet.setNavigationSubtitleOverride(nil, for: .form)
        XCTAssertNil(sheet.navigationItem.subtitle, "An explicit form clear wins over record and authored text")
        sheet.removeNavigationSubtitleOverride(for: .form)
        XCTAssertEqual(sheet.navigationItem.subtitle, "Coverage")
        sheet.setNavigationSubtitleOverride(nil, for: .recordCoverage)
        XCTAssertNil(sheet.navigationItem.subtitle, "An explicit record clear wins over the root")
        sheet.removeNavigationSubtitleOverride(for: .recordCoverage)
        XCTAssertEqual(sheet.navigationItem.subtitle, "Authored")
    }

    func testAPageLinkAtTheSheetRootClosesTheSheetAndLandsWithTheGlobalChrome() throws {
        let (host, _) = try host()
        let root = try ServerUIRendererFixture.root(host)
        XCTAssertTrue(hasHeader(root), "The page under the sheet carries Quick Links and Profile")
        let sheet = try openSheet(host, from: root)
        XCTAssertTrue(hasNoHeader(sheet), "The sheet draws no Quick Links or Profile")
        // The tile keeps its spoken hint: a page link adds no wording of its own (a later Designer verdict owns it).
        let tile = try XCTUnwrap(sheet.nodes["node-palette-local"]?.view as? UKGlassTileView)
        XCTAssertNil(tile.accessibilityHint)
        host.activate(push(Self.echo), from: sheet)
        let landed = settledOnPage(host, Self.echo)
        XCTAssertTrue(landed)
        let page = try XCTUnwrap(topOfStack(host))
        XCTAssertEqual(page.depth, 1)
        XCTAssertNil(page.presentationID)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit", Self.echo])
        let drawn = drawsHeader(page)
        XCTAssertTrue(drawn, "The landed page carries Quick Links and Profile")
    }

    // MARK: Depth 2

    func testAPageLinkTwoLevelsDeepClosesEveryLevelInOneDismissal() throws {
        let (host, _) = try host()
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        host.activate(push("level-one"), from: sheet)
        let modal = try XCTUnwrap(host.modal)
        let first = spin({ modal.viewControllers.count == 2 })
        XCTAssertTrue(first, "A push to a level stays in the sheet")
        let one = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
        XCTAssertEqual(one.surfaceID, "level-one")
        host.activate(push("level-two"), from: one)
        let second = spin({ modal.viewControllers.count == 3 })
        XCTAssertTrue(second)
        let two = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
        XCTAssertTrue(hasNoHeader(one) && hasNoHeader(two), "A level draws no Quick Links or Profile")
        XCTAssertNotNil(host.modal)
        host.activate(push(Self.echo), from: two)
        let landed = settledOnPage(host, Self.echo)
        XCTAssertTrue(landed)
        XCTAssertNil(host.modal, "Every level closed together")
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit", Self.echo], "The levels are not on the section stack")
        let landedPage = try XCTUnwrap(topOfStack(host))
        let drawn = drawsHeader(landedPage)
        XCTAssertTrue(drawn, "The landed page carries Quick Links and Profile")
    }

    // MARK: Already on the stack, and the page under the sheet

    func testAPageAlreadyOnTheStackIsPoppedToAndThePageUnderTheSheetJustCloses() throws {
        let (host, _) = try host()
        let root = try ServerUIRendererFixture.root(host)
        try host.perform(push(Self.echo), from: root)
        let pushed = spin({ self.topOfStack(host)?.surfaceID == Self.echo })
        XCTAssertTrue(pushed)
        let echo = try XCTUnwrap(topOfStack(host))
        let attached = spin({ echo.view.window != nil })
        XCTAssertTrue(attached)
        // The page under the sheet: closes only; the stack does not grow.
        var sheet = try openSheet(host, from: echo)
        host.activate(push(Self.echo), from: sheet)
        let stayed = settledOnPage(host, Self.echo)
        XCTAssertTrue(stayed)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit", Self.echo])
        XCTAssertTrue(topOfStack(host) === echo, "The page under the sheet is the same page")
        // A page already below it: popped to, not pushed again.
        sheet = try openSheet(host, from: echo)
        host.activate(push("page-orbit"), from: sheet)
        let popped = settledOnPage(host, "page-orbit")
        XCTAssertTrue(popped)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit"])
        let landedPage = try XCTUnwrap(topOfStack(host))
        let drawn = drawsHeader(landedPage)
        XCTAssertTrue(drawn, "The landed page carries Quick Links and Profile")
    }

    // MARK: Adaptive column

    func testAnAdaptiveColumnIsRemovedAndThePageOpensByTheColumnsRule() throws {
        let (host, _) = try host(adaptive: true)
        host.columnGeometryChanged()
        let root = try ServerUIRendererFixture.root(host)
        try host.perform(.present(modalId: Self.modal, arguments: .init(), ifPresented: .reject), from: root)
        let opened = spin({ (root.columns?.entries.last?.controller as? UKServerUIPage)?.presentationID != nil })
        XCTAssertTrue(opened, "The adaptive sheet opens as a column")
        let column = try XCTUnwrap(root.columns?.entries.last?.controller as? UKServerUIPage)
        XCTAssertNil(host.modal)
        XCTAssertTrue(hasNoHeader(column))
        host.activate(push(Self.echo), from: column)
        let landed = spin({
            host.navigation.snapshot.presentations.isEmpty && (root.columns?.entries.last?.controller as? UKServerUIPage)?.surfaceID == Self.echo
        })
        XCTAssertTrue(landed)
        let page = try XCTUnwrap(root.columns?.entries.last?.controller as? UKServerUIPage)
        XCTAssertNil(page.presentationID, "The page is on the section stack, not in a presentation")
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit", Self.echo])
        XCTAssertTrue(hasHeader(root), "The page that carries the bar keeps Quick Links and Profile")
    }

    // MARK: Unsaved changes

    /// A host with an editable form and the palette tile; `homed` homes `page-echo` on `tab-beta`.
    ///
    /// The form sits in the sheet, or with `formOnPage` on the first tab's root page (the tab a link leaves), leaving the sheet the tile alone.
    private func formFixture(homed: Bool, homedOn: String, formOnPage: Bool, hasPresentation: Bool, sheetActions: Bool = false) throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fragment = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIRecordsFixture.json")))
        let components = try XCTUnwrap(fragment["components"]?.array).filter { $0["type"]?.string != "recipe-part" }
        var json = try ServerUIRendererFixture.json()
        let tile = try XCTUnwrap(json["document"]?["modals"]?.array?.first?["components"]?.array?.first { $0["id"]?.string == "node-palette-local" })
        var form = try XCTUnwrap(components.first { $0["type"]?.string == "form" })
        if hasPresentation {
            let presentation = formOnPage ? ["subtitle": JSONValue.string("Details")] : [
                "initialFocus": .string("name"), "sectionHeader": .string("Item"), "sectionFooter": .string("Added to the list."),
                "subtitle": .string("Details"), "submitOnReturn": .bool(true),
            ]
            form = try ServerUIRendererFixture.changing(form, path: "/props/presentation", to: .object(presentation))
            if !formOnPage {
                form = try ServerUIRendererFixture.changing(form, path: "/success", to: .object(["type": .string("dismiss"), "scope": .string("current-modal")]))
            }
        }
        let pageComponents = components.flatMap { $0["type"]?.string == "form" ? (formOnPage ? [form] : []) : [$0] }
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(pageComponents))
        json = try ServerUIRendererFixture.changing(json, path: "/document/navigation/chrome/groups/1/items/0/priority", to: .string("normal"))
        var modalComponents = formOnPage ? [tile] : [form, tile]
        if sheetActions {
            let actions = try XCTUnwrap(components.first { $0["id"]?.string == "record-actions" })
            modalComponents.append(try ServerUIRendererFixture.changing(actions, path: "/id", to: .string("sheet-actions")))
        }
        json = try ServerUIRendererFixture.changing(json, path: "/document/modals/0/components", to: .array(modalComponents))
        json = try ServerUIRendererFixture.changing(json, path: "/document/levels", to: .array([]))
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(
            (ServerUICompositionPublication.firstSliceCapabilities.filter { $0 != "sh.grid@1" }
                + ["sh.collection@1", "sh.form@1", "sh.pinned-actions@1", ServerUIGlobalChrome.sheetLevels]
                + (hasPresentation ? ["sh.form-presentation@1"] : [])).sorted().map(JSONValue.string)))
        if homed {
            json = try ServerUIRendererFixture.changing(json, path: "/document/extensions", to: .object([
                "type": .string("native-extensions@1"), "watch": .string("stub@1"), "cameras": .array([]),
                "routes": .array([.object(["id": .string("route-echo"), "path": .string("echo"), "pageId": .string(Self.echo), "tabId": .string(homedOn),
                                           "title": .string("Echo"), "summary": .string("Opens echo"), "icon": .string("house.fill")])])]))
            let kept = try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string) + ["sh.native-extensions@1"]
            json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(Set(kept).sorted().map(JSONValue.string)))
        }
        return json
    }

    private func formHost(homed: Bool = false, homedOn: String = "tab-beta", formOnPage: Bool = false,
                          hasPresentation: Bool = false, sheetActions: Bool = false,
                          open: @escaping @MainActor (ServerUIValueForm) async throws -> any ServerUIFormSession = { $0 },
                          save: @escaping @MainActor ([String: ServerUIValueForm.Value]) async throws -> Void = { _ in }) throws -> (UKServerUIRenderer, ServerUIValueForm) {
        let document = try formFixture(homed: homed, homedOn: homedOn, formOnPage: formOnPage,
                                       hasPresentation: hasPresentation, sheetActions: sheetActions)
        let draft = try ServerUIValueForm(identity: .init(ownerId: "demo", recordId: "item"),
            fields: [.text("name", "Name", hasPresentation ? "" : "Original", required: true), .toggle("enabled", "Enabled", false)], submit: save)
        let records = UKServerUIRecords(collections: ["demo-items": ServerUIShellRendererTests.ShellRecordSource()], forms: [
            "demo-edit": .init(fields: ["name": .text, "enabled": .toggle], selectionOnly: false, open: { try await open(draft) }),
        ])
        let publication = try ServerUIGlobalChrome.$understood.withValue(true) { try ServerUIRendererFixture.publication(document) }
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
            backdrop: ServerUIRendererFixture.backdrop(), records: records)
        host.onError = { [weak self] in self?.reported.append($0) }
        let window = HostedPage.show(host)
        window.layer.speed = animationSpeed
        HostedPage.wait(0.1)
        return (host, draft)
    }

    func testOnlyThePresentingFloatingBarStopsFollowingTheSheetKeyboard() throws {
        let (host, _) = try formHost(hasPresentation: true, sheetActions: true)
        let root = try ServerUIRendererFixture.root(host)
        let bar = try XCTUnwrap(root.nodes["record-actions"]?.view)
        func followsKeyboard(_ bar: UIView, in page: UKServerUIPage) -> Bool {
            page.view.constraints.contains {
                $0.isActive && $0.firstItem === bar && $0.secondItem === page.view.keyboardLayoutGuide
            }
        }
        XCTAssertTrue(followsKeyboard(bar, in: root))
        let sheet = try openSheet(host, from: root)
        let sheetBar = try XCTUnwrap(sheet.nodes["sheet-actions"]?.view)
        let form = try XCTUnwrap(sheet.formView)
        XCTAssertTrue(spin({
            HostedPage.descendants(of: form).contains { ($0 as? UITextField)?.isFirstResponder == true }
        }))
        XCTAssertFalse(followsKeyboard(bar, in: root), "The presenting bar stays at its resting edge")
        XCTAssertTrue(followsKeyboard(sheetBar, in: sheet), "The sheet keeps its own keyboard avoidance")
        XCTAssertTrue(bar.superview === root.view)

        host.activate(.dismiss(scope: .currentModal), from: sheet)
        XCTAssertTrue(spin({ host.modal == nil && followsKeyboard(bar, in: root) }))
        XCTAssertTrue(bar === root.nodes["record-actions"]?.view, "Dismissal restores the same bar in place")
    }

    func testAuthoredFormFocusesOnceAndReturnUsesTheGuardedSave() throws {
        var saved: [String] = []
        let (host, draft) = try formHost(hasPresentation: true, save: { saved.append(try $0.formString("name")) })
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        let form = try XCTUnwrap(sheet.formView)
        func textField() -> UITextField? {
            HostedPage.descendants(of: form).compactMap { $0 as? UITextField }.first
        }
        XCTAssertTrue(spin({ textField()?.isFirstResponder == true }))
        let field = try XCTUnwrap(textField())
        XCTAssertEqual(field.accessibilityLabel, "Name")
        XCTAssertEqual(field.returnKeyType, .done)
        if #available(iOS 26, *) { XCTAssertEqual(sheet.navigationItem.subtitle, "Details") }
        let formController = try XCTUnwrap(sheet.children.compactMap { $0 as? UKFormViewController }.first)
        XCTAssertEqual(formController.view.backgroundColor, .clear, "The form must not put a second ground over the sheet")
        let labels = HostedPage.descendants(of: form).compactMap { ($0 as? UILabel)?.text }
        XCTAssertTrue(labels.contains { $0.localizedCaseInsensitiveCompare("Item") == .orderedSame })
        XCTAssertTrue(labels.contains("Added to the list."))
        XCTAssertEqual(field.delegate?.textFieldShouldReturn?(field), false)
        XCTAssertTrue(field.isFirstResponder, "Blank Return leaves the field focused")
        XCTAssertTrue(saved.isEmpty)

        XCTAssertTrue(field.resignFirstResponder())
        try draft.set(.string("Example"), group: "item", field: "name")
        XCTAssertTrue(spin({ field.text == "Example" }))
        XCTAssertFalse(field.isFirstResponder, "A draft refresh does not refocus")
        XCTAssertTrue(textField() === field)
        XCTAssertEqual(field.delegate?.textFieldShouldReturn?(field), false)
        XCTAssertEqual(field.delegate?.textFieldShouldReturn?(field), false)
        XCTAssertTrue(spin({ host.modal == nil && host.navigation.snapshot.presentations.isEmpty }))
        XCTAssertEqual(saved, ["Example"])
    }

    @MainActor @Observable
    fileprivate final class BusyForm: ServerUIFormSession {
        let draft: ServerUIValueForm
        var isBusy = true
        var confirmsDiscard = true
        var identity: ServerUIDraft.Identity { draft.identity }
        var groups: [ServerUIFormGroup] { draft.groups }
        var hasChanges: Bool { draft.hasChanges }
        var canSave: Bool { !isBusy && draft.canSave }
        var error: String? { draft.error }

        init(_ draft: ServerUIValueForm) { self.draft = draft }
        func set(_ value: ServerUIValueForm.Value, group: String, field: String) throws { try draft.set(value, group: group, field: field) }
        func save() async throws { try await draft.save() }
        func reset() throws { try draft.reset() }
        func discard() throws { try draft.discard() }
    }

    private func showBusyForm() throws -> (host: UKServerUIRenderer, sheet: UKServerUIPage, field: UITextField, provider: BusyForm) {
        let (host, _) = try formHost(hasPresentation: true, open: { BusyForm($0) })
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        let form = try XCTUnwrap(sheet.formView)
        func textField() -> UITextField? {
            HostedPage.descendants(of: form).compactMap { $0 as? UITextField }.first
        }
        XCTAssertTrue(spin({ sheet.formAppearanceIsSettled && textField()?.window != nil && textField()?.isEnabled == false }))
        let provider = try XCTUnwrap(form.session as? BusyForm)
        let field = try XCTUnwrap(textField())
        XCTAssertFalse(field.isFirstResponder)
        HostedPage.wait(0.1)
        return (host, sheet, field, provider)
    }

    func testAuthoredFormWaitsForItsInitiallyBusyField() throws {
        let shown = try showBusyForm()
        shown.provider.isBusy = false
        XCTAssertTrue(spin({ shown.field.isEnabled && shown.field.isFirstResponder }), "The provider becoming ready must not miss initial focus")
    }

    func testReadyAuthoredFieldDoesNotTakeFocusFromAnotherField() throws {
        let shown = try showBusyForm()
        let otherField = UITextField(frame: CGRect(x: 20, y: 240, width: 200, height: 44))
        shown.sheet.view.addSubview(otherField)
        defer { otherField.removeFromSuperview() }
        XCTAssertTrue(otherField.becomeFirstResponder())

        shown.provider.isBusy = false
        XCTAssertTrue(spin({ shown.field.isEnabled }))
        HostedPage.wait(0.1)
        XCTAssertTrue(otherField.isFirstResponder)
        XCTAssertFalse(shown.field.isFirstResponder)
    }

    func testPublicationClearsAnAuthoredSubtitleWhenTheUnavailableFormIsRemoved() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("System navigation subtitles require iOS 26") }
        let (host, _) = try formHost(formOnPage: true, hasPresentation: true, open: { _ in throw ServerUIRecordFailure.invalidField })
        let page = try ServerUIRendererFixture.root(host)
        XCTAssertTrue(spin({ page.formView?.opening == false && !reported.isEmpty }))
        XCTAssertNil(page.formView?.session)
        XCTAssertEqual(page.navigationItem.subtitle, "Details")
        var json = try formFixture(homed: false, homedOn: "tab-beta", formOnPage: true, hasPresentation: true)
        let components = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components.filter { $0["type"]?.string != "form" }))
        let capabilities = try XCTUnwrap(json["capabilities"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(capabilities.filter {
            $0.string != "sh.form@1" && $0.string != "sh.form-presentation@1"
        }))
        let replacement = try ServerUIGlobalChrome.$understood.withValue(true) { try ServerUIRendererFixture.publication(json) }
        try host.apply(publication: replacement, backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(try ServerUIRendererFixture.root(host) === page)
        XCTAssertNil(page.formView)
        XCTAssertNil(page.navigationItem.subtitle)
    }

    /// What blocks an intent right now, for an assertion message: the presented controllers, the pending alert, the forms the link leaves, the
    /// selected tab and its stack, and the error the discard replay swallowed.
    private func guardState(_ host: UKServerUIRenderer, page: UKServerUIPage, link: ServerUICompositionDocument.Action) -> String {
        func name(_ controller: UIViewController?) -> String { controller.map { String(describing: type(of: $0)) + ($0.isBeingPresented ? "(presenting)" : $0.isBeingDismissed ? "(dismissing)" : "") } ?? "none" }
        let forms = host.exitForms(link, from: page).map { "needsDiscard=\($0.needsDiscard) blocksExit=\($0.blocksExit)" }
        return "page.presented=\(name(page.presentedViewController)) modal.presented=\(name(host.modal?.presentedViewController)) "
            + "activeAlert=\(name(host.activeAlert)) exitForms=\(forms) selection=\(host.navigation.snapshot.selection) "
            + "stacks=\(host.navigation.snapshot.stacks) presentations=\(host.navigation.snapshot.presentations.count) modal=\(host.modal != nil) "
            + "replayError=\(String(describing: host.lastDiscardReplayError)) reported=\(reported.map(\.description))"
    }

    /// Answers a "Discard changes?" alert with Discard and waits for the replayed `link` to land; the one place every discard-replay test
    /// asserts, so a failure prints the guard state and the replay's error (``guardState(_:page:link:)``).
    /// - Parameters:
    ///   - settled: Wait for the alert to finish presenting before answering it (a person cannot tap an alert that is not up yet).
    ///   - landed: What the replay must have done.
    @discardableResult
    private func discardAndExpect(_ host: UKServerUIRenderer, alert: UIAlertController, from page: UKServerUIPage, link: ServerUICompositionDocument.Action,
                                  settled: Bool = true, _ message: String, file: StaticString = #filePath, line: UInt = #line,
                                  until landed: () -> Bool) throws -> Bool {
        if settled { XCTAssertTrue(spin({ !HostedPage.isTransitioning(page) }), "The alert finished presenting", file: file, line: line) }
        let discard = try XCTUnwrap(alert.actions.first { $0.style == .destructive }?.title)
        FeatureHost.answer(alert, discard, dismissing: false)
        let done = spin(landed)
        XCTAssertTrue(done, message + " | " + guardState(host, page: page, link: link), file: file, line: line)
        return done
    }

    func testAFormWithUnsavedChangesAsksBeforeTheSheetCloses() throws {
        let (host, draft) = try formHost()
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        let session = spin({ sheet.formView?.session === draft })
        XCTAssertTrue(session)
        try draft.set(.string("Edited"), group: "item", field: "name")
        let link = push(Self.echo)
        host.activate(link, from: sheet)
        let asked = spin({ sheet.presentedViewController is UIAlertController })
        XCTAssertTrue(asked, "Unsaved changes ask before the sheet closes")
        XCTAssertNotNil(host.modal)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit"])
        // Keeping the edit leaves everything as it was. The alert is answered once it has finished presenting and the answer waits for it
        // to be gone: a dismissal asked of a presentation still in flight lands late on a loaded machine.
        let alert = try XCTUnwrap(sheet.presentedViewController as? UIAlertController)
        XCTAssertTrue(spin({ !HostedPage.isTransitioning(sheet) }), "The first alert finished presenting")
        let keep = try XCTUnwrap(alert.actions.first { $0.style == .cancel }?.title)
        FeatureHost.answer(alert, keep)
        XCTAssertTrue(spin({ sheet.presentedViewController == nil && !HostedPage.isTransitioning(sheet) }), "Keep Editing closed the first alert")
        HostedPage.wait(0.3)
        XCTAssertNotNil(host.modal)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit"])
        // Discarding it lets the same link go through.
        host.activate(link, from: sheet)
        let again = spin({ sheet.presentedViewController is UIAlertController })
        XCTAssertTrue(again, "The same link asks again")
        try discardAndExpect(host, alert: try XCTUnwrap(sheet.presentedViewController as? UIAlertController), from: sheet, link: link, "The link lands on the page") {
            self.settledOnPage(host, Self.echo)
        }
    }

    // MARK: Links from outside the app

    private static let link = RouteRequest(path: "echo")

    /// A dirty form in the sheet, with the link's home tab elsewhere.
    private func dirtySheet(asks: Bool = true, save: @escaping @MainActor ([String: ServerUIValueForm.Value]) async throws -> Void = { _ in })
        throws -> (UKServerUIRenderer, UKServerUIPage, ServerUIValueForm) {
        let (host, draft) = try formHost(homed: true, open: { draft in
            let form = BusyForm(draft)
            form.isBusy = false
            form.confirmsDiscard = asks
            return form
        }, save: save)
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        XCTAssertTrue(spin({ sheet.formView?.session != nil && !HostedPage.isTransitioning(sheet) }))
        try draft.set(.string("Edited"), group: "item", field: "name")
        return (host, sheet, draft)
    }

    /// Asks as the window does: again until nothing is in the way.
    private func follow(_ host: UKServerUIRenderer, _ finished: @escaping (UKServerUIRenderer.SystemRouteOutcome) -> Void,
                        file: StaticString = #filePath, line: UInt = #line) {
        var taken = false
        XCTAssertTrue(spin({
            if !taken { taken = (try? host.openSystemRoute(Self.link, finished: finished)) == true }
            return taken
        }), "The link was never taken", file: file, line: line)
    }

    private func assertLanded(_ host: UKServerUIRenderer, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(host.modal, file: file, line: line)
        XCTAssertTrue(host.navigation.snapshot.presentations.isEmpty, file: file, line: line)
        XCTAssertEqual(host.navigation.snapshot.selection, Self.beta, file: file, line: line)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice", Self.echo], file: file, line: line)
    }

    func testALinkClosesASheetWithoutChangesAndOpensItsPage() throws {
        let (host, _) = try formHost(homed: true)
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        XCTAssertTrue(spin({ sheet.formView?.session != nil && !HostedPage.isTransitioning(sheet) }))
        var outcomes: [UKServerUIRenderer.SystemRouteOutcome] = []
        follow(host) { outcomes.append($0) }
        XCTAssertTrue(spin({ !outcomes.isEmpty }))
        XCTAssertEqual(outcomes, [.opened])
        assertLanded(host)
        XCTAssertTrue(reported.isEmpty)
    }

    func testALinkAsksAboutUnsavedChangesAndKeepEditingDropsIt() throws {
        let (host, sheet, draft) = try dirtySheet()
        var outcomes: [UKServerUIRenderer.SystemRouteOutcome] = []
        for keep in [true, false] {
            follow(host) { outcomes.append($0) }
            XCTAssertTrue(spin({ sheet.presentedViewController is UIAlertController && !HostedPage.isTransitioning(sheet) }))
            let alert = try XCTUnwrap(sheet.presentedViewController as? UIAlertController)
            XCTAssertEqual(alert.title, DiscardChangesCopy.title)
            XCTAssertThrowsError(try host.openSystemRoute(Self.link), "Another link waits for the answer")
            FeatureHost.answer(alert, try XCTUnwrap(alert.actions.first { ($0.style == .cancel) == keep }?.title))
            XCTAssertTrue(spin({ outcomes.count == (keep ? 1 : 2) }))
            if keep {
                XCTAssertNotNil(host.modal)
                XCTAssertTrue(draft.hasChanges)
                XCTAssertTrue(spin({ sheet.presentedViewController == nil && !HostedPage.isTransitioning(sheet) }))
            }
        }
        XCTAssertEqual(outcomes, [.stayed, .opened])
        XCTAssertFalse(draft.hasChanges)
        assertLanded(host)
    }

    /// The form's own exit setting decides; nothing about links is authored.
    func testALinkDoesNotAskWhenTheFormIsSetToDiscard() throws {
        let (host, _, _) = try dirtySheet(asks: false)
        var outcomes: [UKServerUIRenderer.SystemRouteOutcome] = []
        follow(host) { outcomes.append($0) }
        XCTAssertNil(host.activeAlert)
        XCTAssertTrue(spin({ !outcomes.isEmpty }))
        XCTAssertEqual(outcomes, [.opened])
        assertLanded(host)
    }

    func testALinkWaitsForASaveThenOpensOrStaysWithTheError() throws {
        for fails in [false, true] {
            var finish: CheckedContinuation<Void, any Error>?
            let (host, sheet, _) = try dirtySheet(save: { _ in try await withCheckedThrowingContinuation { finish = $0 } })
            let form = try XCTUnwrap(sheet.formView)
            form.save()
            XCTAssertTrue(spin({ finish != nil }))
            XCTAssertTrue(form.isSaving)
            var outcomes: [UKServerUIRenderer.SystemRouteOutcome] = []
            XCTAssertTrue(spin({
                do { try host.openSystemRoute(Self.link) { outcomes.append($0) } }
                catch { return (error as? UKServerUIRendererError)?.pointer == "/document/form" }
                return false
            }), "The link waits for the save")
            XCTAssertTrue(outcomes.isEmpty)
            XCTAssertNotNil(host.modal)
            if fails { finish?.resume(throwing: ServerUIRecordFailure.invalidValue) } else { finish?.resume() }
            XCTAssertTrue(spin({ !form.isSaving }))
            follow(host) { outcomes.append($0) }
            XCTAssertTrue(spin({ !outcomes.isEmpty }))
            XCTAssertEqual(outcomes, [fails ? .stayed : .opened])
            if fails {
                XCTAssertNotNil(host.modal, "The form stays to show why the save failed")
                XCTAssertNil(host.activeAlert)
            } else { assertLanded(host) }
        }
    }

    // MARK: Room navigation

    /// A room chosen in a level of the sheet leaves the sheet like any page link: room navigation reaches `perform` without `activate`.
    func testARoomChosenInALevelClosesTheSheetAndLandsOnTheSectionStack() throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let corpus = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent(
            "Tests/HassCoreTests/GlobalChromeCorpus/accept/global-chrome-levels-two-levels.json")))
        var level = try XCTUnwrap(corpus["document"]?["levels"]?.array?.first)
        level = try ServerUIRendererFixture.changing(level, path: "/components", to: .array([.object([
            "id": .string("room-grid-level"), "title": .string("Level rooms"), "type": .string("room-navigation-grid"),
            "layout": .object(["span": .number(1)]),
            "binding": .object(["sourceId": .string("source-room-navigation"), "projection": .string("room-navigation@1")]),
            "props": .object([:]),
        ])]))
        var json = try ServerUIRendererFixture.roomsJSON()
        json = try ServerUIRendererFixture.changing(json, path: "/document/levels", to: .array([level]))
        let capabilities = try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string) + [ServerUIGlobalChrome.sheetLevels]
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(Set(capabilities).sorted().map(JSONValue.string)))
        let (host, window, _) = try ServerUIRendererFixture.roomHost(json: json)
        defer { window.isHidden = true }
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        host.activate(push("level-one"), from: sheet)
        let inLevel = spin({ host.modal?.viewControllers.count == 2 })
        XCTAssertTrue(inLevel, "A push to a level stays in the sheet")
        let one = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        let settled = spin({ host.modal?.transitionCoordinator == nil })
        XCTAssertTrue(settled)
        let grid = try XCTUnwrap(one.nodes["room-grid-level"]?.view as? UKServerUIRoomNavigationGrid)
        let room = try XCTUnwrap(grid.items.map(\.view).compactMap { $0 as? UKGlassTileView }
            .first { $0.accessibilityIdentifier == "room-grid-level.room-b" })
        XCTAssertTrue(room.accessibilityActivate())
        let landed = spin({ host.modal == nil && host.navigation.snapshot.presentations.isEmpty })
        XCTAssertTrue(landed, "The sheet closed")
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit", "page-lattice"], "The room page is on the section stack")
    }

    // MARK: Home tab

    private static let beta = ServerUINavigationState.Root.tab("tab-beta")
    private static let homeEcho = ["page-echo": "tab-beta"]

    /// The selected tab as the bar shows it: the controller's selection, the item VoiceOver reads, and the stack on top.
    private func assertHomeSelected(_ host: UKServerUIRenderer, _ page: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(host.navigation.snapshot.selection, Self.beta, file: file, line: line)
        XCTAssertTrue(host.tabController.selectedViewController === host.stacks[Self.beta], "The tab bar selects Home", file: file, line: line)
        XCTAssertEqual(host.tabController.selectedViewController?.tabBarItem.title, "Shelf", "The selected item reads as Home", file: file, line: line)
        XCTAssertEqual((host.stacks[Self.beta]?.topViewController as? UKServerUIPage)?.surfaceID, page, file: file, line: line)
    }

    func testAHomedPageLinkedFromASheetLandsOnItsHomeTabAndLeavesTheOtherTabAlone() throws {
        let (host, _) = try host(homed: Self.homeEcho)
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        host.activate(push(Self.echo), from: sheet)
        let landed = spin({ host.modal == nil && host.navigation.snapshot.presentations.isEmpty && host.navigation.snapshot.selection == Self.beta })
        XCTAssertTrue(landed, "The sheet closed and the home tab is showing")
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice", Self.echo], "On top of the home tab's stack")
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit"], "The tab it came from keeps its stack")
        assertHomeSelected(host, Self.echo)
    }

    func testAHomedPagePushedFromAPageLandsOnItsHomeTabAndALaterLinkReusesIt() throws {
        let (host, _) = try host(homed: Self.homeEcho)
        let root = try ServerUIRendererFixture.root(host)
        try host.perform(push(Self.echo), from: root)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice", Self.echo])
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit"])
        assertHomeSelected(host, Self.echo)
        // Back to the first tab, then the same link again: the page is reused, not pushed twice.
        try host.perform(.selectTab(tabId: "tab-alpha"), from: try XCTUnwrap(host.stacks[Self.beta]?.topViewController as? UKServerUIPage))
        XCTAssertEqual(host.navigation.snapshot.selection, Self.tab)
        try host.perform(push(Self.echo), from: root)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice", Self.echo])
        assertHomeSelected(host, Self.echo)
    }

    func testAnUnhomedPageAndAPageOnTheTabShowingOpenWhereTheLinkIs() throws {
        let (plain, _) = try host()
        let sheet = try openSheet(plain, from: ServerUIRendererFixture.root(plain))
        plain.activate(push(Self.echo), from: sheet)
        XCTAssertTrue(settledOnPage(plain, Self.echo))
        XCTAssertEqual(plain.navigation.snapshot.selection, Self.tab)
        XCTAssertEqual(plain.navigation.snapshot.stacks[Self.tab], ["page-orbit", Self.echo])
        XCTAssertEqual(plain.navigation.snapshot.stacks[Self.beta], ["page-lattice"])
        HostedPage.hideTracked()
        let (here, _) = try host(homed: [Self.echo: "tab-alpha"])
        try here.perform(push(Self.echo), from: ServerUIRendererFixture.root(here))
        XCTAssertEqual(here.navigation.snapshot.selection, Self.tab, "A page homed on the tab showing is a plain push")
        XCTAssertEqual(here.navigation.snapshot.stacks[Self.tab], ["page-orbit", Self.echo])
    }

    func testCancellingTheExitPromptKeepsTheSheetAndTheTabWhenThePageIsHomedElsewhere() throws {
        let (host, draft) = try formHost(homed: true)
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        let session = spin({ sheet.formView?.session === draft })
        XCTAssertTrue(session)
        try draft.set(.string("Edited"), group: "item", field: "name")
        host.activate(push(Self.echo), from: sheet)
        let asked = spin({ sheet.presentedViewController is UIAlertController })
        XCTAssertTrue(asked, "Unsaved changes ask before the sheet closes and the tab changes")
        let alert = try XCTUnwrap(sheet.presentedViewController as? UIAlertController)
        FeatureHost.answer(alert, try XCTUnwrap(alert.actions.first { $0.style == .cancel }?.title))
        HostedPage.wait(0.3)
        XCTAssertNotNil(host.modal, "Cancel keeps the sheet")
        XCTAssertEqual(host.navigation.snapshot.selection, Self.tab, "Cancel keeps the tab")
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice"])
    }

    // MARK: Unsaved changes on the tab being left

    /// The first tab's root page with a dirty form, and the sheet over it.
    private func dirtyLeavingTab(homedOn: String = "tab-beta") throws -> (UKServerUIRenderer, UKServerUIPage, UKServerUIPage, ServerUIValueForm) {
        let (host, draft) = try formHost(homed: true, homedOn: homedOn, formOnPage: true)
        let root = try ServerUIRendererFixture.root(host)
        let session = spin({ root.formView?.session === draft })
        XCTAssertTrue(session, "The root page opened the form")
        try draft.set(.string("Edited"), group: "item", field: "name")
        return (host, root, try openSheet(host, from: root), draft)
    }

    private func askedAlert(from page: UKServerUIPage) throws -> UIAlertController {
        let asked = spin({ page.presentedViewController is UIAlertController })
        XCTAssertTrue(asked, "Unsaved changes on the tab being left ask first")
        return try XCTUnwrap(page.presentedViewController as? UIAlertController)
    }

    /// Cancel keeps the sheet, the tab and the edit; Discard lets the link through to the home tab.
    private func assertAsksThenLands(_ host: UKServerUIRenderer, alert: UIAlertController, from page: UKServerUIPage, draft: ServerUIValueForm, sheetOpen: Bool) throws {
        XCTAssertTrue(spin({ !HostedPage.isTransitioning(page) }), "The first alert finished presenting")
        FeatureHost.answer(alert, try XCTUnwrap(alert.actions.first { $0.style == .cancel }?.title))
        XCTAssertTrue(spin({ page.presentedViewController == nil && !HostedPage.isTransitioning(page) }), "Keep Editing closed the first alert")
        HostedPage.wait(0.3)
        XCTAssertEqual(host.modal != nil, sheetOpen, "Cancel keeps the sheet as it was")
        XCTAssertEqual(host.navigation.snapshot.selection, Self.tab, "Cancel keeps the tab")
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice"])
        XCTAssertTrue(draft.hasChanges, "Cancel keeps the edit")
    }

    func testADirtyFormOnTheLeavingTabAsksBeforeASheetLinkReachesAnotherTabsPage() throws {
        let (host, root, sheet, draft) = try dirtyLeavingTab()
        host.activate(push(Self.echo), from: sheet)
        try assertAsksThenLands(host, alert: try askedAlert(from: sheet), from: sheet, draft: draft, sheetOpen: true)
        host.activate(push(Self.echo), from: sheet)
        let alert = try askedAlert(from: sheet)
        try discardAndExpect(host, alert: alert, from: sheet, link: push(Self.echo), "Discard closes the sheet and lands on the home tab") {
            host.modal == nil && host.navigation.snapshot.presentations.isEmpty && host.navigation.snapshot.selection == Self.beta
        }
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice", Self.echo])
        XCTAssertFalse(draft.hasChanges, "The leaving tab's edit was discarded")
        XCTAssertNotNil(root.view)
    }

    func testADirtyFormOnTheLeavingTabAsksBeforeAPushReachesAnotherTabsPage() throws {
        let (host, draft) = try formHost(homed: true, formOnPage: true)
        let root = try ServerUIRendererFixture.root(host)
        let session = spin({ root.formView?.session === draft })
        XCTAssertTrue(session)
        try draft.set(.string("Edited"), group: "item", field: "name")
        host.activate(push(Self.echo), from: root)
        try assertAsksThenLands(host, alert: try askedAlert(from: root), from: root, draft: draft, sheetOpen: false)
        host.activate(push(Self.echo), from: root)
        let alert = try askedAlert(from: root)
        try discardAndExpect(host, alert: alert, from: root, link: push(Self.echo), "Discard lands on the home tab and the page") {
            host.navigation.snapshot.selection == Self.beta && host.navigation.snapshot.stacks[Self.beta] == ["page-lattice", Self.echo]
        }
        XCTAssertFalse(draft.hasChanges)
    }

    /// `afterTransition(of:_:)` runs its body exactly once whether the coordinator takes the completion or refuses it (`animate` returns `false`),
    /// so Discard never waits on a completion that never comes and never replays twice.
    func testAfterTransitionRunsTheBodyOnceWhetherOrNotTheCoordinatorTakesTheCompletion() {
        let refusing = StubTransitionCoordinator(accepts: false)
        var runs = 0
        UKServerUIRenderer.afterTransition(of: refusing) { waited in XCTAssertFalse(waited); runs += 1 }
        XCTAssertEqual(runs, 1, "A refused completion runs the body at once")
        refusing.finish()
        XCTAssertEqual(runs, 1, "A late completion does not run it again")

        let accepting = StubTransitionCoordinator(accepts: true)
        var accepted = 0
        UKServerUIRenderer.afterTransition(of: accepting) { waited in XCTAssertTrue(waited); accepted += 1 }
        XCTAssertEqual(accepted, 0, "An accepted completion waits for the transition")
        accepting.finish()
        accepting.finish()
        XCTAssertEqual(accepted, 1, "and runs the body once however often it fires")
    }

    /// A page with a dirty form, an alert up over it, and the action that leaves it: what `replayDiscard` needs.
    private func replayFixture() throws -> (host: UKServerUIRenderer, root: UKServerUIPage, alert: UIAlertController, leaving: [UKServerUIFormView]) {
        let (host, draft) = try formHost(homed: true, formOnPage: true)
        let root = try ServerUIRendererFixture.root(host)
        XCTAssertTrue(spin({ root.formView?.session === draft }))
        try draft.set(.string("Edited"), group: "item", field: "name")
        let alert = UIAlertController(title: "Other alert", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        root.present(alert, animated: false)
        XCTAssertTrue(spin({ root.presentedViewController === alert && !HostedPage.isTransitioning(root) }), "An alert is up")
        return (host, root, alert, host.exitForms(push(Self.echo), from: root))
    }

    /// A coordinator that always refuses the completion, under `replayDiscard` itself: the replay asks for it once, runs its tail once and ends,
    /// with the sanitized blocked error because the alert is still up (no recursion, no second replay).
    func testAReplayUnderACoordinatorThatRefusesRunsOnceAndReportsBlockedWhileAnAlertIsUp() throws {
        let (host, root, _, leaving) = try replayFixture()
        let refusing = StubTransitionCoordinator(accepts: false)
        var asked = 0
        host.replayDiscard(leaving, action: push(Self.echo), from: root, source: nil, symbol: "") { _ in asked += 1; return refusing }
        refusing.finish()
        XCTAssertEqual(asked, 1, "The wait is entered once, never again")
        XCTAssertEqual(reported.count, 1, "The replay ran once and was blocked: \(reported.map(\.description))")
        XCTAssertEqual(reported.first?.description, "interaction_blocked at /document/navigation")
        XCTAssertNotNil(host.lastDiscardReplayError)
        XCTAssertEqual(host.navigation.snapshot.selection, Self.tab, "Nothing navigated")
    }

    /// The same refusing coordinator when nothing blocks the replay once the alert is gone: the page lands, once.
    func testAReplayUnderACoordinatorThatRefusesLandsTheLinkWhenNothingBlocksIt() throws {
        let (host, root, alert, leaving) = try replayFixture()
        let refusing = StubTransitionCoordinator(accepts: false)
        var asked = 0
        host.replayDiscard(leaving, action: push(Self.echo), from: root, source: nil, symbol: "") { _ in
            asked += 1
            alert.dismiss(animated: false)
            _ = self.spin({ root.presentedViewController == nil })
            return refusing
        }
        refusing.finish()
        XCTAssertEqual(asked, 1, "The wait is entered once, never again")
        XCTAssertTrue(spin({ host.navigation.snapshot.selection == Self.beta && host.navigation.snapshot.stacks[Self.beta] == ["page-lattice", Self.echo] }),
                      guardState(host, page: root, link: push(Self.echo)))
        XCTAssertTrue(reported.isEmpty, "\(reported.map(\.description))")
    }

    /// The same Discard with every animation slowed to a tenth, and the alert answered the moment it is up: the replay must still land
    /// once the alert's dismissal finishes, however long that takes.
    func testDiscardOnASlowlyDismissedAlertStillLandsTheLink() throws {
        animationSpeed = 0.1
        let (host, draft) = try formHost(homed: true, formOnPage: true)
        let root = try ServerUIRendererFixture.root(host)
        let session = spin({ root.formView?.session === draft })
        XCTAssertTrue(session)
        try draft.set(.string("Edited"), group: "item", field: "name")
        host.activate(push(Self.echo), from: root)
        try assertAsksThenLands(host, alert: try askedAlert(from: root), from: root, draft: draft, sheetOpen: false)
        host.activate(push(Self.echo), from: root)
        let alert = try askedAlert(from: root)
        try discardAndExpect(host, alert: alert, from: root, link: push(Self.echo), settled: false, "A slow Discard lands on the home tab and the page") {
            host.navigation.snapshot.selection == Self.beta && host.navigation.snapshot.stacks[Self.beta] == ["page-lattice", Self.echo]
        }
    }

    /// The control: a page homed on the tab showing, or on no tab, is a same-tab push and keeps the leaving form out of the exit.
    func testADirtyFormOnTheTabShowingDoesNotAskForASameTabLink() throws {
        let (host, root, sheet, draft) = try dirtyLeavingTab(homedOn: "tab-alpha")
        host.activate(push(Self.echo), from: sheet)
        let landed = settledOnPage(host, Self.echo)
        XCTAssertTrue(landed, "The sheet closed with no prompt")
        XCTAssertEqual(host.navigation.snapshot.selection, Self.tab)
        XCTAssertTrue(draft.hasChanges, "The tab was not left, so its edit stays")
        XCTAssertNil(root.presentedViewController)
        let (flat, flatDraft) = try formHost(homed: true, homedOn: "tab-alpha", formOnPage: true)
        let flatRoot = try ServerUIRendererFixture.root(flat)
        let opened = spin({ flatRoot.formView?.session === flatDraft })
        XCTAssertTrue(opened)
        try flatDraft.set(.string("Edited"), group: "item", field: "name")
        try flat.perform(push(Self.echo), from: flatRoot)
        XCTAssertEqual(flat.navigation.snapshot.stacks[Self.tab], ["page-orbit", Self.echo], "A push on the tab showing needs no prompt")
    }

    func testBackFromTheLandedPagePopsWithinHomeAndSettingsKeepsItsPageWithNoSheet() throws {
        let (host, _) = try host(homed: Self.homeEcho)
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        host.activate(push(Self.echo), from: sheet)
        let landed = spin({ host.modal == nil && host.navigation.snapshot.selection == Self.beta })
        XCTAssertTrue(landed)
        let page = try XCTUnwrap(host.stacks[Self.beta]?.topViewController as? UKServerUIPage)
        try host.perform(.back, from: page)
        let popped = spin({ host.navigation.snapshot.stacks[Self.beta] == ["page-lattice"] })
        XCTAssertTrue(popped, "Back pops within Home's stack")
        XCTAssertEqual(host.navigation.snapshot.selection, Self.beta, "Back does not return to the tab the link was tapped on")
        try host.perform(.selectTab(tabId: "tab-alpha"), from: try XCTUnwrap(host.stacks[Self.beta]?.topViewController as? UKServerUIPage))
        XCTAssertEqual(host.navigation.snapshot.selection, Self.tab)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit"], "Settings shows the page the sheet opened over")
        XCTAssertTrue(host.navigation.snapshot.presentations.isEmpty)
        XCTAssertNil(host.modal, "with the sheet closed")
    }

    func testAHomedPageAlreadyInHomesStackIsPoppedToAndTheLandingIsAnnounced() throws {
        let (host, _) = try host(homed: Self.homeEcho)
        var spoken: [String] = []
        Announcer.sink = { spoken.append($0) }
        defer { Announcer.sink = nil }
        let root = try ServerUIRendererFixture.root(host)
        try host.perform(push(Self.echo), from: root)
        XCTAssertTrue(spoken.contains { $0.hasPrefix("screenChanged") }, "VoiceOver is told the screen changed")
        let echo = try XCTUnwrap(host.stacks[Self.beta]?.topViewController as? UKServerUIPage)
        try host.perform(push("page-orbit"), from: echo)
        let deeper = spin({ host.navigation.snapshot.stacks[Self.beta] == ["page-lattice", Self.echo, "page-orbit"] })
        XCTAssertTrue(deeper)
        try host.perform(.selectTab(tabId: "tab-alpha"), from: try XCTUnwrap(host.stacks[Self.beta]?.topViewController as? UKServerUIPage))
        try host.perform(push(Self.echo), from: root)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice", Self.echo], "Popped to the page, not pushed again")
        assertHomeSelected(host, Self.echo)
    }

    func testAHiddenHomeTabFallsBackToTheTabShowing() throws {
        let (host, _) = try host(homed: Self.homeEcho, hideBeta: true)
        XCTAssertFalse(host.isTabShown("tab-beta"), "The home tab's rule is false")
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        host.activate(push(Self.echo), from: sheet)
        let landed = settledOnPage(host, Self.echo)
        XCTAssertTrue(landed)
        XCTAssertEqual(host.navigation.snapshot.selection, Self.tab)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit", Self.echo])
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice"])
    }

    func testAnAdaptiveColumnIsRemovedWhenAHomedPageLeavesForItsHomeTab() throws {
        let (host, _) = try host(adaptive: true, homed: Self.homeEcho)
        host.columnGeometryChanged()
        let root = try ServerUIRendererFixture.root(host)
        try host.perform(.present(modalId: Self.modal, arguments: .init(), ifPresented: .reject), from: root)
        let opened = spin({ (root.columns?.entries.last?.controller as? UKServerUIPage)?.presentationID != nil })
        XCTAssertTrue(opened, "The adaptive sheet opens as a column")
        let column = try XCTUnwrap(root.columns?.entries.last?.controller as? UKServerUIPage)
        host.activate(push(Self.echo), from: column)
        let landed = spin({ host.navigation.snapshot.presentations.isEmpty && host.navigation.snapshot.selection == Self.beta })
        XCTAssertTrue(landed)
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.beta], ["page-lattice", Self.echo])
        XCTAssertEqual(host.navigation.snapshot.stacks[Self.tab], ["page-orbit"])
        XCTAssertFalse(root.columns?.entries.contains { ($0.controller as? UKServerUIPage)?.presentationID != nil } == true, "The column is gone from the tab it left")
        assertHomeSelected(host, Self.echo)
    }

    // MARK: Documents without the capability

    func testADocumentWithoutLevelsKeepsAPagePushInsideTheSheet() throws {
        let json = try ServerUIRendererFixture.json()
        let publication = try ServerUIRendererFixture.publication(json)
        XCTAssertFalse(publication.document.declaresSheetLevels)
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()), backdrop: ServerUIRendererFixture.backdrop())
        _ = HostedPage.show(host)
        HostedPage.wait(0.1)
        let sheet = try openSheet(host, from: ServerUIRendererFixture.root(host))
        host.activate(push(Self.echo), from: sheet)
        let stayed = spin({ host.modal?.viewControllers.count == 2 })
        XCTAssertTrue(stayed, "A lowered document's drill stays in the sheet, as on a build before the capability")
    }
}

// MARK: - Fixture

/// A transition coordinator whose `animate(alongsideTransition:completion:)` accepts the completion (and runs it on ``finish()``) or refuses it.
private final class StubTransitionCoordinator: NSObject, UIViewControllerTransitionCoordinator {
    private let accepts: Bool
    private var completions: [(UIViewControllerTransitionCoordinatorContext) -> Void] = []

    init(accepts: Bool) { self.accepts = accepts }

    /// Runs every completion taken so far, as the end of the transition does.
    func finish() { completions.forEach { $0(self) } }

    func animate(alongsideTransition animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
                 completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)? = nil) -> Bool {
        // A refusing coordinator still keeps the completion, as a UIKit one may call it late: ``finish()`` then proves a late call runs nothing twice.
        if let completion { completions.append(completion) }
        return accepts
    }

    func animateAlongsideTransition(in view: UIView?, animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
                                    completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)? = nil) -> Bool { accepts }
    func notifyWhenInteractionEnds(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
    func notifyWhenInteractionChanges(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}

    var isAnimated: Bool { accepts }
    var presentationStyle: UIModalPresentationStyle { .none }
    var initiallyInteractive: Bool { false }
    var isInterruptible: Bool { false }
    var isInteractive: Bool { false }
    var isCancelled: Bool { false }
    var transitionDuration: TimeInterval { 0 }
    var percentComplete: CGFloat { 0 }
    var completionVelocity: CGFloat { 0 }
    var completionCurve: UIView.AnimationCurve { .linear }
    var containerView: UIView { UIView() }
    var targetTransform: CGAffineTransform { .identity }
    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { nil }
}
