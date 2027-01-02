#if os(iOS)
import HassCore
import OSLog
import HassDesign
import HassTelemetry
import UIKit

// MARK: - Published product root and compiled recovery boundary

/// Minimal compiled recovery is available before a layout arrives. Product pages always come from the publication Home Assistant serves.
/// A saved layout is adopted in the first layout pass, so a signed-in cold launch never shows the recovery ground when one exists.
@MainActor
final class UKServerUIProductionHost: UIViewController {
    /// Validated for every window before any visible mutation in the shared commit turn.
    struct ApplyPlan {
        let validate: () throws -> Void
        let apply: () throws -> Void
    }

    let sceneID = UUID()
    private let runtime: UKServerUIProductionRuntime
    private let session: AppSession
    private let connection: HassConnection
    private let environment: UKShellEnvironment
    private let bag = UKObservationBag()
    private var navigationObservation: UKObservation?
    private(set) var renderer: UKServerUIRenderer?
    /// The window's `app-state@1` values. The page binds to it, and the window's Data Flows read its one ticking clock.
    private lazy var appState = UKServerUIAppStateSource(push: session.push, visits: session.pageVisits)
    private var recovery: UIView?
    private var setupPresenter: UKSetupPresenter?
    /// The free space the card is laid out in; its constants follow the layout's bars and the hinge.
    private struct NoticeEdges {
        let top, leading, trailing, bottom: NSLayoutConstraint
    }
    private var lastConnected = false
    /// The card over a layout that stays on screen, and what it says. The words stay up while a retry runs.
    private var noticeView: UKServerUILayoutNoticeView?
    private var noticeEdges: NoticeEdges?
    private var notice: UKServerUILayoutNotice?
    /// The problem the person closed; it returns only when the problem changes or happens again.
    private var closedNotice: UKServerUILayoutNotice?
    /// The last Try Again heard nothing back.
    private var retryUnanswered = false
    private var firstLoadDeadline: Task<Void, Never>?
    private var loadingExpired = false
    private var adoptionFailed = false
    /// Why the saved layout could not attach to this scene: the case and pointer only.
    private var adoptionDiagnostic: String?
    private var adoptionAttempted = false
    /// The link being opened (a sheet is closing, or the person is being asked about changes), and the next look at one that has to wait.
    private var routing: PushNavigationRequest?
    private var routeWait: Task<Void, Never>?
    /// What the full page says; kept while a retry runs.
    private var boundary: Boundary?
    /// The last Try Again got the same refusal from Home Assistant.
    private var refusedAgain = false
    /// A Try Again on the boundary is running: its button shows the busy title until the answer returns.
    private var isRetrying = false
    private var layoutWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    private static let log = Logger(subsystem: "com.sfenton.home", category: "ServerUI")

    deinit { firstLoadDeadline?.cancel() }

    init(runtime: UKServerUIProductionRuntime, session: AppSession, connection: HassConnection,
         environment: UKShellEnvironment) {
        self.runtime = runtime
        self.session = session
        self.connection = connection
        self.environment = environment
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
        runtime.attach(self, id: sceneID)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UKBackdropView.base
        setupPresenter = UKSetupPresenter(setup: session.setup, host: self)
        // Only the store's state re-runs it: the boundary is rebuilt as views, and UIKit mutates what that reads on every layout
        // pass, which inside the tracking scope rebuilt it every frame (the accessibility tree churned, the audit saw
        // element-less "no description" issues).
        bag.observe(track: { [weak self] in
            guard let self else { return }
            _ = self.runtime.store?.status
            _ = self.runtime.store?.remote
            _ = self.runtime.store?.rejection
            _ = self.runtime.store?.current
            _ = self.runtime.providerFailure
        }, apply: { [weak self] in self?.showStatus() })
        bag.observe { [weak self] in
            guard let self else { return }
            _ = self.session.houseConfig?.current
            self.runtime.refreshProviders()
        }
        observeNavigation()
        bag.observe { [weak self] in
            guard let self else { return }
            // A permission explanation or system alert ending lets a deferred layout commit.
            if !self.session.setup.blocksPublication { self.runtime.interactionMayHaveEnded() }
        }
        bag.observe { [weak self] in
            guard let self else { return }
            let status = self.connection.status
            let connected: Bool
            if case .connected = status { connected = true } else { connected = false }
            let justConnected = connected && !self.lastConnected
            self.lastConnected = connected
            self.session.connectionStatusChanged(status, from: self.connection)
            if justConnected {
                Task { [weak self] in
                    guard let self else { return }
                    await self.runtime.reconnected()
                    if self.renderer != nil, self.session.isCurrentConnection(self.connection) { await self.session.setup.offerIfNeeded() }
                }
            }
        }
        guard runtime.store != nil, renderer == nil else { return }
        firstLoadDeadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) }
            catch { return }
            guard let self, self.renderer == nil else { return }
            self.loadingExpired = true
            self.showStatus()
        }
    }

    /// Whether the window has a size to draw a backdrop for.
    var hasGeometry: Bool { view.bounds.width > 0 && view.bounds.height > 0 }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        adoptSavedPublicationIfNeeded()
        placeNotice()
        if hasGeometry { runtime.layoutChanged(id: sceneID) }
    }

    /// The restored last-good publication goes on screen in the first layout pass that has a size, before the first frame is drawn.
    /// The backdrop's blur finishes after it; the layout itself never waits on the network or the blur.
    private func adoptSavedPublicationIfNeeded() {
        guard !adoptionAttempted, renderer == nil, view.bounds.width > 0, view.bounds.height > 0,
              let store = runtime.store, let publication = store.current, let prepared = store.prepared else { return }
        adoptionAttempted = true
        do {
            try apply(publication, prepared: prepared, requireBackdropImage: false)
        } catch {
            adoptionDiagnostic = "adoption: " + ServerUIRejectionDiagnostic.describe(error)
            Self.log.error("Saved publication could not attach: \(self.adoptionDiagnostic ?? "", privacy: .public)")
            // The person can do nothing about it, so the copy is replaced while the page still says the layout is on its way. Only
            // another window using that same copy keeps it, and then this window says what is wrong.
            Task { [weak self] in
                guard let self, await !runtime.replaceUndrawableLayout() else { return }
                adoptionFailed = true
                showStatus()
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setForeground(view.window?.windowScene?.activationState == .foregroundActive)
        setupPresenter?.refresh()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil {
            firstLoadDeadline?.cancel()
            routeWait?.cancel()
            runtime.detach(id: sceneID)
        }
    }

    func setForeground(_ active: Bool) {
        runtime.setForeground(active, id: sceneID)
        runtime.providers.setForeground(active, window: sceneID)
        if active { setupPresenter?.sceneBecameActive() }
    }

    func validate(_ publication: ServerUICompositionPublication) throws {
        let supplied = runtime.providers.supplementalProviders(for: publication)
        let settings = try runtime.providers.settings(for: publication, sceneID: sceneID)
        let records = try runtime.providers.records(for: publication, sceneID: sceneID)
        try renderer?.validateUpdate(publication, collections: runtime.providers.presentationCollections(settings, for: publication),
                                     records: records,
                                     formFlowHost: runtime.providers.formFlowHost(records: records, window: sceneID),
                                     settingsProviders: settings,
                                     bedroomProviders: supplied.bedrooms,
                                     remoteProviders: supplied.remotes, canEditBedroom: runtime.providers.canEditBedroom)
    }

    func preferredBlurPercent(fallback: Int) -> Int { runtime.providers.preferredBlurPercent(fallback: fallback) }

    func apply(_ publication: ServerUICompositionPublication, prepared: UKServerUIProductionRuntime.Prepared,
               requireBackdropImage: Bool = true) throws {
        let plan = try prepareApply(publication, prepared: prepared, requireBackdropImage: requireBackdropImage)
        try plan.validate()
        try plan.apply()
    }

    /// Builds the actual detached renderer during preparation, before the publication is durably written.
    /// - Parameter requireBackdropImage: `false` for a saved layout adopted at launch, whose blur renders after the first frame.
    func prepareApply(_ publication: ServerUICompositionPublication, prepared: UKServerUIProductionRuntime.Prepared,
                      requireBackdropImage: Bool = true) throws -> ApplyPlan {
        let next: UKServerUIRenderer
        let previous = renderer
        let size = view.bounds.size
        let scale = traitCollection.displayScale
        let backdrop = requireBackdropImage ? try prepared.readyBackdrop(for: self) : try prepared.adoptionBackdrop(for: self)
        let preparedBlurPercent = backdrop.blur.percent
        let records = try runtime.providers.records(for: publication, sceneID: sceneID)
        let settings = try runtime.providers.settings(for: publication, sceneID: sceneID, blur: backdrop.blur)
        let localState = try renderer?.localState ?? ServerUILocalState(fields: publication.document.localState)
        let collections = try runtime.providers.presentationCollections(settings, for: publication, sceneID: sceneID, appState: appState, localState: localState)
        let formFlowHost = runtime.providers.formFlowHost(records: records, window: sceneID)
        let (bedrooms, remotes) = runtime.providers.supplementalProviders(for: publication)
        let canEditBedroom = runtime.providers.canEditBedroom
        if let renderer {
            try renderer.validateUpdate(publication, collections: collections, records: records,
                                        formFlowHost: formFlowHost, settingsProviders: settings,
                                        bedroomProviders: bedrooms, remoteProviders: remotes,
                                        canEditBedroom: canEditBedroom)
            next = renderer
        } else {
            for case let preferences as UKServerUIPreferencesProvider in settings.values {
                preferences.adoptBlur(backdrop.blur)
            }
            var context = UKContext(store: connection.store, caller: runtime.providers.caller)
            context.connection = connection
            context.session = session
            context.push = session.push
            context.appState = appState
            context.location = session.location
            context.motion = session.motion
            context.shell = environment
            next = try UKServerUIRenderer(publication: publication, context: context, backdrop: backdrop,
                collections: collections, records: records, localState: localState, formFlowHost: formFlowHost,
                bedroomProviders: bedrooms, remoteProviders: remotes,
                deviceResponder: runtime.providers.caller,
                canEditBedroom: canEditBedroom,
                stagedAssetURL: { [assets = prepared.assets] id in assets.assets.first { $0.id == id }?.fileURL },
                viewerResidentId: { [weak providers = runtime.providers] in providers?.roomResidentID },
                accountProvider: runtime.providers, settingsProviders: settings, shellHeader: runtime.providers.shellHeader,
                scheduleStore: runtime.providers.caller)
            next.scopedCollection = { [weak next, weak providers = runtime.providers, weak appState, sceneID] source, presentation, frame in
                guard let next, let providers, let value = next.navigation.snapshot.presentations.first(where: { $0.id == presentation }) else { return nil }
                let collection = providers.scopedCollection(source, document: next.publication.document, window: sceneID, presentation: presentation, frame: frame,
                                                  arguments: value.arguments(at: frame), appState: appState, localState: next.localState)
                let key = "\(source):\(presentation.uuidString):\(frame)"
                collection?.publish = { [weak next] rows, change, complete in next?.callRunner.engine.store.sourcePublished(key, rows, change: change, complete: complete) }
                return collection
            }
            next.detachPresentation = { [weak providers = runtime.providers] presentation in providers?.flows.detachPresentation(presentation) }
            next.detachPresentationFrame = { [weak providers = runtime.providers] presentation, frame in providers?.flows.detachPresentationFrame(presentation, frame: frame) }
            next.loadViewIfNeeded()
            next.view.frame = CGRect(origin: .zero, size: size)
            next.view.setNeedsLayout()
            next.view.layoutIfNeeded()
        }
        return ApplyPlan(validate: { [weak self] in
            guard let self, self.session.isCurrentConnection(self.connection),
                  self.renderer === previous, self.view.bounds.size == size,
                  self.traitCollection.displayScale == scale else {
                throw UKServerUIRendererError(code: .interactionBlocked, pointer: "/document")
            }
            if requireBackdropImage { _ = try prepared.readyBackdrop(for: self) }
            guard backdrop.blur.percent == preparedBlurPercent else {
                throw UKServerUIRendererError(code: .interactionBlocked, pointer: "/document/theme/background")
            }
            if previous != nil {
                try next.validateUpdate(publication, collections: collections, records: records,
                                        formFlowHost: formFlowHost, settingsProviders: settings,
                                        bedroomProviders: bedrooms, remoteProviders: remotes,
                                        canEditBedroom: canEditBedroom)
            }
        }, apply: { [weak self] in
            guard let self else { throw CancellationError() }
            let attaching = renderer == nil
            if !attaching {
                try next.apply(publication: publication, backdrop: backdrop, collections: collections, records: records,
                               formFlowHost: formFlowHost, settingsProviders: settings, bedroomProviders: bedrooms, remoteProviders: remotes,
                               canEditBedroom: canEditBedroom)
            } else {
                addChild(next)
                next.view.frame = view.bounds
                next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                view.insertSubview(next.view, at: 0)
                next.didMove(toParent: self)
                renderer = next
                joinArrival(next)
                firstLoadDeadline?.cancel()
                resumeLayoutWaiters()
                Telemetry.endTracked(Telemetry.Name.snapshotShown)
                Task { [weak self] in
                    guard let self, self.session.isCurrentConnection(self.connection) else { return }
                    if self.lastConnected { await self.session.setup.offerIfNeeded() }
                }
            }
            runtime.providers.adoptPreferences(sceneID: sceneID, blur: backdrop.blur)
            recovery?.removeFromSuperview()
            recovery = nil
            if let noticeView { view.bringSubviewToFront(noticeView) }
            // A cached layout can attach after viewDidLoad without changing the store's current publication.
            if attaching { observeNavigation() }
            else { openPendingDestination() }
        })
    }

    private func observeNavigation() {
        navigationObservation?.cancel()
        navigationObservation = UKObservation { [weak self] in
            guard let self else { return }
            _ = self.runtime.store?.current
            _ = self.renderer?.navigation.snapshot
            _ = self.session.push.pendingRequest
            self.openPendingDestination()
            // Navigation can end an interaction even when the host does not lay out again.
            self.runtime.interactionMayHaveEnded()
        }
    }

    /// Opens the link a notification, Live Activity, search result or shortcut asked for. The renderer closes what is open and asks
    /// about changes; while it must wait (a save, an alert) the link is kept and looked at again.
    private func openPendingDestination() {
        guard routing == nil, runtime.routingScene == nil, let request = session.push.pendingRequest, let renderer else { return }
        routing = request
        runtime.routingScene = sceneID
        do {
            try renderer.openSystemRoute(request.route) { [weak self] outcome in self?.routeEnded(request, outcome) }
        } catch { routeEnded(request, .waiting) }
    }

    private func routeEnded(_ request: PushNavigationRequest, _ outcome: UKServerUIRenderer.SystemRouteOutcome) {
        routing = nil
        if runtime.routingScene == sceneID { runtime.routingScene = nil }
        if outcome != .waiting { session.push.didOpen(request) }
        guard session.push.pendingRequest != nil else { return }
        routeWait?.cancel()
        routeWait = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.openPendingDestination()
        }
    }

    /// Whether this window is in the middle of something a background change must not disturb.
    var isInteracting: Bool { renderer?.isInteracting == true }

    /// Holds the root's arrival until the layout is on screen or `timeout` passes, so the sign-in layer does not lift onto the
    /// recovery ground when a layout is about to arrive. Returns at once when there is nothing to wait for.
    func awaitFirstLayout(timeout: Duration) async {
        guard renderer == nil, runtime.store?.remote == .waiting || runtime.store?.remote == .published else { return }
        let id = UUID()
        await withCheckedContinuation { continuation in
            layoutWaiters[id] = continuation
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.layoutWaiters.removeValue(forKey: id)?.resume()
            }
        }
    }

    private func resumeLayoutWaiters() {
        let waiting = layoutWaiters
        layoutWaiters = [:]
        waiting.values.forEach { $0.resume() }
    }

    /// The renderer joins Home's arrival after a sign-in: while it is held back every surface (everything but the backdrop,
    /// which times itself) rises in staggered by the same 60 ms steps the compiled pages used. At any other time this does nothing.
    private func joinArrival(_ renderer: UKServerUIRenderer) {
        guard let arrival = environment.arrival, arrival.isActive, !arrival.isRevealed else { return }
        var index = 1
        for child in renderer.view.subviews where !(child is UKBackdropView) && !child.isHidden && child.alpha == 1 {
            UKArrivalMotion.apply(to: child, shell: environment, kind: .rise, index: index, bag: bag)
            index += 1
        }
    }

    private func showStatus() {
        let state = runtime.store?.status ?? .idle
        if !isRetrying, state != .failure(.subscription) { refusedAgain = false }
        if renderer != nil {
            showNotice(status: state)
            return
        }
        recovery?.removeFromSuperview()
        let remote = runtime.store?.remote ?? .waiting
        let next = Boundary(remote: remote, status: state, storeMissing: runtime.store == nil,
                            expired: loadingExpired || retryUnanswered, adoptionFailed: adoptionFailed, refusedAgain: refusedAgain)
        if next.isFinal { resumeLayoutWaiters() }
        // A retry passes through waiting; the page keeps its words and its busy button until the answer is known.
        let boundary = isRetrying ? self.boundary ?? next : next
        self.boundary = boundary
        let main = UKStateMessageView(symbol: boundary.symbol,
            title: boundary.title, message: boundary.message, actionTitle: boundary.canRetry ? BoundaryCopy.tryAgain : nil,
            actionIdentifier: "server-ui.production.retry", action: !boundary.canRetry ? nil : { [weak self] in
                self?.retryLayout()
            }, actionBusyTitle: isRetrying ? BoundaryCopy.tryingAgain : nil, identifier: "server-ui.production.recovery")
        let signOut = UKPrimaryButton(BoundaryCopy.signOut, prominence: .destructive) { [weak self] in self?.confirmSignOut() }
        signOut.accessibilityIdentifier = "server-ui.production.signOut"
        let signOutRow = UKPillRow(signOut, side: HassTokens.Spacing.l, bottom: HassTokens.Spacing.l)
        #if DEBUG
        // The rejection's case and pointer, never a value, so a device run's log says why the boundary is showing.
        let reason = runtime.store?.rejection ?? adoptionDiagnostic
            ?? "no rejection; remote=\(remote), status=\(state), expired=\(loadingExpired)"
        Self.log.debug("layout boundary: \(reason, privacy: .public)")
        #endif
        let stack = UIStackView(arrangedSubviews: [main, signOutRow])
        stack.axis = .vertical
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        // On a window with a hinge band the whole column (state, Sign Out) sits in the leading region; lying flat and
        // everywhere else it is centred (`HingeAvoidance`, as `UKStateMessageOverlay(leadingOnHinge:)` does).
        let region = UKHingeClearingView(content: scroll, leadingOnly: true)
        region.translatesAutoresizingMaskIntoConstraints = false
        region.accessibilityIdentifier = "server-ui.production.recoveryRegion"
        view.insertSubview(region, at: 0)
        NSLayoutConstraint.activate([
            region.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            region.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            region.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            region.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            stack.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        recovery = region
    }

    /// Asks Home Assistant for the layout again; the button pressed shows its busy title until the answer has been judged.
    private func retryLayout() {
        guard !isRetrying else { return }
        isRetrying = true
        retryUnanswered = false
        closedNotice = nil
        showStatus()
        Announcer.announce(BoundaryCopy.tryingAgain)
        Task { [weak self, runtime] in
            // An answer can arrive within a frame; the busy title stays long enough to be seen as an answer to the press.
            async let shown: Void? = try? Task.sleep(for: .milliseconds(600))
            let outcome = await runtime.retry()
            _ = await shown
            guard let self else { return }
            isRetrying = false
            // Another window may hold the copy this one could not draw: it is tried once more.
            if adoptionFailed {
                (adoptionAttempted, adoptionFailed) = (false, false)
                adoptSavedPublicationIfNeeded()
            }
            retryUnanswered = outcome == .noAnswer
            refusedAgain = outcome == .answered && runtime.store?.status == .failure(.subscription)
            let had = notice
            showStatus()
            if renderer != nil, notice == nil { Announcer.announce(UKServerUILayoutNotice.updated) }
            else if let notice, notice == had { Announcer.announce("\(notice.title). \(notice.message)") }
        }
    }

    // MARK: - The notice over a layout

    private func showNotice(status: ServerUIPublicationStatus) {
        // While a retry runs the store passes through loading; the words stay so the card does not blink out and back.
        if isRetrying, let notice {
            noticeView?.update(notice, isRetrying: true)
            return
        }
        // Any answer the store took settles an unanswered retry.
        if status == .loading { retryUnanswered = false }
        let next = UKServerUILayoutNotice(remote: runtime.store?.remote ?? .waiting, status: status,
                                          unanswered: retryUnanswered, refusedAgain: refusedAgain,
                                          providerFailure: runtime.providerFailure)
        if next != closedNotice { closedNotice = nil }
        let changed = next != notice
        notice = next
        guard let next, next != closedNotice else { return hideNotice() }
        let card = noticeView ?? presentNotice()
        card.update(next, isRetrying: false)
        if changed { Announcer.announce("\(next.title). \(next.message)") }
    }

    private func presentNotice() -> UKServerUILayoutNoticeView {
        let card = UKServerUILayoutNoticeView(onRetry: { [weak self] in self?.retryLayout() }, onClose: { [weak self] in
            guard let self else { return }
            closedNotice = notice
            hideNotice()
        })
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        let space = UILayoutGuide()
        card.addLayoutGuide(space)
        let edges = NoticeEdges(top: space.topAnchor.constraint(equalTo: view.topAnchor),
                                leading: space.leftAnchor.constraint(equalTo: view.leftAnchor),
                                trailing: space.rightAnchor.constraint(equalTo: view.rightAnchor),
                                bottom: space.bottomAnchor.constraint(equalTo: view.bottomAnchor))
        let width = card.widthAnchor.constraint(equalToConstant: UKServerUILayoutNoticeView.maximumWidth)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            edges.top, edges.leading, edges.trailing, edges.bottom, width,
            card.centerXAnchor.constraint(equalTo: space.centerXAnchor),
            card.widthAnchor.constraint(lessThanOrEqualTo: space.widthAnchor),
            card.topAnchor.constraint(greaterThanOrEqualTo: space.topAnchor),
            card.bottomAnchor.constraint(equalTo: space.bottomAnchor),
        ])
        noticeView = card
        noticeEdges = edges
        placeNotice()
        view.layoutIfNeeded()
        card.alpha = 0
        if !UKMotion.reduceMotion { card.transform = CGAffineTransform(translationX: 0, y: HassTokens.Spacing.xl) }
        UKMotion.animate(.standard, reduced: .reducedMoment, animations: {
            card.alpha = 1
            card.transform = .identity
        })
        return card
    }

    private func hideNotice() {
        guard let card = noticeView else { return }
        noticeView = nil
        noticeEdges = nil
        card.isUserInteractionEnabled = false
        UKMotion.animate(.standard, reduced: .reducedMoment, animations: {
            card.alpha = 0
            if !UKMotion.reduceMotion { card.transform = CGAffineTransform(translationX: 0, y: HassTokens.Spacing.xl) }
        }, completion: { _ in card.removeFromSuperview() })
    }

    /// Keeps the card clear of whatever bar the layout draws, on any edge, and, partly folded, in the leading region.
    private func placeNotice() {
        guard let noticeEdges else { return }
        let page = renderer?.pageInsets ?? view.safeAreaInsets, margin = HassTokens.Spacing.l
        let right = UKHinge.frame.map { view.bounds.width - view.convert($0, from: nil).minX } ?? page.right
        for (edge, constant) in [(noticeEdges.top, page.top + HassTokens.Spacing.s), (noticeEdges.leading, page.left + margin),
                                 (noticeEdges.trailing, -(right + margin)), (noticeEdges.bottom, -(page.bottom + HassTokens.Spacing.s))]
        where edge.constant != constant { edge.constant = constant }
    }

    private func confirmSignOut() {
        let spec = AlertCopy.signOut
        let alert = UIAlertController(title: spec.title, message: spec.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: spec.cancel.title, style: .cancel))
        alert.addAction(UIAlertAction(title: spec.confirm.title, style: .destructive) { [weak self] _ in
            self?.signOutConfirmed()
        })
        present(alert, animated: true)
    }

    private func signOutConfirmed() {
        Task { [weak self] in
            guard let self else { return }
            do { try await self.session.confirmedSignOut() }
            catch {
                let spec = AlertCopy.signOutFailed(device: .current)
                let failure = UIAlertController(title: spec.title, message: spec.message, preferredStyle: .alert)
                failure.addAction(UIAlertAction(title: spec.cancel.title, style: .cancel))
                failure.addAction(UIAlertAction(title: spec.confirm.title, style: .default) { [weak self] _ in
                    self?.signOutConfirmed()
                })
                self.present(failure, animated: true)
            }
        }
    }
}
#endif
