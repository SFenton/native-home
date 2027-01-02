#if os(iOS)
import HassCore
import HassDesign
import Observation
import UIKit

// MARK: - Grouped sheet readiness

/// Only Repeat views mounted in the sheet root can hold its one-time reveal.
@MainActor
@Observable
final class UKServerUISheetReadiness {
    private var waiting: Set<ObjectIdentifier> = []

    var isReady: Bool { waiting.isEmpty }

    func setWaiting(_ value: Bool, for view: UKRepeatView) {
        let id = ObjectIdentifier(view)
        guard waiting.contains(id) != value else { return }
        if value { waiting.insert(id) }
        else { waiting.remove(id) }
    }
}

// MARK: - The cell a repeat draws

/// The record and position one cell of a `repeat` reads (`item` and `index`, `sh.repeat@1`).
///
/// It is observable and each cell has its own, so a record that changes is one write to one scope: only the expressions of that cell run
/// again, and the page, the other cells and the views stay where they are. ``set(_:)`` writes only a different record, so a republish that
/// gives the same answer wakes nothing.
@MainActor
@Observable
final class UKServerUICellScope {
    /// The record this cell shows, or `nil` for a placeholder (it has no record, only an ``index``).
    private(set) var record: JSONValue?
    /// The cell's 0-based position.
    private(set) var index: Int
    private(set) var rowKey: String?
    @ObservationIgnored var slotID: String?
    private(set) var section: ServerUISectionScope?
    @ObservationIgnored private var recordIdentity: ServerUIRepeatRecordIdentity?
    @ObservationIgnored private var deferredItemLifetime = UKServerUIDeferredRepeatItemLifetime<ServerUIRepeatRecordKey>()
    /// The list the cell's repeat draws, so a chart in the cell with no flow of its own reads the whole list (`sh.chart@1`). Reading its records
    /// inside an observation follows the list; the scope itself is not woken by a change of the list.
    @ObservationIgnored var listRecords: (() -> [JSONValue])?

    /// Creates the scope of the cell at `index`.
    init(index: Int, record: JSONValue? = nil) {
        self.index = index
        self.record = record
    }

    /// Gives the cell a record; the same record is not a change.
    func set(_ new: JSONValue?) { set(new, identity: recordIdentity) }

    func setIndex(_ index: Int) { if self.index != index { self.index = index } }
    func rebind(_ record: JSONValue?, index: Int, rowKey: String?, section: ServerUISectionScope? = nil) {
        if self.rowKey != rowKey { self.section = nil; deferredItemLifetime = .init() }
        if self.rowKey != rowKey { self.rowKey = rowKey }
        if self.section != section { self.section = section }
        setIndex(index)
        set(record)
    }

    /// Gives the cell a record and the compiler-admitted identity provenance of its repeat provider.
    func set(_ new: JSONValue?, identity: ServerUIRepeatRecordIdentity?) {
        guard record != new || recordIdentity != identity else { return }
        deferredItemLifetime.recordChanged(to: new.flatMap { identity?.key(in: $0) })
        recordIdentity = identity
        record = new
    }

    /// The stable identity ticket for a source record, or `nil` when its `id` is absent, invalid or ambiguous in the repeat.
    func deferredItemTicket() -> UKServerUIDeferredRepeatItemTicket<ServerUIRepeatRecordKey>? {
        guard let identity = deferredItemLifetime.currentIdentity, let recordIdentity,
              let records = listRecords?(),
              records.count(where: { recordIdentity.key(in: $0) == identity }) == 1 else { return nil }
        return deferredItemLifetime.ticket(for: self, isUnique: true)
    }
}

/// One cell of a repeat: the keyed views of one copy of the template, and the scope they read.
///
/// The host is not an accessibility element, so each part inside it speaks for itself and the cells read in order along the axis.
@MainActor
final class UKServerUICellHost: UIView, UKGridMeasuring {
    /// What the cell's views read.
    let scope: UKServerUICellScope
    /// The template's view for this cell.
    let content: UIView
    var leadingInset: CGFloat = 0
    var minHeight: CGFloat? {
        didSet { if oldValue != minHeight { setNeedsLayout() } }
    }
    var fillsHeight = false {
        didSet { if oldValue != fillsHeight { setNeedsLayout() } }
    }
    var centersDecorativeTemplate = false {
        didSet { if oldValue != centersDecorativeTemplate { setNeedsLayout() } }
    }

    /// Creates a host around the cell's view.
    init(scope: UKServerUICellScope, content: UIView) {
        self.scope = scope
        self.content = content
        super.init(frame: .zero)
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The height of the cell at `width`.
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        max(minHeight ?? 0, contentHeight(forWidth: templateWidth(in: max(0, width - leadingInset))))
    }

    private func templateWidth(in width: CGFloat) -> CGFloat {
        guard centersDecorativeTemplate, let template = content as? any UKStackMeasuring else { return width }
        return max(width, template.stackNaturalWidth)
    }

    private func contentHeight(forWidth width: CGFloat) -> CGFloat {
        if let content = content as? any UKGridMeasuring { return content.gridHeight(forWidth: width) }
        return content.systemLayoutSizeFitting(.init(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
    }

    /// The width the cell takes with all the room it wants, for a row that scrolls.
    func naturalWidth(limit: CGFloat) -> CGFloat {
        if let content = content as? any UKStackMeasuring { return min(limit, content.stackNaturalWidth) }
        return min(limit, ceil(content.sizeThatFits(.init(width: limit, height: .greatestFiniteMagnitude)).width))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = templateWidth(in: max(0, bounds.width - leadingInset))
        let height = fillsHeight || minHeight == nil ? bounds.height : contentHeight(forWidth: width)
        content.frame = .init(x: leadingInset + (bounds.width - leadingInset - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
    }
}

// MARK: - The repeat

/// A repeat draws its keyed cells in a column, a plain horizontal scroll or the canonical carousel.
@MainActor
final class UKRepeatView: UIView, UKGridMeasuring {
    /// The width from which a window counts as regular for paging (the Studio's value: an iPad, or a wide landscape window).
    static let regularWidth: CGFloat = 600
    private static let footer: CGFloat = 44
    /// A disabled previous or next button fades once, to 55%, and keeps 3:1 against the ground (`weather-chevron-contrast.md`, as the weather
    /// carousel does). The Studio's 0.3 (`repeat.css`) would be about 1.4:1 here; the departure is recorded in `weather-gen.md` (HIG, Accessibility,
    /// Color and contrast).
    static let disabledAlpha: CGFloat = 0.55
    static func glyph(of button: UIButton) -> UIImageView? { button.imageView }
    /// The gap between a button and the dots (12 pt in the Studio's footer).
    private static let buttonGap: CGFloat = 12

    private var definition: ServerUIRepeat?
    private(set) var collection: UKServerUIRepeatCollection?
    private(set) var strip: UKServerUIRepeatCarousel?
    var templateBuilder: (() -> UIView)?
    func collectionView(_ props: ServerUIRepeatCollection, build: @escaping (UKServerUICellScope) -> UIView) -> UKServerUIRepeatCollection? {
        if props.layout == .horizontalCarousel {
            if strip == nil { let view = UKServerUIRepeatCarousel(); strip = view; addSubview(view) }
            strip?.configure(props, build: build)
            return nil
        }
        if collection == nil { let view = UKServerUIRepeatCollection(layout: props.layout); collection = view; addSubview(view) }
        collection?.configure(props, build: build)
        return collection
    }
    func collectionState(_ value: ServerUIRepeat, phase: ServerUIRowCollection.Phase?, rows: [ServerUIRepeatEvaluation.Row],
                         noMatch: String? = nil) {
        let stale = !rows.isEmpty && (phase == .stale || phase == .failed || phase == .unavailable) && value.presentation.stale != .hidden
        strip?.apply(value, rows: rows, word: nil, footnote: stale ? value.words.stale : nil, isPlaceholder: phase == .loading && rows.isEmpty)
        strip?.setState(phase, noMatch: noMatch)
        if strip != nil { updateElements() }
    }
    private var cells: [UKServerUICellHost] = []
    private weak var sheetReadiness: UKServerUISheetReadiness?
    private var awaitsFirstRows = false
    private let flow = UIScrollView()
    private let defaultWordLabel = UILabel()
    private var leadingWordLabel: UILabel?
    private var wordLabel: UILabel {
        if cells.isEmpty, definition?.presentation.messageStyle == .leadingFootnote, let leadingWordLabel { return leadingWordLabel }
        return defaultWordLabel
    }
    private let footnote = UILabel()
    private static let leadingMessageInk = UIColor.ukDynamic(light: .secondaryLabel, dark: UKInk.onDarkSecondary)
    private lazy var loadingElement: UIAccessibilityElement = {
        let element = UIAccessibilityElement(accessibilityContainer: self)
        element.accessibilityTraits = .staticText
        return element
    }()
    private var decorativeLoading = false
    // A custom button draws its image as it is when disabled, so the one fade below is the only one (`weather-chevron-contrast.md`).
    private let loadMore = UIButton(type: .system)
    private var loadAction: (() -> Void)?
    private var nearEnd = false
    private var autoInFlight = false
    private var autoCount: Int?
    private var emptyAutoPages = 0
    private var autoStopped = false
    private var scrollObservation: NSKeyValueObservation?
    private static let edgeInset = HassTokens.minTarget + HassTokens.Spacing.s

    /// Reports the state of the rows this view has laid out, not that of an inactive tab.
    func reportSheetWait(_ waiting: Bool, to readiness: UKServerUISheetReadiness?) {
        guard let readiness else { return }
        sheetReadiness = readiness
        awaitsFirstRows = waiting
        readiness.setWaiting(waiting && window != nil, for: self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        sheetReadiness?.setWaiting(awaitsFirstRows && window != nil, for: self)
        scrollObservation = nil
        var parent = superview
        while let view = parent, !(view is UIScrollView) { parent = view.superview }
        if let scroll = parent as? UIScrollView {
            scrollObservation = scroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.maybeLoadMore() }
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        flow.showsHorizontalScrollIndicator = false; flow.alwaysBounceVertical = false
        flow.contentInsetAdjustmentBehavior = .never; flow.clipsToBounds = false
        for label in [defaultWordLabel, footnote] {
            label.numberOfLines = 0; label.adjustsFontForContentSizeCategory = true; label.textColor = .secondaryLabel; label.isHidden = true
        }
        defaultWordLabel.font = UKFont.preferred(.body); defaultWordLabel.textAlignment = .center
        footnote.font = UKFont.preferred(.footnote)
        [flow, defaultWordLabel, footnote, loadMore].forEach(addSubview)
        loadMore.isHidden = true
        loadMore.configuration = .plain()
        loadMore.accessibilityIdentifier = "repeat.load-more"
        loadMore.addAction(UIAction { [weak self] _ in
            guard let self else { return }; self.autoStopped = false; self.emptyAutoPages = 0; self.loadAction?()
        }, for: .touchUpInside)
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitPreferredContentSizeCategory.self]) { (view: UKRepeatView, _) in
            view.ukRemeasureContainers(includingSelf: true)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    var blocksPublication: Bool { strip?.blocksPublication ?? false }
    var drawnCells: [UKServerUICellHost] { strip?.drawnCells ?? cells }
    func apply(_ value: ServerUIRepeat, cells: [UKServerUICellHost], word: String?, footnote note: String?, isPlaceholder: Bool = false) {
        if let strip { strip.apply(value, rows: [], word: word, footnote: note, isPlaceholder: isPlaceholder); return }
        let previousWordLabel = wordLabel
        if value.presentation.messageStyle == .leadingFootnote, leadingWordLabel == nil {
            let label = UILabel.uk(.footnote, ink: Self.leadingMessageInk); label.isHidden = true; addSubview(label); leadingWordLabel = label
        }
        definition = value; decorativeLoading = isPlaceholder && value.presentation.placeholder == .decorative
        if decorativeLoading { loadingElement.accessibilityLabel = word }
        let views = cells.map { ObjectIdentifier($0) }, changed = self.cells.map { ObjectIdentifier($0) } != views
        let departed = self.cells; self.cells = cells
        if previousWordLabel !== wordLabel { previousWordLabel.isHidden = true; previousWordLabel.text = nil }
        for cell in cells { cell.minHeight = value.presentation.cellMinHeight.map { CGFloat($0) }; cell.isUserInteractionEnabled = !decorativeLoading }
        wordLabel.text = decorativeLoading ? nil : word; wordLabel.isHidden = wordLabel.text == nil
        footnote.text = note; footnote.isHidden = note == nil
        if changed { let staying = Set(views); departed.filter { !staying.contains(ObjectIdentifier($0)) }.forEach { $0.removeFromSuperview() } }
        flow.isHidden = value.axis == .vertical || cells.isEmpty
        let parent: UIView = value.axis == .vertical ? self : flow
        for cell in cells where cell.superview !== parent { parent.addSubview(cell) }
        updateElements(); ukRemeasureContainers(); setNeedsLayout()
    }
    func paging(_ value: ServerUIRepeat.LoadMore, failed: Bool, loading: Bool, available: Bool, action: (() -> Void)?, recordCount: Int? = nil) {
        if autoInFlight, !loading { if let count = recordCount, let previous = autoCount { emptyAutoPages = count == previous ? emptyAutoPages + 1 : 0 }; autoInFlight = false; if emptyAutoPages >= 3 || failed { autoStopped = true } }
        if !available && !failed && !loading && !autoInFlight { autoStopped = false; emptyAutoPages = 0; autoCount = nil }
        if let recordCount { autoCount = recordCount }
        loadMore.isHidden = !available && !failed && !loading; loadMore.isEnabled = !loading
        let title = loading ? value.loadingLabel : failed ? value.retryLabel : value.label
        loadMore.setTitle(title, for: .normal); loadMore.configuration?.title = title
        loadAction = action; nearEnd = value.trigger == "near-end"
        if nearEnd && available && !loading && !failed && !autoStopped { maybeLoadMore() }
        updateElements(); ukRemeasureContainers(); setNeedsLayout()
    }
    private func maybeLoadMore() {
        guard nearEnd, let action = loadAction, !loadMore.isHidden else { return }
        var parent = superview; while let view = parent, !(view is UIScrollView) { parent = view.superview }
        guard let scroll = parent as? UIScrollView else { return }
        if convert(bounds, to: scroll).maxY - scroll.contentOffset.y <= scroll.bounds.height + 240 { loadAction = nil; autoInFlight = true; action() }
    }
    private func updateElements() {
        if let strip { accessibilityElements = strip.carouselAccessibilityElements; return }
        if decorativeLoading { loadingElement.accessibilityFrameInContainerSpace = bounds; accessibilityElements = [loadingElement]; return }
        var elements: [Any] = []
        if definition?.axis == .vertical { elements += cells } else if !cells.isEmpty { elements.append(flow) }
        if !wordLabel.isHidden { elements.append(wordLabel) }; if !footnote.isHidden { elements.append(footnote) }
        if !loadMore.isHidden { elements.append(loadMore) }; accessibilityElements = elements
    }
    private func wordHeight(forWidth width: CGFloat) -> CGFloat {
        guard !wordLabel.isHidden else { return 0 }
        return max(ceil(wordLabel.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height), CGFloat(cells.isEmpty ? definition?.presentation.messageMinHeight ?? 0 : 0))
    }
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        if let collection { return collection.controller.embedded ? collection.gridHeight(forWidth: width) : 0 }
        if let strip { return strip.gridHeight(forWidth: width) }
        guard let definition else { return 0 }
        let note = footnote.isHidden ? 0 : ceil(footnote.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height) + 4
        let word = wordHeight(forWidth: width); if cells.isEmpty { return word + note }
        let gap = CGFloat(definition.spacing.points), body: CGFloat
        if definition.axis == .vertical { body = cells.reduce(0) { $0 + $1.gridHeight(forWidth: width) } + gap * CGFloat(max(0, cells.count - 1)) }
        else { body = cells.map { $0.gridHeight(forWidth: $0.naturalWidth(limit: width)) }.max() ?? 0 }
        return body + (word > 0 ? word + 4 : 0) + note + (loadMore.isHidden ? 0 : Self.footer)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }
    override func layoutSubviews() {
        super.layoutSubviews(); let width = bounds.width
        if let collection { collection.frame = bounds; return }; if let strip { strip.frame = bounds; updateElements(); return }
        guard let definition else { return }
        let note = footnote.isHidden ? 0 : ceil(footnote.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height)
        let word = wordHeight(forWidth: width); if decorativeLoading { loadingElement.accessibilityFrameInContainerSpace = bounds }
        var y: CGFloat = 0; let gap = CGFloat(definition.spacing.points)
        if cells.isEmpty { wordLabel.frame = .init(x: 0, y: 0, width: width, height: word); y = word }
        else if definition.axis == .vertical {
            for cell in cells { let height = cell.gridHeight(forWidth: width); cell.frame = .init(x: 0, y: y, width: width, height: height); y += height + gap }; y -= gap
        } else {
            var x: CGFloat = 0; let height = cells.map { $0.gridHeight(forWidth: $0.naturalWidth(limit: width)) }.max() ?? 0
            for cell in cells { let width = cell.naturalWidth(limit: bounds.width); cell.frame = .init(x: x, y: 0, width: width, height: height); x += width + gap }
            flow.frame = .init(x: 0, y: 0, width: width, height: height); flow.contentSize = .init(width: max(0, x - gap), height: height); y = height
        }
        if !cells.isEmpty, word > 0 { wordLabel.frame = .init(x: 0, y: y + 4, width: width, height: word); y += word + 4 }
        if note > 0 { footnote.frame = .init(x: 0, y: y + 4, width: width, height: note) }
        if !loadMore.isHidden { if note > 0 { y += note + 4 }; loadMore.frame = .init(x: 0, y: y, width: width, height: Self.footer) }
    }
}
#endif
