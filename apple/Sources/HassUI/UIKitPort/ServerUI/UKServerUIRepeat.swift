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

/// A `repeat` (`sh.repeat@1`): its cells along an axis with spacing, a horizontal repeat in pages, and the words for no list.
///
/// It is the app's one paging row (``UKServerUIPagedRow`` and ``UKPageIndicator``) for pages, and a plain column or a scrolling row
/// otherwise; it holds values and closures only. The page builds the cells (one keyed copy of the template per record) and hands them
/// in with ``apply(_:cells:word:footnote:isPlaceholder:)``; the view lays them out, counts a page by the window and the text size
/// (``ServerUIRepeat/Paging/pageSize(isRegular:textStep:)``), and draws previous and next buttons at regular width when the paging asks.
@MainActor
final class UKRepeatView: UIView, UKGridMeasuring {
    /// The width from which a window counts as regular for paging (the Studio's value: an iPad, or a wide landscape window).
    static let regularWidth: CGFloat = 600
    private static let footer: CGFloat = 44
    /// A disabled previous or next button fades once, to 55%, and keeps 3:1 against the ground (`weather-chevron-contrast.md`, as the weather
    /// carousel does). The Studio's 0.3 (`repeat.css`) would be about 1.4:1 here; the departure is recorded in `weather-gen.md` (HIG, Accessibility,
    /// Color and contrast).
    static let disabledAlpha: CGFloat = 0.55
    /// The gap between a button and the dots (12 pt in the Studio's footer).
    private static let buttonGap: CGFloat = 12

    private var definition: ServerUIRepeat?
    private(set) var collection: UKServerUIRepeatCollection?
    private(set) var strip: UKServerUIRepeatStrip?
    var templateBuilder: (() -> UIView)?
    func collectionView(_ props: ServerUIRepeatCollection, build: @escaping (UKServerUICellScope) -> UIView) -> UKServerUIRepeatCollection? {
        if props.layout == .horizontalCarousel {
            if strip == nil { let view = UKServerUIRepeatStrip(); strip = view; addSubview(view) }
            strip?.configure(props, build: build)
            return nil
        }
        if collection == nil { let view = UKServerUIRepeatCollection(layout: props.layout); collection = view; addSubview(view) }
        collection?.configure(props, build: build)
        return collection
    }
    func collectionRows(_ rows: [ServerUIRepeatEvaluation.Row]) { strip?.apply(rows) }
    private var cells: [UKServerUICellHost] = []
    private weak var sheetReadiness: UKServerUISheetReadiness?
    private var awaitsFirstRows = false
    private let pager = UKServerUIPagedRow()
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
    private let previousButton = UIButton(type: .custom)
    private let nextButton = UIButton(type: .custom)
    private let loadMore = UIButton(type: .system)
    private var loadAction: (() -> Void)?
    private var nearEnd = false
    private var autoInFlight = false
    private var autoCount: Int?
    private var emptyAutoPages = 0
    private var autoStopped = false
    private var scrollObservation: NSKeyValueObservation?
    private var pagerKey: String?
    private var edgeStyleApplied = false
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
        flow.showsHorizontalScrollIndicator = false
        flow.alwaysBounceVertical = false
        flow.contentInsetAdjustmentBehavior = .never
        flow.clipsToBounds = false
        for label in [wordLabel, footnote] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .secondaryLabel
            label.isHidden = true
        }
        wordLabel.font = UKFont.preferred(.body)
        wordLabel.textAlignment = .center
        footnote.font = UKFont.preferred(.footnote)
        for (button, symbol, label, forward) in [(previousButton, "chevron.left", "Previous page", false), (nextButton, "chevron.right", "Next page", true)] {
            // The chevron is a view of ours, not the button's own image: a button dims its own image when disabled, and this one fades once.
            let glyph = UIImageView(image: UIImage(systemName: symbol))
            glyph.tintColor = .label
            glyph.contentMode = .center
            glyph.isUserInteractionEnabled = false
            glyph.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(glyph)
            NSLayoutConstraint.activate([glyph.leadingAnchor.constraint(equalTo: button.leadingAnchor), glyph.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                                         glyph.topAnchor.constraint(equalTo: button.topAnchor), glyph.bottomAnchor.constraint(equalTo: button.bottomAnchor)])
            button.tintColor = .label
            button.accessibilityLabel = label
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                pager.show(page: pager.currentPage + (forward ? 1 : -1))
            }, for: .touchUpInside)
            button.isHidden = true
        }
        previousButton.accessibilityIdentifier = "repeat.previous"
        nextButton.accessibilityIdentifier = "repeat.next"
        pager.isHidden = true
        pager.keepsAuthoredCount = true
        pager.ink = .label
        pager.onPageChange = { [weak self] in self?.refreshButtons() }
        [pager, flow, wordLabel, footnote, previousButton, nextButton].forEach(addSubview)
        addSubview(loadMore)
        loadMore.isHidden = true
        loadMore.tintColor = .systemBlue
        loadMore.setTitleColor(.systemBlue, for: .normal)
        loadMore.setTitleColor(.secondaryLabel, for: .disabled)
        loadMore.configuration = .plain()
        loadMore.accessibilityIdentifier = "repeat.load-more"
        loadMore.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.autoStopped = false
            self.emptyAutoPages = 0
            self.loadAction?()
        }, for: .touchUpInside)
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (view: UKRepeatView, _) in
            if view.edgeButtons { view.applyButtonStyle() }
            if view.edgeButtons || view.definition?.paging?.sizing == .windowClass || view.definition?.presentation.cellMinHeight != nil
                || view.definition?.presentation.messageStyle != nil || view.definition?.presentation.messageMinHeight != nil {
                view.ukRemeasureContainers(includingSelf: true)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Whether the page must not be rebuilt now (a person is paging).
    var blocksPublication: Bool { pager.blocksPublication }

    /// The cells now drawn, in order.
    var drawnCells: [UKServerUICellHost] { cells }

    // MARK: Applying

    /// Draws the cells the page built, or the word when there are none.
    ///
    /// - Parameters:
    ///   - value: What the document says.
    ///   - cells: One host for each cell to draw (a record, or a placeholder while the flow has not answered).
    ///   - word: What shows with no cells, and under placeholders (the loading word); `nil` for none.
    ///   - footnote: The line under a kept list that is out of date; `nil` for none.
    ///   - isPlaceholder: Whether the cells are copies of the loading template.
    func apply(_ value: ServerUIRepeat, cells: [UKServerUICellHost], word: String?, footnote note: String?, isPlaceholder: Bool = false) {
        let previousWordLabel = wordLabel
        if value.presentation.messageStyle == .leadingFootnote, leadingWordLabel == nil {
            let label = UILabel.uk(.footnote, ink: Self.leadingMessageInk)
            label.isHidden = true
            addSubview(label)
            leadingWordLabel = label
        }

        let wasDecorative = decorativeLoading
        definition = value
        decorativeLoading = isPlaceholder && value.presentation.placeholder == .decorative
        if decorativeLoading { loadingElement.accessibilityLabel = word }
        if edgeStyleApplied != edgeButtons { applyButtonStyle() }
        previousButton.accessibilityLabel = value.paging?.previousLabel ?? "Previous page"
        nextButton.accessibilityLabel = value.paging?.nextLabel ?? "Next page"
        let views = cells.map { ObjectIdentifier($0) }
        let changed = self.cells.map { ObjectIdentifier($0) } != views
        let departed = self.cells
        self.cells = cells
        if previousWordLabel !== wordLabel {
            previousWordLabel.isHidden = true
            previousWordLabel.text = nil
        }
        for cell in cells {
            cell.minHeight = value.presentation.cellMinHeight.map { CGFloat($0) }
            cell.centersDecorativeTemplate = decorativeLoading && value.axis == .horizontal && value.paging != nil
            cell.isUserInteractionEnabled = !decorativeLoading
        }
        wordLabel.text = decorativeLoading ? nil : word
        wordLabel.isHidden = wordLabel.text == nil
        footnote.text = note
        footnote.isHidden = note == nil
        if changed {
            pagerKey = nil
            // A cell that stays keeps its place in the tree (and so VoiceOver's focus on it); only the cells that left are taken out.
            let staying = Set(views)
            departed.filter { !staying.contains(ObjectIdentifier($0)) }.forEach { $0.removeFromSuperview() }
        }
        let paged = isPaged
        pager.isHidden = !paged
        flow.isHidden = paged || value.axis == .vertical || cells.isEmpty
        if !paged {
            let parent: UIView = value.axis == .vertical ? self : flow
            for cell in cells where cell.superview !== parent { parent.addSubview(cell) }
        }
        syncPager(width: bounds.width, resetPosition: wasDecorative && !decorativeLoading)
        refreshButtons()
        ukRemeasureContainers()
        setNeedsLayout()
    }

    func paging(_ value: ServerUIRepeat.LoadMore, failed: Bool, loading: Bool, available: Bool, action: (() -> Void)?, recordCount: Int? = nil) {
        if autoInFlight, !loading {
            if let count = recordCount, let previous = autoCount {
                emptyAutoPages = count == previous ? emptyAutoPages + 1 : 0
            }
            autoInFlight = false
            if emptyAutoPages >= 3 || failed { autoStopped = true }
        }
        if !available && !failed && !loading && !autoInFlight { autoStopped = false; emptyAutoPages = 0; autoCount = nil }
        if let recordCount { autoCount = recordCount }
        loadMore.isHidden = !available && !failed && !loading
        loadMore.isEnabled = !loading
        let title = loading ? value.loadingLabel : failed ? value.retryLabel : value.label
        loadMore.setTitle(title, for: .normal)
        loadMore.configuration?.title = title
        loadAction = action
        nearEnd = value.trigger == "near-end"
        if nearEnd && available && !loading && !failed && !autoStopped { maybeLoadMore() }
        updateElements()
        ukRemeasureContainers()
        setNeedsLayout()
    }

    private func maybeLoadMore() {
        guard nearEnd, let action = loadAction, !loadMore.isHidden else { return }
        var parent = superview
        while let view = parent, !(view is UIScrollView) { parent = view.superview }
        guard let scroll = parent as? UIScrollView else { return }
        let frame = convert(bounds, to: scroll)
        if frame.maxY - scroll.contentOffset.y <= scroll.bounds.height + 240 {
            loadAction = nil
            autoInFlight = true
            action()
        }
    }

    private var isPaged: Bool { definition?.axis == .horizontal && definition?.paging != nil && !cells.isEmpty }

    private func isRegular(width: CGFloat) -> Bool {
        if definition?.paging?.sizing == .windowClass { return traitCollection.horizontalSizeClass == .regular }
        return width >= Self.regularWidth
    }

    /// The cells one page holds at this width and text size.
    private func pageSize(width: CGFloat) -> Int {
        guard let paging = definition?.paging else { return 1 }
        let step: Int
        if paging.sizing == .windowClass {
            step = switch traitCollection.preferredContentSizeCategory {
            case .extraLarge, .extraExtraLarge, .extraExtraExtraLarge: 1
            case .accessibilityMedium, .accessibilityLarge: 2
            case .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge: 3
            default: 0
            }
        } else {
            let scale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traitCollection)
            step = ServerUIRepeat.textStep(scale: Double(scale))
        }
        return paging.pageSize(isRegular: isRegular(width: width), textStep: step)
    }

    private var edgeButtons: Bool { definition?.paging?.buttonPlacement == .edges }

    private func showsButtons(width: CGFloat) -> Bool {
        guard let paging = definition?.paging else { return false }
        return paging.buttons == .regularWidth && isRegular(width: width) && cells.count > pageSize(width: width)
            && (!edgeButtons || width >= Self.edgeInset * 2 + HassTokens.minTarget)
    }

    /// Hands the pager the cells, and again when the page size or the label changes with the window or the text.
    private func syncPager(width: CGFloat, resetPosition: Bool = false) {
        guard isPaged, let definition, let paging = definition.paging else { return }
        let size = pageSize(width: width)
        let label = paging.label ?? definition.node.title
        pager.stripInset = edgeButtons && showsButtons(width: width) ? Self.edgeInset : 0
        pager.indicatorGap = edgeButtons ? HassTokens.Spacing.xs : 0
        pager.retainsAnchorOnReflow = edgeButtons || paging.sizing == .windowClass
        let key = "\(size)|\(label)|\(paging.indicator)|\(definition.spacing.points)"
        guard key != pagerKey else { return }
        pagerKey = key
        pager.cellInset = definition.spacing.points / 2
        pager.apply(.init(node: definition.node, perPage: size, pageLabel: label, showsIndicator: paging.indicator),
                    children: cells, resetPosition: resetPosition)
    }

    private func refreshButtons() {
        let show = showsButtons(width: bounds.width)
        previousButton.isHidden = !show
        nextButton.isHidden = !show
        let previousEnabled = pager.currentPage > 0
        let nextEnabled = pager.currentPage < pager.pageCount - 1
        let changed = previousButton.isEnabled != previousEnabled || nextButton.isEnabled != nextEnabled
        UKMotion.quick(animated: edgeButtons && show && changed && window != nil) {
            previousButton.isEnabled = previousEnabled
            nextButton.isEnabled = nextEnabled
            for button in [previousButton, nextButton] {
                button.alpha = self.edgeButtons && !button.isEnabled ? 0.4 : 1
                Self.glyph(of: button)?.alpha = self.edgeButtons || button.isEnabled ? 1 : Self.disabledAlpha
            }
        }
        updateElements()
    }

    private func applyButtonStyle() {
        edgeStyleApplied = edgeButtons
        for (button, name) in [(previousButton, "chevron.left"), (nextButton, "chevron.right")] {
            let glyph = Self.glyph(of: button)
            button.backgroundColor = edgeButtons ? UIColor.black.withAlphaComponent(0.35) : .clear
            button.layer.borderWidth = edgeButtons ? 1 : 0
            button.layer.borderColor = edgeButtons ? UIColor.label.resolvedColor(with: traitCollection).withAlphaComponent(0.25).cgColor : nil
            button.layer.cornerRadius = edgeButtons ? HassTokens.minTarget / 2 : 0
            glyph?.image = edgeButtons ? UKFont.symbol(name, style: .body, weight: .semibold, traits: traitCollection) : UIImage(systemName: name)
        }
    }

    /// The order VoiceOver reads in: the cells along the axis (or the pages), then the previous and next buttons, then the words.
    private func updateElements() {
        if decorativeLoading {
            loadingElement.accessibilityFrameInContainerSpace = bounds
            accessibilityElements = [loadingElement]
            return
        }
        var elements: [Any] = []
        if isPaged && edgeButtons {
            if let strip = pager.stripElement { elements.append(strip) }
        } else if isPaged { elements.append(pager) }
        else if definition?.axis == .vertical { elements += cells }
        else if !cells.isEmpty { elements.append(flow) }
        if !previousButton.isHidden { elements += [previousButton, nextButton] }
        if isPaged && edgeButtons, let indicator = pager.indicatorElement { elements.append(indicator) }
        if !wordLabel.isHidden { elements.append(wordLabel) }
        if !footnote.isHidden { elements.append(footnote) }
        if !loadMore.isHidden { elements.append(loadMore) }
        accessibilityElements = elements
    }

    /// The chevron a Previous or Next button draws (it carries the one fade).
    static func glyph(of button: UIButton) -> UIImageView? { button.subviews.compactMap { $0 as? UIImageView }.first }

    // MARK: Measuring

    private func wordHeight(forWidth width: CGFloat) -> CGFloat {
        guard !wordLabel.isHidden else { return 0 }
        let measured = ceil(wordLabel.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height)
        let minimum = cells.isEmpty ? definition?.presentation.messageMinHeight ?? 0 : 0
        return max(measured, CGFloat(minimum))
    }

    /// A buttons-only footer needs its own row; with the indicator the buttons sit on the indicator's strip.
    private func footerHeight(width: CGFloat) -> CGFloat {
        guard !edgeButtons, showsButtons(width: width), definition?.paging?.indicator != true else { return 0 }
        return Self.footer
    }

    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        if let collection { return collection.controller.embedded ? collection.gridHeight(forWidth: width) : 0 }
        if let strip { return strip.gridHeight(forWidth: width) }
        guard let definition else { return 0 }
        syncPager(width: width)
        let note = footnote.isHidden ? 0 : ceil(footnote.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height) + 4
        let wordHeight = wordHeight(forWidth: width)
        if cells.isEmpty { return wordHeight + note }
        let gap = CGFloat(definition.spacing.points)
        let body: CGFloat
        if isPaged {
            body = pager.gridHeight(forWidth: width) + footerHeight(width: width)
        } else if definition.axis == .vertical {
            body = cells.reduce(0) { $0 + $1.gridHeight(forWidth: width) } + gap * CGFloat(max(0, cells.count - 1))
        } else {
            body = cells.map { $0.gridHeight(forWidth: $0.naturalWidth(limit: width)) }.max() ?? 0
        }
        return body + (wordHeight > 0 ? wordHeight + 4 : 0) + note + (loadMore.isHidden ? 0 : Self.footer)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        if let collection { collection.frame = bounds; return }
        if let strip { strip.frame = bounds; return }
        guard let definition else { return }
        syncPager(width: width)
        let note = footnote.isHidden ? 0 : ceil(footnote.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height)
        let wordHeight = wordHeight(forWidth: width)
        if decorativeLoading { loadingElement.accessibilityFrameInContainerSpace = bounds }
        var y: CGFloat = 0
        let gap = CGFloat(definition.spacing.points)
        if cells.isEmpty {
            wordLabel.frame = .init(x: 0, y: 0, width: width, height: wordHeight)
            y = wordHeight
        } else if isPaged {
            let height = pager.gridHeight(forWidth: width)
            pager.frame = .init(x: 0, y: 0, width: width, height: height)
            y = height
            refreshButtons()
            if edgeButtons {
                let stripHeight = height - (pager.indicatorElement == nil ? 0 : pager.indicatorGap + HassTokens.minTarget)
                let rowY = (stripHeight - HassTokens.minTarget) / 2
                previousButton.frame = .init(x: 0, y: rowY, width: HassTokens.minTarget, height: HassTokens.minTarget)
                nextButton.frame = .init(x: width - HassTokens.minTarget, y: rowY, width: HassTokens.minTarget, height: HassTokens.minTarget)
            } else {
                let rowY = y - (definition.paging?.indicator == true ? Self.footer : 0)
                let dots = definition.paging?.indicator == true ? pager.marksWidth : 0
                let gap = dots > 0 ? Self.buttonGap : Self.buttonGap / 2
                previousButton.frame = .init(x: width / 2 - dots / 2 - gap - Self.footer, y: rowY, width: Self.footer, height: Self.footer)
                nextButton.frame = .init(x: width / 2 + dots / 2 + gap, y: rowY, width: Self.footer, height: Self.footer)
                y += footerHeight(width: width)
            }
        } else if definition.axis == .vertical {
            for cell in cells {
                let height = cell.gridHeight(forWidth: width)
                cell.frame = .init(x: 0, y: y, width: width, height: height)
                y += height + gap
            }
            y -= gap
        } else {
            var x: CGFloat = 0
            let height = cells.map { $0.gridHeight(forWidth: $0.naturalWidth(limit: width)) }.max() ?? 0
            for cell in cells {
                let cellWidth = cell.naturalWidth(limit: width)
                cell.frame = .init(x: x, y: 0, width: cellWidth, height: height)
                x += cellWidth + gap
            }
            flow.frame = .init(x: 0, y: 0, width: width, height: height)
            flow.contentSize = .init(width: max(0, x - gap), height: height)
            y = height
        }
        if !cells.isEmpty, wordHeight > 0 {
            wordLabel.frame = .init(x: 0, y: y + 4, width: width, height: wordHeight)
            y += wordHeight + 4
        }
        if note > 0 { footnote.frame = .init(x: 0, y: y + 4, width: width, height: note) }
        if !loadMore.isHidden {
            if note > 0 { y += note + 4 }
            loadMore.frame = .init(x: 0, y: y, width: width, height: Self.footer)
        }
    }
}
#endif
