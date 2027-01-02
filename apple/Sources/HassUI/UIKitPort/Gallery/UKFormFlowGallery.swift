#if os(iOS) && DEBUG
import Foundation
import HassCore
import HassDemoHouse
import UIKit

// MARK: - Form-flow gallery

extension UKGallery {
    /// The authored Add Item form-flow gallery, or nil for any other page.
    static func formFlow(_ page: ComponentGallery.Page) -> UIViewController? {
        page == .formFlow ? UKFormFlowGallery.make() : nil
    }


}

@MainActor final class UKFormFlowRows: UKServerUICollectionSource {
    let template = ServerUICompositionDocument.Collection.Template.rows
    var records: [UKServerUIRecord] { [] }
    var emptyState: (title: String, message: String, symbol: String)? { nil }
    var loading = false
    var error: String? { nil }
    var hasPendingIntent = false
    var hasMore = false
    var searchText = ""
    func load() async throws {}
    func loadMore() async throws {}
    func select(_ record: UKServerUIRecord) throws {}
}

/// Opens the exact Add Item publication flow through the production renderer and modal path.
@MainActor
enum UKFormFlowGallery {
    static let providers = ["records-example-items-group-a", "records-example-items-all", "records-example-items-group-b", "records-example-items-group-c", "records-example-items-group-d", "records-example-items-group-e"]
    static func register(_ records: inout UKServerUIRecords) {
        for id in providers { records.collections[id] = UKFormFlowRows() }
    }
    static func make(environment: [String: String] = ProcessInfo.processInfo.environment) -> UIViewController {
        GalleryHouse.install()
        UKDesign.animationsPaused = true
        do {
            guard let backdrop = fixtureBackdrop(),
                  let userID = DemoHouse.config.chores.people.first?.haUserId else {
                return UKGalleryNoteViewController(title: "Form flow: fixture unavailable")
            }
            let publication = try ServerUICompositionPublication.decode(
                publicationData(confirmLabel: environment["FENTON_FORMFLOW_CONFIRM_LABEL"])
            )
            let store = EntityStore()
            let fixtures = try UKServerUIPreviewFixtures(
                configuration: .init(viewerUserID: userID, administrator: true), store: store
            )
            try fixtures.prepare(publication, backdrop: backdrop)
            var records = fixtures.records; register(&records)
            let host = try ServerUIFormFlowFixtureHost(environment: environment)
            let renderer = try UKServerUIRenderer(
                publication: publication,
                context: fixtures.context,
                backdrop: backdrop,
                records: records,
                formFlowHost: host,
                viewerResidentId: { fixtures.viewerKey },
                accountProvider: fixtures,
                shellHeader: fixtures.header
            )
            return UKFormFlowGalleryViewController(fixtures: fixtures, renderer: renderer)
        } catch {
            return UKGalleryNoteViewController(title: "Form flow: \(error)")
        }
    }

    /// Builds a minimal launch-and-modal publication around the Studio flow from the pending corpus document.
    /// - Parameter confirmLabel: An optional hosted-test override for the authored busy-exit action.
    static func publicationData(confirmLabel: String? = nil) throws -> Data {
        guard let corpus = try JSONSerialization.jsonObject(with: UKServerUIFormFlowFixtures.publication) as? [String: Any],
              let corpusDocument = corpus["document"] as? [String: Any],
              let pages = corpusDocument["pages"] as? [[String: Any]],
              var authoredFlow = pages.lazy.compactMap { page -> [String: Any]? in
                  guard let components = page["components"] as? [[String: Any]],
                        let component = components.first(where: { $0["id"] as? String == "form-flow-fixture" }),
                        let props = component["props"] as? [String: Any] else { return nil }
                  return props["flow"] as? [String: Any]
              }.first,
              var root = try JSONSerialization.jsonObject(with: Data(base.utf8)) as? [String: Any],
              var document = root["document"] as? [String: Any],
              var modals = document["modals"] as? [[String: Any]],
              !modals.isEmpty,
              var components = modals[0]["components"] as? [[String: Any]],
              !components.isEmpty,
              var props = components[0]["props"] as? [String: Any] else {
            throw CocoaError(.coderValueNotFound)
        }
        if let confirmLabel {
            guard var exit = authoredFlow["exit"] as? [String: Any],
                  var confirmation = exit["confirm"] as? [String: Any] else {
                throw CocoaError(.coderValueNotFound)
            }
            confirmation["confirmLabel"] = confirmLabel
            exit["confirm"] = confirmation
            authoredFlow["exit"] = exit
        }
        props["flow"] = authoredFlow
        components[0]["props"] = props
        modals[0]["components"] = components
        document["modals"] = modals
        root["document"] = document
        root["capabilities"] = [
            "sh.actions.navigation@1", "sh.backdrop@1",
            "sh.chrome@1", "sh.collection@1", "sh.composition@1", "sh.conditions@1",
            "sh.enabled-when@1", "sh.form-camera@1", "sh.form-flow@1", "sh.form@1", "sh.operands@1", "sh.page@1",
            "sh.primary-button@1", "sh.rules@1", "sh.sheet@1", "sh.shell@1", "sh.symbols@1",
            "sh.visible-when@1"
        ].sorted()
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    private static func fixtureBackdrop() -> HouseBackdropStore? {
        guard let image = HouseBackdropStore.fixturePhoto(),
              let defaults = UserDefaults(suiteName: "FormFlowGallery-\(UUID().uuidString)") else { return nil }
        return HouseBackdropStore(
            verifiedPhoto: image,
            directory: URL.temporaryDirectory.appending(path: "FormFlowGallery-\(UUID().uuidString)", directoryHint: .isDirectory),
            blur: BackdropBlurSettings(defaults: defaults)
        )
    }

    private static let base = #"""
{"envelopeVersion":"2.0","publisherId":"form-flow-gallery","revision":1,"updatedAt":"2026-12-11T00:00:00Z","publishedAt":"2026-12-11T00:00:00Z","capabilities":[],"assetManifestSha256":"4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945","document":{"schemaVersion":"2.0","id":"form-flow-gallery","name":"Form Flow Gallery","theme":{"appearance":"dark","tokens":"canonical@1","typography":"dynamic-type@1","background":{"type":"solid","token":"shell-base@1"}},"navigation":{"initialPageId":"page-items","initialTabId":"tab-items","initialArguments":{},"tabs":[{"id":"tab-items","label":"Items","icon":{"type":"sf-symbol","name":"cart","rendering":"canonical","unavailable":"reject"},"pageId":"page-items","arguments":{}}],"policy":{"type":"canonical-shell@1","tabSwitch":"preserve-cut@1","reselect":"pop-root-then-scroll@1","stackMotion":"canonical-stack@1","restoration":"scene@1","selectionWhileModal":"reject"},"chrome":{"groups":[{"id":"menu","placement":"leading","horizontal":"separate-circles@1","vertical":"shared@1","items":[{"id":"menu-button","type":"shell-menu","label":"Sections","visibility":"root-when-menu-available","icon":{"type":"sf-symbol","name":"line.3.horizontal","rendering":"canonical","unavailable":"reject"}}]}]}},"pages":[{"id":"page-items","title":"Items","icon":{"type":"sf-symbol","name":"cart","rendering":"canonical","unavailable":"reject"},"parameters":{},"navigation":{"type":"stack"},"layout":{"type":"column","padding":{"top":{"type":"token","name":"m"},"leading":{"type":"token","name":"l"},"bottom":{"type":"token","name":"m"},"trailing":{"type":"token","name":"l"}},"spacing":{"type":"token","name":"l"},"maxWidth":{"type":"unbounded"},"scroll":"content-fit@1","chrome":"canonical-page@1","ground":"host"},"toolbar":{"type":"inherit"},"components":[{"id":"formflow.open","title":"Add Item","type":"primary-button","layout":{"span":1},"props":{},"action":{"type":"present","modalId":"modal-form-flow","arguments":{},"ifPresented":"reject"}},{"id":"items-0","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-a","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-1","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-all","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-2","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-b","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-3","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-c","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-4","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-d","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-5","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-e","template":"rows","loadingText":"Loading","emptyText":"Empty"}}]}],"modals":[{"id":"modal-form-flow","title":"Add Item","icon":{"type":"sf-symbol","name":"barcode.viewfinder","rendering":"canonical","unavailable":"reject"},"parameters":{},"layout":{"type":"column","padding":{"top":{"type":"token","name":"m"},"leading":{"type":"token","name":"l"},"bottom":{"type":"token","name":"m"},"trailing":{"type":"token","name":"l"}},"spacing":{"type":"token","name":"l"},"maxWidth":{"type":"unbounded"},"scroll":"content-fit@1","chrome":"canonical-page@1","ground":"host"},"toolbar":{"type":"replace","groups":[]},"presentation":{"type":"sheet","width":"form","height":{"type":"full"},"appearance":"system","placement":"canonical-sheet@1","grabber":"canonical","navigation":"local-stack@1","close":{"type":"close","visibility":"root-only","placement":"trailing","rail":"automatic","guard":{"type":"none"}}},"components":[{"id":"form-flow-add-item","title":"Add Item","type":"form","layout":{"span":1},"props":{},"success":{"type":"dismiss","scope":"current-modal"}}]}],"dataSources":[],"variables":{},"assets":[],"liveActivities":[]}}
"""#
}

@MainActor
private final class UKFormFlowGalleryViewController: UIViewController {
    private let fixtures: UKServerUIPreviewFixtures
    private let renderer: UKServerUIRenderer
    private var openTask: Task<Void, Never>?
    private var opened = false

    init(fixtures: UKServerUIPreviewFixtures, renderer: UKServerUIRenderer) {
        self.fixtures = fixtures
        self.renderer = renderer
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(renderer)
        renderer.view.frame = view.bounds
        renderer.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(renderer.view)
        renderer.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !opened, openTask == nil else { return }
        openTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for _ in 0..<40 {
                guard !Task.isCancelled else { return }
                if self.openWhenReady() { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        openTask?.cancel()
        openTask = nil
    }

    private func openWhenReady() -> Bool {
        guard !opened,
              let root = renderer.stacks[.tab("tab-items")]?.viewControllers.first as? UKServerUIPage,
              let button = root.nodes["formflow.open"]?.view as? UKServerUIPrimaryButton,
              button.button.window != nil else { return false }
        opened = true
        button.button.sendActions(for: .touchUpInside)
        if ProcessInfo.processInfo.environment["FENTON_GALLERY_INTERACTIVE"] == "1" {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let page = self?.renderer.modal?.topViewController as? UKServerUIPage,
                      let session = page.formView?.session as? UKServerUIFormFlowSession else { return }
                await session.press("manualName")
                try? await Task.sleep(for: .seconds(1))
                session.engine.set("name", .string("Example item"))
                try? await Task.sleep(for: .seconds(1))
                await session.press("primary")
            }
        }
        return true
    }
}
#endif
