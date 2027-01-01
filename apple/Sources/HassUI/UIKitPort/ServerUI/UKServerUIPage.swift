#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Keyed page body

/// A composed page keeps the canonical title, fade, insets and scrolling. It never uses the legacy section menu.
@MainActor
final class UKServerUIPage: UKPageViewController, UKSheetFitting, UKColumnExitRequesting, UIScrollViewDelegate {
    typealias D = ServerUICompositionDocument
    enum NavigationSubtitleOwner: Hashable {
        case form
        case recordCoverage
    }
    private enum NavigationSubtitleValue: Equatable {
        case text(String)
        case clear

        init(_ text: String?) {
            self = text.map(Self.text) ?? .clear
        }

        var text: String? {
            guard case .text(let value) = self else { return nil }
            return value
        }
    }
    /// The id of the surface (page or modal) this controller shows.
    let surfaceID: String
    private(set) var definition: D.Surface
    /// The navigation root (a tab or the modal) whose stack holds this page.
    let root: ServerUINavigationState.Root
    /// The modal instance this page belongs to, or `nil` when it sits in a tab stack.
    let presentationID: UUID?
    let weatherModeScope: UKServerUIWeatherModeScope?
    /// How many pages sit below this one in its stack.
    let depth: Int
    var frameWasModal = false
    var frameArguments: [String: JSONValue]?
    weak var renderer: UKServerUIRenderer?
    let continuousLinks = UKServerUIContinuousLinks()
    /// Whether this page is on screen, read by the nodes that tick every second (``UKServerUIScreenPresence``).
    let presence = UKServerUIScreenPresence()
    /// Whether the nodes' observations rest because the page is away (``restNodes()``).
    private var nodesRest = false
    private let column = UKColumnView()
    /// The body's content while the page's sections take the two sides of the hinge (`sh.fold-sides@1`), in both poses so a posture change
    /// only moves frames.
    private lazy var foldColumns = UKFoldColumns(
        spacing: 0, isRegular: { [weak self] in self?.traitCollection.horizontalSizeClass == .regular },
        offeredHeight: { [weak self] in self?.body?.bounds.height ?? 0 })
    /// Whether the body draws through ``foldColumns``.
    private(set) var drawsFoldSides = false
    /// The window's hinge while the Duo is partly folded, as the page's observer last read it; never read from a layout pass.
    private var foldHinge: CGRect?
    private(set) var body: UKPageScrollView?
    /// The one view the page's scroller sits in: the ``body`` column, or a record collection's own scroller.
    private let slot = UIView()
    private var keyboardBodyLimit: NSLayoutConstraint?
    private(set) var formAppearanceIsSettled = false
    /// The scroll view that drives the large title, the header fade and the pinned bar's inset: the ``body``, or the record
    /// collection's scroller when the body is a single Todo, Inventory or Recipes collection.
    private(set) var pageScroll: UIScrollView?
    /// The id of the collection hosted as the page's scroller, or nil while the column is.
    private var scrollerCollectionID: String?
    private(set) var nodes: [String: UKServerUINode] = [:]
    /// Present only for a modal root with the grouped reveal.
    var sheetReadiness: UKServerUISheetReadiness?
    /// The scope of each repeat cell, kept across publications so a cell keeps its record and its views.
    private var cellScopes: [String: UKServerUICellScope] = [:]
    private var inheritedGroups: [D.ChromeGroup]
    /// What the bar leaves out of the inherited groups (`sh.page-chrome-hide@1`): this page's own hides, or, for the page that hosts columns in a wide window, those
    /// of the page opened last, because the columns share one bar.
    var chromeHides: D.PageHides? {
        didSet { if chromeHides != oldValue, isViewLoaded { refreshChrome() } }
    }
    private var closePolicy: D.Close?
    private lazy var chrome = UKServerUIChrome(page: self)
    private var authoredSheetSubtitleDefinition: D.StringValue?
    private var authoredSheetSubtitleText: String?
    private var authoredSheetSubtitleMemory = ServerUITextMemory()
    private var navigationSubtitleOverrides: [NavigationSubtitleOwner: NavigationSubtitleValue] = [:]
    private let subtitleBag = UKObservationBag()
    private let layoutBag = UKObservationBag()
    private var groundSource: UKServerUIWeatherSource?
    private var groundObservation: UKObservation?
    private let forecastOwner = UUID()
    private let forecastBag = UKObservationBag()
    private var forecastSources: [String: UKServerUIWeatherSource] = [:]
    private(set) var weatherAtmosphere: UKWeatherAtmosphereView?
    /// Text shown in the empty detail column when the page lays out in columns, or `nil` for a single page.
    let columnPlaceholder: String?
    private(set) var columns: UKColumnsViewController?
    private var columnBar: UKColumnBar?
    private let columnAction = UIBarButtonItem()
    private var columnGroup: UIBarButtonItemGroup?
    private let bedroomVisitID = UUID().uuidString
    private(set) var bedroomDrafts: [String: ServerUIBedroomDraft] = [:]
    private var bedroomOwners: [String: ServerUIBedroomSession] = [:]
    private var bedroomErrors: [String: String] = [:]
    private var bedroomBack: UIBarButtonItem?

    deinit {
        let owners = bedroomOwners
        let owned = bedroomDrafts.compactMap { key, draft in owners[key].map { ($0, draft) } }
        Task { @MainActor in owned.forEach { owner, draft in owner.retire(draft) } }
        let forecasts = forecastSources.values, owner = forecastOwner
        if !forecasts.isEmpty { Task { @MainActor in forecasts.forEach { $0.setVisible(owner, false) } } }
    }

    /// Logical removal releases ownership even while UIKit retains a departed page for its transition.
    func retireBedroomDrafts() {
        for (sourceID, draft) in bedroomDrafts { bedroomOwners[sourceID]?.retire(draft) }
    }

    /// The page draws its own header buttons from the authored chrome, not the shared header.
    /// The scroller a sheet measures to fit this page.
    var sheetFitScrollView: UIScrollView? { pageScroll }
    var sheetFitViewportHeight: CGFloat? { keyboardBodyLimit == nil ? nil : slot.bounds.height }
    /// The page's form, when it hosts one.
    var formView: UKServerUIFormView? { nodes.values.compactMap { $0.view as? UKServerUIFormView }.first }
    /// The authored pinned-actions bar, when the page declares one.
    var pinnedDefinition: D.PinnedActions? {
        definition.components.compactMap { if case .pinnedActions(let value) = $0 { value } else { nil } }.first
    }
    /// A UIKit sheet above this page keeps its floating actions at rest, even if the nodes are rebuilt.
    var hasSheetOverFloatingActions = false {
        didSet {
            guard oldValue != hasSheetOverFloatingActions else { return }
            for node in nodes.values {
                (node.view as? UKServerUIPinnedActions)?.setSheetOverFloatingActions(hasSheetOverFloatingActions)
            }
        }
    }

    /// Whether popping this page in a column is allowed, needs a discard, or is blocked.
    var columnPopDecision: UKColumnPopDecision {
        if formView?.blocksExit == true || blocksRecordExit { return .block }
        if let gate = renderer?.nativeExitGate, gate.blocksExit(self) { return gate.canDiscard(self) ? .confirmDiscard : .block }
        return formView?.needsDiscard == true ? .confirmDiscard : .allow
    }
    /// Asks before leaving a column, running `completion` once the discard guards agree.
    /// - Parameters:
    ///   - leaving: The pages being left.
    ///   - completion: Runs when leaving is allowed.
    func requestColumnExit(leaving: [UIViewController] = [], completion: @escaping () -> Void) {
        renderer?.requestNativeExit(from: self,
            leaving: leaving.isEmpty ? [self] : leaving.compactMap { $0 as? UKServerUIPage }, completion: completion)
    }
    /// Whether a record collection or form on this page has an unsaved change that blocks leaving.
    var blocksRecordExit: Bool {
        guard let renderer else { return false }
        func pending(_ components: [D.Component]) -> Bool {
            components.contains {
                if case .recipePart(let value) = $0 { return renderer.records.recipes[value.providerId]?.hasPendingIntent == true }
                if case .collection(let value) = $0 { return renderer.recordCollection(value.providerId)?.hasPendingIntent == true }
                return pending($0.childComponents)
            }
        }
        return pending(definition.components)
    }

    /// Re-measures the body and the column bar after a layout pass.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if formView?.hostsCamera == true { formView?.applyCameraGeometry() }
        if nodesRest, view.window != nil { wakeNodes() }
        if keyboardBodyLimit != nil { formView?.requestInitialFocus() }
        nodes.values.compactMap { $0.view as? UKServerUIPinnedActions }.forEach { $0.layoutChanged() }
        nodes.values.compactMap { $0.view as? UKServerUILocalTabs }.forEach { $0.layoutChanged() }
    }

    /// Whether the page lays out as a master and detail pair at the current width.
    var wantsColumns: Bool {
        columns != nil && !(parent is UKColumnsViewController)
            && SplitPolicy.allowsSplit(size: view.bounds.size, isRegularWidth: traitCollection.horizontalSizeClass == .regular)
    }

    init(surface: D.Surface, context: UKContext, root: ServerUINavigationState.Root,
         presentationID: UUID?, depth: Int, inheritedGroups: [D.ChromeGroup], close: D.Close?,
         renderer: UKServerUIRenderer, columnPlaceholder: String? = nil, weatherModeScope: UKServerUIWeatherModeScope? = nil,
         authoredSheetSubtitle: D.StringValue? = nil) {
        surfaceID = surface.id
        definition = surface
        self.root = root
        self.presentationID = presentationID
        self.weatherModeScope = weatherModeScope
        self.depth = depth
        self.inheritedGroups = inheritedGroups
        closePolicy = close
        self.renderer = renderer
        authoredSheetSubtitleDefinition = authoredSheetSubtitle
        self.columnPlaceholder = columnPlaceholder
        super.init(context: context.with { $0.inkDefault = TileInkDefault(renderer.publication.inkDefault) }, title: surface.title)
        subtitleBag.evaluatesAuthoredLogic = true
        subtitleBag.logicTally = renderer.bindings.logicTally
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Builds the scroller, the optional column host and the first set of keyed nodes.
    override func viewDidLoad() {
        super.viewDidLoad()
        syncSurfaceGround()
        let body = UKPageScrollView(content: column)
        body.delegate = self
        self.body = body
        slot.backgroundColor = .clear
        slot.addSubview(body)
        pinBody(body)
        pageScroll = body
        if let columnPlaceholder {
            let columns = UKColumnsViewController(rootView: slot, shell: context.shell) {
                UKPanePlaceholderViewController(symbol: "square.and.pencil", text: columnPlaceholder, identifier: "server-ui.column.placeholder")
            }
            self.columns = columns
            columns.pushesCollapsedPages = false
            columns.onUserPop = { [weak self] count in
                guard let self else { return }
                renderer?.columnPopped(from: self, kept: count)
            }
            columns.onSettled = { [weak self] in self?.renderer?.columnsSettled() }
            addChild(columns)
            contentView.addSubview(columns.view)
            columns.view.ukPin(to: contentView)
            columns.didMove(toParent: self)
            setPageScrollView(body)
        } else {
            slot.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(slot)
            slot.ukPin(to: contentView)
            setPageScrollView(body)
        }
        render()
        observeAuthoredSheetSubtitle()
        bag.observe { [weak self] in
            guard let self else { return }
            _ = self.context.shell?.chrome
            _ = self.context.shell?.inVerticalBar
            let hinge = self.context.shell?.windowHinge
            if self.foldHinge != hinge {
                self.foldHinge = hinge
                if self.drawsFoldSides { self.foldColumns.hinge = hinge }
                self.narrowScroller()
            }
            self.refreshTitle()
            self.refreshChrome()
            _ = self.bedroomDrafts.values.contains(where: \.blocksExit)
            self.renderer?.updateSettingsExitGuard()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLayoutDirection.self]) {
            (page: UKServerUIPage, _) in page.render()
        }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        // Moving into a column turns the sides off; moving out of one turns them on again.
        if isViewLoaded, definition.usesFoldSides { render() }
    }

    /// Updates values and keyed children in place; a publication is not a new page instance.
    func update(_ surface: D.Surface, inheritedGroups: [D.ChromeGroup], close: D.Close?,
                authoredSheetSubtitle: D.StringValue?) {
        definition = surface
        if !Self.containsRecipePart(surface.components) {
            navigationSubtitleOverrides.removeValue(forKey: .recordCoverage)
        }
        self.inheritedGroups = inheritedGroups
        closePolicy = close
        configureAuthoredSheetSubtitle(authoredSheetSubtitle)
        title = surface.title
        context.inkDefault = renderer.map { TileInkDefault($0.publication.inkDefault) } ?? .muted
        if isViewLoaded { syncSurfaceGround(); syncForecastDemand(); render(); refreshTitle() }
    }

    private static func containsRecipePart(_ components: [D.Component]) -> Bool {
        components.contains {
            if case .recipePart = $0 { return true }
            return containsRecipePart($0.childComponents)
        }
    }

    private func syncSurfaceGround() {
        switch definition.layout.ground {
        case .host:
            guard let weatherAtmosphere else { return }
            groundObservation?.cancel()
            groundObservation = nil
            groundSource = nil
            weatherAtmosphere.removeFromSuperview()
            self.weatherAtmosphere = nil
            view.backgroundColor = .systemGroupedBackground
        case .weatherAtmosphere(let sourceId):
            guard let renderer else { return }
            guard let source = renderer.bindings.weather[sourceId] else {
                renderer.onError(.init(code: .unavailableSource, pointer: "/document/dataSources"))
                return
            }

            guard groundSource !== source else { return }
            groundSource = source
            groundObservation?.cancel()
            let atmosphere: UKWeatherAtmosphereView
            if let weatherAtmosphere {
                atmosphere = weatherAtmosphere
            } else {
                atmosphere = UKWeatherAtmosphereView(scene: source.scene) { [weak self] color in
                    self?.view.backgroundColor = color
                }
                setSheetBackdrop(atmosphere, ground: atmosphere.baseColor)
                atmosphere.setPageScrolling(pageScroll.map { $0.isDragging || $0.isDecelerating || $0.isTracking } == true)
                weatherAtmosphere = atmosphere
            }
            var scene = atmosphere.scene
            groundObservation = UKObservation(track: { [weak source] in
                if let source { scene = source.scene }
            }, apply: { [weak atmosphere] in
                atmosphere?.configure(scene: scene)
            })
            if atmosphere.isHidden { groundObservation?.pause() }
        }
    }

    /// Keeps one lease per source for the visible surface, independent of how many of its nodes read forecasts.
    private func syncForecastDemand() {
        let bindings = renderer?.bindings
        let ids = presence.isOnScreen ? renderer?.publication.document.forecastSourcesBySurface[surfaceID] ?? [] : []
        let next = Dictionary(uniqueKeysWithValues: ids.compactMap { id in bindings?.weather[id].map { (id, $0) } })
        guard next.count != forecastSources.count || next.contains(where: { forecastSources[$0.key] !== $0.value }) else { return }
        for (id, source) in next where forecastSources[id] !== source { source.setVisible(forecastOwner, true) }
        for (id, source) in forecastSources where next[id] !== source { source.setVisible(forecastOwner, false) }
        forecastSources = next
        forecastBag.removeAll()
        for source in next.values { forecastBag.observe { [weak source] in source?.driver.refresh() } }
    }

    private func refreshTitle() {
        guard let id = definition.titleSourceId else { return }
        guard let provider = bedroomProvider(id), case .draft(let draft) = provider else {
            renderer?.onError(.init(code: .unavailableSource, pointer: "/document/dataSources"))
            return
        }
        title = draft.presentationTitle
    }

    /// The page is the only writer for its navigation subtitle: form chrome then record coverage override the modal root.
    func setNavigationSubtitleOverride(_ subtitle: String?, for owner: NavigationSubtitleOwner) {
        let next = NavigationSubtitleValue(subtitle)
        guard navigationSubtitleOverrides[owner] != next else { return }
        navigationSubtitleOverrides[owner] = next
        applyNavigationSubtitle()
    }

    /// Removing an override restores the next owner in precedence, including an authored root subtitle.
    func removeNavigationSubtitleOverride(for owner: NavigationSubtitleOwner) {
        guard navigationSubtitleOverrides.removeValue(forKey: owner) != nil else { return }
        applyNavigationSubtitle()
    }

    private func configureAuthoredSheetSubtitle(_ subtitle: D.StringValue?) {
        guard authoredSheetSubtitleDefinition != subtitle else { return }
        authoredSheetSubtitleDefinition = subtitle
        authoredSheetSubtitleText = nil
        authoredSheetSubtitleMemory = ServerUITextMemory()
        observeAuthoredSheetSubtitle()
        applyNavigationSubtitle()
    }

    private func observeAuthoredSheetSubtitle() {
        subtitleBag.removeAll()
        guard isViewLoaded, let subtitle = authoredSheetSubtitleDefinition, #available(iOS 26, *) else {
            applyNavigationSubtitle()
            return
        }
        var result = UKServerUIValue<String>.loading
        subtitleBag.observe(track: { [weak self] in
            guard let self, let renderer = self.renderer else { return }
            let bindings = renderer.bindings, previous = bindings.activePage
            bindings.activePage = self
            defer { bindings.activePage = previous }
            result = bindings.string(subtitle, memory: &self.authoredSheetSubtitleMemory)
        }, apply: { [weak self] in
            guard let self else { return }
            switch result {
            case .ready(let text): self.authoredSheetSubtitleText = text
            case .loading: break
            case .unavailable: self.authoredSheetSubtitleText = nil
            }
            self.applyNavigationSubtitle()
        })
    }

    private func applyNavigationSubtitle() {
        let subtitle: String?
        if let form = navigationSubtitleOverrides[.form] {
            subtitle = form.text
        } else if let record = navigationSubtitleOverrides[.recordCoverage] {
            subtitle = record.text
        } else {
            subtitle = authoredSheetSubtitleText
        }
        let next = subtitle?.isEmpty == false ? subtitle : nil
        if #available(iOS 26, *), navigationItem.subtitle != next {
            UKSheetSubtitle.apply(next, to: navigationItem)
        }
    }

    private var currentBedroomDrafts: [ServerUIBedroomDraft] {
        func sourceIDs(_ components: [D.Component]) -> [String] {
            components.flatMap { component -> [String] in
                if case .bedroom(let control) = component { return [control.sourceId] }
                return sourceIDs(component.childComponents)
            }
        }
        return Set(sourceIDs(definition.components)).compactMap { bedroomDrafts[$0] }
    }

    /// Rebuilds the bar items once the view is loaded; before that the first load builds them.
    func refreshNavigation() {
        if isViewLoaded { refreshChrome() }
    }

    /// Drives the large title, the header fade and the pinned bar from the scroll offset.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        nodes.values.compactMap { $0.view as? UKServerUICollectionView }.forEach { $0.viewportChanged() }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        weatherAtmosphere?.setPageScrolling(true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { weatherAtmosphere?.setPageScrolling(false) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        weatherAtmosphere?.setPageScrolling(false)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        weatherAtmosphere?.setPageScrolling(false)
    }

    override func scrollToTop(animated: Bool = true) {
        let moving = animated && pageScroll.map {
            $0.contentOffset.y > -$0.adjustedContentInset.top + 0.5
        } == true
        if moving { weatherAtmosphere?.setPageScrolling(true) }
        super.scrollToTop(animated: animated)
    }

    // A presented alert or sheet is part of the renderer's busy state; announce both edges.
    /// Presents a view controller and tells the renderer, so `isEnabled(_:from:)` sees the presentation begin and end.
    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        super.present(viewControllerToPresent, animated: flag) { [weak self] in
            completion?()
            self?.renderer?.busyState.changed()
        }
        renderer?.busyState.changed()
    }

    /// Dismisses a presented view controller and tells the renderer, so `isEnabled(_:from:)` sees the dismissal begin and end.
    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        super.dismiss(animated: flag) { [weak self] in
            completion?()
            self?.renderer?.busyState.changed()
        }
    }

    /// Opens the navigation flyout.
    override func openMenu() { renderer?.openMenu(from: self) }

    /// Re-opens a form that was parked while the page was away.
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        groundObservation?.resume()
        weatherAtmosphere?.isHidden = false
        weatherAtmosphere?.setPageScrolling(pageScroll.map {
            $0.isDragging || $0.isDecelerating || $0.isTracking
        } == true)
        presence.isOnScreen = true
        syncForecastDemand()
        wakeNodes()
        _ = subtitleBag.resume()
        formView?.reopenIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        formAppearanceIsSettled = true
        formView?.requestInitialFocus()
    }

    override func viewWillDisappear(_ animated: Bool) {
        formAppearanceIsSettled = false
        super.viewWillDisappear(animated)
        subtitleBag.pause()
    }

    /// Tells local tabs the page departed, so a reset-on-presentation tab can reset.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        weatherAtmosphere?.isHidden = true
        groundObservation?.pause()
        presence.isOnScreen = false
        syncForecastDemand()
        restNodes()
        nodes.values.compactMap { $0.view as? UKServerUILocalTabs }.forEach { $0.departed() }
    }

    /// Backs out or dismisses on the VoiceOver escape gesture.
    override func accessibilityPerformEscape() -> Bool {
        guard let renderer else { return false }
        if depth > 0 { renderer.activate(.back, from: self); return true }
        if presentationID != nil { renderer.activate(.dismiss(scope: .currentModal), from: self); return true }
        return false
    }

    /// Rebuilds the bar items from the authored chrome groups, keeping unchanged items in place.
    func refreshChrome() {
        let groups: [D.ChromeGroup]
        switch definition.toolbar {
        case .inherit: groups = ServerUIChromeHide.groups(inheritedGroups, applying: chromeHides)
        case .replace(let value): groups = value
        }
        chrome.apply(groups: groups, close: closePolicy)
        formView?.applyChrome()
        applyNavigationSubtitle()
        if formView == nil {
            let domainBlocked = renderer?.nativeExitGate?.blocksExit(self) == true
            UKDiscardGuard.apply(to: self, hasChanges: domainBlocked, isBusy: blocksRecordExit)
            let drafts = currentBedroomDrafts
            if depth > 0 && !drafts.isEmpty {
                navigationItem.hidesBackButton = true
                if bedroomBack == nil {
                    bedroomBack = UKSheetItems.back(identifier: "server-ui.alarm.back", hasChanges: false, presenter: self) { [weak self] in
                        guard let self else { return }
                        self.renderer?.activate(.back, from: self)
                    }
                }
                bedroomBack?.isEnabled = drafts.allSatisfy(\.canDiscard) && !blocksRecordExit
                navigationItem.leftBarButtonItems = bedroomBack.map { [$0] } ?? []
            } else if bedroomBack != nil {
                navigationItem.leftBarButtonItems = navigationItem.leftBarButtonItems?.filter { $0 !== bedroomBack }
                bedroomBack = nil
                navigationItem.hidesBackButton = false
            }
        }
        (parent as? UKColumnsViewController)?.pageStateChanged()
        if let pinnedDefinition {
            nodes.values.compactMap { $0.view as? UKServerUIPinnedActions }.first?.bind(pinnedDefinition, page: self)
        }
        if let columnGroup {
            navigationItem.leadingItemGroups = navigationItem.leadingItemGroups.filter { $0 !== columnGroup }
        }
        if let columnBar {
            columnAction.image = UIImage(systemName: columnBar.kind == .back ? "chevron.backward" : "xmark")
            columnAction.title = columnBar.kind == .back ? "Back" : "Close"
            columnAction.accessibilityLabel = columnAction.title
            columnAction.accessibilityIdentifier = columnBar.kind == .back ? "split.back" : "split.close"
            columnAction.isEnabled = columnBar.isEnabled
            columnAction.isHidden = columnBar.kind == .none
            columnAction.primaryAction = UIAction { _ in columnBar.perform() }
            let group = columnGroup ?? UIBarButtonItemGroup(barButtonItems: [], representativeItem: nil)
            group.barButtonItems = columnBar.items + [columnAction]
            columnGroup = group
            navigationItem.leadingItemGroups += [group]
        }
    }

    /// Installs or removes the column bar the page hosts.
    override func setColumnBar(_ bar: UKColumnBar?) {
        columnBar = bar
        if isViewLoaded { refreshChrome() }
    }

    /// Moves VoiceOver focus to the menu item.
    func focusMenu() { chrome.focusMenu() }

    /// Whether a focused field, a presented controller, a running tab swap or an active form, paged row or device interaction must keep a new publication from replacing the page.
    func blocksShellPublication(ignoring presentation: UIViewController? = nil) -> Bool {
        func hasFocus(_ view: UIView) -> Bool { view.isFirstResponder || view.subviews.contains(where: hasFocus) }
        let visiblePresentation = presentedViewController?.isBeingDismissed == true ? nil : presentedViewController
        return isViewLoaded && (hasFocus(view) || visiblePresentation != nil && visiblePresentation !== presentation || nodes.values.contains {
            ($0.view as? UKServerUILocalTabs)?.isTransitioning == true ||
            ($0.view as? UKServerUIPagedRow)?.blocksPublication == true || ($0.view as? UKRepeatView)?.blocksPublication == true ||
            ($0.view as? UKServerUIFormView)?.blocksPublication == true
                || ($0.view as? UKServerUIDeviceAtom)?.hasActiveInteraction == true
                || ($0.view as? UKGlassTileView)?.swipe?.isDragging == true
        })
    }

    private func render() {
        guard let renderer, let body else { return }
        let feedbackSources = Set(definition.components.compactMap { component -> String? in
            guard case .bedroom(let value) = component else { return nil }
            return value.kind == .wakeSummary || (value.kind == .feedback && value.parameter == "error") ? value.sourceId : nil
        })
        layoutBag.removeAll()
        let scrollerID = soleScrollingCollectionID(renderer)
        column.spacing = definition.layout.spacing.points
        body.padding = UKServerUIPreflight.padding(definition.layout.padding,
                                                   rightToLeft: view.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        switch definition.layout.maxWidth {
        case .unbounded: body.maxWidth = .greatestFiniteMagnitude
        case .points(let value): body.maxWidth = value
        }
        setFoldSides(on: allowsFoldSides && scrollerID == nil, body: body)
        var retained: [String: UKServerUINode] = [:]
        var retainedScopes: [String: UKServerUICellScope] = [:]
        defer { cellScopes = retainedScopes }
        var containerChanges: [(clear: () -> Void, install: () -> Void)] = []
        var railChanges: [(UKChipRailView, [UIView])] = []
        var sectionChanges: [UKRoomSectionContent] = []
        var layoutBindings: [() -> Void] = []
        // The repeat cell being built, if any: its nodes are keyed by cell and read the cell's record.
        var currentCell: UKServerUICellScope?
        var cellKey = ""
        let builder = UKServerUINodeBuilder { component in
            node(component)
        }
        func node(_ component: D.Component) -> UIView {
            let id = cellKey.isEmpty ? component.node.id : component.node.id + "#" + cellKey
            let entry = nodes[id].flatMap { $0.matches(component) ? $0 : nil } ?? UKServerUINode(component, surface: context.surface)
            retained[id] = entry
            entry.bag.removeAll()
            entry.bag.logicTally = renderer.bindings.logicTally
            if nodesRest { entry.bag.pause() } else { entry.bag.resume() }
            // Every run of the node's observations: in its repeat cell, and gated by whether this page is on screen, so a read of the second clock
            // (`now-second`, `sh.countdown@1`) on a page in another tab or under a pushed page keeps no tick running. A node that read the second
            // clock draws a value that changes every second: it carries `updatesFrequently`, so VoiceOver does not announce each change.
            entry.view.accessibilityTraits.remove(.updatesFrequently)
            let scope = currentCell, presence = presence, view = entry.view
            entry.bag.around = { @MainActor [weak self, weak renderer, weak presence, weak view, weak entry] (run: @MainActor () -> Void) in
                guard let bindings = renderer?.bindings else { return run() }
                entry?.runIsVisibility = false
                let outer = bindings.cell, page = bindings.activePage
                bindings.activePage = self
                if let scope { bindings.cell = scope }
                let ticks = bindings.appState.gatingSecondClock({ presence?.isOnScreen ?? true }, run)
                bindings.cell = outer
                bindings.activePage = page
                if ticks, entry?.runIsVisibility != true { view?.accessibilityTraits.insert(.updatesFrequently) }
            }
            if !cellKey.isEmpty { entry.view.accessibilityIdentifier = component.node.id + "." + cellKey.replacingOccurrences(of: "#", with: ".") }
            switch component {
            case .remoteImage(let remote):
                if let view = entry.view as? UKServerUIRemoteImage {
                    let reader = renderer.reader()
                    view.configure(remote, server: renderer.pageContext.connection?.server, reader: reader,
                        action: remote.action.map { action in { [weak renderer, weak self] in
                            guard let renderer, let self else { return }
                            try? renderer.activate(action, from: self, source: view)
                        } })
                }
            case .scheduleEditor(let definition):
                if let view = entry.view as? UKServerUIScheduleEditorView {
                    view.configure(reader: renderer.reader(), runner: renderer.callRunner)
                    view.bind(definition, store: renderer.scheduleStore, context: renderer.pageContext)
                }
            case .settingsControl(let control):
                if let view = entry.view as? UKServerUISettingsAtom, let provider = renderer.settingsProvider(for: control.sourceId) {
                    do { try view.bind(control, provider: provider, page: self) }
                    catch { renderer.onError(.init(code: .unavailableSource, pointer: "/document/dataSources")) }
                }
            case .statusRail(let rail):
                if let view = entry.view as? UKChipRailView {
                    view.followsFold = true
                    view.edgeInset = UKChipRailView.edgeInset(pagePadding: min(body.padding.left, body.padding.right))
                    let children = rail.children.map(node)
                    if entry.childViews != children {
                        entry.childViews = children
                        railChanges.append((view, children))
                    }
                }
            case .statusChip(let chip):
                if let view = entry.view as? UKStatusChipView {
                    var shown: ServerUIResolvedAppearance?
                    entry.bag.observe { [weak self, weak view, weak renderer] in
                        guard let self, let view, let renderer, let value = renderer.bindings.status(chip.sourceId) else { return }
                        let action: (() -> Void)? = chip.action.map { intent in
                            { [weak self, weak view] in
                                guard let self else { return }
                                self.renderer?.activate(intent, from: self, source: view)
                            }
                        }
                        let (look, text) = UKServerUIHomeViews.appearance(chip, value: value, in: renderer.reader(), keeping: shown)
                        shown = look
                        UKServerUIHomeViews.configure(view, chip: chip, value: value, appearance: look, text: text, action: action)
                    }
                }
            case .roomOverviewTile(let tile):
                if let view = entry.view as? UKGlassTileView {
                    var shown: ServerUIResolvedAppearance?
                    entry.bag.observe { [weak self, weak view, weak renderer] in
                        guard let self, let view, let renderer, let value = renderer.bindings.status(tile.chip.sourceId, words: tile.words) else { return }
                        let (appearance, text) = UKServerUIHomeViews.appearance(tile.chip, value: value, in: renderer.reader(), keeping: shown)
                        shown = appearance
                        var family: ColorFamily = .neutral
                        if case .homeStatus(_, let config) = renderer.bindings.definitions[tile.chip.sourceId], config.projection == .lights { family = .lights }
                        let fillPair = UKServerUIHomeViews.pair(appearance.fill)
                        let fill = fillPair?.light
                        let previousLabel = view.accessibilityLabel
                        let previousValue = view.accessibilityValue
                        var model = UKGlassTileModel(title: tile.chip.node.title, subtitle: text,
                                                     symbol: appearance.icon.drawn, family: family, fillRGB: fill,
                                                     isActive: value.active || fill != nil,
                                                     isUnavailable: value.unavailable, kind: tile.chip.action == nil ? .state : .navigate,
                                                     identifier: tile.chip.node.id, spokenValue: value.spoken)
                        model.glyphTint = value.unavailable ? nil : appearance.glyph.flatMap { UKServerUIHomeViews.pair($0) }
                        if case .push? = tile.chip.action { model.navigationEnabled = true }
                        if case .present? = tile.chip.action { model.navigationEnabled = true }
                        model.fillDarkRGB = fillPair.flatMap { $0.isFixed ? nil : $0.dark }
                        let power = tile.powerSourceId.flatMap { renderer.bindings.lights[$0] }
                        let powerSpec = power?.roomPower(title: tile.chip.node.title)
                        // An Automatic width follows the words: the grid gives the tile the tracks they need and they stay on one line.
                        if powerSpec != nil || tile.chip.node.hasAutomaticWidth { model.stateCandidates = [text] }
                        if var powerSpec {
                            powerSpec.isError = power?.isFailed == true
                            model.actions = [powerSpec].items
                            model.isError = powerSpec.isError
                        }
                        view.configure(model, environment: UKTileEnvironment(context: self.context), action: { [weak self, weak view] in
                            guard let self, let action = tile.chip.action else { return }
                            self.renderer?.activate(action, from: self, source: view)
                        }, perform: { [weak renderer] _ in
                            guard let renderer, let power, let powerSpec, let sourceID = tile.powerSourceId else { return }
                            do {
                                guard renderer.bindings.lights[sourceID] === power else { throw ServerUIHomeLightSource.Failure.invalidCommand }
                                try power.performRoomPower(title: tile.chip.node.title, expected: powerSpec)
                            } catch { renderer.onError(.init(code: .unavailableSource, pointer: "/document/dataSources")) }
                        })
                        UKServerUIHomeViews.announce(view, policy: tile.chip.announcement, previousLabel: previousLabel, previousValue: previousValue)
                        view.ukRemeasureContainers()
                    }
                }
            case .weatherPanel(let panel):
                if let view = entry.view as? UKServerUIWeatherPanel, let source = renderer.bindings.weather[panel.sourceId] {
                    let action: (() -> Void)? = panel.action.map { intent in
                        { [weak self, weak view] in
                            guard let self else { return }
                            self.renderer?.activate(intent, from: self, source: view)
                        }
                    }
                    let selection = weatherModeScope?.selection(for: panel.sourceId) ?? source.modeSelection
                    view.bind(panel, source: source, modeSelection: selection, action: action)
                }
            case .stateTile(let tile):
                UKServerUIStateTileViews.bind(tile, entry: entry, page: self, renderer: renderer,
                                              feedbackSources: feedbackSources)
            case .climate(let control):
                if let view = entry.view as? UKServerUIClimateControl,
                   let adapter = renderer.bindings.climates[control.props.sourceId] {
                    view.configure(control, adapter: adapter, context: context) { [weak self, weak view] action in
                        guard let self else { return }
                        self.renderer?.activate(action, from: self, source: view)
                    }
                }
            case .roomCard(let card): UKServerUIRooms.bind(card, entry: entry, page: self, chip: false)
            case .roomChip(let card): UKServerUIRooms.bind(card, entry: entry, page: self, chip: true)
            case .roomNavigationGrid(let grid):
                (entry.view as? UKServerUIRoomNavigationGrid)?.bind(grid, entry: entry, page: self)
            case .roomSection(let section):
                if let view = entry.view as? UKRoomSectionContent {
                    let children = section.children.map { ($0, node($0)) }
                    let items = children.filter { renderer.componentVisible($0.0) }.map { UKGridItem($0.1, span: $0.0.node.span) }
                    if view.itemViews != items.map(\.view) || view.itemSpans != items.map(\.span) { sectionChanges.append(view) }
                    var last: [UIView]?
                    layoutBindings.append { [weak view, weak renderer, weak self] in
                        entry.bag.observe { [weak view, weak renderer, weak self] in
                            guard let view, let renderer else { return }
                            let items = children.filter { renderer.componentVisible($0.0) }
                                .map { UKGridItem($0.1, span: $0.0.node.span) }
                            if last != items.map(\.view) {
                                view.configure(title: section.node.title, arrangement: section.layout,
                                               leadJoinsAtRegularWidth: section.leadJoinsAtRegularWidth, items: items)
                                last = items.map(\.view)
                                self?.body?.contentChanged(animated: false)
                            }
                        }
                    }
                }
            case .roomDeviceControl(let control):
                if let view = entry.view as? UKServerUIRoomDeviceAtom {
                    view.onNavigate = { [weak self] action, source in
                        guard let self else { return }
                        self.renderer?.activate(action, from: self, source: source)
                    }
                    view.update(control, source: renderer.bindings.devices[control.sourceId], context: context)
                }
            case .bedroom(let control):
                if let view = entry.view as? UKServerUIBedroomControl {
                    if let provider = bedroomProvider(control.sourceId) {
                        let navigate: (ServerUICompositionDocument.Action, UIView) -> Void = { [weak self] action, source in
                            guard let self else { return }
                            self.renderer?.activate(action, from: self, source: source)
                        }
                        let completed: () -> Void = { [weak self] in
                            guard let self else { return }
                            self.renderer?.activate(self.depth > 0 ? .back : .dismiss(scope: .currentModal), from: self)
                        }
                        if control.kind == .target {
                            let attachment = bedTargetAttachment(
                                nodeID: control.node.id, provider: provider, renderer: renderer)
                            let current: @MainActor () -> Bool = { [weak self, weak renderer, weak view] in
                                guard let self, let renderer, let view else { return false }
                                return self.bedTargetIsCurrent(
                                    attachment, nodeID: control.node.id, sourceID: control.sourceId,
                                    provider: provider, renderer: renderer, view: view)
                            }
                            view.configure(control, provider: provider, presenter: { [weak self] in self },
                                onError: { [weak renderer] in renderer?.onError($0) }, context: context,
                                targetAttachment: attachment,
                                targetCurrent: current, navigate: navigate, completed: completed)
                        } else {
                            view.configure(control, provider: provider, presenter: { [weak self] in self },
                                onError: { [weak renderer] in renderer?.onError($0) }, context: context,
                                sharedFeedback: feedbackSources.contains(control.sourceId),
                                navigate: navigate, completed: completed)
                        }
                    } else {
                        view.showUnavailable(control, message: bedroomErrors[control.sourceId] ?? control.unavailableText)
                    }
                }
            case .dialBedSideTarget(let control):
                if let view = entry.view as? UKServerUIBedroomControl {
                    if let provider = bedroomProvider(control.sourceId) {
                        let attachment = bedTargetAttachment(
                            nodeID: control.node.id, provider: provider, renderer: renderer)
                        view.configure(control, provider: provider, presenter: { [weak self] in self },
                                       onError: { [weak renderer] in renderer?.onError($0) },
                                       targetAttachment: attachment,
                                       targetCurrent: { [weak self, weak renderer, weak view] in
                                           guard let self, let renderer, let view else { return false }
                                           return self.bedTargetIsCurrent(
                                            attachment, nodeID: control.node.id, sourceID: control.sourceId,
                                            provider: provider, renderer: renderer, view: view)
                                       },
                                       context: context)
                    } else {
                        view.showUnavailable(control,
                            message: bedroomErrors[control.sourceId] ?? control.unavailableText)
                    }
                }
            case .deviceControl(let control):
                (entry.view as? UKServerUIDeviceAtom)?.bind(control, providers: renderer.deviceProviders, context: context,
                    presenter: { [weak self] in self }, navigate: { [weak self] action, source in
                        guard let self else { return }
                        self.renderer?.activate(action, from: self, source: source)
                    }, onError: { [weak renderer] in renderer?.onError($0) })
            case .vacuum(let control):
                (entry.view as? UKServerUIVacuumView)?.configure(control, source: renderer.bindings.vacuums[control.sourceId], page: self)
            case .accountHeader(let header):
                if let view = entry.view as? UKAccountHeaderView {
                    view.bindAvatar { [weak renderer] in
                        guard !ScreenshotPrivacy.isRedacting,
                              case .ready(_, _, let avatar) = renderer?.accountProvider?.account else { return nil }
                        return avatar
                    }
                    entry.bag.observe { [weak view, weak renderer] in
                        guard let view, let renderer else { return }
                        if ScreenshotPrivacy.isRedacting {
                            view.update(name: nil, server: "", fallbackName: header.fallbackName)
                        } else {
                            switch renderer.accountProvider?.account {
                            case .loading: view.update(name: nil, server: "", fallbackName: header.loadingText)
                            case .ready(let name, let server, _):
                                view.update(name: name, server: server, fallbackName: header.fallbackName)
                            case .unavailable, nil:
                                view.update(name: nil, server: "", fallbackName: header.unavailableText)
                            }
                        }
                        view.ukRemeasureContainers()
                    }
                }
            case .cameraTile(let camera):
                configureCamera(component, sourceID: camera.sourceId, entry: entry)
            case .cameraVideo(let camera):
                configureCamera(component, sourceID: camera.sourceId, entry: entry)
            case .cameraControls(let camera):
                configureCamera(component, sourceID: camera.sourceId, entry: entry)
            case .cameraViewer(let camera):
                configureCamera(component, sourceID: camera.sourceId, entry: entry)
            case .notificationBanner(let banner):
                if let view = entry.view as? UKNotificationPermissionPromptView {
                    entry.bag.observe { [weak view, weak renderer] in
                        guard let renderer else { return }
                        view?.apply(copy: .init(title: banner.node.title, message: banner.message,
                                               enable: banner.enableLabel, dismiss: banner.dismissLabel),
                                    busy: renderer.notificationSource.pendingNode != nil)
                        view?.isHidden = !renderer.notificationSource.visible
                    }
                    view.onEnable = { [weak renderer] in renderer?.notificationSource.enable(nodeID: banner.node.id) }
                    view.onDismiss = { [weak renderer] in renderer?.notificationSource.dismiss() }
                }
            case .bootstrapMessage(let message):
                (entry.view as? UKServerUIBootstrapMessage)?.apply(message)
            case .text(let text):
                if let view = entry.view as? UKServerUIText {
                    let memories = entry.textMemories
                    view.isSectionTitle = text.style == .sectionTitle
                    view.style = UKServerUIPreflight.textStyle(text.style)
                    entry.bag.observe { [weak view, weak renderer] in
                        guard let renderer else { return }
                        var look = text.look
                        look.ink = look.ink?.ruled(look.inkRule, in: renderer.reader())
                        view?.look = look
                        view?.apply(memories.string(text.value, slot: "value", bindings: renderer.bindings), unavailable: text.unavailableText)
                    }
                }
            case .grid(let grid):
                if let view = entry.view as? UKDynamicGridView {
                    view.configuration = UKServerUIPreflight.grid(grid, traits: traitCollection)
                    view.followsFold = grid.fold == .page && !isSheet && !context.isPane
                    let children = grid.children.map { ($0, node($0)) }
                    // A grid grouped by state arranges its tiles under headings and moves one when its state changes (`sh.grid-state-groups@1`).
                    if grid.groups != entry.grouping?.groups {
                        entry.grouping?.detach()
                        entry.grouping = grid.groups.map { UKServerUIGridGrouping($0, gridID: grid.node.id, grid: view, surface: context.surface) }
                    }
                    entry.grouping?.reapplyGeneration = { [weak self] in self?.context.store.reapplyGeneration ?? 0 }
                    entry.grouping?.relayout = { [weak self] animated in self?.body?.contentChanged(animated: animated) }
                    let grouping = entry.grouping
                    func arranged() -> [UKGridItem] {
                        let shown = children.filter { renderer.componentVisible($0.0) }.map { (view: $0.1, span: $0.0.node.span) }
                        return grouping?.items(shown) ?? shown.map { UKGridItem($0.view, span: $0.span) }
                    }
                    let items = arranged()
                    if view.items.map(\.view) != items.map(\.view) || view.items.map(\.span) != items.map(\.span) {
                        containerChanges.append(({ view.setItems([]) }, { view.setItems(items) }))
                    }
                    layoutBindings.append { [weak view, weak renderer, weak self] in
                        entry.bag.observe { [weak view, weak renderer, weak self] in
                            guard let view, let renderer else { return }
                            let items = arranged()
                            if view.items.map(\.view) != items.map(\.view) || view.items.map(\.span) != items.map(\.span) {
                                view.setItems(items)
                                self?.body?.contentChanged(animated: false)
                            }
                        }
                    }
                }
            case .infoBox(let value):
                if let view = entry.view as? UKServerUIInfoBox {
                    let memories = entry.textMemories
                    entry.bag.observe { [weak view, weak renderer] in
                        guard let renderer else { return }
                        view?.apply(value, bindings: renderer.bindings, memories: memories)
                    }
                }
            case .statusPill(let value):
                if let view = entry.view as? UKStatusPillView {
                    let memories = entry.textMemories
                    entry.bag.observe { [weak view, weak renderer] in
                        guard let renderer, let view else { return }
                        let text: String
                        var pending = false
                        var tone = value.resolvedTone(in: renderer.reader()).native
                        switch memories.string(value.value, slot: "value", bindings: renderer.bindings) {
                        case .ready(let value): text = value
                        case .loading: text = ""; pending = true
                        case .unavailable: text = value.unavailableText; tone = .unavailable
                        }
                        let detail: String?
                        if case .ready(let text) = memories.string(value.detail, slot: "detail", bindings: renderer.bindings), !text.isEmpty { detail = text }
                        else { detail = nil }
                        view.valuesPending = pending
                        view.configure(label: value.node.title, value: text, detail: detail, symbol: value.icon.drawn, tone: tone)
                    }
                }
            case .pagedRow(let value):
                if let view = entry.view as? UKServerUIPagedRow {
                    let children = value.children.map { ($0, node($0)) }
                    let reparent = view.needsReparent(children.filter { renderer.componentVisible($0.0) }.map(\.1))
                    containerChanges.append(({ if reparent { view.clear() } }, {
                        entry.bag.observe { [weak view, weak renderer, weak self] in
                            guard let view, let renderer else { return }
                            view.apply(value, children: children.filter { renderer.componentVisible($0.0) }.map(\.1))
                            self?.body?.contentChanged(animated: false)
                        }
                    }))
                }
            case .section(let section):
                if let view = entry.view as? UKServerUISection {
                    let children = section.children.map { ($0, node($0)) }
                    let views = children.filter { renderer.componentVisible($0.0) }.map(\.1)
                    let reparent = view.needsReparent(section, children: views)
                    containerChanges.append(({ if reparent { view.clear() } }, {
                        entry.bag.observe { [weak view, weak renderer, weak self] in
                            guard let view, let renderer, let self else { return }
                            let state = section.presentationProviderId.flatMap { renderer.records.sections[$0]?() } ?? .init()
                            view.apply(section, children: children.filter { renderer.componentVisible($0.0) }.map(\.1),
                                       surface: self.context.surface, state: state)
                            self.body?.contentChanged(animated: false)
                        }
                    }))
                }
            case .row(let row):
                if let view = entry.view as? UKServerUIRow {
                    entry.bag.observe { [weak self, weak view, weak renderer] in
                        guard let self, let renderer, let view else { return }
                        view.apply(row, bindings: renderer.bindings, surface: self.context.surface,
                                   enabled: row.action.map { renderer.isEnabled($0, from: self) && renderer.isEnabled(node: row.node) } ?? false) { [weak self, weak view] in
                            guard let self, let action = row.action else { return }
                            self.renderer?.activate(action, from: self, source: view, symbol: row.icon?.drawn ?? "")
                        }
                    }
                }
            case .overlay(let overlay):
                if let view = entry.view as? UKServerUIOverlayView {
                    let children = overlay.children.map { ($0, node($0)) }
                    let reparent = view.needsReparent(children.filter { renderer.componentVisible($0.0) }.map(\.1))
                    containerChanges.append(({ if reparent { view.clear() } }, {
                        entry.bag.observe { [weak view, weak renderer, weak self] in
                            guard let view, let renderer else { return }
                            let shown = children.filter { renderer.componentVisible($0.0) }
                            // The first child is the base; the rest are the controls on top.
                            let base = shown.first.flatMap { $0.0.node.id == overlay.children.first?.node.id ? $0.1 : nil }
                            view.apply(overlay, base: base, controls: shown.filter { $0.0.node.id != overlay.children.first?.node.id }
                                .map { ($0.0.node.id, $0.1) })
                            self?.body?.contentChanged(animated: false)
                        }
                    }))
                }
            case .stack(let stack):
                if let view = entry.view as? UKStackView {
                    let memories = entry.textMemories
                    let children = stack.children.map { ($0, node($0)) }
                    let reparent = view.needsReparent(children.filter { renderer.componentVisible($0.0) }.map(\.1))
                    containerChanges.append(({ if reparent { view.clear() } }, {
                        entry.bag.observe { [weak view, weak renderer, weak self] in
                            guard let view, let renderer, let self else { return }
                            UKServerUIStyleParts.apply(stack, to: view, children: children, page: self, renderer: renderer, memories: memories)
                            self.body?.contentChanged(animated: false)
                        }
                    }))
                }
            case .repeatNode(let value):
                if let view = entry.view as? UKRepeatView, let template = value.template {
                    let (plan, records, awaitsFirstRows) = renderer.repeatContent(value, page: self)
                    if let collection = value.collection {
                        let host = view.collectionView(collection) { scope in
                            let outer = currentCell, key = cellKey; currentCell = scope; cellKey = scope.slotID ?? key
                            defer { currentCell = outer; cellKey = key }
                            return node(template)
                        }
                        let evaluation = ServerUIRepeatCollectionEvaluator.evaluate(collection, records: records, environment: renderer.reader(page: self), limit: value.limit,
                            local: renderer.localState.values.mapValues(\.json), initial: Dictionary(uniqueKeysWithValues: renderer.publication.document.localState.map { ($0.id, $0.initial.json) }), phase: renderer.flowCollection(value.providerId, page: self)?.phase.rawValue ?? "ready")
                        host?.setState(words: value.words, truncated: value.truncatedText, limit: value.limit)
                        host?.setPhase(renderer.flowCollection(value.providerId, page: self)?.phase)
                        if let placeholder = value.placeholder { host?.placeholder = { node(placeholder) } }
                        host?.apply(evaluation, word: evaluation.noMatch ? collection.noMatchText : evaluation.rows.isEmpty ? host?.stateWord(phase: renderer.flowCollection(value.providerId, page: self)?.phase, noMatch: false) : nil)
                        view.collectionRows(evaluation.rows)
                        if host == nil {
                            entry.bag.observe { [weak view, weak renderer, weak self] in
                                guard let view, let renderer, let self else { return }
                                let (_, records, _) = renderer.repeatContent(value, page: self)
                                let evaluation = ServerUIRepeatCollectionEvaluator.evaluate(collection, records: records, environment: renderer.reader(page: self), limit: value.limit,
                                    local: renderer.localState.values.mapValues(\.json), initial: Dictionary(uniqueKeysWithValues: renderer.publication.document.localState.map { ($0.id, $0.initial.json) }))
                                view.collectionRows(evaluation.rows)
                            }
                        }
                        if let host {
                            host.setSurface(context.surface)
                            host.setState(words: value.words, truncated: value.truncatedText, limit: value.limit)
                            if let header = value.sectionHeader {
                                host.header = { section in
                                    let scope = UKServerUICellScope(index: section.index)
                                    scope.rebind(nil, index: section.index, rowKey: nil, section: section.scope)
                                    let outer = currentCell; currentCell = scope
                                    defer { currentCell = outer }
                                    return node(header)
                                }
                            }
                            host.controls.configure(collection, fields: renderer.publication.document.localState, values: renderer.localState.values)
                            host.controls.set = { [weak renderer] id, value in try? renderer?.localState.set(value, for: id) }
                            host.controls.reset = { [weak renderer] in
                                guard let renderer else { return }
                                for field in renderer.publication.document.localState where [collection.search?.stateId, collection.sort?.stateId, collection.sort?.reverse?.stateId].compactMap({ $0 }).contains(field.id) || collection.filters.contains(where: { $0.stateId == field.id }) {
                                    try? renderer.localState.set(field.initial, for: field.id)
                                }
                            }
                            if let source = renderer.flowCollection(value.providerId, page: self) {
                                host.setTrigger(value.loadMore?.trigger ?? "button")
                                host.setRefreshing(source.refreshing)
                                host.refreshAction = { await source.refresher?() }
                                host.moreAction = source.nextPage
                                host.paging(available: source.nextPage != nil, loading: source.nextPageLoading, failed: source.nextPageFailed,
                                            label: value.loadMore?.label ?? "Load More", retry: value.loadMore?.retryLabel ?? "Retry")
                            }
                            if let check = collection.checkable {
                                host.checked = { [weak host, weak renderer, weak self] key in
                                    guard let host, let renderer, let self else { return false }
                                    return renderer.withCellScope(of: host.rowHost(key)) { check.checked.evaluate(renderer.reader(page: self)) == .yes }
                                }
                                host.checkEnabled = { [weak host, weak renderer, weak self] key in
                                    guard let host, let renderer, let self else { return false }
                                    return check.enabledWhen.map { predicate in renderer.withCellScope(of: host.rowHost(key)) { predicate.evaluate(renderer.reader(page: self)) == .yes } } ?? true
                                }
                                host.checkLabel = { [weak host, weak renderer, weak self] key in
                                    guard let host, let renderer, let self else { return nil }
                                    return renderer.withCellScope(of: host.rowHost(key)) { check.label.evaluate(renderer.reader(page: self)).json?.string }
                                }
                                host.checkAction = { [weak host, weak renderer, weak self] key, next in
                                    guard let host, let renderer, let self, let action = next ? check.action : check.uncheck else { return }
                                    try? renderer.perform(action, from: self, source: host.rowHost(key), site: "\(value.node.id)#\(key)/check", completion: { [weak host] success in
                                        if !success { host?.fail(key) }
                                    })
                                }
                            }
                            entry.bag.observe { [weak host, weak renderer, weak self] in
                                guard let host, let renderer, let self else { return }
                                let (plan, records, _) = renderer.repeatContent(value, page: self)
                                let evaluation = ServerUIRepeatCollectionEvaluator.evaluate(collection, records: records, environment: renderer.reader(page: self), limit: value.limit,
                                    local: renderer.localState.values.mapValues(\.json), initial: Dictionary(uniqueKeysWithValues: renderer.publication.document.localState.map { ($0.id, $0.initial.json) }), phase: renderer.flowCollection(value.providerId, page: self)?.phase.rawValue ?? "ready")
                                let phase = renderer.flowCollection(value.providerId, page: self)?.phase
                                host.setPhase(phase)
                                let word = evaluation.noMatch ? collection.noMatchText : evaluation.rows.isEmpty || phase == .stale ? host.stateWord(phase: phase, noMatch: false) : nil
                                host.apply(evaluation, word: word)
                                host.controls.sync(renderer.localState.values)
                                if let source = renderer.flowCollection(value.providerId, page: self) {
                                    host.setRefreshing(source.refreshing)
                                    host.moreAction = source.nextPage
                                    let base = ServerUIRepeatCollectionEvaluator.evaluate(collection, records: source.records, environment: renderer.reader(page: self), limit: value.limit,
                                        local: renderer.localState.values.mapValues(\.json))
                                    host.unprojected(base.rows.count)
                                    host.paging(available: source.nextPage != nil, loading: source.nextPageLoading, failed: source.nextPageFailed)
                                    host.questionChanged(renderer.localState.values.keys.sorted().map { "\($0)=\(renderer.localState.values[$0]?.json ?? .null)" }.joined(separator: "|"), sourceCount: source.sourceCount)
                                }
                            }
                            host.swipe = { [weak host, weak renderer, weak self] key, leading in
                                guard let host, let renderer, let self else { return nil }
                                let side = leading ? collection.leading : collection.trailing
                                return UKSwipeAction.configuration((side?.actions ?? []).compactMap { action in
                                    guard key.hasPrefix("s:") || key.hasPrefix("n:") || key.hasPrefix("b:") else { return nil }
                                    let source = host.rowHost(key)
                                    if let when = action.when, renderer.withCellScope(of: source, { when.evaluate(renderer.reader(page: self)) != .yes }) { return nil }
                                    return UKSwipeAction(action.label, systemImage: action.symbol.drawn) { done in
                                        try? renderer.perform(action.action, from: self, source: source, site: "\(value.node.id)#\(key)/swipe/\(action.id)", completion: { done($0) })
                                    }
                                }, allowsFullSwipe: side?.fullSwipe ?? false)
                            }
                            host.actions = { [weak host, weak renderer, weak self] key, leading in
                                guard let host, let renderer, let self else { return [] }
                                let source = host.rowHost(key)
                                let side = leading ? collection.leading : collection.trailing
                                return (side?.actions ?? []).filter { action in
                                    guard let when = action.when else { return true }
                                    return renderer.withCellScope(of: source) { when.evaluate(renderer.reader(page: self)) == .yes }
                                }
                            }
                            host.runSwipe = { [weak host, weak renderer, weak self] key, leading, id in
                                guard let host, let renderer, let self, let action = (leading ? collection.leading : collection.trailing)?.actions.first(where: { $0.id == id }) else { return }
                                let source = host.rowHost(key)
                                if let when = action.when, renderer.withCellScope(of: source, { when.evaluate(renderer.reader(page: self)) != .yes }) { return }
                                try? renderer.perform(action.action, from: self, source: source, site: "\(value.node.id)#\(key)/swipe/\(id)")
                            }
                            host.menu = { [weak host, weak renderer, weak self] key in
                                guard let host, let renderer, let self else { return nil }
                                let actions = ((collection.leading?.actions ?? []) + (collection.trailing?.actions ?? [])).compactMap { action -> UIAction? in
                                    let leading = collection.leading?.actions.contains(where: { $0.id == action.id }) == true
                                    if let when = action.when, renderer.withCellScope(of: host.rowHost(key), { when.evaluate(renderer.reader(page: self)) != .yes }) { return nil }
                                    return UIAction(title: action.label) { [weak host] _ in host?.runSwipe(key, leading, action.id) }
                                }
                                return actions.isEmpty ? nil : UIMenu(children: actions)
                            }
                        }
                        break
                    }
                    let recordIdentity = renderer.repeatRecordIdentity(value)
                    let pagingIdentity = renderer.repeatPagingIdentity(value)
                    func key(_ record: JSONValue) -> String? {
                        guard let pagingIdentity else { return nil }
                        var scalar = record
                        for segment in pagingIdentity { scalar = scalar[segment] ?? .null }
                        let prefix: String, text: String
                        switch scalar {
                        case .string(let value): (prefix, text) = ("s", value.precomposedStringWithCanonicalMapping)
                        case .number(let value) where value.isFinite: (prefix, text) = ("n", ServerUIFlowText.numberText(value))
                        case .bool(let value): (prefix, text) = ("b", value ? "true" : "false")
                        default: return nil
                        }
                        return "r" + prefix + text.utf8.map { String(format: "%02x", $0) }.joined()
                    }
                    var hosts: [UKServerUICellHost] = []
                    var scopes: [UKServerUICellScope] = []
                    let count: Int
                    let isPlaceholder: Bool
                    var word: String?
                    switch plan.body {
                    case .cells(let shown): (count, isPlaceholder) = (shown, false)
                    case .placeholders(let shown): (count, isPlaceholder) = (shown, true); word = value.words.loading
                    case .word(let which): (count, isPlaceholder) = (0, false); word = plan.text(which, in: value.words)
                    }
                    for index in 0..<count {
                        let record = isPlaceholder ? nil : records[safe: index]
                        let part = isPlaceholder ? "p\(index)" : record.flatMap(key) ?? "\(index)"
                        let key = (cellKey.isEmpty ? "" : cellKey + "#") + part
                        let scopeKey = id + "#" + key
                        let scope = cellScopes[scopeKey] ?? UKServerUICellScope(index: index)
                        scope.setIndex(index)
                        scope.listRecords = { [weak renderer, weak self] in renderer?.repeatContent(value, page: self).values ?? [] }
                        cellScopes[scopeKey] = scope
                        retainedScopes[scopeKey] = scope
                        scope.set(record, identity: recordIdentity)
                        let (outerCell, outerKey) = (currentCell, cellKey)
                        (currentCell, cellKey) = (scope, key)
                        let content = node(isPlaceholder ? (value.placeholder ?? template) : template)
                        (currentCell, cellKey) = (outerCell, outerKey)
                        scopes.append(scope)
                        hosts.append(view.drawnCells.first { $0.scope === scope && $0.content === content }
                                     ?? UKServerUICellHost(scope: scope, content: content))
                    }
                    let showsStale = value.presentation.stale != .hidden
                    let truncated = records.count > value.limit ? value.truncatedText : nil
                    view.apply(value, cells: hosts, word: word, footnote: plan.isStale && showsStale ? value.words.stale : truncated,
                               isPlaceholder: isPlaceholder)
                    if let more = value.loadMore, let collection = renderer.flowCollection(value.providerId, page: self) {
                        view.paging(more, failed: collection.nextPageFailed, loading: collection.nextPageLoading,
                                    available: collection.nextPage != nil, action: collection.nextPage, recordCount: records.count)
                    }
                    view.reportSheetWait(awaitsFirstRows, to: sheetReadiness)
                    let drawn = plan
                    var last = records
                    layoutBindings.append { [weak view, weak renderer, weak self] in
                        entry.bag.observe { [weak self, weak renderer, weak view] in
                            // One write for each record that differs, to that cell's own scope; a different count or state re-arranges once.
                            guard let renderer, let view else { return }
                            let (now, records, awaitsFirstRows) = renderer.repeatContent(value, page: self)
                            if let more = value.loadMore, let collection = renderer.flowCollection(value.providerId, page: self) {
                                view.paging(more, failed: collection.nextPageFailed, loading: collection.nextPageLoading,
                                            available: collection.nextPage != nil, action: collection.nextPage, recordCount: records.count)
                            }
                            if records.count > value.limit, let text = value.truncatedText, now.body == drawn.body {
                                view.apply(value, cells: view.drawnCells, word: nil, footnote: text)
                            }
                            if now.body != drawn.body || (showsStale && now.isStale != drawn.isStale)
                                || (pagingIdentity != nil && last.map(key) != records.map(key)) {
                                DispatchQueue.main.async { [weak self] in self?.render() }
                                return
                            }
                            view.reportSheetWait(awaitsFirstRows, to: self?.sheetReadiness)
                            guard case .cells = now.body else { return }
                            for index in ServerUIRepeatDiff.between(last, records, limit: value.limit).changed {
                                scopes[safe: index]?.set(records[index])
                            }
                            last = records
                        }
                    }
                }
            case .shape(let shape):
                if let view = entry.view as? UKShapeView {
                    entry.bag.observe { [weak view, weak renderer] in
                        guard let renderer else { return }
                        var shown = shape
                        shown.fill = shape.fill.ruled(shape.fillRule, in: renderer.reader())
                        view?.apply(shown)
                    }
                }
            case .symbol(let part):
                if let view = entry.view as? UKSymbolPartView { UKServerUIStyleParts.bind(part, view: view, entry: entry, renderer: renderer) }
            case .chart(let chart):
                if let view = entry.view as? UKChartView { UKServerUIDataParts.bind(chart, view: view, entry: entry, renderer: renderer) }
            case .linearGauge(let gauge):
                if let view = entry.view as? UKLinearGaugeView { UKServerUIDataParts.bind(gauge, view: view, entry: entry, renderer: renderer) }
            case .dial(let dial):
                if let view = entry.view as? UKDialView { UKServerUIDataParts.bind(dial, view: view, entry: entry, renderer: renderer) }
            case .dialControl(let dial):
                if let view = entry.view as? UKServerUIDialControl {
                    UKServerUIDataParts.bind(dial, view: view, entry: entry, renderer: renderer, page: self)
                }
            case .arcTrack(let arc):
                if let view = entry.view as? UKArcTrackView { UKServerUIDataParts.bind(arc, view: view, entry: entry, renderer: renderer) }
            case .localTabs(let tabs):
                if let view = entry.view as? UKServerUILocalTabs {
                    let scope = tabs.scopeProviderId.flatMap { renderer.records.tabScopes[$0] }
                    var tabs = tabs
                    if let scope { tabs.tabs = tabs.tabs.filter { scope.allowedTabIDs.contains($0.id) } }
                    let children = tabs.tabs.map { $0.children.map { ($0, node($0)) } }
                    let areaChildren = tabs.areas.map { $0.children.map { ($0, node($0)) } }
                    let reparent = view.needsReparent(tabs, children: children.map { $0.map(\.1) }, areaChildren: areaChildren.map { $0.map(\.1) })
                    containerChanges.append(({ if reparent { view.clear() } }, {
                        if let scope {
                            do { try view.prepareScope(scope, stateID: tabs.stateId, state: renderer.localState) }
                            catch { renderer.onError(.init(code: .unavailableSource, pointer: "/document/localState")); return }
                        }
                        entry.bag.observe { [weak self, weak view, weak renderer, weak entry] in
                            guard let self, let view, let renderer, let entry,
                                  case .string(var selection)? = renderer.callRunner.local(tabs.stateId) else { return }
                            if !tabs.automatic.isEmpty {
                                // A rule that newly becomes the first match selects its panel once; the person's own choice then stands
                                // until the match changes again (it is not forced back while the rule keeps holding).
                                let reader = renderer.reader()
                                let match = tabs.automatic.first { $0.selectedWhen.evaluate(reader) == .yes }?.tabId
                                if match != entry.automaticMatch {
                                    entry.automaticMatch = match
                                    if let match, match != selection, (try? renderer.localState.set(.string(match), for: tabs.stateId)) != nil {
                                        selection = match
                                    }
                                }
                            }
                            let resolved: String
                            do { resolved = try view.resolveSelection(scope, stored: selection, value: tabs) }
                            catch { renderer.onError(.init(code: .unavailableSource, pointer: "/document/localState")); return }
                            if let title = scope?.title() { self.title = title }
                            // Tabs and areas hidden by their rules, the fallback tab and the areas that draw on the tab on show.
                            let layout = UKServerUITabLayout.resolve(tabs, requested: resolved, reader: renderer.reader(), memory: &entry.layoutMemory)
                            view.apply(layout.container, children: layout.keeping(children, parallelTo: tabs.tabs)
                                           .map { $0.filter { renderer.componentVisible($0.0) }.map(\.1) },
                                       areaChildren: areaChildren.map { $0.filter { renderer.componentVisible($0.0) }.map(\.1) },
                                       shownAreas: layout.shownAreas, selection: layout.selection, page: self,
                                       badges: scope?.badges() ?? [:]) { [weak self] value in
                                guard let self else { return }
                                self.view.endEditing(true)
                                self.renderer?.activate(.setLocal(stateId: tabs.stateId, value: .string(value)), from: self)
                            }
                            view.ukRemeasureContainers()
                        }
                    }))
                }
            case .localControl(let control):
                if let view = entry.view as? UKServerUILocalControl {
                    entry.bag.observe { [weak self, weak view, weak renderer] in
                        guard let self, let view, let renderer,
                              let field = renderer.publication.document.localState.first(where: { $0.id == control.stateId }),
                              let value = renderer.callRunner.local(control.stateId) else { return }
                        view.apply(control, field: field, value: value, surface: self.context.surface) { [weak self, weak view, weak renderer] value in
                            guard let self, let renderer else { return }
                            self.renderer?.activate(.setLocal(stateId: control.stateId, value: value), from: self)
                            if let accepted = renderer.callRunner.local(control.stateId) { view?.showAccepted(accepted) }
                        }
                    }
                }
            case .boundControl(let control):
                bindBoundControl(control, entry: entry, nodeKey: id, renderer: renderer)
            case .button(let button):
                if let wrapper = entry.view as? UKServerUIPrimaryButton {
                    entry.bag.observe { [weak self, weak wrapper, weak renderer] in
                        guard let self, let wrapper, let renderer else { return }
                        wrapper.show(title: button.node.title, symbol: button.icon?.drawn)
                        wrapper.button.accessibilityIdentifier = button.node.id
                        wrapper.button.isEnabled = renderer.isEnabled(button.action, from: self, site: button.node.id) && renderer.isEnabled(node: button.node)
                        wrapper.button.action = { [weak self, weak wrapper] in
                            guard let self else { return }
                            self.renderer?.activate(button.action, from: self, source: wrapper?.button, symbol: button.icon?.drawn ?? "")
                        }
                    }
                }
            case .collection(let value):
                if let view = entry.view as? UKServerUICollectionView, let source = renderer.recordCollection(value.providerId) {
                    view.bind(value, provider: source, page: self, scrolling: value.node.id == scrollerID)
                }
            case .form(let value):
                if let view = entry.view as? UKServerUIFormView {
                    let factory: UKServerUIFormFactory? = if let flow = value.flow,
                                                           let host = renderer.formFlowHost {
                        UKServerUIFormFlowFactory.make(value, flow: flow, host: host, reader: renderer.reader())
                    } else {
                        renderer.records.forms[value.providerId]
                    }
                    if let factory { view.bind(value, factory: factory, page: self) }
                }
            case .recipePart(let value):
                if let view = entry.view as? UKServerUIRecipePartView, let source = renderer.records.recipes[value.providerId] {
                    view.bind(value, source: source, page: self)
                }
            case .pinnedActions(let value):
                if let view = entry.view as? UKServerUIPinnedActions {
                    let children = value.children.map(node)
                    let reparent = entry.childViews != children
                    entry.childViews = children
                    containerChanges.append(({ if reparent { view.releaseControls() } }, { view.bind(value, page: self, controls: children) }))
                }
            case .rowCollection(let collection):
                if let view = entry.view as? UKServerUIRowCollection {
                    let memories = entry.textMemories
                    let emptyDetail: () -> String? = { [weak renderer] in
                        if let message = collection.emptyMessage, let bindings = renderer?.bindings,
                           case .ready(let text) = memories.string(message, slot: "emptyMessage", bindings: bindings) { return text }
                        return nil
                    }
                    if let model = renderer.collections[collection.providerId] {
                        entry.bag.observe { [weak self, weak view] in
                            guard let self else { return }
                            var select: ((ServerUIRowItem) -> Void)?
                            if let action = collection.rowAction {
                                select = { [weak self, weak view] _ in
                                    guard let self else { return }
                                    self.renderer?.activate(action, from: self, source: view)
                                }
                            }
                            view?.apply(collection, model: model, surface: self.context.surface, emptyDetail: emptyDetail(), onSelect: select)
                        }
                    }
                }
            case .navigationTile(let tile):
                if let view = entry.view as? UKGlassTileView {
                    let memories = entry.textMemories
                    var shownFill: D.TileFill?
                    entry.bag.observe { [weak self, weak view, weak renderer] in
                        guard let self, let view, let renderer else { return }
                        let subtitle: String?
                        switch memories.string(tile.subtitle, slot: "subtitle", bindings: renderer.bindings) {
                        case .ready(let value): subtitle = value.isEmpty ? nil : value
                        case .loading: subtitle = nil
                        case .unavailable: subtitle = nil
                        }
                        var environment = UKTileEnvironment(context: self.context)
                        var fillRGB: UInt32?
                        var fillDarkRGB: UInt32?
                        if let presentation = tile.presentation {
                            environment.layout = presentation.layout == .anchoredBottom ? .anchoredBottom : .standard
                            environment.titleLines = presentation.titleLines
                            // A fill that follows a rule or an entity's color is read here, inside this observation.
                            let fill = presentation.resolvedFill(in: renderer.reader(), keeping: shownFill)
                            shownFill = fill
                            if let pair = UKServerUIHomeViews.pair(fill) {
                                fillRGB = pair.light
                                fillDarkRGB = pair.isFixed ? nil : pair.dark
                            }
                        }
                        let title = tile.titleProviderId.flatMap { renderer.recordCollection($0)?.navigationTitle }.flatMap { $0.isEmpty ? nil : $0 } ?? tile.node.title
                        var model = UKGlassTileModel(title: title, subtitle: subtitle, symbol: tile.icon.drawn,
                                                     family: UKServerUIPreflight.family(tile.family), fillRGB: fillRGB,
                                                     isActive: tile.selected == .navigationPath && renderer.isSelected(tile.action, from: self),
                                                     kind: .navigate, identifier: tile.node.id)
                        model.fillDarkRGB = fillDarkRGB
                        model.bodyHint = tile.presentation?.bodyHint
                        view.configure(model, environment: environment, animated: false,
                                       action: { [weak self, weak view] in
                            guard let self else { return }
                            self.renderer?.activate(tile.action, from: self, source: view)
                        })
                        view.ukRemeasureContainers()
                    }
                }
            case .actionTile(let tile):
                if let view = entry.view as? UKGlassTileView {
                    var first = true
                    entry.bag.observe { [weak self, weak view, weak renderer] in
                        guard let self, let view, let renderer else { return }
                        let id = renderer.bindings.entityID(for: tile.binding.sourceId).value
                        let power = renderer.bindings.powers[tile.binding.sourceId]
                        let projection = power?.projection(entityID: id, symbol: tile.icon.drawn)
                        let specs = projection.map { [$0.spec] } ?? []
                        var model = UKGlassTileModel(title: tile.node.title,
                                                     subtitle: tile.powerText(spec: projection?.spec, failed: projection?.failed == true, fallback: projection?.text),
                                                    symbol: tile.icon.drawn, family: UKServerUIPreflight.family(tile.family),
                                                    isActive: specs.first?.isOn == true, isUnavailable: id == nil || specs.first?.phase == .unavailable,
                                                    isError: projection?.failed == true,
                                                    behavior: .perform(PowerToggleActions.actionId), actions: specs.items,
                                                    identifier: tile.node.id)
                        model.stateCandidates = (projection?.candidates ?? []) + (tile.powerLabels.map { [$0.on, $0.off] } ?? [])
                        model.reapplyGeneration = self.context.store.reapplyGeneration
                        view.configure(model, environment: UKTileEnvironment(context: self.context), animated: !first,
                                       perform: { [weak self, weak view] _ in
                            guard let self else { return }
                            self.renderer?.activate(.domain(tile.action), from: self, source: view, symbol: tile.icon.drawn)
                        })
                        first = false
                        view.ukRemeasureContainers()
                    }
                }
            case .settingsLink(let link):
                if let row = entry.view as? UKServerUISettingsLink {
                    let cell = row.cell
                    cell.reset()
                    cell.style = self.isSheet ? .sheet : .wallpaper
                    cell.kind = .link
                    cell.show(UKRowView.settingsLink(title: link.node.title, subtitle: link.subtitle,
                                                    symbol: link.icon.drawn, showsChevron: link.showsChevron))
                    row.makeButton(label: UKRowView.accessibilityLabel(title: link.node.title, subtitle: link.subtitle),
                                   hint: link.hint, enabled: renderer.isEnabled(link.action, from: self),
                                   identifier: link.node.id) { [weak self, weak cell] in
                        guard let self else { return }
                        self.renderer?.activate(link.action, from: self, source: cell)
                    }
                    row.setNeedsLayout()
                }
            case .remote(let remote):
                if let view = entry.view as? UKServerUIRemoteAtom, let session = renderer.bindings.remotes[remote.sourceId] {
                    view.configure(remote, session: session, context: context, artwork: { [weak renderer] key in
                        guard let renderer, case .mediaRemote(_, let providerID) = renderer.bindings.definitions[remote.sourceId] else { return nil }
                        return renderer.artworkURL(providerID: providerID, appID: key)
                    }, navigate: { [weak self] action, source in
                        guard let self else { return }
                        self.renderer?.activate(action, from: self, source: source)
                    }, residentId: renderer.roomResidentId, onError: { [weak renderer] in
                        renderer?.onError(.init(code: .unavailableSource, pointer: "/document/dataSources"))
                    })
                }
            }
            if let rule = component.node.visibleWhen { observeVisibility(of: entry, rule: rule, component: component) }
            UKServerUIBadgeViews.bind(component, entry: entry, renderer: renderer)
            return entry.view
        }
        let roots = definition.components.map { ($0, builder.node($0)) }
        if let id = scrollerID, let hosted = (retained[id]?.view as? UKRepeatView)?.collection,
           let position = roots.firstIndex(where: { $0.0.node.id == id }) {
            hosted.setSiblings(roots.enumerated().compactMap { index, item in
                guard index != position, item.0.node.id != id else { return nil }
                if case .pinnedActions = item.0 { return nil }
                return (item.0.node.id, item.1, index < position)
            })
            hosted.reapplySiblings()
        }
        let views = roots.filter {
            if case .pinnedActions = $0.0 { return false }
            return $0.0.node.id != scrollerID && renderer.componentVisible($0.0)
        }.map(\.1)
        scrollerCollectionID = scrollerID
        hostScroller(scrollerID.flatMap { retained[$0]?.view as? UKServerUICollectionView },
                     repeat: scrollerID.flatMap { (retained[$0]?.view as? UKRepeatView)?.collection })
        let sections = drawsFoldSides ? foldSections(roots, scrollerID: scrollerID, renderer: renderer) : []
        let rootChanged = drawsFoldSides ? foldColumns.sections != sections : column.views != views
        // Clear changed owners before reattaching: canonical setters remove their previous children,
        // including a keyed view another container might otherwise have already adopted.
        if rootChanged { clearRoots() }
        sectionChanges.forEach { $0.releaseItems() }
        for change in containerChanges { change.clear() }
        for (rail, _) in railChanges { rail.setChips([]) }
        for change in containerChanges { change.install() }
        for (rail, children) in railChanges { rail.setChips(children) }
        if rootChanged { drawsFoldSides ? foldColumns.setSections(sections) : column.setViews(views) }
        for (key, node) in nodes where retained[key]?.view !== node.view {
            (node.view as? UKServerUIFormView)?.detach()
            (node.view as? UKServerUILocalTabs)?.detach()
            if let bar = node.view as? UKServerUIPinnedActions {
                bar.detach()
                additionalSafeAreaInsets.bottom = 0
            }
            node.revokeBoundCallbacks()
        }
        nodes = retained
        updateFormKeyboard()
        let collections = nodes.values.compactMap { $0.view as? UKServerUICollectionView }.filter(\.pullsToRefresh)
        let rowLists = nodes.values.compactMap { $0.view as? UKServerUIRowCollection }.filter(\.pullsToRefresh)
        let repeats = nodes.values.compactMap { ($0.view as? UKRepeatView)?.collection }.filter(\.pullsToRefresh)
        let inline = repeats.filter { $0.controller.embedded }
        if let scroll = pageScroll, !collections.isEmpty || !rowLists.isEmpty || !repeats.isEmpty {
            UKScrollFit.allowsPullToRefresh(scroll)
            if !collections.isEmpty || !rowLists.isEmpty || !inline.isEmpty {
                let refresh = scroll.refreshControl ?? UIRefreshControl()
                let identifier = UIAction.Identifier("server-ui-refresh")
                refresh.removeAction(identifiedBy: identifier, for: .valueChanged)
                refresh.addAction(UIAction(identifier: identifier) { [weak refresh] _ in
                    Task {
                        await withTaskGroup(of: Void.self) { group in
                            for collection in collections { group.addTask { await collection.refresh() } }
                            for list in rowLists { group.addTask { await list.refresh() } }
                            for repeatView in inline { group.addTask { await repeatView.refresh() } }
                        }
                        refresh?.endRefreshing()
                    }
                }, for: .valueChanged)
                scroll.refreshControl = refresh
            }
        } else if let scroll = pageScroll, scroll === body { scroll.refreshControl = nil }
        layoutBindings.forEach { $0() }
        layoutBag.observe { [weak self, weak renderer] in
            guard let self, let renderer else { return }
            if self.soleScrollingCollectionID(renderer) != self.scrollerCollectionID {
                // A visibility change moved the page between "one collection" and "mixed": host it the other way, outside this observation.
                DispatchQueue.main.async { [weak self] in self?.render() }
                return
            }
            let views = roots.filter {
                if case .pinnedActions = $0.0 { return false }
                return $0.0.node.id != scrollerID && renderer.componentVisible($0.0)
            }.map(\.1)
            if self.drawsFoldSides {
                let sections = self.foldSections(roots, scrollerID: scrollerID, renderer: renderer)
                if self.foldColumns.sections != sections {
                    self.foldColumns.setSections(sections)
                    self.body?.contentChanged(animated: false)
                }
            } else if self.column.views != views {
                self.column.setViews(views)
                self.body?.contentChanged(animated: false)
            }
        }
        body.contentChanged(animated: false)
        refreshChrome()
        restNodes()
    }

    // MARK: - Fold sides (sh.fold-sides@1)

    /// Whether this page may take the two sides of the hinge: the page says so, and it is not a sheet, not a page of a column and not a page that hosts columns.
    private var allowsFoldSides: Bool {
        guard definition.usesFoldSides, !isSheet, columnPlaceholder == nil else { return false }
        var ancestor = parent
        while let controller = ancestor {
            if controller is UKColumnsViewController { return false }
            ancestor = controller.parent
        }
        return true
    }

    /// Hosts the keyed root views in ``foldColumns`` (on) or in the plain column (off), and hands the container the page's padding.
    func restoreRepeatRow(_ key: String) {
        for node in nodes.values { (node.view as? UKRepeatView)?.collection?.restore(key) }
    }

    private func setFoldSides(on: Bool, body: UKPageScrollView) {
        if on != drawsFoldSides {
            clearRoots()
            drawsFoldSides = on
            body.contentInsetsItself = on
            if on { body.replaceContent(foldColumns) } else { body.replaceContent(column) }
        }
        guard on else { return }
        foldColumns.spacing = definition.layout.spacing.points
        foldColumns.insets = UIEdgeInsets(top: body.padding.top, left: 0, bottom: body.padding.bottom, right: 0)
        foldColumns.sideInset = max(body.padding.left, body.padding.right)
        foldColumns.flatMaxWidth = body.maxWidth
        foldColumns.hinge = foldHinge
    }

    private func clearRoots() {
        column.setViews([])
        foldColumns.setSections([])
    }

    /// The page's top-level views with their sides: a hidden one keeps its slot; the pinned bar and a hosted scroller are not in the column.
    private func foldSections(_ roots: [(D.Component, UIView)], scrollerID: String?, renderer: UKServerUIRenderer) -> [UKFoldColumns.Section] {
        let sides = definition.foldSides
        return roots.enumerated().compactMap { index, root in
            let (component, view) = root
            if case .pinnedActions = component { return nil }
            guard component.node.id != scrollerID else { return nil }
            let hidden = !renderer.componentVisible(component)
            switch sides[index] {
            case nil: return .init(view, side: .top, isHidden: hidden, topSpansLeadingOnly: true)
            case .span: return .init(view, side: .top, isHidden: hidden)
            case .leading: return .init(view, side: .leading, isHidden: hidden)
            case .trailing: return .init(view, side: .trailing, isHidden: hidden)
            }
        }
    }

    /// A page whose body is one scrolling collection keeps that scroller and narrows it to the leading region while split.
    private func narrowScroller() {
        guard let id = scrollerCollectionID, let body, let collection = nodes[id]?.view as? UKServerUICollectionView else { return }
        collection.applyPageLayout(padding: scrollerPadding(body.padding), maxWidth: body.maxWidth)
    }

    private func scrollerPadding(_ padding: UIEdgeInsets) -> UIEdgeInsets {
        guard allowsFoldSides, let foldHinge, slot.window != nil,
              let geometry = FoldColumns.resolve(container: HomeColumns.container(from: slot.convert(slot.bounds, to: nil)),
                                                 isRegularWidth: traitCollection.horizontalSizeClass == .regular, hinge: foldHinge) else { return padding }
        var narrowed = padding
        if view.effectiveUserInterfaceLayoutDirection == .rightToLeft {
            narrowed.left += slot.bounds.width - geometry.trailingWidth
        } else {
            narrowed.right += slot.bounds.width - geometry.leadingWidth
        }
        return narrowed
    }

    // MARK: - Resting while away

    /// Rests the node observations of a page that is not on screen, so a change to what its nodes read re-runs nothing there.
    ///
    /// A page keeps its views and its nodes when another tab is selected or another page is pushed over it. Their observations used to keep
    /// running for every change to every entity they read, for views nobody sees. Now an observation notes the change once and waits;
    /// ``wakeNodes()`` runs each one that was changed, once, before the page is drawn again. Tab badges and tab rules are not here: they
    /// belong to the renderer and are on screen all the time.
    ///
    /// A page that is in a window is never rested (a container that forgot an appearance call must not freeze what it shows).
    private func restNodes() {
        guard isViewLoaded, !presence.isOnScreen, view.window == nil else { return }
        nodesRest = true
        for node in nodes.values { node.bag.pause() }
    }

    /// Ends the rest: each node whose inputs changed while the page was away runs once, here, before the page is drawn.
    ///
    /// Called from `viewWillAppear`, which UIKit sends before the first frame of the page, so the first frame already shows the current values:
    /// no blank, no re-fade, no reorder, and no stale frame ([connection-lifecycle](.agents/platforms/apple/connection-lifecycle.md)).
    /// - Returns: How many nodes caught up.
    @discardableResult
    func wakeNodes() -> Int {
        nodesRest = false
        return nodes.values.reduce(0) { $0 + $1.bag.resume() }
    }

    /// The id of the collection that is the page's whole body (pinned actions aside), when it is a Todo, Inventory or Recipes
    /// collection: that page hosts the collection as its scroller, so only the visible records exist as views.
    private func soleScrollingCollectionID(_ renderer: UKServerUIRenderer) -> String? {
        let body = definition.components.filter {
            if case .pinnedActions = $0 { return false }
            return true
        }
        guard !body.isEmpty else { return nil }
        if let repeatNode = body.compactMap({ if case .repeatNode(let value) = $0, value.collection?.host == .page { return value }; return nil }).first,
           renderer.componentVisible(body.first(where: { $0.node.id == repeatNode.node.id })!) { return repeatNode.node.id }
        guard body.count == 1, case .collection(let value) = body[0], UKServerUICollectionView.hostsScroller(value.template),
              renderer.componentVisible(body[0]) else { return nil }
        return value.node.id
    }

    /// Puts the body column, or the record collection's own scroller, in the page's scroller slot, and names it the page's scroll view.
    ///
    /// - Parameter collection: The collection that is the page's whole body, or nil for the column.
    private func hostScroller(_ collection: UKServerUICollectionView?, repeat repeatCollection: UKServerUIRepeatCollection? = nil) {
        guard let body else { return }
        nodes.values.compactMap { $0.view as? UKServerUICollectionView }.forEach { $0.setScrollLifecycleDelegate(nil) }
        collection?.setScrollLifecycleDelegate(self)
        let host = collection?.scrollerHost ?? repeatCollection ?? body
        let scroll: UIScrollView = collection?.scrollerView ?? repeatCollection?.controller.collectionView ?? body
        if slot.subviews.first !== host {
            keyboardBodyLimit?.isActive = false
            keyboardBodyLimit = nil
            slot.subviews.forEach { $0.removeFromSuperview() }
            slot.addSubview(host)
            if host === body { pinBody(body) } else { host.ukPin(to: slot) }
        }
        if pageScroll !== scroll {
            pageScroll = scroll
            setPageScrollView(scroll)
            weatherAtmosphere?.setPageScrolling(scroll.isDragging || scroll.isDecelerating || scroll.isTracking)
        }
        if let collection {
            collection.applyPageLayout(padding: scrollerPadding(body.padding), maxWidth: body.maxWidth)
        }
    }

    private func pinBody(_ body: UKPageScrollView) {
        body.translatesAutoresizingMaskIntoConstraints = false
        let restingBottom = body.bottomAnchor.constraint(equalTo: slot.bottomAnchor)
        restingBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: slot.topAnchor),
            body.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            body.bottomAnchor.constraint(greaterThanOrEqualTo: slot.topAnchor),
            restingBottom,
        ])
    }

    private func updateFormKeyboard() {
        guard let body, body.superview === slot, formView?.definition?.presentation?.initialFocus != nil else {
            guard let keyboardBodyLimit else { return }
            keyboardBodyLimit.isActive = false
            self.keyboardBodyLimit = nil
            body?.keyboardDismissMode = .none
            return
        }
        guard keyboardBodyLimit == nil else { return }
        let keyboard = slot.keyboardLayoutGuide
        keyboard.usesBottomSafeArea = false
        let limit = body.bottomAnchor.constraint(lessThanOrEqualTo: keyboard.topAnchor)
        limit.priority = UILayoutPriority(999)
        limit.isActive = true
        keyboardBodyLimit = limit
        body.keyboardDismissMode = .interactive
    }

    private func bedroomProvider(_ sourceID: String) -> UKServerUIBedroomProvider? {
        guard let renderer else { return nil }
        if let provider = renderer.bindings.bedroom(sourceID) { return provider }
        if let draft = bedroomDrafts[sourceID] { return .draft(draft) }
        guard case .bedroom(_, let id, _) = renderer.bindings.definitions[sourceID],
              let factory = renderer.bindings.bedroomRegistry?.editors[id] else { return nil }
        if bedroomErrors[sourceID] != nil { return nil }
        do {
            let draft = try factory.open(visitID: bedroomVisitID)
            bedroomDrafts[sourceID] = draft
            bedroomOwners[sourceID] = factory.source.session
            return .draft(draft)
        } catch {
            bedroomErrors[sourceID] = "This alarm is unavailable or changed. Return to the alarm list and open it again."
            renderer.onError(.init(code: .unavailableSource, pointer: "/document/dataSources"))
            return nil
        }
    }

    private func bedTargetAttachment(nodeID: String, provider: UKServerUIBedroomProvider,
                                     renderer: UKServerUIRenderer) -> UKServerUIBedTargetAttachment {
        .init(session: ObjectIdentifier(renderer),
              authSession: context.session.map(ObjectIdentifier.init),
              connection: context.connection.map(ObjectIdentifier.init),
              page: ObjectIdentifier(self), surfaceID: surfaceID,
              visitID: bedroomVisitID, nodeID: nodeID, provider: provider.identity)
    }

    private func bedTargetIsCurrent(_ attachment: UKServerUIBedTargetAttachment, nodeID: String, sourceID: String,
                                    provider: UKServerUIBedroomProvider, renderer: UKServerUIRenderer,
                                    view: UKServerUIBedroomControl) -> Bool {
        guard self.renderer === renderer, nodes[nodeID]?.view === view,
              ObjectIdentifier(renderer) == attachment.session,
              attachment.surfaceID == surfaceID, attachment.visitID == bedroomVisitID,
              attachment.nodeID == nodeID, attachment.provider == provider.identity,
              renderer.bindings.bedroom(sourceID)?.identity == provider.identity,
              context.session.map(ObjectIdentifier.init) == attachment.authSession,
              context.connection.map(ObjectIdentifier.init) == attachment.connection else { return false }
        guard let session = context.session, let connection = context.connection else {
            return attachment.authSession == nil && attachment.connection == nil
        }
        return session.isSignedIn && session.isCurrentConnection(connection)
    }

    private func configureCamera(_ component: D.Component, sourceID: String, entry: UKServerUINode) {
        guard let renderer, let view = entry.view as? UKServerUICameraView,
              let source = renderer.bindings.cameras[sourceID] else {
            renderer?.onError(.init(code: .unavailableSource, pointer: "/document/dataSources"))
            return
        }
        view.apply(component, source: source, presenter: { [weak self] in self }, open: { [weak self] action, view in
            guard let self else { return }
            self.renderer?.activate(action, from: self, source: view)
        }, error: { [weak renderer] in renderer?.onError($0) })
    }

}

/// One revocable installation of a retained bound control's callbacks.
@MainActor
final class UKServerUIBoundCallbackInstallation {
    let nodeKey: String
    let control: ServerUICompositionDocument.BoundControl
    /// One `enabledWhen` scope for this installation and cell, released with its callbacks and owning page.
    private let enabledMemory = UKEnabledMemory()

    init(nodeKey: String, control: ServerUICompositionDocument.BoundControl) {
        self.nodeKey = nodeKey
        self.control = control
    }

    func isEnabled(_ node: ServerUICompositionDocument.Node, in environment: some ServerUIReading) -> Bool {
        enabledMemory.isEnabled(node.enabledWhen, id: nodeKey, in: environment)
    }
}

/// One keyed native primitive and its observations, retained independently of its authored position.
@MainActor
final class UKServerUINode {
    private enum Kind: Equatable {
        case settingsControl(ServerUISettingsControl.Kind)
        case text, grid, navigationTile, actionTile, settingsLink, remote, accountHeader
        case section, row, localTabs, localControl, boundControl(ServerUICompositionDocument.BoundControl.Kind, ServerUICompositionDocument.BoundControl.Surface)
        case button, rowCollection
        case scheduleEditor
        case remoteImage
        case infoBox, statusPill, pagedRow
        case collection, form, recipePart, pinnedActions
        case statusChip, statusRail, roomOverviewTile, weatherPanel
        case stateTile, stateTileWithFeedback, climate, roomCard, roomChip, roomSection, roomNavigationGrid
        case roomDeviceControl, deviceControl, bedroom, dialBedSideTarget, vacuum, cameraTile, cameraVideo, cameraControls, cameraViewer
        case bootstrapMessage, notificationBanner, overlay, stack, shape, symbol, repeatNode, chart, linearGauge, dial, dialControl, arcTrack
    }

    /// The node's view, built once and kept for the node's lifetime.
    let view: UIView
    /// The observations tied to the node's lifetime.
    let bag: UKObservationBag = {
        let bag = UKObservationBag()
        bag.evaluatesAuthoredLogic = true
        return bag
    }()
    /// A grid's grouping by state, kept for the node's lifetime (`sh.grid-state-groups@1`).
    var grouping: UKServerUIGridGrouping?
    /// The views the node last placed inside itself, to detect a changed arrangement.
    var childViews: [UIView] = []
    /// Whether the node's `visibleWhen` last said it is shown; `nil` before its first answer (``ServerUIVisibility/WhenUnknown/keep``).
    var shown: Bool?
    /// Whether the run in progress is the `visibleWhen` observation: it decides the node's visibility, not the text or value that changes each
    /// second, so a second-clock read there does not mark the node `updatesFrequently`. Cleared before every run of the node's observations.
    var runIsVisibility = false
    /// The panel an authored `selectedWhen` last picked, so a rule selects once when it newly matches.
    var automaticMatch: String?
    /// What a tab container's tabs and areas and a state tile's discs last showed, so a rule that cannot be answered keeps its answer.
    var layoutMemory = UKServerUILayoutMemory()
    /// What each of the node's `keep` text slots last answered, so kept text survives the node being drawn again (`sh.text-keep@1`).
    let textMemories = UKServerUITextMemories()
    private let kind: Kind
    private let weatherKind: ServerUICompositionDocument.WeatherPanel.Panel?
    private var boundCallbackInstallation: UKServerUIBoundCallbackInstallation?

    /// The callback installation for this exact authored owner, retaining it through value-only updates.
    func installBoundCallbacks(nodeKey: String, control: ServerUICompositionDocument.BoundControl)
        -> UKServerUIBoundCallbackInstallation {
        if let current = boundCallbackInstallation, current.nodeKey == nodeKey, current.control == control {
            return current
        }
        let next = UKServerUIBoundCallbackInstallation(nodeKey: nodeKey, control: control)
        boundCallbackInstallation = next
        return next
    }

    func ownsBoundCallbacks(_ installation: UKServerUIBoundCallbackInstallation) -> Bool {
        boundCallbackInstallation === installation
    }

    func revokeBoundCallbacks() { boundCallbackInstallation = nil }

    init(_ component: ServerUICompositionDocument.Component, surface: TileSurface = .page) {
        kind = Self.kind(component)
        if case .weatherPanel(let panel) = component { weatherKind = panel.panel } else { weatherKind = nil }
        switch component {
        case .remoteImage: view = UKServerUIRemoteImage()
        case .scheduleEditor: view = UKServerUIScheduleEditorView()
        case .settingsControl: view = UKServerUISettingsAtom()
        case .statusChip: view = UKStatusChipView()
        case .statusRail: view = UKChipRailView()
        case .roomOverviewTile(let tile):
            view = UKGlassTileView(model: UKGlassTileModel(title: tile.chip.node.title, symbol: tile.chip.fallback.icon.drawn, isActive: false))
        case .weatherPanel(let panel): view = UKServerUIWeatherPanel(panel)
        case .stateTile(let tile):
            if case .wakeFace = tile.binding {
                view = UKServerUIStateTileWithFeedback(tile)
            } else {
                view = UKGlassTileView(model: UKGlassTileModel(title: tile.node.title, symbol: tile.icon.drawn,
                                                              isActive: false, isUnavailable: true, kind: .state, identifier: tile.node.id))
            }
        case .climate: view = UKServerUIClimateControl()
        case .roomCard(let card):
            view = UKGlassTileView(model: UKGlassTileModel(title: card.node.title, symbol: card.icon.drawn,
                                                          isActive: false, kind: .state, identifier: card.node.id))
        case .roomChip: view = UKRoomChipView()
        case .roomSection: view = UKRoomSectionContent()
        case .roomNavigationGrid: view = UKServerUIRoomNavigationGrid()
        case .roomDeviceControl: view = UKServerUIRoomDeviceAtom()
        case .deviceControl: view = UKServerUIDeviceAtom()
        case .bedroom, .dialBedSideTarget: view = UKServerUIBedroomControl()
        case .vacuum: view = UKServerUIVacuumView()
        case .accountHeader: view = UKAccountHeaderView()
        case .cameraTile, .cameraVideo, .cameraControls, .cameraViewer: view = UKServerUICameraView()
        case .notificationBanner(let banner):
            view = UKNotificationPermissionPromptView(
                copy: .init(title: banner.node.title, message: banner.message, enable: banner.enableLabel, dismiss: banner.dismissLabel),
                onEnable: {}, onDismiss: {})
        case .bootstrapMessage: view = UKServerUIBootstrapMessage()
        case .overlay: view = UKServerUIOverlayView()
        case .stack: view = UKStackView(surface: surface)
        case .repeatNode: view = UKRepeatView()
        case .shape: view = UKShapeView()
        case .symbol: view = UKSymbolPartView()
        case .chart: view = UKChartView()
        case .linearGauge: view = UKLinearGaugeView()
        case .dial: view = UKDialView()
        case .dialControl: view = UKServerUIDialControl()
        case .arcTrack: view = UKArcTrackView()
        case .text: view = UKServerUIText()
        case .grid: view = UKDynamicGridView()
        case .section: view = UKServerUISection()
        case .infoBox: view = UKServerUIInfoBox()
        case .statusPill(let value):
            view = UKStatusPillView(label: value.node.title, value: "", symbol: value.icon.drawn, surface: surface == .sheet ? .groupedList : .page)
        case .pagedRow: view = UKServerUIPagedRow()
        case .row: view = UKServerUIRow()
        case .localTabs: view = UKServerUILocalTabs()
        case .localControl: view = UKServerUILocalControl()
        case .boundControl(let control):
            switch (control.kind, control.surface) {
            case (.button, _): view = UKServerUIPrimaryButton()
            case (.toggle, .tile):
                view = UKGlassTileView(model: UKGlassTileModel(title: control.node.title, symbol: control.icon?.drawn ?? "power",
                                                              isActive: false, isUnavailable: true, identifier: control.node.id))
            default: view = UKServerUILocalControl()
            }
        case .button: view = UKServerUIPrimaryButton()
        case .rowCollection: view = UKServerUIRowCollection()
        case .collection: view = UKServerUICollectionView()
        case .form: view = UKServerUIFormView()
        case .recipePart: view = UKServerUIRecipePartView()
        case .pinnedActions: view = UKServerUIPinnedActions()
        case .navigationTile(let tile):
            view = UKGlassTileView(model: UKGlassTileModel(title: tile.node.title, symbol: tile.icon.drawn,
                                                          isActive: false, kind: .navigate, identifier: tile.node.id))
        case .actionTile(let tile):
            view = UKGlassTileView(model: UKGlassTileModel(title: tile.node.title, symbol: tile.icon.drawn,
                                                          isActive: false, isUnavailable: true, identifier: tile.node.id))
        case .settingsLink: view = UKServerUISettingsLink()
        case .remote: view = UKServerUIRemoteAtom()
        }
        view.accessibilityIdentifier = component.node.id
    }

    /// Whether `component` is the same kind of node, so its view can be kept across a publication.
    /// - Parameter component: The candidate component.
    func matches(_ component: ServerUICompositionDocument.Component) -> Bool {
        guard kind == Self.kind(component) else { return false }
        if case .weatherPanel(let panel) = component { return panel.panel == weatherKind }
        return true
    }

    private static func kind(_ component: ServerUICompositionDocument.Component) -> Kind {
        switch component {
        case .remoteImage: .remoteImage
        case .scheduleEditor: .scheduleEditor
        case .settingsControl(let control): .settingsControl(control.kind)
        case .climate: .climate
        case .roomDeviceControl: .roomDeviceControl
        case .deviceControl: .deviceControl
        case .bedroom: .bedroom
        case .dialBedSideTarget: .dialBedSideTarget
        case .vacuum: .vacuum
        case .notificationBanner: .notificationBanner
        case .overlay: .overlay
        case .stack: .stack
        case .repeatNode: .repeatNode
        case .shape: .shape
        case .symbol: .symbol
        case .chart: .chart
        case .linearGauge: .linearGauge
        case .dial: .dial
        case .dialControl: .dialControl
        case .arcTrack: .arcTrack
        case .bootstrapMessage: .bootstrapMessage
        case .text: .text
        case .grid: .grid
        case .navigationTile: .navigationTile
        case .actionTile: .actionTile
        case .section: .section
        case .infoBox: .infoBox
        case .statusPill: .statusPill
        case .pagedRow: .pagedRow
        case .row: .row
        case .localTabs: .localTabs
        case .localControl: .localControl
        case .boundControl(let control): .boundControl(control.kind, control.surface)
        case .button: .button
        case .rowCollection: .rowCollection
        case .collection: .collection
        case .form: .form
        case .recipePart: .recipePart
        case .pinnedActions: .pinnedActions
        case .statusChip: .statusChip
        case .statusRail: .statusRail
        case .roomOverviewTile: .roomOverviewTile
        case .weatherPanel: .weatherPanel
        case .stateTile(let tile):
            if case .wakeFace = tile.binding { .stateTileWithFeedback } else { .stateTile }
        case .settingsLink: .settingsLink
        case .roomCard: .roomCard
        case .roomChip: .roomChip
        case .roomSection: .roomSection
        case .roomNavigationGrid: .roomNavigationGrid
        case .remote: .remote
        case .accountHeader: .accountHeader
        case .cameraTile: .cameraTile
        case .cameraVideo: .cameraVideo
        case .cameraControls: .cameraControls
        case .cameraViewer: .cameraViewer
        }
    }
}

/// Bridges the canonical Auto Layout cell into the composition column's width-driven measurement.
///
/// The cell is pinned to this view's edges, so a stack (a module list) gets the cell's own height from Auto Layout; without the
/// pins the link was a 0.67 pt hairline there.
@MainActor
final class UKServerUISettingsLink: UKServerUIFittingView, UKSettingsKinded {
    /// A link is a glyph row of the link kind: the hairline under it starts at its text.
    var settingsRowKind: UKSettingsRowKind { .link }

    /// The settings cell this link draws.
    let cell = UKSettingsStackCell(frame: .zero)

    init() {
        super.init(frame: .zero)
        addSubview(cell)
        cell.ukPin(to: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The authored node, rather than its decorative cell host, owns VoiceOver's button semantics.
    func makeButton(label: String, hint: String?, enabled: Bool, identifier: String, action: @escaping () -> Void) {
        cell.isEnabled = enabled
        cell.setAction(enabled ? action : nil)
        cell.isAccessibilityElement = false
        cell.accessibilityLabel = nil
        cell.accessibilityHint = nil
        cell.accessibilityIdentifier = nil
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityHint = hint
        accessibilityIdentifier = identifier
        accessibilityTraits = enabled ? .button : [.button, .notEnabled]
    }

    override func accessibilityActivate() -> Bool {
        guard cell.isEnabled, let action = cell.onTap else { return false }
        action()
        return true
    }
}

// MARK: - Text adapter

/// Natural Dynamic Type text with the existing pending bar; no downloaded formatter or loading animation.
@MainActor
final class UKServerUIText: UIView, UKGridMeasuring {
    private let label = UILabel.uk(.body, ink: UKDesignInk.primary)
    private let pending = UKPendingValueBar()
    /// The text style; changing it restyles the label.
    var style: UIFont.TextStyle = .body {
        didSet { restyle() }
    }
    /// Whether this is the document's `section-title` (title3, bold, a heading), not its plain `title3`.
    var isSectionTitle = false {
        didSet {
            restyle()
            refreshTraits()
        }
    }
    private func refreshTraits() {
        // A reassigned title keeps the trait a node that reads the second clock gave it.
        var traits: UIAccessibilityTraits = isSectionTitle ? .header : .staticText
        if accessibilityTraits.contains(.updatesFrequently) { traits.insert(.updatesFrequently) }
        accessibilityTraits = traits
    }
    /// The weight, digits, scaled size, ink, lines, alignment and overflow over the style (`sh.text-style@1`).
    var look = ServerUITextLook() { didSet { if look != oldValue { restyle() } } }
    /// Whether a single line shrinks to 0.6 of its size before it is cut, so it stays inside what holds it (a dial's centre). Off for a plain text.
    var shrinksToFit = false { didSet { if shrinksToFit != oldValue { restyle() } } }
    /// The sliding line of a ticker, present only while the look asks for one.
    private(set) var ticker: UKTickerLabel?
    /// Whether the line is set to shrink, for tests.
    var drawnShrinks: Bool { label.adjustsFontSizeToFitWidth }
    /// The ink and the font the text is drawn with now, for tests of the look.
    var drawnInk: UIColor { label.textColor }
    var drawnFont: UIFont { label.font }
    var lineBreak: NSLineBreakMode { label.lineBreakMode }

    init() {
        super.init(frame: .zero)
        addSubview(label)
        addSubview(pending)
        pending.isHidden = true
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        label.isAccessibilityElement = false
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKServerUIText, _) in
            guard view.look.isDeclared else { return }
            view.restyle()
            view.ukRemeasureContainers(includingSelf: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows a value, or `unavailable` while it has none.
    /// - Parameters:
    ///   - value: The bound text value.
    ///   - unavailable: The text shown while the value is unavailable.
    func apply(_ value: UKServerUIValue<String>, unavailable: String) {
        switch value {
        case .ready(let text): label.text = text; pending.isHidden = true
        case .unavailable: label.text = unavailable; pending.isHidden = true
        case .loading: label.text = "Loading"; pending.isHidden = false
        }
        label.alpha = pending.isHidden ? 1 : 0
        ticker?.text = label.text ?? ""
        accessibilityLabel = label.text
        ukRemeasureContainers(includingSelf: true)
    }

    /// The height the settings cell needs at `width`.
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        if let ticker { return ceil(ticker.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height) }
        return ceil(label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    /// Draws the style, then the look over it.
    private func restyle() {
        let styled: UIFont = isSectionTitle ? .ukFont(.title3, weight: .bold) : UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection)
        let base: UIFont.Weight? = isSectionTitle ? .bold : nil
        let font = UKStyledText.font(style: style, look: look, traits: traitCollection, baseWeight: base) ?? styled
        let ink = look.ink.map(UKStyledText.color) ?? ([.subheadline, .footnote].contains(style) ? UKDesignInk.secondary : UKDesignInk.primary)
        label.font = font
        label.textColor = ink
        label.numberOfLines = look.lines ?? 0
        label.lineBreakMode = look.shrinks || (look.lines ?? 0) > 0 ? .byTruncatingTail : .byWordWrapping
        label.adjustsFontSizeToFitWidth = shrinksToFit
        label.minimumScaleFactor = shrinksToFit ? 0.6 : 0
        label.textAlignment = UKStyledText.alignment(look.align, rightToLeft: effectiveUserInterfaceLayoutDirection == .rightToLeft)
        if look.isTicker {
            let adaptive = look.overflow == .tickerWrap
            let ticker = self.ticker ?? UKTickerLabel(label.text ?? "", truncatesWhenStill: !adaptive)
            if self.ticker == nil { self.ticker = ticker; insertSubview(ticker, belowSubview: pending) }
            ticker.truncatesWhenStill = !adaptive
            ticker.wraps = adaptive && traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ticker.fontProvider = { [style, look, base] traits in UKStyledText.font(style: style, look: look, traits: traits, baseWeight: base) ?? font }
            ticker.textColor = ink
            ticker.textAlignment = label.textAlignment
            ticker.text = label.text ?? ""
            label.isHidden = true
        } else {
            ticker?.removeFromSuperview()
            ticker = nil
            label.isHidden = false
        }
        setNeedsLayout()
    }

    /// Lays out the label above its pending bar.
    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
        ticker?.frame = bounds
        let size = pending.sizeThatFits(bounds.size)
        pending.frame = CGRect(x: effectiveUserInterfaceLayoutDirection == .rightToLeft ? max(0, bounds.width - size.width) : 0,
                               y: max(0, (bounds.height - size.height) / 2), width: min(size.width, bounds.width), height: size.height)
    }
}

// MARK: - Measuring for a stack

extension UKServerUIText: UKStackMeasuring {
    var stackNaturalWidth: CGFloat { ceil(label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)).width) }
    var stackFillsWidth: Bool { true }
    var stackShrinks: Bool { look.shrinks }
}
#endif
