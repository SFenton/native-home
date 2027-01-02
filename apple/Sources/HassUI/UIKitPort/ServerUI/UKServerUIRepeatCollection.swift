#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKServerUIRepeatCollection: UIView, UKGridMeasuring, UKRecordCollectionOwner {
    let controller: UKRecordCollectionController
    let controls = UKServerUIRepeatControls()
    private var pool: UKServerUIRepeatSlotPool?
    private var rows: [String: ServerUIRepeatEvaluation.Row] = [:]
    private var sections: [String: ServerUIRepeatEvaluation.Section] = [:]
    private var headers: [String: UILabel] = [:]
    private var keys: [String] = []
    private var state = UILabel.uk(.body, ink: UKDesignInk.secondary)
    private var footer = UIView()
    private let more = UIButton(type: .system)
    private let footerText = UILabel.uk(.footnote, ink: UKDesignInk.secondary)
    private let refresh = UIRefreshControl()
    private let refreshIndicator = UIActivityIndicatorView(style: .medium)
    private var refreshTask: Task<Void, Never>?
    private var holds: [String: Task<Void, Never>] = [:]
    private var held: Set<String> = []
    private var zeroAutoPages = 0
    private var lastQuestion = ""
    private var lastSourceCount = 0
    private var autoInFlight = false
    private var lastVisibleCount = 0
    private var unprojectedCount = 0
    private var footerVisible = false
    private var pagingAvailable = false
    private var pagingLoading = false
    private var pagingFailed = false
    private var trigger = "button"
    private var isRefreshing = false
    private var surface: TileSurface = .page
    private var stateWords: ServerUIRepeat.Words?
    private var truncatedText: String?
    private var effectiveLimit = 100
    private var phase: ServerUIRowCollection.Phase?
    var placeholder: (() -> UIView)? {
        didSet { if let last { reapply(last) } }
    }
    private var props: ServerUIRepeatCollection?
    private var lastRows: [String: JSONValue] = [:]
    private var originals: [String: ServerUIRepeatEvaluation.Row] = [:]
    private var checkOverrides: [String: Bool] = [:]
    private var heldOffsets: [String: CGPoint] = [:]
    var refreshAction: (() async -> Void)?
    var moreAction: (() -> Void)?
    var checkAction: (String, Bool) -> Void = { _, _ in }
    var checked: (String) -> Bool = { _ in false }
    var checkEnabled: (String) -> Bool = { _ in true }
    var checkLabel: (String) -> String? = { _ in nil }
    var visible: ((String) -> Bool)?
    var liveSlots: Int { pool?.liveSlots ?? 0 }
    var templateBuilds: Int { pool?.builds ?? 0 }
    var slotCount: Int { pool?.liveSlots ?? 0 }
    var pullsToRefresh: Bool { props?.pullToRefresh == true }
    var displayedKeys: [String] { keys }
    var stateText: String? { state.text }
    var offset: CGPoint { controller.collectionView.contentOffset }
    var configured: ((String) -> Void)?
    var nearEnd: (() -> Void)?
    var swipe: (String, Bool) -> UISwipeActionsConfiguration? = { _, _ in nil }
    var runSwipe: (String, Bool, String) -> Void = { _, _, _ in }
    var performSwipe: (String, String) -> Void = { _, _ in }
    var actions: (String, Bool) -> [ServerUIRepeatCollection.Swipe] = { _, _ in [] }
    var menu: (String) -> UIMenu? = { _ in nil }
    var header: ((ServerUIRepeatEvaluation.Section) -> UIView)?
    var height = CGFloat(44)
    private var siblings: [String: UIView] = [:]
    private final class WeakHost { weak var value: UKServerUICellHost?; init(_ value: UKServerUICellHost) { self.value = value } }
    private var rowHosts: [String: WeakHost] = [:]
    func rowHost(_ key: String) -> UKServerUICellHost? { rowHosts[key]?.value }
    func setSiblings(_ values: [(String, UIView, Bool)]) {
        siblings = Dictionary(uniqueKeysWithValues: values.map { ($0.0, $0.1) })
        leading = values.filter { $0.2 }.map { .lead($0.0) }; trailing = values.filter { !$0.2 }.map { .trail($0.0) }
    }
    private var leading: [UKRecordCollectionItem] = []
    private var trailing: [UKRecordCollectionItem] = []
    private var last: ServerUIRepeatEvaluation?
    func reapplySiblings() { if let last { reapply(last) } }
    init(layout: ServerUIRepeatCollection.Layout) {
        controller = .init(shape: layout == .grid ? .grid : .list)
        super.init(frame: .zero)
        controller.owner = self
        controller.configured = { [weak self] in self?.configured?($0) }
        controller.collectionView.keyboardDismissMode = .onDrag
        controller.collectionView.alwaysBounceVertical = true
        controller.didScroll = { [weak self] in self?.evaluateNearEnd() }
        controller.didApply = { [weak self] in self?.evaluateNearEnd() }
        refresh.tintColor = .label
        refreshIndicator.color = .label
        refreshIndicator.hidesWhenStopped = true
        refreshIndicator.accessibilityLabel = "Refreshing"
        refreshIndicator.accessibilityIdentifier = "w08.refreshing"
        refreshIndicator.isAccessibilityElement = true
        footer.addSubview(more); more.ukPin(to: footer)
        footer.addSubview(footerText); footerText.ukPin(to: footer)
        more.addAction(UIAction { [weak self] _ in
            guard let self else { return }; self.zeroAutoPages = 0; self.moreAction?()
        }, for: .touchUpInside)
        refresh.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.refreshTask?.cancel()
            self.refreshTask = Task { @MainActor [weak self] in
                guard let self else { return }; await self.refresh(); self.refresh.endRefreshing()
            }
        }, for: .valueChanged)
        addSubview(controller.collectionView); controller.collectionView.ukPin(to: self)
        addSubview(refreshIndicator)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func configure(_ props: ServerUIRepeatCollection, build: @escaping (UKServerUICellScope) -> UIView) {
        self.props = props
        if pool == nil { pool = .init(build: build) }
        pool?.readsIndex = props.readsIndex
        controller.embedded = props.host == .inline
        controller.listAppearance = props.listStyle == "inset-grouped" ? .insetGrouped : .plain
        controller.rowInset = props.layout == .list ? 16 : 0
        controller.cards = props.listStyle == "cards"
        controller.separators = props.layout == .list && props.separators && props.listStyle == "inset-grouped"
        controller.gridGeometry = .init(minItemWidth: CGFloat(props.minItemWidth), minColumns: props.minColumns, maxColumns: props.maxColumns, spacing: 12, aspect: CGFloat(props.itemAspectRatio ?? 1), authoredAspect: props.itemAspectRatio.map { CGFloat($0) })
        controller.collectionView.refreshControl = props.pullToRefresh ? refresh : nil
    }
    func setTrigger(_ trigger: String) { self.trigger = trigger }
    func refresh() async {
        refreshIndicator.startAnimating()
        defer { refreshIndicator.stopAnimating() }
        await refreshAction?()
    }
    func setRefreshing(_ value: Bool) {
        isRefreshing = value
        if value { refreshIndicator.startAnimating() } else { refreshIndicator.stopAnimating() }
    }
    func setPhase(_ value: ServerUIRowCollection.Phase?) { phase = value }
    func setSurface(_ surface: TileSurface) { self.surface = surface }
    func setState(words: ServerUIRepeat.Words, truncated: String?, limit: Int) { stateWords = words; truncatedText = truncated; effectiveLimit = limit }
    private var showsPlaceholder: Bool { phase == .loading && keys.isEmpty && placeholder != nil }
    private var showsState: Bool { state.text?.isEmpty == false || showsPlaceholder }
    private func reapply(_ result: ServerUIRepeatEvaluation, cause: ListUpdateCause = .live) { apply(result, cause: cause, word: state.text) }
    func stateWord(phase: ServerUIRowCollection.Phase?, noMatch: Bool) -> String? {
        if noMatch { return props?.noMatchText }
        guard let words = stateWords else { return nil }
        switch phase {
        case .loading: return placeholder == nil ? words.loading : nil
        case .failed: return words.error
        case .unavailable: return words.unavailable
        case .stale: return words.stale
        case .ready, nil: return words.empty
        }
    }
    func apply(_ result: ServerUIRepeatEvaluation, changed: Set<String> = [], cause: ListUpdateCause = .live, word: String? = nil) {
        last = result
        let visibleRows = result.rows.filter { !held.contains($0.key ?? "#\($0.baseIndex)") }
        rows = Dictionary(uniqueKeysWithValues: visibleRows.map { ($0.key ?? "#\($0.baseIndex)", $0) })
        sections = Dictionary(uniqueKeysWithValues: result.sections.map { (String($0.index), $0) })
        keys = visibleRows.map { $0.key ?? "#\($0.baseIndex)" }
        let groups: [UKRecordCollectionContent.Group] = result.sections.isEmpty ? [.init(id: "all", title: nil, keys: keys, dense: false)] : result.sections.map { .init(id: String($0.index), title: $0.title, keys: $0.rows.filter { !held.contains($0.key ?? "#\($0.baseIndex)") }.map { $0.key ?? "#\($0.baseIndex)" }, dense: false) }
        state.text = word
        let actualChanged = changed.isEmpty ? Set(result.rows.filter { lastRows[$0.key ?? "#\($0.baseIndex)"] != $0.row }.map { $0.key ?? "#\($0.baseIndex)" }) : changed
        lastRows = Dictionary(uniqueKeysWithValues: result.rows.map { ($0.key ?? "#\($0.baseIndex)", $0.row) })
        let capped = result.truncated || (result.rows.count >= effectiveLimit && pagingAvailable)
        let footerText = capped ? truncatedText : nil
        more.isHidden = capped
        self.footerText.text = footerText; self.footerText.isHidden = footerText == nil
        var signatures: [UKRecordCollectionItem: String] = [.state: (word ?? "") + (showsPlaceholder ? ":placeholder" : ""), .footer: footerSignature + (footerText ?? "")]
        for section in result.sections { signatures[.header(String(section.index))] = section.title + "|\(section.count)|\(props?.sections?.showCount == true)" }
        controller.apply(.init(leading: leading + (hasControls ? [.controls] : []) + (showsState ? [.state] : []), groups: groups, showsFooter: (footerVisible || footerText != nil) && !capped || footerText != nil, trailing: trailing), changed: actualChanged, signatures: signatures, surface: surface, cause: cause)
        controls.showReset(result.noMatch)
        setNeedsLayout()
    }
    private var hasControls: Bool { props?.search != nil || !(props?.filters ?? []).isEmpty || props?.sort != nil }
    private var footerSignature: String { "\(pagingAvailable):\(pagingLoading):\(pagingFailed)" }
    func paging(available: Bool, loading: Bool, failed: Bool, label: String = "Load More", retry: String = "Retry") {
        if autoInFlight, pagingLoading, !loading { autoPageReturned(max(0, unprojectedCount - lastVisibleCount)); autoInFlight = false }
        pagingAvailable = available; pagingLoading = loading; pagingFailed = failed
        footerVisible = available || failed || loading
        more.setTitle(failed ? retry : loading ? "Loading…" : label, for: .normal)
        more.isEnabled = !loading
        if let last { reapply(last) }
    }
    func questionChanged(_ question: String, sourceCount: Int) {
        if question != lastQuestion { zeroAutoPages = 0; lastQuestion = question }
        if sourceCount != lastSourceCount, autoInFlight {
            autoPageReturned(max(0, unprojectedCount - lastVisibleCount))
            autoInFlight = false
        }
        lastSourceCount = sourceCount
    }
    func autoPageReturned(_ count: Int) { if count == 0 { zeroAutoPages += 1 } else { zeroAutoPages = 0 } }
    func unprojected(_ count: Int) { unprojectedCount = count }
    func evaluateNearEnd() {
        guard let props, props.layout != .horizontalCarousel, trigger == "near-end", pagingAvailable, !autoInFlight, !isRefreshing, !pagingLoading, !pagingFailed, last?.truncated != true, (last?.rows.count ?? 0) < effectiveLimit, zeroAutoPages < 3 else { return }
        let scroll = controller.collectionView
        guard scroll.bounds.height > 0, scroll.contentSize.height - (scroll.contentOffset.y + scroll.bounds.height) <= 240 else { return }
        if let visible, let key = keys.last, !visible(key) { return }
        autoInFlight = true
        lastVisibleCount = unprojectedCount
        moreAction?()
    }
    func recordView(for key: String, reusing old: UIView?) -> UIView? {
        guard let row = rows[key] else { return nil }
        let host = pool?.bind(old, row: row) as? UKServerUICellHost
        if let host {
            rowHosts[key] = .init(host)
            if props?.checkable != nil {
                let control = (host.subviews.first { $0 is UKCheckControl } as? UKCheckControl) ?? UKCheckControl()
                if control.superview == nil { host.addSubview(control) }
                control.frame = .init(x: 0, y: 0, width: 44, height: 44)
                control.checked = checkOverrides[key] ?? checked(key); control.isEnabled = checkEnabled(key)
                control.accessibilityLabel = checkLabel(key)
                control.onToggle = { [weak self] in self?.toggle(key) }
                host.leadingInset = 44
            }
            let leading = actions(key, true), trailing = actions(key, false)
            host.accessibilityCustomActions = leading.map { action in UIAccessibilityCustomAction(name: action.label) { [weak self] _ in
                guard let self else { return false }; self.runSwipe(key, true, action.id); return true
            } } + trailing.map { action in UIAccessibilityCustomAction(name: action.label) { [weak self] _ in
                guard let self else { return false }; self.runSwipe(key, false, action.id); return true
            } }
            if !leading.isEmpty || !trailing.isEmpty { Self.disableTileSwipe(in: host.content) }
        }
        return host
    }
    private static func disableTileSwipe(in view: UIView) {
        for recognizer in view.gestureRecognizers ?? [] where recognizer.name == "UKTileSwipe.pan" { recognizer.isEnabled = false }
        for child in view.subviews { disableTileSwipe(in: child) }
    }
    func toggle(_ key: String) {
        guard key.hasPrefix("s:") || key.hasPrefix("n:") || key.hasPrefix("b:"), checkEnabled(key) else { return }
        let next = !checked(key)
        checkOverrides[key] = next
        (rowHost(key)?.subviews.compactMap { $0 as? UKCheckControl }.first)?.checked = next
        checkAction(key, next)
        guard next else { return }
        if let row = rows[key] { originals[key] = row }
        let scroll = controller.collectionView
        heldOffsets[key] = .init(x: scroll.contentOffset.x, y: scroll.contentOffset.y <= 0 ? -scroll.adjustedContentInset.top : scroll.contentOffset.y)
        holds[key]?.cancel()
        holds[key] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(UKMotion.reduceMotion ? 150 : 350))
            guard let self, !Task.isCancelled, let last = self.last else { return }
            self.held.insert(key); self.controller.expectRemoval(of: [key]); self.reapply(last, cause: .person)
        }
    }
    func restore(_ key: String) {
        holds[key]?.cancel(); held.remove(key); controller.expectInsertion(of: [key])
        if var last {
            checkOverrides[key] = false
            if !last.rows.contains(where: { $0.key == key }), let row = originals[key] {
                last.rows.insert(row, at: min(row.index, last.rows.count))
            }
            reapply(last, cause: .person)
            if let offset = heldOffsets.removeValue(forKey: key) {
                for delay in [0.35, 0.55, 0.75] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.controller.collectionView.setContentOffset(offset, animated: false) }
                }
            }
        }
    }
    func fail(_ key: String) { holds[key]?.cancel(); held.remove(key); checkOverrides[key] = nil; controller.cancelExpectation(of: [key]); if let last { reapply(last, cause: .live) } }
    func recordSwipe(for key: String, leading: Bool) -> UISwipeActionsConfiguration? {
        guard key.hasPrefix("s:") || key.hasPrefix("n:") || key.hasPrefix("b:") else { return nil }
        let filtered = actions(key, leading)
        if filtered.isEmpty { return swipe(key, leading) }
        return UKSwipeAction.configuration(filtered.map { action in
            UKSwipeAction(action.label, systemImage: action.symbol.drawn, tint: tint(action.tone), role: action.tone == "destructive" ? .destructive : .normal) { [weak self] done in
                self?.runSwipe(key, leading, action.id); done(true)
            }
        }, allowsFullSwipe: (leading ? props?.leading : props?.trailing)?.fullSwipe ?? false)
    }
    private func tint(_ tone: String) -> UIColor? {
        switch tone { case "accent": .systemBlue; case "positive": .systemGreen; case "caution": .systemOrange; case "destructive": .systemRed; default: nil }
    }
    func recordMenu(for key: String) -> UIMenu? {
        let all = actions(key, true) + actions(key, false)
        if all.isEmpty { return menu(key) }
        return UIMenu(children: all.map { action in
            let leading = actions(key, true).contains { $0.id == action.id }
            return UIAction(title: action.label, image: UIImage(systemName: action.symbol.drawn), attributes: action.tone == "destructive" ? .destructive : []) { [weak self] _ in self?.runSwipe(key, leading, action.id) }
        })
    }
    func recordDisplayed(_ key: String) { if let index = keys.firstIndex(of: key), keys.count - index < 3 { evaluateNearEnd() } }
    func recordImageURL(for key: String) -> URL? { nil }
    func auxiliaryView(for item: UKRecordCollectionItem) -> UIView? {
        switch item {
        case .controls: return controls
        case .state: return showsPlaceholder ? placeholder?() : state.text?.isEmpty == false ? state : nil
        case .header(let id):
            guard let section = sections[id] else { return nil }
            if let header { return header(section) }
            let label = headers[id] ?? UILabel.uk(.headline, ink: UKDesignInk.primary)
            label.text = section.title + (props?.sections?.showCount == true ? " (\(section.count))" : "")
            headers[id] = label
            return label
        case .lead(let id), .trail(let id): return siblings[id]
        case .footer: return footer
        default: return nil
        }
    }
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        if !controller.embedded { return 0 }
        return max(height, CGFloat(keys.count) * 44 + (hasControls ? controls.gridHeight(forWidth: width) : 0))
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        refreshIndicator.frame = .init(x: bounds.midX - 12, y: 12, width: 24, height: 24)
        evaluateNearEnd()
    }
}
#endif
