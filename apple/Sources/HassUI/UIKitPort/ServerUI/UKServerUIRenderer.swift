#if os(iOS)
import HassCore
import HassDesign
import HassTelemetry
import UIKit

/// The local boundary for one authored service action before an asynchronous service result exists.
enum UKServerUICallSubmission {
    case sent(Int)
    case rejected
}

// MARK: - Typed composition host

/// Schema-2's synthetic first slice, not a feature-screen dispatcher or an asset/publishing service.
///
/// The parent preflights and prepares this host and its canonical backdrop before durable promotion,
/// then mounts or updates it after final validation. Scene navigation and native instances survive
/// compatible updates. This API makes no visual-certification or all-app-parity claim.
@MainActor
final class UKServerUIRenderer: UIViewController, UITabBarControllerDelegate, UIGestureRecognizerDelegate {
    typealias D = ServerUICompositionDocument
    private(set) var publication: ServerUICompositionPublication
    /// The typed navigation state: the selected root, each stack's page ids and the presented modal.
    let navigation: ServerUINavigationState
    /// The document's data sources bound to live entity boxes and providers.
    let bindings: UKServerUIBindings
    /// The document's authored local values (tab selections, drafts), observed by the nodes that read them.
    let localState: ServerUILocalState
    private(set) var collections: [String: ServerUIRowCollection]
    var scopedCollection: ((String, UUID, Int) -> ServerUIRowCollection?)?
    var detachPresentation: ((UUID) -> Void)?
    var detachPresentationFrame: ((UUID, Int) -> Void)?
    private(set) var records: UKServerUIRecords
    /// The app-owned transport and refresh boundary for authored multi-step forms.
    private(set) var formFlowHost: (any ServerUIFormFlowHost)?
    /// The signed-in account the profile nodes read, or `nil` when the host supplies none.
    let accountProvider: (any UKServerUIAccountProvider)?
    let scheduleStore: (any HassScheduleStoring)?
    private(set) var settingsProviders: [String: any UKServerUISettingsProvider]
    /// What the native shell header (quick links, profile, reconnecting arc) shows, or `nil` when the host supplies none.
    let shellHeader: UKServerUIShellHeaderSource?
    /// The push-notification state the bootstrap notice nodes read.
    let notificationSource: UKServerUINotificationSource
    /// Sends authored `call-service` actions and holds the optimistic values they show.
    let enabledMemory = UKEnabledMemory()
    let callRunner: UKServerUICallRunner
    /// Whether this device negotiated `sh.state-style@1`. False makes every `state-tile` use its built-in style alone; the app
    /// negotiates it, so only a test or an older host turns it off.
    var stateStylesEnabled = ServerUICompositionPublication.supportedCapabilities.contains(serverUIStateStyleCapability)
    /// Who is signed in, for `viewer` operands and predicates.
    let viewerSource = UKServerUIViewerSource()
    /// The context every page and atom of this host is built with: the surface is `.page` and the shell is shared.
    let pageContext: UKContext
    /// The shell environment (window fold, vertical bar, canvas size) pages lay out against.
    let environment: UKShellEnvironment
    /// The tab bar controller whose tabs are the document's tabs; a tab rule changes its members in place.
    let tabController = UITabBarController()
    private(set) var stacks: [ServerUINavigationState.Root: UINavigationController] = [:]
    /// Whether the last change to the tab navigator's visibility animated, for a test to read; `nil` before it has changed.
    var lastTabBarMoveAnimated: Bool?
    private weak var authoredCallAlert: UIAlertController?
    private weak var answeredCallAlert: UIAlertController?
    private(set) var logicalStacks: [ServerUINavigationState.Root: [UKServerUIPage]] = [:]
    /// The open sheet. ``isEnabled(_:from:)`` reads it, so every change bumps ``busyState``: a swipe-down dismissal ends with no
    /// flight, and without this the controls that present (disabled while the sheet was open) would stay disabled.
    private(set) var modal: UKHassModalController? {
        didSet {
            guard modal !== oldValue else { return }
            if modal == nil {
                sheetBackgroundPages.forEach { $0.hasSheetOverFloatingActions = false }
                sheetBackgroundPages.removeAll()
            }
            busyState.changed()
        }
    }
    private var sheetBackgroundPages: [UKServerUIPage] = []
    private var modalPresentationID: UUID?
    private var modalToken: UUID?
    private struct HomeAssistantWebAttachment {
        let control: ServerUISettingsControl
        weak var owner: UKServerUIPage?
        weak var provider: (any UKServerUISettingsProvider)?
        weak var detail: UKHomeAssistantWebPageViewController?

        func matches(_ components: [D.Component]) -> Bool {
            components.contains {
                if case .settingsControl(let candidate) = $0, candidate == control { return true }
                return matches($0.childComponents)
            }
        }
    }
    private var homeAssistantWeb: HomeAssistantWebAttachment?
    private struct AdaptivePresentation {
        let id: UUID
        let owner: UKServerUIPage
        var pages: [UKServerUIPage]
    }
    private var adaptive: AdaptivePresentation?
    private var columnSize: CGSize = .zero
    private var columnRegular = false
    private var delegates: [ObjectIdentifier: UKServerUIStackDelegate] = [:]
    private var backdropStore: HouseBackdropStore
    private var backdrop: UKBackdropView?
    private var flyout: UKNavigationFlyoutView?
    private var flyoutOpen = false
    /// Observable stamp for the busy inputs below, read by ``isEnabled(_:from:)``.
    let busyState = UKServerUIBusyState()
    private var modalFlight = false { didSet { if modalFlight != oldValue { busyState.changed() } } }
    /// The push whose animation is running, settled when the stack shows its destination.
    private var navigationMeasurement: NavigationMeasurement?
    private var pending: Pending?
    private var handoff = false { didSet { if handoff != oldValue { busyState.changed() } } }
    private let bag = UKObservationBag()
    /// The tab badges' and tab rules' observations, which outlive a page visit; each run is authored logic (`LogicCost`).
    private let tabBag: UKObservationBag = {
        let bag = UKObservationBag()
        bag.evaluatesAuthoredLogic = true
        return bag
    }()
    private var tabShown: [String: Bool] = [:]
    /// The text each tab's authored badge (`sh.badges@1`) last resolved to; a tab with none, or a count of 0, has no entry.
    private var tabBadges: [String: String] = [:]
    private var accessibilityObservers: UKObserverTokens?
    private var edgePan: UIScreenEdgePanGestureRecognizer?
    private var standaloneSignals: UKDeviceSignals?
    private let needsSignals: Bool
    private let sheetFitNamespace = UUID().uuidString
    private var remoteProviders: [String: ServerUIRemoteSession]
    private var suppliedBedrooms: [String: UKServerUIBedroomProvider]
    private var suppliedCollections: [String: ServerUIRowCollection]
    private let deviceResponder: (any HassServiceResponding)?
    private var canEditBedroom: Bool
    private(set) var deviceProviders: ServerUIDeviceProviders
    /// Resolves an app's artwork URL from its provider id and app id; never an authored URL.
    let remoteArtwork: (String, String) -> URL?
    private let weatherReader: ServerUIWeatherReader?
    private let cameraReader: UKCameraReadProvider?
    /// The id of the resident whose room the room nodes treat as current, if known.
    let roomResidentId: () -> String?
    private static let barHeight = UINavigationBar().sizeThatFits(CGSize(width: 1000, height: 1000)).height
    private var allPages: [UIViewController] {
        var seen: Set<ObjectIdentifier> = []
        return (logicalStacks.values.flatMap { $0 } + (adaptive?.pages ?? []) + (modal?.viewControllers ?? []))
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    /// Parent-owned reporting may attach an explicit recovery UI. The default logs sanitized diagnostics.
    var onError: (UKServerUIRendererError) -> Void = { NSLog("ServerUI %@", $0.description) }
    /// Asks whether a page may be left, and prompts for a discard when its settings or bedroom drafts would be lost.
    var nativeExitGate: UKServerUIExitGate?

    /// Whether a component shows now: the record collections and the room rules both allow it.
    /// - Parameter value: The component to test.
    func componentVisible(_ value: D.Component) -> Bool {
        records.isVisible(value) && bindings.roomVisible(value)
    }

    /// The scope of the repeat cell `view` sits in, or `nil` outside a repeat.
    static func cellScope(of view: UIView?) -> UKServerUICellScope? {
        var current = view
        while let candidate = current {
            if let host = candidate as? UKServerUICellHost { return host.scope }
            current = candidate.superview
        }
        return nil
    }

    /// The repeat item the sending view belongs to, retaining ordinary nonrepeat behavior.
    func deferredRepeatItemClaim(of source: UIView?) -> UKServerUIDeferredRepeatItemClaim<ServerUIRepeatRecordKey> {
        guard let scope = Self.cellScope(of: source) else { return .outsideRepeat }
        return scope.deferredItemTicket().map { .identified($0) } ?? .indeterminate
    }

    /// Runs `body` with the cell of `source` current, restoring any outer cell before returning.
    func withCellScope<T>(of source: UIView?, _ body: @escaping () -> T) -> T {
        let outer = bindings.cell
        bindings.cell = Self.cellScope(of: source) ?? outer
        defer { bindings.cell = outer }
        return body()
    }

    /// The environment authored expressions are evaluated against: entity boxes, the optimistic overlay and the signed-in person.
    func reader(control: JSONValue? = nil, controlValues: [String: JSONValue] = [:], page: UKServerUIPage? = nil) -> UKServerUIReader {
        var reader = UKServerUIReader(bindings: bindings, viewerSource: viewerSource, runner: callRunner,
                                      controlValue: control, controlValues: controlValues)
        if let page {
            reader.arguments = page.presentationID.flatMap { id in navigation.snapshot.presentations.first(where: { $0.id == id })?.arguments(at: page.depth) } ?? [:]
        } else if let page = bindings.activePage {
            reader.arguments = page.presentationID.flatMap { id in navigation.snapshot.presentations.first(where: { $0.id == id })?.arguments(at: page.depth) } ?? [:]
        } else {
            reader.arguments = navigation.snapshot.presentations.last.map { $0.arguments(at: $0.pages.count) } ?? [:]
        }
        reader.localValues = localState.values.mapValues(\.json)
        return reader
    }

    /// The record or bedroom collection registered under `id`, or `nil`.
    /// - Parameter id: The collection's provider id.
    func recordCollection(_ id: String) -> (any UKServerUICollectionSource)? {
        records.collections[id] ?? bindings.bedroomRegistry?.collections[id]
    }

    /// A repeat draws records from its existing source without starting a second request.
    func repeatContent(_ repeatNode: ServerUIRepeat, page: UKServerUIPage? = nil) -> (plan: ServerUIRepeatPlan, values: [JSONValue], awaitsFirstRows: Bool) {
        let (phase, values) = repeatRows(repeatNode, page: page)
        let plan = ServerUIRepeatPlan.make(phase: phase, recordCount: values.count, limit: repeatNode.limit,
                                           placeholderCount: repeatNode.placeholder == nil ? nil : repeatNode.placeholderCount)
        return (plan, values, phase == .loading && values.isEmpty)
    }

    /// The compiler-admitted source identity for records shown by `repeatNode`, or `nil` for an unsupported declaration.
    func repeatRecordIdentity(_ repeatNode: ServerUIRepeat) -> ServerUIRepeatRecordIdentity? {
        guard repeatNode.recordSet == nil,
              case .pipeline(_, let flow)? = publication.document.dataSources.first(where: { $0.id == repeatNode.providerId }) else {
            return nil
        }

        return flow.repeatRecordIdentity(providerId: repeatNode.providerId)
    }

    func repeatPagingIdentity(_ repeatNode: ServerUIRepeat) -> [String]? {
        guard repeatNode.loadMore != nil,
              case .pipeline(_, let flow)? = publication.document.dataSources.first(where: { $0.id == repeatNode.providerId }) else { return nil }
        return flow.paging?.identity ?? (flow.givesRows ? ["id"] : nil)
    }

    func flowCollection(_ id: String, page: UKServerUIPage? = nil) -> ServerUIRowCollection? {
        let caller = page ?? bindings.activePage
        if publication.document.scopedSourceIds.contains(id),
           let presentation = caller?.presentationID.flatMap({ id in navigation.snapshot.presentations.first(where: { $0.id == id }) })
                ?? (caller == nil ? navigation.snapshot.presentations.last : nil) {
            return scopedCollection?(id, presentation.id, presentation.frame(at: caller?.depth ?? presentation.pages.count)) ?? collections[id]
        }
        return collections[id]
    }
    func pipelineKey(_ id: String, page: UKServerUIPage? = nil) -> String {
        let caller = page ?? bindings.activePage
        guard publication.document.scopedSourceIds.contains(id),
              let presentation = caller?.presentationID.flatMap({ id in navigation.snapshot.presentations.first(where: { $0.id == id }) })
                ?? (caller == nil ? navigation.snapshot.presentations.last : nil) else { return id }
        return "\(id):\(presentation.id.uuidString):\(presentation.frame(at: caller?.depth ?? presentation.pages.count))"
    }

    private func repeatRows(_ repeatNode: ServerUIRepeat, page: UKServerUIPage?) -> (ServerUIRowCollection.Phase?, [JSONValue]) {
        switch repeatNode.recordSet {
        case .some(let recordSet):
            guard let weather = bindings.weather[repeatNode.providerId] else { return (.unavailable, []) }
            let (phase, values) = weather.records(recordSet, limit: repeatNode.limit)
            return (phase, values)
        case nil:
            guard let collection = flowCollection(repeatNode.providerId, page: page) else { return (nil, []) }
            let projected = callRunner.engine.store.project(pipelineKey(repeatNode.providerId, page: page), collection.records)
            return (collection.phase, projected)
        }
    }

    /// Runs before UIKit mutates a stack, including the custom interactive edge pop.
    func requestNativeExit(from page: UKServerUIPage, leaving: [UKServerUIPage]? = nil, completion: @escaping () -> Void) {
        let pages = leaving ?? [page]
        let forms = pages.compactMap(\.formView)
        func blockedPage() -> Bool { pages.contains(where: \.blocksRecordExit) || forms.contains(where: \.blocksExit) }
        guard !isBusy, activeAlert == nil, !blockedPage() else { onError(blocked()); return }
        let finish = { [weak self, weak page] in
            guard let self, let page, !self.isBusy, self.activeAlert == nil, !blockedPage() else { return }
            let approved = { [weak self, weak page] in
                guard let self, page != nil, !self.isBusy, self.activeAlert == nil, !blockedPage() else { return }
                do { for form in forms { try form.discard() } }
                catch { self.onError(self.blocked()); return }
                completion()
            }
            if let gate = self.nativeExitGate { gate.request(page, approved) }
            else { approved() }
        }
        if forms.contains(where: \.needsDiscard) { UKDiscardGuard.confirm(from: exitPresenter(for: page), source: .none, onDiscard: finish) }
        else { finish() }
    }

    /// Main-actor UIKit support gate. It does not accept, cache or visibly apply a publication.
    static func preflight(_ publication: ServerUICompositionPublication,
                          collections: [String: ServerUIRowCollection] = [:],
                          records: UKServerUIRecords = .init(),
                          remoteProviders: [String: ServerUIRemoteSession] = [:], store: EntityStore? = nil,
                          formFlowHost: (any ServerUIFormFlowHost)? = nil,
                          accountProvider: (any UKServerUIAccountProvider)? = nil,
                          settingsProviders: [String: any UKServerUISettingsProvider] = [:],
                          shellHeader: UKServerUIShellHeaderSource? = nil) throws {
        try UKServerUIPreflight.validate(publication, collections: collections)
        try UKServerUISettingsProviders.validate(publication.document, providers: settingsProviders)
        try records.validate(publication.document, hasFormFlowHost: formFlowHost != nil)
        if publication.capabilities.contains("sh.shell-header@1"), shellHeader == nil {
            throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/navigation/chrome")
        }
        if let store {
            try UKServerUIRemoteProviders.validate(publication.document, providers: remoteProviders, store: store)
        } else if publication.document.dataSources.contains(where: {
            if case .mediaRemote = $0 { return true }; return false
        }) {
            throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources")
        }
        if accountProvider == nil, publication.document.dataSources.contains(where: {
            if case .profileAccount = $0 { return true }
            return false
        }) {
            throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources")
        }
    }

    /// `backdrop` must already be prepared by the parent's asset/promotion transaction.
    init(publication: ServerUICompositionPublication, context: UKContext, backdrop: HouseBackdropStore,
         collections: [String: ServerUIRowCollection] = [:],
         records: UKServerUIRecords = .init(),
         localState: ServerUILocalState? = nil,
         formFlowHost: (any ServerUIFormFlowHost)? = nil,
         bedroomProviders: [String: UKServerUIBedroomProvider] = [:],
         remoteProviders: [String: ServerUIRemoteSession] = [:],
         deviceResponder: (any HassServiceResponding)? = nil,
         canEditBedroom: Bool = false,
         remoteArtwork: @escaping (String, String) -> URL? = { _, _ in nil },
         roomResidentId: @escaping () -> String? = { nil },
         vacuums: UKServerUIVacuumEnvironment = .init(),
         cameraPool: CameraStreamPool = .shared,
         weatherReader: ServerUIWeatherReader? = nil,
         cameraReader: UKCameraReadProvider? = nil,
         accountProvider: (any UKServerUIAccountProvider)? = nil,
         settingsProviders: [String: any UKServerUISettingsProvider] = [:],
         shellHeader: UKServerUIShellHeaderSource? = nil,
         scheduleStore: (any HassScheduleStoring)? = nil) throws {
        let prepared = try UKServerUIDeviceProviders(sources: publication.document.dataSources, context: context,
            responder: deviceResponder, canEditBedroom: canEditBedroom, bedrooms: bedroomProviders,
            remotes: remoteProviders, collections: collections, retaining: nil)
        try Self.preflight(publication, collections: prepared.collections,
                           records: prepared.bedroomRegistry.addingCollections(to: records), remoteProviders: prepared.remotes,
                           store: context.store, formFlowHost: formFlowHost,
                           accountProvider: accountProvider, settingsProviders: settingsProviders,
                           shellHeader: shellHeader)
        self.settingsProviders = settingsProviders
        if let scheduleStore { self.scheduleStore = scheduleStore }
        else if let store = context.caller as? any HassScheduleStoring { self.scheduleStore = store }
        else {
            var schedules: [HassSchedule] = []
            func visit(_ component: D.Component) {
                if case .scheduleEditor(let editor) = component {
                    let entity = context.store.value(editor.scheduleEntityId)
                    var schedule: HassSchedule?
                    if case .object(var object) = entity?.attributes["schedule"] {
                        if object["id"] == nil && object["schedule_id"] == nil { object["id"] = .string(editor.scheduleId) }
                        schedule = HassSchedule(json: .object(object))
                    }
                    if schedule == nil, case .object(let days) = entity?.attributes["days"] {
                        var object = days.filter { Weekday(rawValue: $0.key) != nil }
                        object["id"] = .string(editor.scheduleId)
                        schedule = HassSchedule(json: .object(object))
                    }
                    if schedule == nil, let blocks = entity?.attributes["blocks"] {
                        schedule = HassSchedule(json: .object(["id": .string(editor.scheduleId), "monday": blocks]))
                    }
                    schedules.append(schedule ?? .init(id: editor.scheduleId))
                }
                component.childComponents.forEach(visit)
            }
            for surface in publication.document.pages.map(\.surface.components) + publication.document.modals.map(\.surface.components) + publication.document.levels.map(\.surface.components) {
                surface.forEach(visit)
            }
            self.scheduleStore = InMemoryHassScheduleStore(schedules: schedules)
        }
        self.formFlowHost = formFlowHost
        self.deviceProviders = prepared.domain
        self.deviceResponder = deviceResponder
        self.canEditBedroom = canEditBedroom
        suppliedBedrooms = bedroomProviders
        suppliedCollections = collections
        self.remoteProviders = remoteProviders
        self.remoteArtwork = remoteArtwork
        self.weatherReader = weatherReader
        self.cameraReader = cameraReader
        try Self.validateWeatherProvider(publication.document, context: context, reader: weatherReader)
        try Self.validateCameraProvider(publication.document, context: context, reader: cameraReader)
        self.roomResidentId = roomResidentId
        for source in publication.document.dataSources {
            if case .camera(_, let configuration) = source, !cameraPool.accepts(configuration.camera(title: "")) {
                throw UKServerUIRendererError(code: .interactionBlocked, pointer: "/document/dataSources")
            }
        }
        self.publication = publication
        self.collections = prepared.collections
        self.records = records
        self.localState = try localState ?? ServerUILocalState(fields: publication.document.localState)
        self.accountProvider = accountProvider
        self.shellHeader = shellHeader
        backdropStore = backdrop
        navigation = try ServerUINavigationState(catalog: ServerUINavigationCatalog(composition: publication.document))
        let environment = context.shell ?? UKShellEnvironment()
        self.environment = environment
        needsSignals = context.shell == nil
        pageContext = context.with {
            $0.surface = .page
            $0.backdrop = backdrop
            $0.shell = environment
        }
        bindings = UKServerUIBindings(sources: publication.document.dataSources, context: pageContext,
                                      bedroomProviders: prepared.bedrooms, bedroomRegistry: prepared.bedroomRegistry,
                                      remoteProviders: prepared.remotes,
                                      deviceProviders: prepared.domain,
                                      vacuums: vacuums, cameraPool: cameraPool, weatherReader: weatherReader, cameraReader: cameraReader)
        try bindings.validateBedroomSources(publication.document.dataSources)
        notificationSource = UKServerUINotificationSource(push: context.push)
        callRunner = UKServerUICallRunner(context: pageContext)
        super.init(nibName: nil, bundle: nil)
        for (id, collection) in collections { collection.publish = { [weak self] rows, change, complete in self?.callRunner.engine.store.sourcePublished(id, rows, change: change, complete: complete) } }
        callRunner.configure(reader: { [weak self] in self?.reader() }, liveReader: { [weak self] in
            guard let self else { return nil }; var reading = self.reader(); reading.live = true; return reading
        }, local: { [weak self] id in self?.localState.values[id].map(Self.actionValue) }, setLocal: { [weak self] id, value in
            guard let self, let value = Self.actionLocal(value) else { return false }
            do { try self.localState.set(value, for: id); return true } catch { return false }
        }, target: { [weak self] id in
            guard let self else { return nil }
            if case .ready(let entity) = self.bindings.entityID(for: id) { return entity }
            return id.contains(".") ? id : nil
        }, revision: { [weak self] in self?.publication.revision ?? 0 }, pipelineKey: { [weak self] id in self?.pipelineKey(id) ?? id }, rows: { [weak self] id in
            guard let self else { return [] }
            if let collection = self.collections[id] { return collection.records }
            let parts = id.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3, let presentation = UUID(uuidString: parts[1]), let frame = Int(parts[2]) else { return [] }
            return self.scopedCollection?(parts[0], presentation, frame)?.records ?? []
        }, refresh: { [weak self] target in
            guard let self else { return }
            if let id = target["sourceId"]?.string { await self.flowCollection(id, page: self.bindings.activePage)?.refresher?() }
            else if let id = target["providerId"]?.string { try await self.records.collections[id]?.load() }
        }, navigate: { [weak self] action in
            guard let self, let page = self.allPages.first(where: { $0.view.window != nil }) as? UKServerUIPage,
                  let navigation = UKServerUIActionHost.navigation(action) else { return }
            try? self.perform(navigation, from: page)
        })
        tabBag.logicTally = bindings.logicTally
        bindings.readerProvider = { [unowned self] in self.reader() }
        bindings.flowCollection = { [weak self] in self?.flowCollection($0) }
        bindings.pipelineKey = { [weak self] in self?.pipelineKey($0) ?? $0 }
        nativeExitGate = .init(blocksExit: { [weak self] page in
            guard let self else { return true }
            return self.attachedSettingsProviders(from: page).contains(where: \.blocksExit)
                || self.attachedBedroomDrafts(from: page).contains(where: \.blocksExit)
        }, request: { [weak self] page, completion in
            self?.requestSettingsExit(from: page, completion: completion)
        }, canDiscard: { [weak self] page in
            guard let self else { return false }
            return self.attachedSettingsProviders(from: page).filter(\.blocksExit).allSatisfy(\.canDiscard)
                && self.attachedBedroomDrafts(from: page).filter(\.blocksExit).allSatisfy(\.canDiscard)
        })
        overrideUserInterfaceStyle = .dark
        // The cached publication's user is known before the socket answers, so rules on the viewer's id resolve at the first frame.
        if let session = context.session, let connection = context.connection {
            viewerSource.seed(userID: session.cachedPublicationUserID(for: connection))
        }
    }

    private static func actionValue(_ value: ServerUICompositionDocument.LocalValue) -> JSONValue {
        switch value { case .string(let value): .string(value); case .boolean(let value): .bool(value); case .number(let value): .number(value) }
    }
    private static func actionLocal(_ value: JSONValue) -> ServerUICompositionDocument.LocalValue? {
        switch value { case .string(let value): .string(value); case .bool(let value): .boolean(value); case .number(let value): .number(value); default: nil }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Must run before durable promotion when an existing host is active; a build is not acceptance.
    func validateUpdate(_ candidate: ServerUICompositionPublication,
                        collections nextCollections: [String: ServerUIRowCollection]? = nil,
                        records nextRecords: UKServerUIRecords? = nil,
                        formFlowHost nextFormFlowHost: (any ServerUIFormFlowHost)? = nil,
                        settingsProviders nextSettings: [String: any UKServerUISettingsProvider]? = nil,
                        bedroomProviders nextBedrooms: [String: UKServerUIBedroomProvider]? = nil,
                        remoteProviders nextRemotes: [String: ServerUIRemoteSession]? = nil,
                        canEditBedroom nextCanEditBedroom: Bool? = nil) throws {
        try Self.validateWeatherProvider(candidate.document, context: pageContext, reader: weatherReader)
        try Self.validateCameraProvider(candidate.document, context: pageContext, reader: cameraReader)
        let prepared = try prepareDeviceProviders(candidate, collections: nextCollections, bedrooms: nextBedrooms, remotes: nextRemotes,
                                                  canEditBedroom: nextCanEditBedroom)
        let replacementRecords = nextRecords ?? records
        let replacementFormFlowHost = nextFormFlowHost ?? formFlowHost
        let replacesRecords = replacementRecords.identity != records.identity
        let replacementSettings = nextSettings ?? settingsProviders
        let replacesSettings = replacementSettings.keys.contains { settingsProviders[$0] !== replacementSettings[$0] }
            || settingsProviders.keys.contains { replacementSettings[$0] == nil }
        let replacesCollections = nextCollections.map { next in
            next.keys.contains { suppliedCollections[$0] !== next[$0] }
                || suppliedCollections.keys.contains { next[$0] == nil }
        } ?? false
        try Self.preflight(candidate, collections: prepared.collections,
                           records: prepared.bedroomRegistry.addingCollections(to: replacementRecords), remoteProviders: prepared.remotes,
                           store: pageContext.store, formFlowHost: replacementFormFlowHost,
                           accountProvider: accountProvider, settingsProviders: replacementSettings,
                           shellHeader: shellHeader)
        guard candidate.document.id == publication.document.id, candidate.publisherId == publication.publisherId else {
            throw UKServerUIRendererError(code: .differentDocument, pointer: "/document/id")
        }

        let callAlert = activeAlert === authoredCallAlert ? activeAlert : nil
        guard !isBusy, !flyoutOpen, flyout?.isBlockingTouches != true,
              activeAlert == nil || callAlert != nil else { throw blocked() }
        if candidate.document != publication.document || replacesSettings || replacesCollections,
           settingsProviders.values.contains(where: \.protectsPublication) {
            throw blocked("/document/dataSources")
        }
        if candidate.document != publication.document || replacesRecords, records.hasPendingIntent { throw blocked("/document/dataSources") }
        let pages = allPages
        if replacesRecords, pages.contains(where: { ($0 as? UKServerUIPage)?.formView?.session != nil }) {
            throw blocked("/document/form")
        }
        for case let page as UKServerUIPage in pages where page.presentationID == nil {
            let old = publication.document.pages.first { $0.id == page.surfaceID }
            let new = candidate.document.pages.first { $0.id == page.surfaceID }
            if old?.navigation != new?.navigation || old?.columnPlaceholder != new?.columnPlaceholder
                || old?.standaloneColumns != new?.standaloneColumns || old?.columnsOnDemand != new?.columnsOnDemand { throw blocked("/document/pages") }
        }
        if pages.contains(where: {
            guard let page = $0 as? UKServerUIPage else { return false }
            return page.blocksShellPublication(ignoring: callAlert ?? (homeAssistantWeb?.detail == nil ? nil : modal))
        }) { throw blocked("/document/localState") }
        for case let page as UKServerUIPage in pages {
            if let form = page.formView, let definition = form.definition, form.session != nil {
                let surfaces = candidate.document.surfaces
                let replacement = surfaces.first { $0.id == page.surfaceID }?.components.compactMap { node -> D.Form? in
                    if case .form(let form) = node, form.node.id == definition.node.id { return form }
                    return nil
                }.first
                if replacement != definition { throw blocked("/document/form") }
            }
        }
        do { try localState.validateReplacement(candidate.document.localState) }
        catch { throw blocked("/document/localState") }
        try bindings.validateBedroomSources(candidate.document.dataSources, providers: prepared.bedrooms, registry: prepared.bedroomRegistry)
        if let nextRemotes {
            for (id, provider) in remoteProviders where nextRemotes[id] !== provider && provider.hasInteraction {
                throw blocked("/document/dataSources")
            }
        }
        for (id, provider) in bindings.bedroomProviders
            where prepared.bedrooms[id]?.identity != provider.identity && (provider.protectsPublication || hasFocusedBedroomInput) {
            throw blocked("/document/dataSources")
        }
        if candidate.document != publication.document, deviceProviders.protectsPublication {
            throw blocked("/document/dataSources")
        }
        // A draft, delayed schedule write or optimistic echo must not lose its source, control or attachment.
        if candidate.document != publication.document,
           bindings.bedroomProviders.values.contains(where: \.protectsPublication) || hasFocusedBedroomInput {
            throw blocked("/document")
        }
        if notificationSource.pendingNode != nil { throw blocked("/document/pages") }
        if navigation.snapshot.selection == .initial, !candidate.document.navigation.tabs.isEmpty {
            throw blocked("/document/navigation/initialTabId")
        }

        try bindings.validateReplacement(candidate.document.dataSources)
        if candidate.document != publication.document,
           bindings.climates.values.contains(where: \.hasPendingIntent) {
            throw blocked("/document/pages")
        }
        if bindings.roomVisits?.pendingCount ?? 0 > 0, candidate.document != publication.document {
            throw blocked("/document/dataSources")
        }
        let nextSurfaces = candidate.document.surfaces
        for surface in publication.document.surfaces {
            for (index, component) in surface.components.enumerated() where bindings.roomHasPendingCommand(component) {
                // Keep the command's containing layout attached without freezing unrelated page copy.
                guard let next = nextSurfaces.first(where: { $0.id == surface.id }),
                      next.components.indices.contains(index), next.components[index] == component else {
                    throw blocked("/document/dataSources")
                }
            }
        }
        let nextRemoteAttachments = UKServerUIRemoteProviders.attachments(candidate.document)
        for (sourceID, attachments) in UKServerUIRemoteProviders.attachments(publication.document) {
            if bindings.remotes[sourceID]?.hasInteraction == true, attachments != nextRemoteAttachments[sourceID] {
                throw blocked("/document/dataSources")
            }
        }
        try validateActionRebindings(candidate.document)
        try validateHomeRebindings(candidate.document)
        // A map gesture, draft, report route or pending command keeps its exact attachment and ancestors.
        // Rejecting the affected surface edit is deliberately stricter than silently losing its interaction state.
        for surface in publication.document.surfaces {
            func pinned(_ components: [D.Component]) -> Bool {
                components.contains {
                    if case .vacuum(let value) = $0 { return bindings.vacuums[value.sourceId]?.isPinned == true }
                    return pinned($0.childComponents)
                }
            }
            if pinned(surface.components) {
                let next = (candidate.document.surfaces).first { $0.id == surface.id }
                if next != surface { throw blocked("/document/pages") }
            }
        }
        let nextCameras = cameraAttachments(candidate.document)
        for (id, attachment) in cameraAttachments(publication.document) where nextCameras[id] != attachment {
            if bindings.cameras[attachment.sourceID]?.hasPendingIntent == true { throw blocked("/document/dataSources") }
        }
        // Presentation options are immutable in the canonical modal. Never approximate an active policy edit.
        for current in navigation.snapshot.presentations {
            let old = publication.document.modals.first { $0.id == current.modalID }
            let next = candidate.document.modals.first { $0.id == current.modalID }
            if let next, old?.presentation != next.presentation { throw blocked("/document/modals") }
        }
    }

    /// Runs before adoption, including replacement publications; missing reads cannot replace a last-good page.
    private static func validateWeatherProvider(_ document: D, context: UKContext, reader: ServerUIWeatherReader?) throws {
        for (index, source) in document.dataSources.enumerated() {
            guard case .homeWeather(_, let configuration) = source else { continue }
            let available = reader.map { $0.entityIds.contains(configuration.weatherEntityId) } ?? (context.connection != nil)
            guard available else {
                throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources/\(index)")
            }
        }
    }

    private static func validateCameraProvider(_ document: D, context: UKContext, reader: UKCameraReadProvider?) throws {
        for (index, source) in document.dataSources.enumerated() {
            guard case .camera(_, let configuration) = source else { continue }
            guard reader?.accepts(configuration) ?? (context.connection != nil) else {
                throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources/\(index)")
            }
        }
    }

    private var hasFocusedBedroomInput: Bool {
        func focused(_ view: UIView) -> Bool { view.isFirstResponder || view.subviews.contains(where: focused) }
        return isViewLoaded && !bindings.bedroomProviders.isEmpty && focused(view)
    }

    private func validateActionRebindings(_ candidate: D) throws {
        func targets(_ document: D) -> [String: D.PowerAction] {
            var targets: [String: D.PowerAction] = [:]
            func groups(_ groups: [D.ChromeGroup]) {
                for item in groups.flatMap(\.items) {
                    if case .button(let button) = item, case .domain(let action) = button.action {
                        targets["chrome." + button.id] = action
                    }
                }
            }
            func components(_ nodes: [D.Component]) {
                for node in nodes {
                    for action in node.ownActions {
                        if case .domain(let action) = action { targets["node." + node.node.id] = action }
                    }
                    components(node.childComponents)
                }
            }
            groups(document.navigation.chrome.groups)
            for surface in document.surfaces {
                components(surface.components)
                if case .replace(let value) = surface.toolbar { groups(value) }
            }
            return targets
        }
        let next = targets(candidate)
        for (id, action) in targets(publication.document) where next[id] != action {
            if bindings.hasPendingDomainIntent(action.sourceId) { throw blocked("/document/dataSources") }
        }
        let nextDevices = deviceControls(candidate)
        let sourceChanged = candidate.dataSources != publication.document.dataSources
        for (id, attachment) in deviceControls(publication.document) where nextDevices[id] != attachment || sourceChanged {
            if bindings.devices[attachment.control.sourceId]?.hasPendingIntent == true { throw blocked("/document/dataSources") }
            let pages = allPages
            for page in pages.compactMap({ $0 as? UKServerUIPage }) {
                if let atom = page.nodes[id]?.view as? UKServerUIRoomDeviceAtom,
                   atom.hasLocalEdits || atom.hasFocusedControl { throw blocked("/document/pages") }
            }
        }
        let nextDials = dialControls(candidate)
        for (id, attachment) in dialControls(publication.document)
            where nextDials[id] != attachment || sourceChanged {
            let interacting = allPages.compactMap { $0 as? UKServerUIPage }.contains { page in
                guard page.surfaceID == attachment.surfaceID else { return false }
                return switch attachment.control {
                case .authored:
                    (page.nodes[id]?.view as? UKServerUIDialControl)?.dial.isEditing == true
                case .bedSideTarget:
                    (page.nodes[id]?.view as? UKServerUIBedroomControl)?.hasTargetInteraction == true
                }
            }
            let temperatureInFlight: Bool
            switch attachment.control {
            case .authored(let control):
                temperatureInFlight = control.temperatureCommand
                    .flatMap { bindings.climates[$0.sourceId] }?.hasPendingIntent == true
            case .bedSideTarget:
                temperatureInFlight = false
            }
            if callRunner.isBusy(node: id) || interacting || temperatureInFlight { throw blocked("/document/pages") }
        }
    }

    private enum DialDefinition: Equatable {
        case authored(ServerUIDialControl)
        case bedSideTarget(ServerUIDialBedSideTarget)
    }

    private struct DialAttachment: Equatable {
        let surfaceID: String
        let control: DialDefinition
    }

    private func dialControls(_ document: D) -> [String: DialAttachment] {
        var result: [String: DialAttachment] = [:]
        func visit(_ components: [D.Component], surfaceID: String) {
            for component in components {
                switch component {
                case .dialControl(let control):
                    result[control.node.id] = .init(surfaceID: surfaceID, control: .authored(control))
                case .dialBedSideTarget(let control):
                    result[control.node.id] = .init(surfaceID: surfaceID, control: .bedSideTarget(control))
                default: break
                }
                visit(component.childComponents, surfaceID: surfaceID)
            }
        }
        for surface in document.surfaces {
            visit(surface.components, surfaceID: surface.id)
        }
        return result
    }

    private struct DeviceAttachment: Equatable {
        let surfaceID: String
        let control: ServerUIRoomDeviceControl
    }

    private func deviceControls(_ document: D) -> [String: DeviceAttachment] {
        var result: [String: DeviceAttachment] = [:]
        func visit(_ components: [D.Component], surfaceID: String) {
            for component in components {
                switch component {
                case .roomDeviceControl(let control):
                    result[control.node.id] = DeviceAttachment(surfaceID: surfaceID, control: control)
                default: break
                }
                visit(component.childComponents, surfaceID: surfaceID)
            }
        }
        for surface in document.surfaces { visit(surface.components, surfaceID: surface.id) }
        return result
    }

    private struct CameraAttachment: Equatable {
        let surfaceID: String
        let sourceID: String
        let ancestry: [String]
        let component: D.Component
    }

    private func cameraAttachments(_ document: D) -> [String: CameraAttachment] {
        var result: [String: CameraAttachment] = [:]
        func visit(_ components: [D.Component], surfaceID: String, ancestry: [String]) {
            for component in components {
                visit(component.childComponents, surfaceID: surfaceID, ancestry: ancestry + [component.node.id])
                let source: String
                switch component {
                case .cameraTile(let value): source = value.sourceId
                case .cameraVideo(let value): source = value.sourceId
                case .cameraControls(let value): source = value.sourceId
                case .cameraViewer(let value): source = value.sourceId
                default: continue
                }
                result[component.node.id] = .init(surfaceID: surfaceID, sourceID: source, ancestry: ancestry, component: component)
            }
        }
        for surface in document.surfaces {
            visit(surface.components, surfaceID: surface.id, ancestry: [])
        }
        return result
    }

    private struct HomeAttachment: Equatable {
        let surfaceID: String
        let path: [String]
        let component: D.Component
        var sourceID: String {
            switch component {
            case .weatherPanel(let panel): panel.sourceId
            default: ""
            }
        }
    }

    private func validateHomeRebindings(_ candidate: D) throws {
        func attachments(_ document: D) -> [String: HomeAttachment] {
            var result: [String: HomeAttachment] = [:]
            func visit(_ components: [D.Component], surfaceID: String, path: [String] = []) {
                for (index, component) in components.enumerated() {
                    let path = path + ["\(component.node.id):\(index)"]
                    switch component {
                    case .weatherPanel:
                        result[component.node.id] = .init(surfaceID: surfaceID, path: path, component: component)
                    default: break
                    }
                    visit(component.childComponents, surfaceID: surfaceID, path: path)
                }
            }
            for surface in document.surfaces {
                visit(surface.components, surfaceID: surface.id)
            }
            return result
        }
        let controllers = stacks.values.flatMap(\.viewControllers) + (modal?.viewControllers ?? [])
        let interacting = Set(controllers.compactMap { $0 as? UKServerUIPage }.flatMap { page in
            page.nodes.values.compactMap { entry -> String? in
                // Visible weather policies are immutable until Shell can migrate paging/focus state.
                if let panel = entry.view as? UKServerUIWeatherPanel, panel.window != nil { return panel.definition.sourceId }
                return nil
            }
        })
        let nextSources = Dictionary(uniqueKeysWithValues: candidate.dataSources.map { ($0.id, $0) })
        for id in interacting where bindings.definitions[id] != nextSources[id] {
            throw blocked("/document/dataSources")
        }
        let next = attachments(candidate)
        for (id, current) in attachments(publication.document) where current != next[id] {
            if interacting.contains(current.sourceID) {
                throw blocked("/document/dataSources")
            }
        }
    }

    /// Reconciles only a durably accepted candidate. Unchanged page/node/action-model identities are retained.
    func apply(publication candidate: ServerUICompositionPublication, backdrop: HouseBackdropStore,
               collections nextCollections: [String: ServerUIRowCollection]? = nil,
               records nextRecords: UKServerUIRecords? = nil,
               formFlowHost nextFormFlowHost: (any ServerUIFormFlowHost)? = nil,
               settingsProviders nextSettings: [String: any UKServerUISettingsProvider]? = nil,
               bedroomProviders nextBedrooms: [String: UKServerUIBedroomProvider]? = nil,
               remoteProviders nextRemotes: [String: ServerUIRemoteSession]? = nil,
               canEditBedroom nextCanEditBedroom: Bool? = nil) throws {
        if candidate == publication, backdrop === backdropStore, nextRecords == nil, nextFormFlowHost == nil,
           nextBedrooms == nil, nextRemotes == nil,
           nextCanEditBedroom == nil, nextSettings == nil, nextCollections == nil { return }
        try validateUpdate(candidate, collections: nextCollections, records: nextRecords,
                           formFlowHost: nextFormFlowHost, settingsProviders: nextSettings,
                           bedroomProviders: nextBedrooms, remoteProviders: nextRemotes,
                           canEditBedroom: nextCanEditBedroom)
        let prepared = try prepareDeviceProviders(candidate, collections: nextCollections, bedrooms: nextBedrooms, remotes: nextRemotes,
                                                  canEditBedroom: nextCanEditBedroom)
        let previousPresentations = navigation.snapshot.presentations
        try navigation.apply(catalog: ServerUINavigationCatalog(composition: candidate.document))
        for old in previousPresentations {
            let next = navigation.snapshot.presentations.first { $0.id == old.id }
            if next?.arguments != old.arguments { detachPresentationFrame?(old.id, 0) }
            for (depth, _) in old.frames {
                let replaced = depth > 0 && ((next?.pages.indices.contains(depth - 1) != true || next?.pages[depth - 1] != old.pages[depth - 1])
                    || next?.frames[depth] != old.frames[depth]
                )
                if replaced { detachPresentationFrame?(old.id, depth) }
            }
            if next == nil { detachPresentation?(old.id) }
        }
        try localState.apply(candidate.document.localState)
        if let nextRecords { records = nextRecords }
        if let nextFormFlowHost { formFlowHost = nextFormFlowHost }
        if let nextSettings { settingsProviders = nextSettings }
        if let nextCollections { suppliedCollections = nextCollections }
        if let nextRemotes { remoteProviders = nextRemotes }
        if let nextBedrooms { suppliedBedrooms = nextBedrooms }
        if let nextCanEditBedroom { canEditBedroom = nextCanEditBedroom }
        deviceProviders = prepared.domain
        collections = prepared.collections
        for (id, collection) in collections { collection.publish = { [weak self] rows, change, complete in self?.callRunner.engine.store.sourcePublished(id, rows, change: change, complete: complete) } }
        bindings.install(prepared)
        bindings.apply(candidate.document.dataSources)
        let backgroundChanged = publication.document.theme.background != candidate.document.theme.background
        publication = candidate
        if backdrop !== backdropStore {
            backdropStore = backdrop
            if isViewLoaded { installBackdrop() }
        } else if backgroundChanged, isViewLoaded {
            installBackdrop()
        }

        if isViewLoaded {
            observeTabVisibility()
            reconcile(animated: false, updateBodies: true)
        }
    }

    private func prepareDeviceProviders(_ candidate: ServerUICompositionPublication,
                                        collections: [String: ServerUIRowCollection]? = nil,
                                        bedrooms: [String: UKServerUIBedroomProvider]? = nil,
                                        remotes: [String: ServerUIRemoteSession]? = nil,
                                        canEditBedroom nextCanEditBedroom: Bool? = nil) throws -> UKServerUIDeviceProviders {
        try UKServerUIDeviceProviders(sources: candidate.document.dataSources, context: pageContext,
            responder: deviceResponder, canEditBedroom: nextCanEditBedroom ?? canEditBedroom, bedrooms: bedrooms ?? suppliedBedrooms,
            remotes: remotes ?? remoteProviders, collections: collections ?? suppliedCollections, retaining: deviceProviders,
            retainingBedrooms: bindings.bedroomRegistry)
    }

    // MARK: - Native shell

    /// Artwork comes from the same retained remote descriptor as its controls, never an authored URL.
    func artworkURL(providerID: String, appID: String) -> URL? {
        if let supplied = remoteArtwork(providerID, appID) { return supplied }
        guard let connection = pageContext.connection,
              pageContext.session?.isCurrentConnection(connection) == true,
              let path = remoteProviders[providerID]?.controller.config.apps.first(where: { $0.id == appID })?.imagePath else { return nil }
        return connection.server.url(path)
    }

    /// Navigation accepts the tap before its immutable visit command starts; dismissal never cancels the command.
    func activateRoom(_ destination: D.RoomDestination, sourceId: String, from page: UKServerUIPage, source: UIView) throws {
        guard !isBusy, activeAlert == nil,
              case .roomNavigation(_, let configuration) = bindings.definitions[sourceId],
              configuration.items.contains(destination), bindings.roomVisible(destination.visibility) else {
            throw blocked("/document/dataSources")
        }
        try perform(destination.action, from: page, source: source)
        if let call = ServerUIRooms.visitCall(destination, configuration: configuration) {
            guard let visits = bindings.roomVisits else {
                onError(UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources"))
                return
            }
            visits.record(call) { [weak self] _ in
                self?.onError(UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources"))
            }
        }
    }

    /// Installs the tab controller, backdrop, observers and first reconciliation, and starts loading the signed-in user.
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UKBackdropView.base
        installBackdrop()
        addChild(tabController)
        tabController.view.frame = view.bounds
        tabController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tabController.view.backgroundColor = .clear
        tabController.view.isOpaque = false
        tabController.delegate = self
        view.addSubview(tabController.view)
        tabController.didMove(toParent: self)
        let flyout = UKNavigationFlyoutView(shell: environment, onDismiss: { [weak self] in self?.closeMenu() },
                                           onSelect: { [weak self] id in self?.selectFromMenu(id) })
        flyout.frame = view.bounds
        flyout.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(flyout)
        self.flyout = flyout
        let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgePanned(_:)))
        pan.edges = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
        pan.delegate = self
        view.addGestureRecognizer(pan)
        edgePan = pan
        if needsSignals { standaloneSignals = UKDeviceSignals(view: view, environment: environment) }
        accessibilityObservers = UKObserverTokens(environment.observeAccessibilitySettings())
        bag.observe { [weak self] in
            guard let self else { return }
            _ = self.environment.windowFold
            _ = self.environment.inVerticalBar
            self.updateStyle()
        }
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (host: UKServerUIRenderer, _) in
            host.updateStyle()
            host.bindings.appState.updateWindow(size: host.view.bounds.size, traits: host.traitCollection)
        }
        if let connection = pageContext.connection {
            Task { [weak self] in
                guard let self else { return }
                await self.viewerSource.load(from: connection)
            }
        }
        observeTabVisibility()
        reconcile(animated: false, updateBodies: false)
    }

    /// Keeps the shell environment's canvas and the backdrop window in step with the view's size.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        standaloneSignals?.refresh()
        let canvas = view.bounds.size
        bindings.appState.updateWindow(size: canvas, traits: traitCollection)
        if environment.canvas != canvas {
            environment.canvas = canvas
            backdropStore.setWindow(canvas, scale: Double(traitCollection.displayScale))
        }
        let cap = HeaderEdgeFade.edgeCap(statusTop: view.safeAreaInsets.top.rounded(), barHeight: Self.barHeight,
                                        barIsRail: environment.inVerticalBar)
        if environment.headerEdgeCap != cap { environment.headerEdgeCap = cap }
        updateStyle()
        if columnSize != view.bounds.size || columnRegular != (traitCollection.horizontalSizeClass == .regular) {
            columnGeometryChanged()
        }
    }

    private func installBackdrop() {
        let store: HouseBackdropStore?
        switch publication.document.theme.background {
        case .solid: store = nil
        case .downloaded: store = backdropStore
        }
        // A changed backdrop rebinds the one view, so its photo cross-fades instead of the view being replaced.
        if let backdrop {
            backdrop.rebind(store: store)
            return
        }
        let view = UKBackdropView(store: store, shell: environment)
        view.frame = self.view.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.view.insertSubview(view, at: 0)
        backdrop = view
    }

    private func updateStyle() {
        let style = ShellNavigationStyle.resolve(isRegularWidth: traitCollection.horizontalSizeClass == .regular,
                                                 hasHinge: environment.windowFold.hinge != nil)
        let chrome = ShellChrome.resolve(style: style, inVerticalBar: environment.inVerticalBar)
        if environment.style != style { environment.style = style }
        if environment.chrome != chrome { environment.chrome = chrome }
        edgePan?.isEnabled = chrome.edgeSwipe
        // The tab bar is never hidden for style: a regular-width window gets the system's top bar (`.tabBar`, never the sidebar).
        if UKGlassEra.hasIOS18, #available(iOS 18.0, *), tabController.mode != .tabBar { tabController.mode = .tabBar }
        setTabBarHidden(publication.document.navigation.tabs.isEmpty || selectedPageHidesTabs, animated: false)
        if !chrome.showsMenuButton, flyoutOpen { closeMenu() }
        // The top tab bar has no way to open the flyout, so its off-screen rows and Close target stay out of the accessibility tree.
        let flyoutGone = style == .topTabBar
        if let flyout, flyout.isHidden != flyoutGone { flyout.isHidden = flyoutGone }
    }

    // MARK: - Keyed controller reconciliation

    private func reconcile(animated: Bool, updateBodies: Bool) {
        let previous = allPages.compactMap { $0 as? UKServerUIPage }
        defer { retireRemovedBedroomDrafts(previous) }
        let snapshot = navigation.snapshot
        let roots: [ServerUINavigationState.Root] = publication.document.navigation.tabs.isEmpty
            ? [.initial] : publication.document.navigation.tabs.map { .tab($0.id) }
        for root in roots {
            guard let path = snapshot.stacks[root] else { continue }
            let nav = stacks[root] ?? makeStack()
            stacks[root] = nav
            sync(nav, path: path, root: root, presentation: nil, animated: animated, updateBodies: updateBodies)
            if case .tab(let id) = root, let tab = publication.document.navigation.tabs.first(where: { $0.id == id }) {
                applyTabItem(tab, to: nav.tabBarItem)
            }
        }
        let controllers = roots.filter(isRootShown).compactMap { stacks[$0] }
        if tabController.viewControllers != controllers { tabController.setViewControllers(controllers, animated: false) }
        if let selected = stacks[snapshot.selection], tabController.selectedViewController !== selected {
            // A tab switch is a cut: the content swaps with no transition (`.agents/design/motion.md` section 4.1).
            UIView.performWithoutAnimation { tabController.selectedViewController = selected }
        }
        let removed = stacks.keys.filter { !roots.contains($0) }
        for key in removed {
            if let nav = stacks.removeValue(forKey: key) { delegates.removeValue(forKey: ObjectIdentifier(nav)) }
            logicalStacks.removeValue(forKey: key)
        }
        if let adaptive {
            if let current = snapshot.presentations.first(where: { $0.id == adaptive.id }),
               let nav = stacks[current.root] {
                sync(nav, path: [current.modalID] + current.pages, root: current.root,
                     presentation: current.id, animated: animated, updateBodies: updateBodies)
            } else { removeAdaptive(dismissState: false) }
        }
        if let current = snapshot.presentations.first(where: { $0.id == modalPresentationID }), let modal {
            sync(modal, path: [current.modalID] + current.pages, root: current.root,
                 presentation: current.id, animated: animated, updateBodies: updateBodies)
        } else if let modal {
            // A publication removed an unguarded modal or its presenting path.
            modalFlight = true
            modal.dismiss(animated: animated) { [weak self] in self?.finishDismissal() }
        }
        refreshNavigation()
        updateStyle()
        updateFlyout()
    }

    private func makeStack() -> UINavigationController {
        let nav = UKServerUIStack()
        nav.requestPop = { [weak self, weak nav] leaving, completion in
            guard let self, let page = nav?.topViewController as? UKServerUIPage else { return }
            self.requestNativeExit(from: page, leaving: leaving.compactMap { $0 as? UKServerUIPage }, completion: completion)
        }
        UKNavigationBarStyle.apply(to: nav.navigationBar, large: true)
        nav.view.backgroundColor = .clear
        nav.view.isOpaque = false
        let delegate = UKServerUIStackDelegate(navigation: nav, renderer: self)
        delegates[ObjectIdentifier(nav)] = delegate
        nav.delegate = delegate
        return nav
    }

    private func sync(_ nav: UINavigationController, path: [String], root: ServerUINavigationState.Root,
                      presentation: UUID?, animated: Bool, updateBodies: Bool) {
        let modalDefinition = navigation.snapshot.presentations.first(where: { $0.id == presentation }).flatMap { instance in
            publication.document.modals.first { $0.id == instance.modalID }
        }
        let inherited: [D.ChromeGroup]
        if presentation != nil, let modalDefinition, case .replace(let groups) = modalDefinition.surface.toolbar {
            inherited = groups
        } else { inherited = publication.document.navigation.chrome.groups }
        let close = presentation == nil ? nil : modalDefinition?.presentation.close
        let context = pageContext.with { $0.surface = presentation == nil ? .page : .sheet }
        let existing: [UIViewController] = presentation == nil ? logicalStacks[root] ?? [] :
            presentation == adaptive?.id ? adaptive?.pages ?? [] : nav.viewControllers
        if let presentation {
            for (depth, page) in existing.enumerated() where depth > 0 {
                if let page = page as? UKServerUIPage, page.surfaceID != path[depth < path.count ? depth : 0],
                   (depth >= path.count || page.frameWasModal) {
                    detachPresentationFrame?(presentation, depth)
                }
            }
        }
        let weatherModeScope = (existing.first as? UKServerUIPage)?.weatherModeScope
            ?? (modalDefinition?.presentation.scopesWeatherMode == true ? UKServerUIWeatherModeScope() : nil)
        var desired: [UIViewController] = []
        for (depth, id) in path.enumerated() {
            let surface = presentation != nil && depth == 0 ? modalDefinition?.surface
                : publication.document.pages.first(where: { $0.id == id })?.surface
                    ?? publication.document.levels.first(where: { $0.id == id })?.surface
                    ?? publication.document.modals.first(where: { $0.id == id })?.surface
            // A sheet's content carries its own subtitle, whether it is the root or pushed inside another sheet (`sh.sheet-modal-push@1`).
            let subtitle = presentation == nil ? nil : depth == 0 ? modalDefinition?.presentation.subtitle
                : publication.document.modals.first { $0.id == id }?.presentation.subtitle
            guard let surface else {
                // The catalog and the navigation diverged: keep the last good stacks rather than trap.
                onError(UKServerUIRendererError(code: .differentDocument, pointer: "/document/pages"))
                return
            }
            if depth < existing.count, let page = existing[depth] as? UKServerUIPage,
               page.surfaceID == id, desired.count == depth {
                let current = navigation.snapshot.presentations.first { $0.id == presentation }
                let arguments = depth == 0 ? current?.arguments : current?.frames[depth]
                if let prior = page.frameArguments, prior != arguments { detachPresentationFrame?(presentation!, depth) }
                page.frameArguments = arguments
                if updateBodies {
                    page.update(surface, inheritedGroups: inherited, close: close,
                                authoredSheetSubtitle: subtitle)
                }
                desired.append(page)
            } else {
                let page = UKServerUIPage(surface: surface, context: context, root: root, presentationID: presentation,
                    depth: depth, inheritedGroups: inherited, close: close, renderer: self,
                    columnPlaceholder: presentation == nil ? publication.document.pages.first { $0.id == id }?.columnPlaceholder : nil,
                    weatherModeScope: weatherModeScope,
                    authoredSheetSubtitle: subtitle)
                page.frameWasModal = publication.document.modals.contains { $0.id == id }
                let current = navigation.snapshot.presentations.first { $0.id == presentation }
                page.frameArguments = depth == 0 ? current?.arguments : current?.frames[depth]
                desired.append(page)
            }
        }
        if presentation == nil {
            logicalStacks[root] = desired.compactMap { $0 as? UKServerUIPage }
            arrangeColumns(nav, pages: logicalStacks[root] ?? [], animated: animated)
            return
        }
        if presentation == adaptive?.id {
            adaptive?.pages = desired.compactMap { $0 as? UKServerUIPage }
            placeAdaptive()
            return
        }
        if let web = homeAssistantWeb, let detail = web.detail, nav.topViewController === detail {
            if let owner = web.owner, desired.last === owner, web.matches(owner.definition.components),
               let provider = web.provider, provider.isCurrentSession, settingsProvider(for: web.control.sourceId) === provider {
                desired.append(detail)
            } else {
                homeAssistantWeb = nil
            }
        }
        if nav.viewControllers != desired {
            nav.setViewControllers(desired, animated: animated && nav.view.window != nil && !nav.viewControllers.isEmpty)
        }
    }

    private func refreshNavigation() {
        allPages.compactMap { $0 as? UKServerUIPage }.forEach { $0.refreshNavigation() }
    }

    private func arrangeColumns(_ nav: UINavigationController, pages: [UKServerUIPage], animated: Bool) {
        let wide = SplitPolicy.allowsSplit(size: nav.view.bounds.size, isRegularWidth: nav.traitCollection.horizontalSizeClass == .regular)
        var hostIndex: Int?
        if wide {
            for (index, page) in pages.enumerated() {
                let config = publication.document.pages.first { $0.id == page.surfaceID }
                if config?.navigation == .stack { hostIndex = nil }
                else if hostIndex == nil || config?.standaloneColumns == true { hostIndex = index }
            }
        }
        let host = hostIndex.map { pages[$0] }
        // Each page drops the header items it hides; the columns share the host's one bar, so there the page opened last decides.
        for page in pages { page.chromeHides = publication.document.pages.first { $0.id == page.surfaceID }?.hides }
        if let host, let last = pages.last, last !== host {
            host.chromeHides = publication.document.pages.first { $0.id == last.surfaceID }?.hides
        }
        for page in pages where page !== host { page.columns?.setWide(false) }
        if let index = hostIndex, let host {
            host.loadViewIfNeeded()
            let prefix: [UIViewController] = Array(pages.prefix(index + 1))
            let onDemand = publication.document.pages.first { $0.id == host.surfaceID }?.columnsOnDemand == true
            host.columns?.setWide(!onDemand || pages.count > index + 1 || adaptive?.owner === host)
            // A push in columns never reaches the stack's `willShow`, so the bar moves here, alongside the columns' own transition.
            if animated, host.view.window != nil, host.root == navigation.snapshot.selection {
                setTabBarHidden(hidesTabs(whileTop: pages.last), animated: true)
            }
            if nav.viewControllers != prefix { nav.setViewControllers(prefix, animated: false) }
            let tail = Array(pages.dropFirst(index + 1))
            host.columns?.reconcile(tags: tail.map { AnyHashable($0.surfaceID) }, make: { key in
                tail.first { AnyHashable($0.surfaceID) == key }!
            }, animated: animated && host.view.window != nil)
        } else if nav.viewControllers != pages {
            nav.setViewControllers(pages, animated: animated && nav.view.window != nil && !nav.viewControllers.isEmpty)
        }
    }

    /// Re-arranges the pages of the selected stack when the column geometry or the wide/narrow state changes.
    /// - Parameter animatePresentation: Whether the move animates.
    func columnGeometryChanged(animatePresentation: Bool = false) {
        guard !isBusy else { return }
        columnSize = view.bounds.size
        columnRegular = traitCollection.horizontalSizeClass == .regular
        for (root, nav) in stacks { arrangeColumns(nav, pages: logicalStacks[root] ?? [], animated: false) }
        placeAdaptive(animated: animatePresentation)
        refreshNavigation()
    }

    /// Called when a column transition has finished, so a deferred reconciliation can run.
    func columnsSettled() {
        busyState.changed()
        columnGeometryChanged()
        releaseTouchesWhenSettled()
        drainPending()
    }

    /// Records that the person popped pages in the column by gesture, so navigation state follows the stack.
    /// - Parameters:
    ///   - page: The page the pop started from.
    ///   - kept: How many pages remain.
    func columnPopped(from page: UKServerUIPage, kept: Int) {
        do {
            if let adaptive, adaptive.owner === page {
                let retained = page.columns?.entries.compactMap { $0.controller as? UKServerUIPage }
                    .filter { $0.presentationID == adaptive.id } ?? []
                if retained.isEmpty {
                    for child in adaptive.pages { try child.formView?.discard() }
                    removeAdaptive()
                } else {
                    for child in adaptive.pages.dropFirst(retained.count) { try child.formView?.discard() }
                    try navigation.trimVisiblePath(toDepth: retained.count - 1)
                    self.adaptive?.pages = retained
                }
            }
            try navigation.trimVisiblePath(toDepth: page.depth + kept, onRoot: true)
            // The column's own Back and Close call this right after they start the column's animated removal, so the bar moves with it; an edge swipe
            // reports only once the column has gone, so there the bar follows it.
            let remaining = logicalStacks[page.root]?.prefix(page.depth + kept + 1).last
            if page.root == navigation.snapshot.selection { setTabBarHidden(hidesTabs(whileTop: remaining), animated: true) }
            reconcile(animated: false, updateBodies: false)
        } catch { onError(blocked()) }
    }

    // MARK: - Validated intents

    private struct Pending {
        weak var page: UKServerUIPage?
        weak var source: UIView?
        let action: D.Action
        let symbol: String
    }

    private struct FrozenPresent {
        let modalId: String
        let arguments: [String: JSONValue]
        let policy: D.Policy
        var action: D.Action { .present(modalId: modalId, arguments: arguments.mapValues { .literal($0) }, ifPresented: policy) }
    }

    private func freeze(_ action: D.Action, control: JSONValue?, controlValues: [String: JSONValue], page: UKServerUIPage) throws -> D.Action {
        guard case .present(let id, let operands, let policy) = action else { return action }
        guard let definition = publication.document.modals.first(where: { $0.id == id }) else { throw blocked("/document/modals") }
        var failure: String?
        guard let arguments = ServerUIPresentArguments.freeze(operands, parameters: definition.surface.parameters,
                    environment: reader(control: control, controlValues: controlValues, page: page), failure: &failure) else {
            throw UKServerUIRendererError(code: .argumentUnavailable, pointer: "/document/modals/\(id)/parameters/\(failure ?? "")")
        }
        return FrozenPresent(modalId: id, arguments: arguments, policy: policy).action
    }

    /// The alert or dialog presented over the current surface, which blocks every intent until it is gone.
    var activeAlert: UIViewController? {
        func active(_ controller: UIViewController?) -> UIViewController? {
            controller?.isBeingDismissed == true ? nil : controller
        }
        if let modal {
            return active(modal.topViewController?.presentedViewController) ?? active(modal.presentedViewController)
        }
        if let alert = active(adaptive?.pages.last?.presentedViewController) { return alert }
        return (logicalStacks[navigation.snapshot.selection] ?? []).reversed()
            .compactMap { active($0.presentedViewController) }.first
    }

    /// Parent-owned notification/shortcut mapping enters here after resolving an authored tab and page.
    /// Rejected busy/dirty intents must remain pending at that boundary, never silently consume a deep link.
    func routeExternal(tabID: String, pageID: String? = nil) throws {
        guard !isBusy, activeAlert == nil, modal == nil, !flyoutOpen,
              let tab = publication.document.navigation.tabs.first(where: { $0.id == tabID }),
              pageID == nil || publication.document.pages.contains(where: { $0.id == pageID }) else { throw blocked() }
        let target = ServerUINavigationState.Root.tab(tabID)
        var seen: Set<ObjectIdentifier> = []
        let leaving = ((logicalStacks[navigation.snapshot.selection] ?? []) + (logicalStacks[target] ?? []) + (adaptive?.pages ?? []))
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
        guard !leaving.contains(where: { $0.blocksRecordExit || $0.formView?.blocksExit == true || $0.formView?.needsDiscard == true
            || nativeExitGate?.blocksExit($0) == true }) else {
            throw blocked("/document/form")
        }
        for page in leaving { try page.formView?.discard() }
        removeAdaptive()
        try navigation.selectTab(tabID)
        try navigation.trimVisiblePath(toDepth: 0, onRoot: true)
        if let pageID, pageID != tab.pageId { try navigation.push(pageID: pageID, fromDepth: 0, onRoot: true) }
        reconcile(animated: false, updateBodies: false)
    }

    private var isBusy: Bool {
        // UIKit may retain a coordinator after didShow; that must not leave the touch shield latched.
        modalFlight || handoff || delegates.values.contains { $0.isTransitioning }
            || logicalStacks.values.joined().contains { $0.columns?.isTransitioning == true }
    }

    /// The error the last discard replay (``activate(_:from:source:symbol:control:site:confirmed:)`` after "Discard Changes") threw, before it became
    /// the sanitized `interaction_blocked`. Diagnostic only, for hosted tests: nothing in the app reads it.
    private(set) var lastDiscardReplayError: Error?

    private func blocked(_ pointer: String = "/document/navigation") -> UKServerUIRendererError {
        UKServerUIRendererError(code: .interactionBlocked, pointer: pointer)
    }

    func senderStack(_ page: UKServerUIPage) -> UINavigationController? {
        let snapshot = navigation.snapshot
        let nav: UINavigationController?
        if let current = snapshot.presentations.last, modal != nil {
            guard page.presentationID == current.id else { return nil }
            nav = modal
        } else if let adaptive, page.presentationID == adaptive.id {
            guard page.depth < adaptive.pages.count, adaptive.pages[page.depth] === page else { return nil }
            return stacks[page.root]
        } else {
            guard page.presentationID == nil, page.root == snapshot.selection else { return nil }
            nav = stacks[page.root]
        }
        let pages: [UIViewController] = page.presentationID == nil ? logicalStacks[page.root] ?? [] : nav?.viewControllers ?? []
        guard let nav, page.depth < pages.count, pages[page.depth] === page else { return nil }
        return nav
    }

    /// UI entry point: failures remain explicit and sanitized instead of becoming successful no-ops.
    ///
    /// - Parameters:
    ///   - control: The new value of the control that sent a `call-service` action (the `control` operand).
    ///   - site: Names the call site for the optimistic path; defaults to the sending view's accessibility identifier.
    ///   - confirmed: The sender already asked the question (a tile presents the action's confirmation itself).
    ///   - deferredConfirmation: Re-admits and freshly resolves one bound sender when an additional confirmation continues.
    ///   - submission: Receives the runner attempt id, or a local rejection, for an edit that owns an optimistic tuple.
    func activate(_ action: D.Action, from page: UKServerUIPage, source: UIView? = nil, symbol: String = "",
                  control: JSONValue? = nil, controlValues: [String: JSONValue] = [:], site: String? = nil, confirmed: Bool = false,
                  deferredConfirmation: (() -> ServerUICallService.Resolved?)? = nil,
                  submission: ((UKServerUICallSubmission) -> Void)? = nil,
                  clearing: OptimisticOverlay.ClearRule = .liveChange, revertAfter: TimeInterval? = nil,
                  completion: (@MainActor (Bool) -> Void)? = nil) {
        // A tap inside a repeat cell reads that cell's `item` and `index`: the scope of the cell the sending view sits in is current while it runs.
        let outerCell = bindings.cell
        let cell = Self.cellScope(of: source) ?? outerCell
        bindings.cell = cell
        defer { bindings.cell = outerCell }
        // An action chosen by rule is resolved here, once, from the house as it is now; no case holding runs nothing.
        guard let resolved = action.resolved(reader(control: control, controlValues: controlValues)) else {
            submission?(.rejected)
            completion?(true)
            return
        }
        let action: D.Action
        do { action = leavingSheet(try freeze(resolved, control: control, controlValues: controlValues, page: page), from: page) }
        catch let error as UKServerUIRendererError { onError(error); submission?(.rejected); completion?(false); return }
        catch { onError(blocked()); submission?(.rejected); completion?(false); return }
        if settingsExit(action), attachedSettingsProviders(from: page).contains(where: \.blocksExit) {
            requestSettingsExit(from: page) { [weak self, weak page, weak source] in
                guard let self, let page else { return }
                self.activate(action, from: page, source: source, symbol: symbol, control: control, controlValues: controlValues,
                              site: site, confirmed: confirmed, deferredConfirmation: deferredConfirmation,
                              submission: submission, clearing: clearing, revertAfter: revertAfter, completion: completion)
            }
            return
        }
        if action.leavesForm, let gate = nativeExitGate, gate.blocksExit(page) {
            if isBusy {
                pending = Pending(page: page, source: source, action: action, symbol: symbol)
                completion?(false)
                return
            }
            gate.request(page) { [weak self, weak page, weak source] in
                guard let self, let page else { return }
                self.activate(action, from: page, source: source, symbol: symbol, control: control,
                              controlValues: controlValues, site: site, confirmed: confirmed,
                              deferredConfirmation: deferredConfirmation, submission: submission,
                              clearing: clearing, revertAfter: revertAfter, completion: completion)
            }
            return
        }
        let leaving = exitForms(action, from: page)
        if let question = leaving.compactMap(\.busyExitConfirmation).first {
            UKAlerts.alert(.init(title: question.title, message: question.message,
                                 confirm: .init(title: question.confirmLabel, role: .destructive)), from: exitPresenter(for: page)) {
                [weak self, weak page] in
                guard let self, let page else { submission?(.rejected); return }
                self.replayDiscard(leaving, action: action, from: page, source: source, symbol: symbol)
            }
            return
        }
        if leaving.contains(where: \.needsDiscard) {
            guard !leaving.contains(where: \.blocksExit) else {
                onError(blocked())
                submission?(.rejected)
                completion?(false)
                return
            }
            UKDiscardGuard.confirm(from: exitPresenter(for: page), source: source.map(UKPopoverSource.view) ?? .none) { [weak self, weak page] in
                guard let self, let page else {
                    submission?(.rejected)
                    return
                }
                self.replayDiscard(leaving, action: action, from: page, source: source, symbol: symbol)
            }
            return
        }
        do {
            try perform(action, from: page, source: source, symbol: symbol, control: control, controlValues: controlValues,
                        site: site, confirmed: confirmed, deferredConfirmation: deferredConfirmation,
                        submission: submission, clearing: clearing, revertAfter: revertAfter, completion: completion)
        }
        catch let error as UKServerUIRendererError {
            onError(error)
            submission?(.rejected)
            completion?(false)
        }
        catch {
            onError(blocked())
            submission?(.rejected)
            completion?(false)
        }
    }

    /// Runs `body` exactly once: when `coordinator`'s transition has finished, or at once when the coordinator refuses the completion.
    ///
    /// `animate(alongsideTransition:completion:)` returns `false` when it cannot run its completion (no transition in flight, or a non-animated one), so a
    /// Discard never waits on a completion that never comes. A completion that does fire afterwards finds the body done.
    /// - Parameters:
    ///   - coordinator: The transition to wait for.
    ///   - body: What to run once it is over. Its argument is `true` when the transition really finished, `false` when the coordinator refused.
    static func afterTransition(of coordinator: UIViewControllerTransitionCoordinator, _ body: @escaping (_ waited: Bool) -> Void) {
        var ran = false
        let once = { (waited: Bool) in guard !ran else { return }; ran = true; body(waited) }
        if !coordinator.animate(alongsideTransition: nil, completion: { _ in once(true) }) { once(false) }
    }

    /// Replays an action after the person chose Discard: drops the drafts of the forms it leaves, then performs it.
    ///
    /// The replay first waits for any alert still on screen to finish its transition (its coordinator's completion, never a timer): `perform` refuses
    /// every intent while an alert is up, and the discard dialog's own dismissal can still be running when its completion fires, which left the person
    /// where they were with the draft discarded. After a transition that really finished it looks again (another alert may
    /// be in flight); when the coordinator refuses the completion it runs the tail at once and never looks again, so a coordinator that always refuses
    /// cannot make it recurse.
    /// - Parameters:
    ///   - leaving: The forms the action leaves behind.
    ///   - action: The action to replay.
    ///   - page: The page that sent it.
    ///   - source: The sending view.
    ///   - symbol: The sending symbol.
    ///   - coordinatorOf: The transition coordinator of the alert on screen; a hosted test supplies its own.
    func replayDiscard(_ leaving: [UKServerUIFormView], action: D.Action, from page: UKServerUIPage, source: UIView?, symbol: String,
                       coordinatorOf: @escaping (UIViewController) -> UIViewControllerTransitionCoordinator? = {
                           $0.transitionCoordinator ?? $0.presentingViewController?.transitionCoordinator
                       }) {
        lastDiscardReplayError = nil
        if let alert = activeAlert, let coordinator = coordinatorOf(alert) {
            Self.afterTransition(of: coordinator) { [weak self, weak page, weak source] waited in
                guard let self, let page else { return }
                // A transition that really finished may have left another alert in flight: look again. A refusal never looks again, so a coordinator
                // that always refuses cannot recurse; every re-entry follows a transition that completed.
                if waited { self.replayDiscard(leaving, action: action, from: page, source: source, symbol: symbol, coordinatorOf: coordinatorOf) }
                else { self.performDiscardReplay(leaving, action: action, from: page, source: source, symbol: symbol) }
            }
            return
        }
        performDiscardReplay(leaving, action: action, from: page, source: source, symbol: symbol)
    }

    /// The tail of ``replayDiscard(_:action:from:source:symbol:coordinatorOf:)``: discards the drafts and performs the action once.
    private func performDiscardReplay(_ leaving: [UKServerUIFormView], action: D.Action, from page: UKServerUIPage, source: UIView?, symbol: String) {
        do {
            for form in leaving { try form.discard() }
            try perform(action, from: page, source: source, symbol: symbol)
        } catch {
            // The sanitized blocked reason below is all a person or the error sink sees; the real error stays here for a hosted test.
            lastDiscardReplayError = error
            onError(blocked())
        }
    }

    /// The same intent boundary is available to hosted tests and the parent's integration adapter.
    func perform(_ action: D.Action, from page: UKServerUIPage, source: UIView? = nil, symbol: String = "",
                 control: JSONValue? = nil, controlValues: [String: JSONValue] = [:], site: String? = nil, confirmed: Bool = false,
                 deferredConfirmation: (() -> ServerUICallService.Resolved?)? = nil,
                 submission: ((UKServerUICallSubmission) -> Void)? = nil,
                 clearing: OptimisticOverlay.ClearRule = .liveChange, revertAfter: TimeInterval? = nil,
                 completion: (@MainActor (Bool) -> Void)? = nil) throws {
        // A replay (a discard guard, a pending intent) comes back here with the sending view: its cell is current again.
        let outerCell = bindings.cell, outerPage = bindings.activePage
        bindings.cell = Self.cellScope(of: source) ?? outerCell
        bindings.activePage = page
        defer { bindings.cell = outerCell; bindings.activePage = outerPage }
        guard let resolved = action.resolved(reader(control: control, controlValues: controlValues, page: page)) else {
            submission?(.rejected)
            completion?(true)
            return
        }
        // Room navigation and the Profile and Away destinations reach here without `activate`; the sheet rule holds for them too.
        let action = leavingSheet(try freeze(resolved, control: control, controlValues: controlValues, page: page), from: page)
        guard let nav = senderStack(page), activeAlert == nil else { throw blocked() }
        if settingsExit(action), attachedSettingsProviders(from: page).contains(where: \.blocksExit) { throw blocked() }
        if action.leavesForm, nativeExitGate?.blocksExit(page) == true { throw blocked("/document/form") }
        switch action {
        case .domain, .setLocal, .callService, .httpRequest: break
        default:
            if page.blocksRecordExit || adaptive?.pages.contains(where: \.blocksRecordExit) == true {
                throw blocked("/document/dataSources")
            }
        }
        for form in exitForms(action, from: page) {
            guard !form.blocksExit, !form.needsDiscard else { throw blocked("/document/form") }
        }
        if isBusy {
            if case .domain = action { throw blocked() }
            if case .callService = action { throw blocked() }
            if case .httpRequest = action { throw blocked() }
            if case .setLocal = action { throw blocked("/document/localState") }
            if let pending, pending.page !== page { throw blocked() }
            pending = Pending(page: page, source: source, action: action, symbol: symbol)
            return
        }
        for form in exitForms(action, from: page) { try form.discard() }
        do {
            switch action {
            case .setLocal(let id, let value):
                try localState.set(value, for: id)
            case .push(let push):
                if page.presentationID == nil, let home = homeTabToLeaveFor(push.pageId) {
                    try pushOnHomeTab(push.pageId, tab: home)
                    break
                }
                if page.presentationID == nil { removeAdaptive() }
                try navigation.push(pageID: push.pageId, fromDepth: page.depth, onRoot: page.presentationID == nil,
                                    arguments: publication.document.modals.first(where: { $0.id == push.pageId }).map { ServerUIPresentArguments.defaults($0.surface.parameters) } ?? [:])
                navigationMeasurement = pageContext.motion?.measure(.push(measuredName(forPage: push.pageId)))
                reconcile(animated: true, updateBodies: false)
            case .selectTab(let id): removeAdaptive(); try selectTab(id)
            case .back:
                guard page.depth > 0 else { throw blocked() }
                if let id = page.presentationID, let presentation = navigation.snapshot.presentations.first(where: { $0.id == id }),
                   presentation.frames[page.depth] != nil { detachPresentationFrame?(id, page.depth) }
                if page.parent is UKColumnsViewController {
                    try navigation.trimVisiblePath(toDepth: page.depth - 1, onRoot: page.presentationID == nil)
                    reconcile(animated: true, updateBodies: false)
                } else {
                    // The delegate's willShow records the pop (a tap and an edge swipe take the same path).
                    nav.popViewController(animated: nav.view.window != nil)
                }
            case .present(let id, let operands, let policy):
                guard let definition = publication.document.modals.first(where: { $0.id == id }) else { throw blocked("/document/modals") }
                let arguments = operands.compactMapValues { if case .literal(let value) = $0 { return value }; return nil }
                let sheet = navigation.snapshot.presentations.first(where: { $0.id == modalPresentationID && !$0.isColumn })
                let column = navigation.snapshot.presentations.first(where: { $0.id == adaptive?.id && $0.isColumn })
                let current = sheet ?? (definition.presentation.adaptive && page.presentationID == nil ? column : nil)
                if let current, policy == .reject, !current.isColumn || adaptive?.id == current.id && modalPresentationID == current.id { break }
                if let current, current.modalID == id, current.arguments == arguments {
                    if !current.pages.isEmpty { try navigation.trimVisiblePath(toDepth: 0, onRoot: false); reconcile(animated: true, updateBodies: false) }
                    break
                }
                if let current, current.isColumn {
                    removeAdaptive()
                    try presentModal(id, arguments: arguments, from: page)
                } else if current != nil, policy == .replace {
                    try replaceModal(id, arguments: arguments, from: page)
                } else { try presentModal(id, arguments: arguments, from: page) }
            case .dismiss:
                guard page.presentationID != nil else { throw blocked() }
                if modal == nil, page.presentationID == adaptive?.id { removeAdaptive(); refreshNavigation() }
                else { dismissModal() }
            case .dismissThenPush(let push):
                guard let presentation = navigation.snapshot.presentations.last,
                      let presenter = adaptive?.owner ?? logicalStacks[presentation.root]?.last else { throw blocked() }
                handoff = true
                tabController.view.isUserInteractionEnabled = false
                modal?.view.isUserInteractionEnabled = false
                dismissModal { [weak self, weak presenter] in
                    guard let self else { return }
                    self.handoff = false
                    do {
                        guard let presenter, self.senderStack(presenter) != nil else { throw self.blocked() }
                        if presenter.presentationID == nil, let home = self.homeTabToLeaveFor(push.pageId) {
                            try self.pushOnHomeTab(push.pageId, tab: home)
                        } else {
                            try self.navigation.push(pageID: push.pageId, fromDepth: presenter.depth, onRoot: presenter.presentationID == nil)
                            self.navigationMeasurement = self.pageContext.motion?.measure(.push(self.measuredName(forPage: push.pageId)))
                            self.reconcile(animated: true, updateBodies: false)
                        }
                    } catch let error as UKServerUIRendererError { self.onError(error) }
                    catch { self.onError(self.blocked()) }
                    self.releaseTouchesWhenSettled()
                }
            case .domain(let action): try power(action, from: page, source: source, symbol: symbol)
            case .callService(let call):
                try runCall(call, from: page, source: source, control: control, controlValues: controlValues,
                            site: site, confirmed: confirmed, deferredConfirmation: deferredConfirmation,
                            submission: submission, clearing: clearing, revertAfter: revertAfter, completion: completion)
            case .sequence(let sequence):
                let key = site ?? source?.accessibilityIdentifier ?? page.surfaceID
                let visual = site ?? key
                var reading = reader(control: control, controlValues: controlValues, page: page)
                reading.capturedCell = Self.cellScope(of: source)
                let presentation = page.presentationID.flatMap { id in navigation.snapshot.presentations.first(where: { $0.id == id }) }
                let presentationID = presentation?.id
                let frame = presentation.map { $0.frame(at: page.depth) }
                let scoped = publication.document.scopedSourceIds
                let lookup = scopedCollection
                let documentCollections = collections
                let captured: [String: ServerUIRowCollection] = Dictionary(uniqueKeysWithValues: scoped.compactMap { id in
                    guard let presentationID, let frame, let collection = lookup?(id, presentationID, frame) else { return nil }
                    return (id, collection)
                })
                let origin = ServerUIActionEngine.Origin(pipelineKey: { id in
                    guard scoped.contains(id), let presentationID, let frame else { return id }
                    return "\(id):\(presentationID.uuidString):\(frame)"
                }, refresh: { target in
                    guard let id = target["sourceId"]?.string else { return }
                    if let collection = captured[id] { await collection.refresher?() }
                    else if scoped.contains(id), let presentationID, let frame, let lookup { await lookup(id, presentationID, frame)?.refresher?() }
                    else { await documentCollections[id]?.refresher?() }
                })
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let outcome = await ServerUIActionEngine.$origin.withValue(origin) { await self.callRunner.engine.sequence(sequence, controlKey: key, visualSite: visual, toast: { message, label, duration, undo in
                        UKActionToastHost.shared.show(message, label: label, duration: duration, undo: { [weak page] in
                            if let split = visual.range(of: "#"), let suffix = visual.range(of: "/check") {
                                let key = String(visual[split.upperBound..<suffix.lowerBound])
                                page?.restoreRepeatRow(key)
                            }
                            await undo()
                        }, key: visual)
                    }, confirm: { [weak self, weak page] step, message in
                        await UKServerUIActionHost.prompt(step, message: message, page: page, renderer: self) != nil
                    }, choose: { [weak self, weak page] step, message in
                        await UKServerUIActionHost.prompt(step, message: message, page: page, renderer: self)
                    }, reader: reading) }
                    if outcome.state == .failed { self.callRunner.recordFailure(visual) }
                    completion?(outcome.state == .succeeded)
                }
            case .httpRequest(let http):
                let reader = reader(control: control, controlValues: controlValues)
                if let confirmation = http.confirmation, !confirmed {
                    if case .additional(let style, let title, let message, let confirm, let cancel, let destructive) = confirmation {
                        let alert = UIAlertController(title: title, message: message, preferredStyle: style == .dialog ? .actionSheet : .alert)
                        alert.addAction(UIAlertAction(title: cancel, style: .cancel))
                        alert.addAction(UIAlertAction(title: confirm, style: destructive ? .destructive : .default) { [weak self] _ in
                            guard let self else { return }
                            try? self.perform(action, from: page, source: source, confirmed: true, completion: completion)
                        })
                        if let popover = alert.popoverPresentationController { popover.sourceView = source ?? page.view; popover.sourceRect = source?.bounds ?? page.view.bounds }
                        page.present(alert, animated: true); break
                    }
                }
                Task { [weak self] in
                    guard let self else { return }
                    let key = site ?? source?.accessibilityIdentifier ?? page.surfaceID
                    let success = await self.callRunner.http(http, reader: reader, site: key) { [weak self] ids in
                        guard let self else { return }
                        for id in ids { await self.flowCollection(id, page: page)?.refresher?() }
                    }
                    completion?(success)
                }
            case .conditional: break  // resolved to a plain action before this switch
            }
            if settingsExit(action) { attachedSettingsProviders(from: page).forEach { $0.didExit() } }
        } catch is ServerUINavigationState.Failure { throw blocked() }
    }

    // MARK: - Sheet origin

    /// A `push` to a page from inside a sheet becomes `dismiss-then-push`, so every level closes first and the page lands on the section stack.
    ///
    /// The result runs the same path as an authored `dismiss-then-push`: touches held, the exit guards and discard confirmation, one dismissal of
    /// every level (or the removal of an adaptive column), then the push from the presenter. A push to a level, a push from a page, and a document
    /// without `sh.sheet-levels@1` keep the action as written.
    /// - Parameters:
    ///   - action: The resolved action.
    ///   - page: The page that sent it.
    /// - Returns: `.dismissThenPush` for a push that leaves the sheet; `action` otherwise.
    func leavingSheet(_ action: D.Action, from page: UKServerUIPage) -> D.Action {
        guard case .push(let push) = action, page.presentationID != nil,
              publication.document.pushLeavesSheet(to: push.pageId) else { return action }
        return .dismissThenPush(push)
    }

    /// The forms an action leaves behind, which must be saved, asked about or discarded before it runs.
    ///
    /// A `push` or `dismiss-then-push` to a page homed on another tab also leaves the tab being left (the stack the sheet was presented from, and any
    /// adaptive pages), the same exit as ``selectTab``; same-tab and unhomed paths leave only the sheet or the pages above the sender.
    /// - Parameters:
    ///   - action: The resolved action.
    ///   - page: The page that sent it.
    /// - Returns: The distinct forms, each once.
    func exitForms(_ action: D.Action, from page: UKServerUIPage) -> [UKServerUIFormView] {
        let pages: [UKServerUIPage]
        switch action {
        case .push(let push) where page.presentationID == nil && homeTabToLeaveFor(push.pageId) != nil:
            // The page opens on its home tab: the same exit as a tab switch (the leaving stack and its adaptive pages).
            pages = (logicalStacks[page.root] ?? []) + (adaptive?.pages ?? [])
        case .push:
            pages = page.presentationID == nil ? Array((logicalStacks[page.root] ?? []).dropFirst(page.depth + 1)) + (adaptive?.pages ?? [])
                : Array((adaptive?.pages ?? []).dropFirst(page.depth + 1))
        case .selectTab:
            pages = (logicalStacks[page.root] ?? []) + (adaptive?.pages ?? [])
        case .back:
            pages = [page]
        case .dismissThenPush(let push):
            let sheet = modal?.viewControllers.compactMap { $0 as? UKServerUIPage } ?? adaptive?.pages ?? []
            // The page opens on its home tab: the tab the sheet was presented from is left too, so its forms ask before the sheet closes.
            let tab = navigation.snapshot.presentations.last.map { logicalStacks[$0.root] ?? [] } ?? []
            pages = homeTabToLeaveFor(push.pageId) == nil ? sheet : sheet + tab + (adaptive?.pages ?? [])
        case .dismiss:
            pages = modal?.viewControllers.compactMap { $0 as? UKServerUIPage } ?? adaptive?.pages ?? []
        case .present(let id, _, let policy):
            pages = policy == .replace ? modal?.viewControllers.compactMap { $0 as? UKServerUIPage } ?? adaptive?.pages ?? []
                : publication.document.modals.first(where: { $0.id == id })?.presentation.adaptive == true ? adaptive?.pages ?? [] : []
        case .sequence(let sequence):
            var seen = Set<ObjectIdentifier>()
            return sequence.navigation.compactMap(UKServerUIActionHost.navigation).flatMap { exitForms($0, from: page) }
                .filter { seen.insert(ObjectIdentifier($0)).inserted }
        case .domain, .setLocal, .callService, .httpRequest, .conditional: pages = []
        }
        var seen = Set<ObjectIdentifier>()
        return pages.compactMap(\.formView).filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    /// Whether `action` names the destination that is currently selected (a tab or the current page), for selected states.
    /// - Parameters:
    ///   - action: The action to test.
    ///   - page: The page asking.
    func isSelected(_ action: D.Action, from page: UKServerUIPage) -> Bool {
        switch action {
        case .push(let push):
            let snapshot = navigation.snapshot
            let path = page.presentationID == nil ? snapshot.stacks[page.root]
                : snapshot.presentations.first(where: { $0.id == page.presentationID })?.pages
            return path?.dropFirst(page.presentationID == nil ? page.depth + 1 : page.depth).contains(push.pageId) == true
        case .selectTab(let id): return navigation.snapshot.selection == .tab(id)
        case .present(let id, let operands, _):
            guard let presentation = navigation.snapshot.presentations.last, presentation.modalID == id,
                  let definition = publication.document.modals.first(where: { $0.id == id }),
                  let args = ServerUIPresentArguments.freeze(operands, parameters: definition.surface.parameters, environment: reader(page: page)) else { return false }
            return presentation.arguments == args
        default: return false
        }
    }

    /// Whether `action` can run now: not blocked by a busy command, an alert, a flight or an exit guard.
    /// - Parameters:
    ///   - action: The action to test.
    ///   - page: The page asking.
    func isEnabled(_ action: D.Action, from page: UKServerUIPage, site: String? = nil) -> Bool {
        _ = busyState.revision
        let blockingAlert = activeAlert
        if isBusy || (blockingAlert != nil && blockingAlert !== answeredCallAlert)
            || page.formView?.blocksExit == true { return false }
        switch action {
        case .back: return page.depth > 0
        case .dismiss, .dismissThenPush: return page.presentationID != nil
        case .selectTab: return modal == nil
        case .present(let id, _, let policy):
            if let sheet = navigation.snapshot.presentations.first(where: { $0.id == modalPresentationID && !$0.isColumn }) {
                return policy == .replace || sheet.modalID == id
            }
            return true
        case .domain(let action):
            guard let id = bindings.entityID(for: action.sourceId, reader: reader(page: page)).value,
                  let power = bindings.powers[action.sourceId] else { return false }
            return power.projection(entityID: id, symbol: "").spec.phase == .ready
        case .push: return true
        case .callService: return pageContext.caller != nil
        case .sequence(let sequence):
            return (!sequence.callsService || pageContext.caller != nil)
                && (!sequence.callsHTTP || (pageContext.connection != nil && pageContext.session?.tokens != nil))
                && !callRunner.isSending(node: site ?? page.surfaceID)
        case .httpRequest: return pageContext.connection != nil && pageContext.session?.tokens != nil
        case .setLocal(let id, let value):
            return publication.document.localState.first(where: { $0.id == id })?.accepts(value) == true
        case .conditional(let rule):
            // Resolved at the tap; the control is enabled while any action it could run can run.
            return rule.actions.contains { isEnabled($0, from: page, site: site) }
        }
    }

    // MARK: - Tabs and flyout

    /// How a link from outside the app ended.
    enum SystemRouteOutcome: Equatable {
        case opened
        /// No route carries the path: the app is open and nothing moved.
        case unknown
        /// The person kept what they were editing, or a save they were waiting on failed and its form says why. The link is spent:
        /// opening it later would pull them off the page they chose to stay on.
        case stayed
        /// Something came up while leaving; ask again.
        case waiting
    }

    /// A save the last ``openSystemRoute(_:finished:)`` waited for, so a failure keeps its form on screen.
    private struct SystemRouteSave {
        let request: RouteRequest
        let forms: [ObjectIdentifier]
    }
    private var systemRouteSave: SystemRouteSave?

    /// Opens a push link, Live Activity tap, Spotlight result or shortcut, leaving what is on screen the way a link inside the app does.
    ///
    /// Nothing is authored for this: a sheet without changes closes, and a form with changes follows its own exit setting (ask, or
    /// discard), through the same guards as Back, Close and a tab switch. A path no route carries navigates nowhere; an anchor the route
    /// does not author opens the page without it; no path opens the publication's initial page.
    /// - Parameters:
    ///   - request: The route asked for.
    ///   - finished: How it ended, once: at once when nothing had to close or be asked.
    /// - Returns: Whether a route carries the request.
    /// - Throws: When it cannot be asked now (a save, a transition, an alert awaiting its answer): the caller keeps the link and tries again.
    @discardableResult
    func openSystemRoute(_ request: RouteRequest, finished: @escaping (SystemRouteOutcome) -> Void = { _ in }) throws -> Bool {
        guard let target = publication.document.target(for: request) else {
            finished(.unknown)
            return false
        }
        guard !isBusy, let page = stacks[navigation.snapshot.selection]?.topViewController as? UKServerUIPage else { throw blocked() }
        if let over = activeAlert {
            // A viewer the shell does not own (a camera) closes like any sheet; a question or a system picker is answered first.
            guard let viewer = over as? UKHassModalController, !viewer.isModalInPresentation else { throw blocked() }
            let dismissed = viewer.options.onDismissed
            viewer.dismiss(animated: viewer.view.window != nil) { [weak self] in
                dismissed?()
                self?.continueSystemRoute(request, finished: finished)
            }
            return true
        }
        let destinationTab = publication.document.navigation.tabs.first { $0.pageId == target.pageId }?.id ?? target.tabId
        let sender = modal == nil ? adaptive?.pages.last ?? page : topAuthoredModalPage ?? page
        let leaving = systemRouteExit(toTab: destinationTab)
        var seen = Set<ObjectIdentifier>()
        let forms = leaving.compactMap(\.formView).filter { seen.insert(ObjectIdentifier($0)).inserted }
        let gated = nativeExitGate?.blocksExit(sender) == true
        guard !leaving.contains(where: \.blocksRecordExit), !forms.contains(where: \.blocksExit),
              !gated || nativeExitGate?.canDiscard(sender) == true else {
            let saving = forms.filter(\.isSaving).map(ObjectIdentifier.init)
            if !saving.isEmpty { systemRouteSave = .init(request: request, forms: saving) }
            throw blocked("/document/form")
        }
        let waited = systemRouteSave
        systemRouteSave = nil
        if let waited, waited.request == request,
           forms.contains(where: { waited.forms.contains(ObjectIdentifier($0)) && $0.showsFailure }) {
            finished(.stayed)
            return true
        }
        closeMenu()
        let stay = { finished(.stayed) }
        let leave = { [weak self, weak sender] in
            guard let self else { return }
            self.afterAlert {
                guard let sender, !self.isBusy, self.activeAlert == nil else { finished(.waiting); return }
                let close = { self.leaveForSystemRoute(forms, request: request, target: (target.pageId, destinationTab, target.modalId), finished: finished) }
                if self.nativeExitGate?.blocksExit(sender) == true {
                    self.requestSettingsExit(from: sender, onKeep: stay, onRefused: { finished(.waiting) }, completion: close)
                } else { close() }
            }
        }
        if let question = forms.compactMap(\.busyExitConfirmation).first {
            UKAlerts.alert(.init(title: question.title, message: question.message,
                                 confirm: .init(title: question.confirmLabel, role: .destructive)),
                           from: exitPresenter(for: sender), onCancel: stay, onConfirm: leave)
        } else if forms.contains(where: \.needsDiscard) {
            UKDiscardGuard.confirm(from: exitPresenter(for: sender), source: .none, onKeep: stay, onDiscard: leave)
        } else { leave() }
        return true
    }

    /// The pages a link to `tab` leaves: the open sheet first (what is under it is asked about once it has closed), else the adaptive
    /// column, the tab being left and whatever the destination tab drops to reach its root, as a tab switch does.
    private func systemRouteExit(toTab tab: String?) -> [UKServerUIPage] {
        if let modal { return modal.viewControllers.compactMap { $0 as? UKServerUIPage } }
        let columns = adaptive?.pages ?? []
        guard let tab else { return columns }
        let root = ServerUINavigationState.Root.tab(tab), selection = navigation.snapshot.selection
        return (root == selection ? [] : logicalStacks[selection] ?? []) + (logicalStacks[root] ?? []).dropFirst() + columns
    }

    private func leaveForSystemRoute(_ forms: [UKServerUIFormView], request: RouteRequest,
                                     target: (page: String, tab: String?, modal: String?), finished: @escaping (SystemRouteOutcome) -> Void) {
        do { for form in forms { try form.discard() } }
        catch { finished(.waiting); return }
        guard modal == nil else {
            handoff = true
            dismissModal { [weak self] in
                self?.handoff = false
                self?.releaseTouchesWhenSettled()
                self?.continueSystemRoute(request, finished: finished)
            }
            return
        }
        do {
            removeAdaptive()
            if let tab = publication.document.navigation.tabs.first(where: { $0.pageId == target.page }) {
                try navigation.selectTab(tab.id)
                try navigation.trimVisiblePath(toDepth: 0)
            } else {
                if let tab = target.tab { try navigation.selectTab(tab) }
                let depth = max((logicalStacks[navigation.snapshot.selection]?.count ?? 1) - 1, 0)
                try navigation.push(pageID: target.page, fromDepth: target.tab == nil ? depth : 0)
            }
            reconcile(animated: false, updateBodies: false)
            guard let modalID = target.modal else { finished(.opened); return }
            // The page has to be in the window before it can present, and a link can arrive inside the first layout pass.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                view.layoutIfNeeded()
                do {
                    guard let page = logicalStacks[navigation.snapshot.selection]?.last else { throw blocked() }
                    try presentModal(modalID, from: page)
                } catch { onError(blocked("/document/modals")) }
                finished(.opened)
            }
        } catch {
            onError(blocked())
            finished(.stayed)
        }
    }

    private func continueSystemRoute(_ request: RouteRequest, finished: @escaping (SystemRouteOutcome) -> Void) {
        do { try openSystemRoute(request, finished: finished) }
        catch { finished(.waiting) }
    }

    /// Runs `body` once a just-answered alert has finished leaving, or at once when none is up.
    private func afterAlert(_ body: @escaping () -> Void) {
        guard let alert = activeAlert,
              let coordinator = alert.transitionCoordinator ?? alert.presentingViewController?.transitionCoordinator else { return body() }
        Self.afterTransition(of: coordinator) { _ in body() }
    }

    /// Whether the person or a command is in the middle of something a background change must not disturb. Cheap: views only.
    var isInteracting: Bool {
        isBusy || activeAlert != nil || flyoutOpen || allPages.contains { ($0 as? UKServerUIPage)?.blocksShellPublication() == true }
    }

    /// The home tab a page link must switch to: the destination's authored home tab (`routes[].tabId`) when it is shown and is not the tab showing.
    ///
    /// Nil for an unhomed page, a hidden home tab (the link then opens on the tab showing) and a page already on its home tab.
    private func homeTabToLeaveFor(_ pageID: String) -> String? {
        guard let tab = publication.document.homeTab(of: pageID), isTabShown(tab),
              navigation.snapshot.selection != .tab(tab) else { return nil }
        return tab
    }

    /// Opens a page on top of its home tab's stack as a cut: removes any adaptive column, selects the tab and pushes in one snapshot change.
    ///
    /// Unlike ``selectTab(_:)`` it never trims the home tab to its root; the leaving tab keeps its stack.
    private func pushOnHomeTab(_ pageID: String, tab: String) throws {
        removeAdaptive()
        try navigation.push(pageID: pageID, onTab: tab)
        let label = publication.document.navigation.tabs.first { $0.id == tab }?.label ?? tab
        pageContext.motion?.measureCut(.tabSwitch(label))
        reconcile(animated: false, updateBodies: false)
        // The screen changed under VoiceOver: read the landed page's title (the tab bar already reports the home tab selected).
        let landed = stacks[.tab(tab)]?.topViewController
        Announcer.screenChanged(announcing: landed?.navigationItem.title ?? landed?.title)
    }

    private func selectTab(_ id: String) throws {
        guard isTabShown(id) else { throw blocked() }
        if navigation.snapshot.selection == .tab(id) {
            guard navigation.snapshot.presentations.isEmpty, let nav = stacks[.tab(id)] else { throw blocked() }
            if (logicalStacks[.tab(id)]?.count ?? 0) > 1 {
                try navigation.trimVisiblePath(toDepth: 0, onRoot: true)
                reconcile(animated: true, updateBodies: false)
            }
            else { (nav.topViewController as? UKPageViewController)?.scrollToTop() }
        } else {
            try navigation.selectTab(id)
            let label = publication.document.navigation.tabs.first { $0.id == id }?.label ?? id
            pageContext.motion?.measureCut(.tabSwitch(label))
            reconcile(animated: false, updateBodies: false)
        }
    }

    /// Routes a tab-bar tap through the validated `selectTab` intent and always returns `false`, so UIKit never switches tabs itself.
    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        guard !isBusy, modal == nil,
              let root = stacks.first(where: { $0.value === viewController })?.key, case .tab(let id) = root else { return false }
        if let page = stacks[navigation.snapshot.selection]?.topViewController as? UKServerUIPage {
            activate(.selectTab(tabId: id), from: page)
        }
        return false
    }

    /// Opens the navigation flyout from `page`.
    /// - Parameter page: The page that asked.
    func openMenu(from page: UKServerUIPage) {
        guard senderStack(page) != nil, page.depth == 0, page.presentationID == nil,
              environment.chrome.showsMenuButton, !isBusy, activeAlert == nil else { return }
        flyoutOpen = true
        updateFlyout()
    }

    private func closeMenu() {
        guard flyoutOpen else { return }
        flyoutOpen = false
        updateFlyout()
        (stacks[navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)?.focusMenu()
    }

    private func selectFromMenu(_ id: String) {
        guard !isBusy else { onError(blocked()); return }
        guard let page = stacks[navigation.snapshot.selection]?.topViewController as? UKServerUIPage else { return }
        closeMenu()
        activate(.selectTab(tabId: id), from: page)
    }

    private func updateFlyout() {
        let destinations = publication.document.navigation.tabs.filter { isTabShown($0.id) }.map {
            UKFlyoutDestination(id: $0.id, title: $0.label, symbol: $0.icon.drawn, identifier: $0.id,
                                badge: tabBadges[$0.id], spokenLabel: Self.spokenTabLabel($0.label, badge: tabBadges[$0.id]))
        }
        let selected: String?
        if case .tab(let id) = navigation.snapshot.selection { selected = id } else { selected = nil }
        tabController.view.accessibilityElementsHidden = flyoutOpen
        flyout?.update(destinations: destinations, selection: selected, isOpen: flyoutOpen)
    }

    @objc private func edgePanned(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard pan.state == .ended, let page = stacks[navigation.snapshot.selection]?.topViewController as? UKServerUIPage else { return }
        let direction: CGFloat = pan.edges == .right ? -1 : 1
        let translation = pan.translation(in: view)
        if NavigationFlyoutMetrics.edgeSwipeOpens(startX: 0, translation: CGSize(width: direction * translation.x, height: translation.y)) {
            openMenu(from: page)
        }
    }

    /// Lets the edge pan begin only when the shell allows an edge swipe, nothing is presented, no command is running and the selected stack is at its root.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        environment.chrome.edgeSwipe && navigation.snapshot.presentations.isEmpty && !isBusy &&
            stacks[navigation.snapshot.selection]?.viewControllers.count == 1
    }

    // MARK: - Modal instances and completed pops

    private func replaceModal(_ id: String, arguments: [String: JSONValue], from page: UKServerUIPage) throws {
        guard publication.document.modals.contains(where: { $0.id == id }),
              let presentation = navigation.snapshot.presentations.last,
              (presentation.id == page.presentationID || (page.presentationID == nil && presentation.id == modalPresentationID)),
              let presenter = (page.presentationID == nil ? page : adaptive?.owner ?? logicalStacks[presentation.root]?.last) else {
            throw blocked("/document/modals")
        }
        detachPresentation?(presentation.id)
        handoff = true
        tabController.view.isUserInteractionEnabled = false
        modal?.view.isUserInteractionEnabled = false
        dismissModal { [weak self, weak presenter] in
            guard let self else { return }
            self.handoff = false
            do {
                guard let presenter, self.senderStack(presenter) != nil else { throw self.blocked() }
                try self.presentModal(id, arguments: arguments, from: presenter)
            } catch let error as UKServerUIRendererError { self.onError(error) }
            catch { self.onError(self.blocked()) }
            self.releaseTouchesWhenSettled()
        }
    }

    private func presentModal(_ id: String, arguments: [String: JSONValue] = [:], from page: UKServerUIPage) throws {
        guard modal == nil, page.view.window != nil, let definition = publication.document.modals.first(where: { $0.id == id }) else {
            throw blocked("/document/modals")
        }
        if definition.presentation.adaptive {
            removeAdaptive()
            if page.wantsColumns {
                try navigation.trimVisiblePath(toDepth: page.depth, onRoot: true)
                reconcile(animated: false, updateBodies: false)
            }
        }
        let asColumn = definition.presentation.adaptive && page.wantsColumns && (page.columns?.isWide == true)
        let instance = try navigation.present(modalID: id, asColumn: asColumn, arguments: arguments)
        func resetTabs(_ components: [D.Component]) throws {
            for component in components {
                if case .localTabs(let tabs) = component, tabs.resetOnPresentation,
                   let field = publication.document.localState.first(where: { $0.id == tabs.stateId }) {
                    try localState.set(field.initial, for: field.id)
                }
                try resetTabs(component.childComponents)
            }
        }
        try resetTabs(definition.surface.components)
        let inherited: [D.ChromeGroup]
        if case .replace(let groups) = definition.surface.toolbar { inherited = groups } else { inherited = [] }
        let root = UKServerUIPage(surface: definition.surface, context: pageContext.with { $0.surface = .sheet },
                                  root: navigation.snapshot.selection, presentationID: instance, depth: 0,
                                  inheritedGroups: inherited, close: definition.presentation.close, renderer: self,
                                  weatherModeScope: definition.presentation.scopesWeatherMode ? UKServerUIWeatherModeScope() : nil,
                                  authoredSheetSubtitle: definition.presentation.subtitle)
        if definition.presentation.adaptive {
            adaptive = .init(id: instance, owner: page, pages: [root])
            columnGeometryChanged(animatePresentation: true)
        } else { installModal(definition, pages: [root], instance: instance, from: page) }
    }

    /// Moves the retained controllers, never reopens a factory or replaces its draft on rotation.
    private func placeAdaptive(animated: Bool = false) {
        guard !modalFlight, let adaptive,
              let instance = navigation.snapshot.presentations.first(where: { $0.id == adaptive.id }),
              let definition = publication.document.modals.first(where: { $0.id == instance.modalID }) else { return }
        let owner = adaptive.owner
        // The owner view can still have its old bounds under the sheet. Use the arrangement just committed by the stack.
        if let columns = owner.columns, columns.isWide {
            navigation.setColumn(adaptive.id, true)
            if let modal, modalPresentationID == adaptive.id {
                modalFlight = true
                modalToken = nil
                modal.dismiss(animated: false) { [weak self, weak modal] in
                    guard let self, let modal else { return }
                    modal.setViewControllers([], animated: false)
                    delegates.removeValue(forKey: ObjectIdentifier(modal))
                    self.modal = nil
                    modalPresentationID = nil
                    modalFlight = false
                    columnGeometryChanged()
                    drainPending()
                }
                return
            }
            if modal != nil { return }
            let current = columns.entries.map(\.controller)
            var common = 0
            while common < min(current.count, adaptive.pages.count), current[common] === adaptive.pages[common] { common += 1 }
            if common < current.count {
                for child in current.dropFirst(common).reversed() { columns.remove(child, animated: false) }
            }
            for child in adaptive.pages.dropFirst(common) {
                columns.open(child, tag: nil, atDepth: columns.entries.count,
                             animated: animated && owner.view.window != nil, pushesWhenNarrow: false)
            }
            refreshNavigation()
        } else if modal == nil {
            navigation.setColumn(adaptive.id, false)
            for child in adaptive.pages.reversed() { owner.columns?.remove(child, animated: false) }
            installModal(definition, pages: adaptive.pages, instance: adaptive.id, from: owner)
        } else if modalPresentationID == adaptive.id, modal?.viewControllers != adaptive.pages {
            navigation.setColumn(adaptive.id, false)
            modal?.setViewControllers(adaptive.pages, animated: false)
        }
    }

    private func removeAdaptive(dismissState: Bool = true) {
        guard let previous = adaptive else { return }
        detachPresentation?(previous.id)
        adaptive = nil
        for child in previous.pages.reversed() { previous.owner.columns?.remove(child, animated: false) }
        if dismissState, navigation.snapshot.presentations.contains(where: { $0.id == previous.id }) {
            do { try navigation.dismiss(presentationID: previous.id) }
            catch { onError(blocked()) }
        }
        previous.pages.forEach { $0.retireBedroomDrafts() }
        if let nav = stacks[previous.owner.root] {
            arrangeColumns(nav, pages: logicalStacks[previous.owner.root] ?? [], animated: false)
        }
    }

    /// The WebView stays a native detail; it never adds a route to the publication's path.
    func pushHomeAssistantWeb(_ control: ServerUISettingsControl, from page: UKServerUIPage,
                              makePage: (@escaping () -> Void) -> UKHomeAssistantWebPageViewController) throws -> Bool {
        guard let stack = senderStack(page), !isBusy, activeAlert == nil else { throw blocked() }
        guard let modal, modal.options.isFullScreen, stack === modal else { return false }
        guard modal.topViewController === page, let provider = settingsProvider(for: control.sourceId) else { throw blocked() }
        let detail = makePage { [weak modal] in modal?.close() }
        let attachment = HomeAssistantWebAttachment(control: control, owner: page, provider: provider, detail: detail)
        guard attachment.matches(page.definition.components) else { throw blocked() }
        homeAssistantWeb = attachment
        modal.push(detail)
        return true
    }

    private var topAuthoredModalPage: UKServerUIPage? { modal?.viewControllers.compactMap { $0 as? UKServerUIPage }.last }

    private func exitPresenter(for page: UKServerUIPage) -> UIViewController {
        if let modal, page.navigationController === modal, let web = modal.topViewController as? UKHomeAssistantWebPageViewController {
            return web
        }
        return self
    }

    private static func containsCamera(in components: [D.Component]) -> Bool {
        components.contains { component in
            if case .form(let form) = component, form.flow?.usesCamera == true { return true }
            return containsCamera(in: component.childComponents)
        }
    }

    private func installModal(_ definition: D.Modal, pages: [UKServerUIPage], instance: UUID, from page: UKServerUIPage) {
        guard let root = pages.first else { return }
        let id = definition.id
        let token = UUID()
        modalToken = token
        modalPresentationID = instance
        let geometry = "\(view.bounds.size.width)x\(view.bounds.size.height)@\(traitCollection.displayScale)"
        let fitKey = [sheetFitNamespace, publication.documentSha256, id, geometry,
                      traitCollection.preferredContentSizeCategory.rawValue,
                      "\(view.effectiveUserInterfaceLayoutDirection.rawValue)"].joined(separator: ".")
        var options = UKHassModalOptions(title: nil, fitKey: fitKey)
        options.showsClose = false
        options.width = definition.presentation.width == .form ? .form : .page
        switch definition.presentation.height {
        case .full: options.height = .full
        case .fitted(let follows, _): options.height = follows == .root ? .fitted : .fittedToTopPage
        }
        if pages.contains(where: { Self.containsCamera(in: $0.definition.components) }) {
            #if DEBUG
            if definition.presentation.height != .full {
                NSLog("Forcing full-height presentation for scan modal %@", id)
            }
            #endif
            options.height = .full
        }
        options.appearance = definition.presentation.appearance == .dark ? .dark : .system
        options.isFullScreen = definition.presentation.fullScreen
        options.closeStaysInBar = definition.presentation.close.rail == .keepHorizontalWhenAllowed
        if definition.presentation.groupedReveal, pages.count == 1 {
            let readiness = UKServerUISheetReadiness()
            root.sheetReadiness = readiness
            options.reveal = .init(label: "Loading \(definition.surface.title)", isReady: { [weak readiness] in
                readiness?.isReady ?? true
            })
        }
        options.onClose = { [weak self] in
            guard let self else { return }
            guard let page = self.topAuthoredModalPage else {
                self.onError(self.blocked()); return
            }
            self.activate(.dismiss(scope: .currentModal), from: page)
        }
        options.onDismissed = { [weak self] in
            guard let self, modalToken == token else { return }
            finishDismissal()
        }
        let modal = UKHassModalController(root: root, options: options)
        modal.requestPop = { [weak self, weak modal] leaving, completion in
            guard let self, let modal else { return }
            let authored = leaving.compactMap { $0 as? UKServerUIPage }
            if let page = authored.last {
                self.requestNativeExit(from: page, leaving: authored, completion: completion)
            } else if modal.topViewController is UKHomeAssistantWebPageViewController || leaving.last is UKPageHost {
                guard !self.isBusy, self.activeAlert == nil else { self.onError(self.blocked()); return }
                completion()
            }
        }
        if pages.count > 1 { modal.setViewControllers(pages, animated: false) }
        self.modal = modal
        if !options.isFullScreen {
            sheetBackgroundPages = [page]
            // The action may have been forwarded by the shared bar over the columns.
            if let columns = page.parent as? UKColumnsViewController, let owner = columns.parent as? UKServerUIPage {
                sheetBackgroundPages.append(owner)
            }
            sheetBackgroundPages.forEach { $0.hasSheetOverFloatingActions = true }
        }
        modal.onAttemptToDismiss = { [weak self, weak root] in
            guard let self, let root else { return }
            self.activate(.dismiss(scope: .currentModal), from: root)
        }
        updateSettingsExitGuard()
        UKNavigationBarStyle.apply(to: modal.navigationBar, large: false)
        let delegate = UKServerUIStackDelegate(navigation: modal, renderer: self, modal: modal)
        delegates[ObjectIdentifier(modal)] = delegate
        modal.delegate = delegate
        modalFlight = true
        let measurement = pageContext.motion?.measure(.sheetPresent(definition.surface.title.isEmpty ? "Sheet" : definition.surface.title))
        modal.present(from: page) { [weak self] in
            measurement?.settled()
            guard let self else { return }
            self.modalFlight = false
            self.columnGeometryChanged()
            self.drainPending()
        }
    }

    private func dismissModal(completion: (() -> Void)? = nil) {
        guard let modal else {
            guard adaptive != nil else { onError(blocked()); return }
            removeAdaptive()
            completion?()
            refreshNavigation()
            releaseTouchesWhenSettled()
            return
        }
        modalFlight = true
        tabController.view.isUserInteractionEnabled = false
        modal.view.isUserInteractionEnabled = false
        modal.dismiss(animated: modal.view.window != nil) { [weak self] in
            self?.finishDismissal()
            completion?()
        }
    }

    private func finishDismissal() {
        guard let dismissed = modalPresentationID else { return }
        detachPresentation?(dismissed)
        if let page = topAuthoredModalPage {
            attachedSettingsProviders(from: page).forEach { $0.didExit() }
        }
        if navigation.snapshot.presentations.contains(where: { $0.id == dismissed }) {
            do { try navigation.dismiss(presentationID: dismissed) }
            catch { onError(blocked()) }
        }
        modal?.viewControllers.compactMap { $0 as? UKServerUIPage }.forEach {
            try? $0.formView?.discard()
            $0.retireBedroomDrafts()
        }
        if let modal { delegates.removeValue(forKey: ObjectIdentifier(modal)) }
        modal = nil
        homeAssistantWeb = nil
        modalToken = nil
        modalPresentationID = nil
        modalFlight = false
        if adaptive?.id == dismissed { removeAdaptive(dismissState: false) }
        else { placeAdaptive() }
        refreshNavigation()
        if !handoff { releaseTouchesWhenSettled(); drainPending() }
        DispatchQueue.main.async { [weak self] in self?.releaseTouchesWhenSettled(); self?.drainPending() }
    }

    private func retireRemovedBedroomDrafts(_ previous: [UKServerUIPage]) {
        let retained = Set(allPages.map(ObjectIdentifier.init))
        for page in previous where !retained.contains(ObjectIdentifier(page)) { page.retireBedroomDrafts() }
    }

    /// UIKit calls this after a pop completes or cancels; only a genuinely shorter stack commits.
    /// The name a navigation measurement is recorded under: the destination page's title.
    private func measuredName(forPage id: String) -> String {
        publication.document.pages.first { $0.id == id }.map(\.surface.title)
            ?? publication.document.levels.first { $0.id == id }.map(\.surface.title)
            ?? publication.document.modals.first { $0.id == id }.map(\.surface.title) ?? "Page"
    }

    /// Records a back tap or swipe that the stack animates, from its start to the coordinator's completion.
    func stackWillPop(to remaining: [UKServerUIPage], previous: [UKServerUIPage], coordinator: (any UIViewControllerTransitionCoordinator)?) {
        guard remaining.count < previous.count, let leaving = previous.last else { return }
        let measurement = pageContext.motion?.measure(.pop(leaving.title ?? "Page"))
        coordinator?.animate(alongsideTransition: nil) { _ in measurement?.settled() }
    }

    /// Settles navigation state, measurements and retired drafts when a stack has shown its destination.
    /// - Parameters:
    ///   - nav: The stack that finished.
    ///   - previous: The pages it showed before.
    func stackDidShow(_ nav: UINavigationController, previous: [UKServerUIPage]) {
        defer { retireRemovedBedroomDrafts(previous) }
        navigationMeasurement?.settled()
        navigationMeasurement = nil
        if nav === modal {
            if nav.topViewController is UKHomeAssistantWebPageViewController || nav.topViewController is UKPageHost {
                settleStack()
                return
            }
            homeAssistantWeb = nil
        }
        guard let top = nav.topViewController as? UKServerUIPage else { return }
        defer { if top.presentationID == nil { settleTabBar() } }
        if top.columns?.isWide == true {
            settleStack()
            return
        }
        let snapshot = navigation.snapshot
        let expected = top.presentationID == nil ? snapshot.stacks[top.root]?.count
            : snapshot.presentations.first(where: { $0.id == top.presentationID }).map { $0.pages.count + 1 }
        if let expected, nav.viewControllers.count < expected, senderStack(top) != nil {
            do {
                if let presentation = top.presentationID, let prior = snapshot.presentations.first(where: { $0.id == presentation }) {
                    for depth in (top.depth + 1)...max(top.depth + 1, prior.pages.count) where prior.frames[depth] != nil {
                        detachPresentationFrame?(presentation, depth)
                    }
                }
                if top.presentationID == nil {
                    for page in (logicalStacks[top.root] ?? []).dropFirst(top.depth + 1) {
                        try page.formView?.discard()
                        page.retireBedroomDrafts()
                    }
                    logicalStacks[top.root] = nav.viewControllers.compactMap { $0 as? UKServerUIPage }
                } else if let presentationID = top.presentationID, presentationID == adaptive?.id {
                    adaptive?.pages = nav.viewControllers.compactMap { $0 as? UKServerUIPage }
                }
                try navigation.trimVisiblePath(toDepth: top.depth, onRoot: top.presentationID == nil)
            }
            catch { onError(blocked()) }
        }
        settleStack()
    }

    private func settleStack() {
        refreshNavigation()
        releaseTouchesWhenSettled()
        drainPending()
        DispatchQueue.main.async { [weak self] in self?.releaseTouchesWhenSettled(); self?.drainPending() }
    }

    private func releaseTouchesWhenSettled() {
        if !isBusy { tabController.view.isUserInteractionEnabled = true }
    }

    private func drainPending() {
        guard !isBusy, let intent = pending else { return }
        pending = nil
        guard let page = intent.page, senderStack(page) != nil else { onError(blocked()); return }
        activate(intent.action, from: page, source: intent.source, symbol: intent.symbol)
    }

    // MARK: - Domain actions and immutable confirmation

    private struct BedSidePowerAttachment: Equatable {
        let surfaceID: String
        let tile: D.StateTile
        let disc: ServerUITileParts.Disc
    }

    private func bedSidePowerAttachments(_ document: D) -> [String: BedSidePowerAttachment] {
        var result: [String: BedSidePowerAttachment] = [:]
        func visit(_ components: [D.Component], surfaceID: String) {
            for component in components {
                if case .stateTile(let tile) = component {
                    for disc in tile.parts.discs {
                        guard case .domain = disc.action else { continue }
                        result[UKServerUIStateTileParts.site(surfaceID, tile: tile, disc: disc)] = .init(
                            surfaceID: surfaceID, tile: tile, disc: disc)
                    }
                }
                visit(component.childComponents, surfaceID: surfaceID)
            }
        }
        for surface in document.surfaces { visit(surface.components, surfaceID: surface.id) }
        return result
    }

    /// The generic tile's provider-owned disc enters its typed route here; the tile body never does.
    func activateBedSidePower(_ action: D.PowerAction, expected: TileActionSpec, site: String,
                              from page: UKServerUIPage, source: UIView) {
        do { try performBedSidePower(action, expected: expected, site: site, from: page, source: source) }
        catch let error as UKServerUIRendererError { onError(error) }
        catch { onError(blocked()) }
    }

    private func performBedSidePower(_ action: D.PowerAction, expected: TileActionSpec, site: String,
                                     from page: UKServerUIPage, source: UIView) throws {
        guard action.confirmation == .policy, senderStack(page) != nil, !isBusy, activeAlert == nil,
              expected.phase == .ready, expected.call == nil,
              case .bedSidePower(let on) = expected.route,
              let attachment = bedSidePowerAttachments(publication.document)[site],
              attachment.surfaceID == page.surfaceID, attachment.disc.action == .domain(action),
              page.nodes[attachment.tile.node.id]?.view === source, source.window != nil,
              case .bed(let controller)? = bindings.bedroom(action.sourceId),
              bindings.bedroom(action.sourceId)?.powerSpec() == expected,
              let intent = controller.reservePower(on: on) else {
            throw blocked("/document/dataSources")
        }
        let identity = ObjectIdentifier(controller)
        let revision = publication.revision
        guard let confirmation = expected.confirmation else {
            guard controller.submitPower(intent) else { controller.cancelPower(intent); throw blocked("/document/dataSources") }
            return
        }
        let alert = UIAlertController(title: confirmation.title, message: confirmation.message,
                                      preferredStyle: confirmation.style == .dialog ? .actionSheet : .alert)
        let confirm = UIAlertAction(title: confirmation.confirmVerb,
                                    style: confirmation.isDestructive ? .destructive : .default) {
            [weak self, weak page, weak source] _ in
            defer { controller.cancelPower(intent) }
            guard let self else { return }
            guard let page, let source, self.senderStack(page) != nil,
                  self.publication.revision == revision,
                  self.bedSidePowerAttachments(self.publication.document)[site] == attachment,
                  page.nodes[attachment.tile.node.id]?.view === source, source.window != nil,
                  self.bindings.bedroom(action.sourceId)?.identity == identity else {
                self.onError(self.blocked("/document/dataSources"))
                return
            }
            guard controller.submitPower(intent) else {
                self.onError(self.blocked("/document/dataSources"))
                return
            }
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in controller.cancelPower(intent) })
        alert.addAction(confirm)
        if !confirmation.isDestructive { alert.preferredAction = confirm }
        if let popover = alert.popoverPresentationController {
            popover.sourceView = source
            popover.sourceRect = source.bounds
        }
        page.ukPresent(alert, identifiers: [
            confirmation.confirmVerb: site + ".confirm",
            "Cancel": site + ".cancel",
        ])
    }

    /// The settings provider the document binds to `sourceId`, or `nil`.
    /// - Parameter sourceId: The data source id.
    func settingsProvider(for sourceId: String) -> (any UKServerUISettingsProvider)? {
        guard case .settingsProvider(_, let source) = publication.document.dataSources.first(where: { $0.id == sourceId }) else { return nil }
        return settingsProviders[source.providerId]
    }

    private func settingsExit(_ action: D.Action) -> Bool {
        switch action {
        case .back, .dismiss, .dismissThenPush, .selectTab: true
        case .present(_, _, .replace): true
        case .conditional(let rule): rule.actions.contains(where: settingsExit)
        default: false
        }
    }

    private func attachedPages(from page: UKServerUIPage) -> [UKServerUIPage] {
        var pages = [page] + (page.navigationController?.viewControllers ?? []).compactMap { $0 as? UKServerUIPage }
        let columns = (page.parent as? UKColumnsViewController) ?? page.columns
        pages += columns?.entries.compactMap { $0.controller as? UKServerUIPage } ?? []
        var seen = Set<ObjectIdentifier>()
        return pages.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    private func attachedBedroomDrafts(from page: UKServerUIPage) -> [ServerUIBedroomDraft] {
        var seen = Set<ObjectIdentifier>()
        return attachedPages(from: page).flatMap { $0.bedroomDrafts.values }
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    private func attachedSettingsProviders(from page: UKServerUIPage) -> [any UKServerUISettingsProvider] {
        var sourceIDs = Set<String>()
        func visit(_ components: [D.Component]) {
            for component in components {
                if case .settingsControl(let value) = component { sourceIDs.insert(value.sourceId) }
                visit(component.childComponents)
            }
        }
        attachedPages(from: page).forEach { visit($0.definition.components) }
        return sourceIDs.compactMap { settingsProvider(for: $0) }
    }

    private struct SettingsExitPageAttachment: Hashable {
        let page: ObjectIdentifier
        let container: ObjectIdentifier
        let index: Int
    }

    private struct SettingsExitProviderAttachment: Hashable {
        let page: ObjectIdentifier
        let sourceID: String
        let provider: ObjectIdentifier
    }

    private struct SettingsExitDraftAttachment: Hashable {
        let page: ObjectIdentifier
        let sourceID: String
        let draft: ObjectIdentifier
    }

    private struct SettingsExitState: Equatable {
        let revision: Int
        let leavingPage: ObjectIdentifier
        let presenter: ObjectIdentifier
        let pages: Set<SettingsExitPageAttachment>
        let providers: Set<SettingsExitProviderAttachment>
        let currentProviders: Set<ObjectIdentifier>
        let blockingProviders: Set<ObjectIdentifier>
        let drafts: Set<SettingsExitDraftAttachment>
        let blockingDrafts: Set<ObjectIdentifier>

        func hasSameAttachments(as other: SettingsExitState) -> Bool {
            revision == other.revision && leavingPage == other.leavingPage && presenter == other.presenter
                && pages == other.pages && providers == other.providers && drafts == other.drafts
        }
    }

    private struct SettingsExitCapture {
        let state: SettingsExitState
        let providers: [any UKServerUISettingsProvider]
        let drafts: [ServerUIBedroomDraft]
    }

    private func settingsExitPageAttachment(_ page: UKServerUIPage) -> SettingsExitPageAttachment? {
        guard senderStack(page) != nil else { return nil }
        if let navigation = page.navigationController,
           let index = navigation.viewControllers.firstIndex(where: { $0 === page }) {
            return .init(page: ObjectIdentifier(page), container: ObjectIdentifier(navigation), index: index)
        }
        if let columns = page.parent as? UKColumnsViewController,
           let index = columns.entries.firstIndex(where: { $0.controller === page }) {
            return .init(page: ObjectIdentifier(page), container: ObjectIdentifier(columns), index: index)
        }
        return nil
    }

    private func settingsExitCapture(from page: UKServerUIPage) -> SettingsExitCapture? {
        let attachedPages = attachedPages(from: page)
        let pageAttachments = Set(attachedPages.compactMap(settingsExitPageAttachment))
        guard pageAttachments.count == attachedPages.count else { return nil }

        var providerAttachments = Set<SettingsExitProviderAttachment>()
        var blockingProviders = Set<ObjectIdentifier>()
        var providerObjects: [any UKServerUISettingsProvider] = []
        var seenProviders = Set<ObjectIdentifier>()
        var sourceIDs = Set<String>()
        func visit(_ components: [D.Component]) {
            for component in components {
                if case .settingsControl(let value) = component { sourceIDs.insert(value.sourceId) }
                visit(component.childComponents)
            }
        }
        for attachedPage in attachedPages {
            sourceIDs.removeAll()
            visit(attachedPage.definition.components)
            for sourceID in sourceIDs.sorted() {
                guard let provider = settingsProvider(for: sourceID) else { return nil }
                let identity = ObjectIdentifier(provider)
                providerAttachments.insert(.init(page: ObjectIdentifier(attachedPage), sourceID: sourceID, provider: identity))
                if seenProviders.insert(identity).inserted { providerObjects.append(provider) }
                if provider.blocksExit { blockingProviders.insert(identity) }
            }
        }
        let currentProviders = Set(providerObjects.filter(\.isCurrentSession).map(ObjectIdentifier.init))

        var draftAttachments = Set<SettingsExitDraftAttachment>()
        var blockingDrafts = Set<ObjectIdentifier>()
        var draftObjects: [ServerUIBedroomDraft] = []
        var seenDrafts = Set<ObjectIdentifier>()
        for attachedPage in attachedPages {
            for sourceID in attachedPage.bedroomDrafts.keys.sorted() {
                guard let draft = attachedPage.bedroomDrafts[sourceID] else { continue }
                let identity = ObjectIdentifier(draft)
                draftAttachments.insert(.init(page: ObjectIdentifier(attachedPage), sourceID: sourceID, draft: identity))
                if seenDrafts.insert(identity).inserted { draftObjects.append(draft) }
                if draft.blocksExit { blockingDrafts.insert(identity) }
            }
        }

        let state = SettingsExitState(
            revision: publication.revision,
            leavingPage: ObjectIdentifier(page),
            presenter: ObjectIdentifier(exitPresenter(for: page)),
            pages: pageAttachments,
            providers: providerAttachments,
            currentProviders: currentProviders,
            blockingProviders: blockingProviders,
            drafts: draftAttachments,
            blockingDrafts: blockingDrafts)
        return .init(state: state, providers: providerObjects, drafts: draftObjects)
    }

    /// Also used by the shell's native Back/interactive-pop gate; no domain draft is serialized.
    /// - Parameters:
    ///   - onKeep: Runs when the person keeps editing.
    ///   - onRefused: Runs when the exit could not be asked or finished.
    func requestSettingsExit(from page: UKServerUIPage, onKeep: (() -> Void)? = nil, onRefused: (() -> Void)? = nil,
                             completion: @escaping () -> Void) {
        guard let initial = settingsExitCapture(from: page) else {
            onError(blocked())
            onRefused?()
            return
        }
        let allProviderIdentities = Set(initial.providers.map(ObjectIdentifier.init))
        let remainingProviders = initial.state.blockingProviders
        let remainingDrafts = initial.state.blockingDrafts
        let owners = initial.providers.filter { remainingProviders.contains(ObjectIdentifier($0)) }
        let drafts = initial.drafts.filter { remainingDrafts.contains(ObjectIdentifier($0)) }
        let ownerPlan = UKServerUISettingsExitOwnerPlan(providers: owners, drafts: drafts)
        guard !isBusy, activeAlert == nil,
              initial.state.currentProviders == allProviderIdentities,
              ownerPlan.allCanDiscard else {
            onError(blocked())
            onRefused?()
            return
        }

        let finish = { [weak self, weak page] in
            guard let self else { return }
            guard let page else {
                self.onError(self.blocked())
                onRefused?()
                return
            }
            @MainActor
            func valid(remainingProviders: Set<ObjectIdentifier>,
                       remainingDrafts: Set<ObjectIdentifier>) -> Bool {
                guard !self.isBusy, self.activeAlert == nil,
                      let current = self.settingsExitCapture(from: page),
                      current.state.hasSameAttachments(as: initial.state),
                      current.state.currentProviders == allProviderIdentities,
                      current.state.blockingProviders == remainingProviders,
                      current.state.blockingDrafts == remainingDrafts else { return false }
                return true
            }
            let completed = ownerPlan.complete(stateIsValid: valid, didExit: {
                for provider in initial.providers {
                    guard valid(remainingProviders: [], remainingDrafts: []) else { return false }
                    provider.didExit()
                }
                return true
            }, continuation: {
                self.updateSettingsExitGuard()
                completion()
            })
            guard completed else {
                self.onError(self.blocked())
                onRefused?()
                return
            }
        }
        if owners.isEmpty && drafts.isEmpty {
            finish()
            return
        }
        UKDiscardGuard.confirm(from: exitPresenter(for: page), source: .none, onKeep: onKeep, onDiscard: finish)
    }

    /// Re-evaluates whether any attached settings provider has an unsaved change that blocks leaving.
    func updateSettingsExitGuard() {
        if let page = topAuthoredModalPage {
            modal?.isModalInPresentation = nativeExitGate?.blocksExit(page) == true
        }
    }

    // MARK: - Authored service calls

    /// Resolves an authored call at gesture time and sends it, after the authored question when there is one.
    ///
    /// Operands are evaluated here, from the boxes as they are now, never observed; a call that cannot be resolved sends nothing and
    /// reports an unavailable source. The call goes through the one connection (`HassServiceCalling`) and its declared optimistic
    /// values are feedback only.
    /// A state tile's own optimistic value names its entity directly, with no declared source: `domain.object` is the entity.
    private static func entityId(_ id: String) -> String? {
        id.range(of: "^[a-z][a-z0-9_]*\\.[a-z0-9_]+$", options: .regularExpression) == id.startIndex..<id.endIndex ? id : nil
    }

    private func runCall(_ call: ServerUICallService, from page: UKServerUIPage, source: UIView?, control: JSONValue?,
                         controlValues: [String: JSONValue],
                         site: String?, confirmed: Bool,
                         deferredConfirmation: (() -> ServerUICallService.Resolved?)?,
                         submission: ((UKServerUICallSubmission) -> Void)?,
                         clearing: OptimisticOverlay.ClearRule = .liveChange, revertAfter: TimeInterval? = nil,
                         completion: (@MainActor (Bool) -> Void)? = nil) throws {
        guard pageContext.caller != nil else { completion?(false); throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources") }
        guard pageContext.caller != nil,
              let resolved = call.resolve(reader(control: control, controlValues: controlValues, page: page)) else {
            completion?(false)
            throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources")
        }
        let identifier = site ?? source?.accessibilityIdentifier ?? "call-service"
        // The confirmation runs later, outside this call: it brings the repeat cell's scope back so `item` and `index` still read.
        let cell = bindings.cell
        let send: (ServerUICallService.Resolved) -> Void = { [weak self] resolved in
            guard let self else { return }
            let entities = call.optimistic.compactMap { entry in
                (self.bindings.entityID(for: entry.sourceId, reader: self.reader(page: page)).value ?? Self.entityId(entry.sourceId)).map { (entityID: $0, value: entry) }
            }
            if let attempt = self.callRunner.run(site: identifier, call: call, resolved: resolved, entities: entities,
                                                 clearing: clearing, revertAfter: revertAfter, completion: completion,
                                                 policy: control == nil ? .ignore : .latest) {
                submission?(.sent(attempt))
            } else {
                submission?(.rejected)
                completion?(false)
            }
        }
        guard !confirmed, call.asksConfirmation(of: reader().viewer, in: reader()),
              case .additional(let style, let title, let message, let confirmLabel, let cancelLabel, let destructive) = call.confirmation else {
            send(resolved)
            return
        }
        let revision = publication.revision
        let deferred = UKServerUIDeferredCallConfirmation<ServerUICallService.Resolved>(
            revision: revision,
            currentRevision: { [weak self] in self?.publication.revision },
            resolve: { [weak self, weak page] in
                guard let self, let page, self.senderStack(page) != nil else { return nil }
                if let deferredConfirmation { return deferredConfirmation() }
                return call.resolve(self.reader(control: control, controlValues: controlValues))
            })
        let alert = UIAlertController(title: title, message: message, preferredStyle: style == .dialog ? .actionSheet : .alert)
        let alertEnded = { [weak self, weak alert] in
            guard let self, let alert else { return }
            self.answeredCallAlert = alert
            Task { @MainActor in
                await Task.yield()
                self.busyState.changed()
            }
        }
        let confirm = UIAlertAction(title: confirmLabel, style: destructive ? .destructive : .default) { [weak self] _ in
            guard let self else { return }
            defer { alertEnded() }
            let outerCell = self.bindings.cell
            self.bindings.cell = cell
            defer { self.bindings.cell = outerCell }
            do {
                // A bound sender must still own its exact polarity and slot before fresh operands reach the runner.
                guard let fresh = deferred.resolved() else { throw self.blocked() }
                send(fresh)
            } catch let error as UKServerUIRendererError {
                self.onError(error)
                submission?(.rejected)
                completion?(false)
            }
            catch {
                self.onError(self.blocked())
                submission?(.rejected)
                completion?(false)
            }
        }
        alert.addAction(UIAlertAction(title: cancelLabel, style: .cancel) { _ in
            submission?(.rejected)
            completion?(false)
            alertEnded()
        })
        alert.addAction(confirm)
        if !destructive { alert.preferredAction = confirm }
        if let popover = alert.popoverPresentationController {
            popover.sourceView = source ?? page.view
            popover.sourceRect = (source ?? page.view).bounds
        }
        authoredCallAlert = alert
        answeredCallAlert = nil
        page.ukPresent(alert, identifiers: [confirmLabel: identifier + ".confirm", cancelLabel: identifier + ".cancel"]) { [weak self] in
            self?.busyState.changed()
        }
    }

    // MARK: - Tab rules

    /// Whether a root's tab is in the tab bar: a tab whose rule says hidden leaves it, except the one being shown (it goes when the
    /// person leaves it), so a rule change never pulls the page out from under them.
    private func isRootShown(_ root: ServerUINavigationState.Root) -> Bool {
        guard case .tab(let id) = root else { return true }
        return isTabShown(id) || navigation.snapshot.selection == root
    }

    /// Whether a tab's rule currently lets it be reached.
    func isTabShown(_ id: String) -> Bool { tabShown[id] ?? true }

    /// What VoiceOver reads for a flyout row, which is one element and has no separate value: its label, then its badge ("Chores, 11").
    static func spokenTabLabel(_ label: String, badge: String?) -> String {
        badge.map { "\(label), \($0)" } ?? label
    }

    /// Puts a tab's label, symbol, identifier and badge on its bar item. The rail and the tab bar draw the same item.
    private func applyTabItem(_ tab: D.Tab, to item: UITabBarItem) {
        item.title = tab.label
        item.image = UIImage(systemName: tab.icon.drawn)
        item.badgeValue = tabBadges[tab.id]
        // The count is the item's value, not part of its label: a tab bar button speaks its badge as a value of its own, and a value
        // set here replaces that one, so VoiceOver says the count once ("Chores", "11") and never "Chores, 11, 11".
        item.accessibilityLabel = tab.label
        item.accessibilityValue = tabBadges[tab.id]
        item.accessibilityIdentifier = tab.id
    }

    /// One observation per tab with an authored badge, each reading only the entities its operand names. A loading value keeps the
    /// badge it had, so a reconnect never blanks it.
    private func observeTabBadges() {
        let tabs = publication.document.navigation.tabs
        let kept = tabBadges.filter { id, _ in tabs.contains { $0.id == id && $0.badgeValue != nil } }
        let pruned = kept.count != tabBadges.count
        tabBadges = kept
        if pruned, isViewLoaded { updateFlyout() }
        for tab in tabs {
            guard let value = tab.badgeValue else { continue }
            tabBag.observe { [weak self] in
                guard let self else { return }
                guard case .text(let text) = ServerUILayoutRules.badge(result: self.bindings.result(of: value, in: self.reader())) else { return }
                guard self.tabBadges[tab.id] != text else { return LogicCost.skippedEqual() }
                self.tabBadges[tab.id] = text
                if let nav = self.stacks[.tab(tab.id)] { self.applyTabItem(tab, to: nav.tabBarItem) }
                if self.isViewLoaded { self.updateFlyout() }
            }
        }
    }

    /// One observation per tab with a rule, each reading only the entities its rule names.
    private func observeTabVisibility() {
        tabBag.removeAll()
        defer { observeTabBadges() }
        let rules = publication.document.navigation.tabs.compactMap { tab in tab.visibleWhen.map { (tab.id, $0) } }
        tabShown = tabShown.filter { id, _ in rules.contains { $0.0 == id } }
        for (id, rule) in rules {
            tabBag.observe { [weak self] in
                guard let self else { return }
                let shown = rule.isShown(self.reader(), previous: self.tabShown[id])
                guard self.tabShown[id] != shown else { return LogicCost.skippedEqual() }
                self.tabShown[id] = shown
                self.refreshTabBar()
            }
        }
    }

    /// Puts the tab bar and the menu in line with the tab rules, in place: pages, stacks and the selection are untouched.
    private func refreshTabBar() {
        guard isViewLoaded else { return }
        let roots: [ServerUINavigationState.Root] = publication.document.navigation.tabs.map { .tab($0.id) }
        let controllers = roots.filter(isRootShown).compactMap { stacks[$0] }
        if !controllers.isEmpty, tabController.viewControllers != controllers { tabController.setViewControllers(controllers, animated: false) }
        updateFlyout()
    }

    private func power(_ action: D.PowerAction, from page: UKServerUIPage, source: UIView?, symbol: String) throws {
        guard let id = bindings.entityID(for: action.sourceId).value, let model = bindings.powers[action.sourceId] else {
            throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources")
        }

        let spec = model.projection(entityID: id, symbol: symbol).spec
        guard spec.phase == .ready else { throw blocked("/document/dataSources") }
        switch action.confirmation {
        case .policy: try model.perform(entityID: id, spec: spec)
        case .additional where !ServerUIControlRules.asksFirst(action.confirmWhen, in: reader()):
            try model.perform(entityID: id, spec: spec)
        case .additional(let style, let title, let message, let confirmLabel, let cancelLabel, let destructive):
            let revision = publication.revision
            let alert = UIAlertController(title: title, message: message, preferredStyle: style == .dialog ? .actionSheet : .alert)
            let confirm = UIAlertAction(title: confirmLabel, style: destructive ? .destructive : .default) { [weak self, weak page] _ in
                guard let self else { return }
                do {
                    guard let page, self.senderStack(page) != nil, self.publication.revision == revision,
                          self.bindings.entityID(for: action.sourceId).value == id,
                          self.bindings.powers[action.sourceId] === model else { throw self.blocked() }
                    try model.perform(entityID: id, spec: spec)
                } catch let error as UKServerUIRendererError { self.onError(error) }
                catch { self.onError(self.blocked()) }
            }
            alert.addAction(UIAlertAction(title: cancelLabel, style: .cancel))
            alert.addAction(confirm)
            if !destructive { alert.preferredAction = confirm }
            if let popover = alert.popoverPresentationController {
                popover.sourceView = source ?? page.view
                popover.sourceRect = (source ?? page.view).bounds
            }
            let identifier = source?.accessibilityIdentifier ?? action.sourceId
            page.ukPresent(alert, identifiers: [confirmLabel: identifier + ".confirm", cancelLabel: identifier + ".cancel"])
        }
    }
}

// MARK: - Canonical stack delegation

/// Forwards modal fitting; only wallpaper stacks replace UIKit's navigation motion.
@MainActor
final class UKServerUIStackDelegate: NSObject, UINavigationControllerDelegate {
    /// The wallpaper stack motion, or `nil` for UIKit's own transition.
    let motion: UKStackMotion?
    private weak var renderer: UKServerUIRenderer?
    private weak var modal: UKHassModalController?
    private var settledPages: [UKServerUIPage]
    private(set) var isTransitioning = false {
        didSet { if isTransitioning != oldValue { renderer?.busyState.changed() } }
    }

    init(navigation: UINavigationController, renderer: UKServerUIRenderer, modal: UKHassModalController? = nil) {
        self.renderer = renderer
        self.modal = modal
        settledPages = navigation.viewControllers.compactMap { $0 as? UKServerUIPage }
        motion = modal == nil ? UKStackMotion(navigation: navigation) : nil
    }

    /// Prepares the page about to appear.
    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        isTransitioning = animated
        if animated {
            renderer?.stackWillPop(to: navigationController.viewControllers.compactMap { $0 as? UKServerUIPage },
                                   previous: settledPages, coordinator: navigationController.transitionCoordinator)
        }
        modal?.navigationController(navigationController, willShow: viewController, animated: animated)
        if let page = viewController as? UKServerUIPage, page.presentationID == nil {
            renderer?.tabBarFollows(page, animated: animated, coordinator: navigationController.transitionCoordinator)
        }
    }

    /// Reports a shown page to the renderer.
    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        isTransitioning = false
        let previous = settledPages
        settledPages = navigationController.viewControllers.compactMap { $0 as? UKServerUIPage }
        modal?.navigationController(navigationController, didShow: viewController, animated: animated)
        motion?.navigationController(navigationController, didShow: viewController, animated: animated)
        renderer?.stackDidShow(navigationController, previous: previous)
    }

    /// Supplies the wallpaper stack motion for a push or pop.
    func navigationController(_ navigationController: UINavigationController, animationControllerFor operation: UINavigationController.Operation,
                              from fromVC: UIViewController, to toVC: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        motion?.navigationController(navigationController, animationControllerFor: operation, from: fromVC, to: toVC)
    }

    /// Supplies the interactive transition for the edge pop.
    func navigationController(_ navigationController: UINavigationController,
                              interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning) -> (any UIViewControllerInteractiveTransitioning)? {
        motion?.navigationController(navigationController, interactionControllerFor: animationController)
    }
}

/// VoiceOver Escape uses the same completed-pop boundary as a system Back tap.
@MainActor
private final class UKServerUIStack: UKNativeExitNavigationController {
    /// Forwards the VoiceOver escape gesture to the visible page.
    override func accessibilityPerformEscape() -> Bool { topViewController?.accessibilityPerformEscape() ?? false }
}
#endif
