#if os(iOS) && DEBUG
import HassCore
import HassDemoHouse
import HassDesign
import UIKit

// Pages: room-devices, camera-viewer, state-tile. The components the downloaded layout composes, drawn alone on fixture state.
extension UKGallery {
    static func components(_ page: ComponentGallery.Page) -> UIViewController? {
        switch page {
        case .roomDevices: UKGalleryChrome.wrap(UKRoomDevicesGalleryViewController(), context: UKGalleryChrome.context())
        case .cameraViewer: UKCameraViewerGallery.make()
        case .stateTile: UKStateTileGallery.make()
        case .textKeep: UKTextKeepGallery.make()
        case .foldSides: UKFoldSidesGallery.make()
        case .inventory: UKInventoryScanGallery.make()
        default: nil
        }
    }
}


/// Gallery page for the camera viewer (`CameraViewerGallery`): the real viewer in its content-fitted sheet, on fixture cameras and a
/// pool with no stream modes, so a journey or a screenshot sees the sheet's height with no server. `-cameraViewerOpen <stream id>`
/// (or `FENTON_GALLERY_CAMERA_VIEWER_OPEN`, which wins) opens one at launch. Launch with `FENTON_GALLERY=camera-viewer`.
@MainActor
enum UKCameraViewerGallery {
    static func make() -> UIViewController {
        let store = EntityStore()
        let connection = HassConnection(server: .example, tokens: TokenManager(store: InMemoryTokenStore()), store: store)
        var context = UKGalleryChrome.context(store: store)
        context.connection = connection
        let pool = CameraStreamPool(modes: [], observesApp: false)
        let page = UKCameraViewerGalleryViewController(context: context, pool: pool)
        return UKGalleryChrome.wrap(page, context: context)
    }
}

@MainActor
final class UKCameraViewerGalleryViewController: UKPageViewController {
    private let pool: CameraStreamPool
    private let opener = UKGalleryAutoOpener(label: "camera-viewer")

    init(context: UKContext, pool: CameraStreamPool) {
        self.pool = pool
        super.init(context: context, title: "Camera Viewer")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let scroll = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = HassTokens.Spacing.m
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: HassTokens.Spacing.l, leading: HassTokens.Spacing.l,
                                                                 bottom: HassTokens.Spacing.l, trailing: HassTokens.Spacing.l)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for camera in HomeConfig.cameras {
            let button = UKPrimaryButton(camera.title) { [weak self] in self?.open(camera) }
            button.accessibilityIdentifier = "cameraViewer.open.\(camera.rtcStreamId)"
            stack.addArrangedSubview(button)
        }
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        install(scrollView: scroll)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // `FENTON_GALLERY_CAMERA_VIEWER_OPEN` is the same switch as a gallery setting, so a journey can reset into it without a relaunch;
        // read per appearance, it follows a reset.
        let requested = ProcessInfo.processInfo.environment["FENTON_GALLERY_CAMERA_VIEWER_OPEN"]
        if let stream = requested ?? UserDefaults.standard.string(forKey: "cameraViewerOpen"),
           let camera = HomeConfig.cameras.first(where: { $0.rtcStreamId == stream }) {
            opener.start(on: self) { [weak self] in self?.open(camera) }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentedViewController == nil { opener.cancel() }
    }

    private func open(_ camera: HomeConfig.Camera) {
        UKCameraViewer.present(camera, from: self, context: context, pool: pool)
    }
}

/// Inventory's isolated Add Item gallery. `FENTON_GALLERY_OPEN=scan-server` uses the production server-rendered form;
/// the legacy feature-controller entry remains for isolated component checks that still name it explicitly.
@MainActor
enum UKInventoryScanGallery {
    static func make() -> UIViewController {
        if ProcessInfo.processInfo.environment["FENTON_GALLERY_OPEN"] == "scan-server" {
            return UKInventoryScanServerGallery.make()
        }
        let context = UKGalleryChrome.context()
        return UKGalleryChrome.wrap(UKInventoryScanGalleryViewController(context: context), context: context)
    }
}

@MainActor
final class UKInventoryScanGalleryViewController: UKPageViewController {
    private let server = EverShelfFixtureServer.sample()
    private let opener = UKGalleryAutoOpener(label: "inventory-scan")
    private let added = UILabel.uk(.body, ink: UKDesignInk.primary)

    init(context: UKContext) {
        super.init(context: context, title: "Inventory")
        if let milliseconds = ProcessInfo.processInfo.environment["FENTON_GALLERY_LATENCY_MS"].flatMap(Int64.init), milliseconds > 0 {
            server.latency = .milliseconds(milliseconds)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let button = UKPrimaryButton("Scan Item") { [weak self] in self?.openScan() }
        button.accessibilityIdentifier = "inventory.scan"
        added.text = "No item added"
        added.accessibilityIdentifier = "inventory.added"
        let stack = UIStackView(arrangedSubviews: [added, button])
        stack.axis = .vertical
        stack.spacing = HassTokens.Spacing.l
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: HassTokens.Spacing.l),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -HassTokens.Spacing.l),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if ProcessInfo.processInfo.environment["FENTON_GALLERY_OPEN"] == "scan" {
            opener.start(on: self) { [weak self] in self?.openScan() }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentedViewController == nil { opener.cancel() }
    }

    private func openScan() {
        let model = ScanItemModel(space: .pantry,
            client: EverShelfClient(caller: server, timeouts: .gallery))
        let camera = ScanCameraController()
        switch ProcessInfo.processInfo.environment["FENTON_GALLERY_SCAN_STEP"] {
        case "found": Task { await model.didDetectBarcode("0123456789012") }
        case "expiry":
            model.setName("Greek Yogurt")
            model.goToExpiryStep()
        case "manual-expiry":
            model.setName("Oat Milk")
            model.goToExpiryStep()
            model.enterExpiryManually()
        case "review":
            model.setName("Greek Yogurt")
            model.goToReviewStep()
        case "done":
            model.setName("Greek Yogurt")
            model.goToReviewStep()
            Task { await model.add() }
        default: break
        }
        let page = UKScanItemViewController(model: model, camera: camera, context: context) { [weak self, model] in
            self?.added.text = model.name
        }
        var options = UKHassModalOptions(title: "Add Item")
        options.height = .full
        let modal = UKHassModalController(root: page, options: options)
        modal.present(from: self)
    }
}

// MARK: - Production scan fixture

/// A DEBUG-only server composition that opens the real record-session form through the production renderer and modal path.
@MainActor
enum UKInventoryScanServerGallery {
    private static let providerID = "records-inventory-pantry-scan"
    private static let tabID = "tab-inventory"

    static func make() -> UIViewController {
        GalleryHouse.install()
        do {
            guard let backdrop = fixtureBackdrop(),
                  let userID = DemoHouse.config.chores.people.first?.haUserId else {
                return UKGalleryNoteViewController(title: "Scan server: fixture unavailable")
            }
            let publication = try makePublication()
            let store = EntityStore()
            let fixtures = try UKServerUIPreviewFixtures(
                configuration: .init(viewerUserID: userID, administrator: true), store: store)
            try fixtures.prepare(publication, backdrop: backdrop)
            var records = fixtures.records
            guard let scanFactory = records.forms[providerID] else {
                return UKGalleryNoteViewController(title: "Scan server: form unavailable")
            }
            records.forms[providerID] = configured(scanFactory)
            let renderer = try UKServerUIRenderer(publication: publication, context: fixtures.context,
                backdrop: backdrop, records: records, roomResidentId: { fixtures.viewerKey },
                accountProvider: fixtures, shellHeader: fixtures.header)
            return UKInventoryScanServerGalleryViewController(fixtures: fixtures, renderer: renderer, tabID: tabID)
        } catch {
            return UKGalleryNoteViewController(title: "Scan server: \(error)")
        }
    }

    static func makePublication() throws -> ServerUICompositionPublication {
        try ServerUICompositionPublication.decode(Data(document.utf8))
    }

    private static func fixtureBackdrop() -> HouseBackdropStore? {
        guard let image = HouseBackdropStore.fixturePhoto(),
              let defaults = UserDefaults(suiteName: "ScanServerGallery-\(UUID().uuidString)") else { return nil }
        return HouseBackdropStore(
            verifiedPhoto: image,
            directory: URL.temporaryDirectory.appending(path: "ScanServerGallery-\(UUID().uuidString)", directoryHint: .isDirectory),
            blur: BackdropBlurSettings(defaults: defaults))
    }

    private static func configured(_ factory: UKServerUIFormFactory) -> UKServerUIFormFactory {
        UKServerUIFormFactory(fields: factory.fields, selectionOnly: factory.selectionOnly) {
            let session = try await factory.open()
            guard let scan = session as? UKServerUIScanForm else { return session }
            switch ProcessInfo.processInfo.environment["FENTON_GALLERY_SCAN_STEP"] {
            case "found": await scan.model.didDetectBarcode("0123456789012")
            case "expiry":
                scan.model.setName("Greek Yogurt")
                scan.model.goToExpiryStep()
            case "manual-expiry":
                scan.model.setName("Oat Milk")
                scan.model.goToExpiryStep()
                scan.model.enterExpiryManually()
            case "review":
                scan.model.setName("Greek Yogurt")
                scan.model.goToReviewStep()
            case "done":
                scan.model.setName("Greek Yogurt")
                scan.model.goToReviewStep()
                try await scan.save()
            default: break
            }
            return session
        }
    }

    private static let document = #"""
{"envelopeVersion":"2.0","publisherId":"scan-gallery","revision":1,"updatedAt":"2026-12-07T00:00:00Z","publishedAt":"2026-12-07T00:00:00Z","capabilities":["sh.actions.navigation@1","sh.backdrop@1","sh.chrome@1","sh.composition@1","sh.form-field-values@1","sh.form@1","sh.page@1","sh.primary-button@1","sh.sheet@1","sh.shell@1","sh.symbols@1"],"assetManifestSha256":"4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945","document":{"schemaVersion":"2.0","id":"scan-gallery","name":"Scan Item Gallery","theme":{"appearance":"dark","tokens":"canonical@1","typography":"dynamic-type@1","background":{"type":"solid","token":"shell-base@1"}},"navigation":{"initialPageId":"page-inventory","initialTabId":"tab-inventory","initialArguments":{},"tabs":[{"id":"tab-inventory","label":"Inventory","icon":{"type":"sf-symbol","name":"cart","rendering":"canonical","unavailable":"reject"},"pageId":"page-inventory","arguments":{}}],"policy":{"type":"canonical-shell@1","tabSwitch":"preserve-cut@1","reselect":"pop-root-then-scroll@1","stackMotion":"canonical-stack@1","restoration":"scene@1","selectionWhileModal":"reject"},"chrome":{"groups":[{"id":"menu","placement":"leading","horizontal":"separate-circles@1","vertical":"shared@1","items":[{"id":"menu-button","type":"shell-menu","label":"Sections","visibility":"root-when-menu-available","icon":{"type":"sf-symbol","name":"line.3.horizontal","rendering":"canonical","unavailable":"reject"}}]}]}},"pages":[{"id":"page-inventory","title":"Inventory","icon":{"type":"sf-symbol","name":"cart","rendering":"canonical","unavailable":"reject"},"parameters":{},"navigation":{"type":"stack"},"layout":{"type":"column","padding":{"top":{"type":"token","name":"m"},"leading":{"type":"token","name":"l"},"bottom":{"type":"token","name":"m"},"trailing":{"type":"token","name":"l"}},"spacing":{"type":"token","name":"l"},"maxWidth":{"type":"unbounded"},"scroll":"content-fit@1","chrome":"canonical-page@1","ground":"host"},"toolbar":{"type":"inherit"},"components":[{"id":"inventory.scan","title":"Scan Item","type":"primary-button","layout":{"span":1},"props":{},"action":{"type":"present","modalId":"modal-scan","arguments":{},"ifPresented":"reject"}}]}],"modals":[{"id":"modal-scan","title":"Add Item","icon":{"type":"sf-symbol","name":"barcode.viewfinder","rendering":"canonical","unavailable":"reject"},"parameters":{},"layout":{"type":"column","padding":{"top":{"type":"token","name":"m"},"leading":{"type":"token","name":"l"},"bottom":{"type":"token","name":"m"},"trailing":{"type":"token","name":"l"}},"spacing":{"type":"token","name":"l"},"maxWidth":{"type":"unbounded"},"scroll":"content-fit@1","chrome":"canonical-page@1","ground":"host"},"toolbar":{"type":"replace","groups":[]},"presentation":{"type":"sheet","width":"form","height":{"type":"full"},"appearance":"system","placement":"canonical-sheet@1","grabber":"canonical","navigation":"local-stack@1","close":{"type":"close","visibility":"root-only","placement":"trailing","rail":"automatic","guard":{"type":"none"}}},"components":[{"id":"scan-form","title":"Add Item","type":"form","layout":{"span":1},"props":{"providerId":"records-inventory-pantry-scan","saveLabel":"Add Item","selectionOnly":false,"fields":[{"key":"camera","label":"Scan","control":"scan-camera"},{"key":"name","label":"Name","control":"text"},{"key":"quantity","label":"How Many","control":"number"},{"key":"hasExpiry","label":"Expiration Date","control":"toggle"},{"key":"expiry","label":"Expires","control":"date"},{"key":"quickExpiry","label":"Quick Expiration Dates","control":"options"},{"key":"prepared","label":"Prepared Food","control":"toggle"},{"key":"location","label":"Where should it be stored?","control":"options","value":"frigo","options":[{"id":"dispensa","label":"Pantry"},{"id":"frigo","label":"Fridge"},{"id":"freezer","label":"Freezer"}]}]},"success":{"type":"dismiss","scope":"current-modal"}}]}],"dataSources":[],"variables":{},"assets":[],"liveActivities":[]}}
"""#
}

@MainActor
private final class UKInventoryScanServerGalleryViewController: UIViewController {
    private let fixtures: UKServerUIPreviewFixtures
    private let renderer: UKServerUIRenderer
    private let tabID: String
    private var openTask: Task<Void, Never>?
    private var opened = false

    init(fixtures: UKServerUIPreviewFixtures, renderer: UKServerUIRenderer, tabID: String) {
        self.fixtures = fixtures
        self.renderer = renderer
        self.tabID = tabID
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
                if Task.isCancelled { return }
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
              let root = renderer.stacks[.tab(tabID)]?.viewControllers.first as? UKServerUIPage,
              let wrapper = root.nodes["inventory.scan"]?.view as? UKServerUIPrimaryButton,
              wrapper.button.accessibilityIdentifier == "inventory.scan",
              wrapper.button.window != nil else { return false }
        opened = true
        wrapper.button.sendActions(for: .touchUpInside)
        return true
    }
}

#endif
