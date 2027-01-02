#if os(iOS)
import HassCore
import UIKit

/// Data-backed carousel: keyed hosts stay live and only the active page and its neighbours are mounted.
@MainActor
final class UKServerUIRepeatCarousel: UIView, UKGridMeasuring, UKStackMeasuring, UKFitCaching, UKCarouselContent {
    private let carousel = UKCarouselView()
    private let message = UILabel()
    private let footnote = UILabel()
    private var pool: UKServerUIRepeatSlotPool?
    private var rows: [ServerUIRepeatEvaluation.Row] = []
    private var definition: ServerUIRepeat?
    private var props: ServerUIRepeatCollection?
    private var hosts: [String: UKServerUICellHost] = [:]
    private var measured: [String: CGFloat] = [:]
    private var latestHeight: CGFloat = 0
    private var placeholders: [UKCarouselView.Item] = []
    private var placeholderBuilder: ((Int) -> UIView)?
    private var isPlaceholder = false
    private var anchor: String?
    private var phase: ServerUIRowCollection.Phase?
    private var noMatch: String?
    var blocksPublication: Bool { carousel.blocksPublication }
    var page: Int { carousel.currentPage }
    var pageCount: Int { carousel.pageCount }
    var scroller: UIScrollView { carousel.scrollView }
    var columns: Int { carousel.geometry?.columns ?? 1 }
    var itemWidth: CGFloat { CGFloat(carousel.geometry?.itemWidth ?? 0) }
    func scroll(to page: Int) { carousel.show(page: page) }
    var mountedPages: Int { max(1, Int(ceil(Double(scroller.subviews.compactMap { $0 as? UKServerUICellHost }.count) / Double(max(1, carousel.geometry?.perPage ?? 1))))) }
    var visibleCount: Int { scroller.subviews.compactMap { $0 as? UKServerUICellHost }.count }
    var drawnCells: [UKServerUICellHost] { rows.compactMap { hosts[$0.key ?? "#\($0.baseIndex)"] } }
    var carouselAccessibilityElements: [Any] { carousel.accessibilityElements ?? [] }
    var stackNaturalWidth: CGFloat { 0 }
    var stackFillsWidth: Bool { true }
    var stackShrinks: Bool { false }
    override init(frame: CGRect) {
        super.init(frame: frame); addSubview(carousel); addSubview(message); addSubview(footnote)
        message.numberOfLines = 0; footnote.numberOfLines = 0
        message.font = UKFont.preferred(.body); footnote.font = UKFont.preferred(.footnote)
        message.textColor = .secondaryLabel; footnote.textColor = .secondaryLabel
        carousel.onPageChange = { [weak self] page in
            guard let self else { return }
            self.updateAnchor(page)
            if !self.isPlaceholder { self.carousel.apply(self.items()) }
        }
        carousel.onGeometryChange = { [weak self] in
            guard let self, let anchor, let geometry = self.carousel.geometry,
                  let index = self.rows.firstIndex(where: { ($0.key ?? "#\($0.baseIndex)") == anchor }) else { return }
            self.carousel.show(page: index / max(1, geometry.perPage), animated: false)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func configure(_ props: ServerUIRepeatCollection, build: @escaping (UKServerUICellScope) -> UIView) {
        self.props = props
        if pool == nil { pool = .init(build: build) }
        pool?.readsIndex = props.readsIndex
        if let presentation = props.carousel { carousel.configure(presentation, spacing: CGFloat(definition?.spacing.points ?? 0), content: self, label: definition?.node.title) }
    }
    func setPlaceholder(_ builder: @escaping (Int) -> UIView) { placeholderBuilder = builder }
    func apply(_ value: ServerUIRepeat, rows: [ServerUIRepeatEvaluation.Row], word: String?, footnote note: String?, isPlaceholder: Bool) {
        definition = value
        if let props { carousel.configure(props.carousel ?? .init(sizing: .width(minItemWidth: 44, maxItemWidth: 600), snap: .page), spacing: CGFloat(value.spacing.points), content: self, label: value.node.title) }
        let wasPlaceholder = self.isPlaceholder
        if isPlaceholder != self.isPlaceholder {
            if isPlaceholder { anchor = nil; placeholders = [] }
            self.isPlaceholder = isPlaceholder
        }
        if isPlaceholder {
            if placeholders.isEmpty, value.placeholder != nil, let builder = placeholderBuilder { 
                // The renderer supplies a fresh template per placeholder via the page's builder.
                for index in 0..<(value.placeholderCount ?? 0) {
                    let scope = UKServerUICellScope(index: index)
                    let host = UKServerUICellHost(scope: scope, content: builder(index))
                    host.minHeight = value.presentation.cellMinHeight.map { CGFloat($0) }
                    host.isAccessibilityElement = false
                    host.accessibilityElementsHidden = true
                    placeholders.append(.init(id: "placeholder-\(index)", view: host))
                }
            }
        } else { placeholders = [] }
        if isPlaceholder && !placeholders.isEmpty {
            carousel.apply(placeholders, minimumHeight: CGFloat(value.presentation.cellMinHeight ?? 0))
            message.isAccessibilityElement = true
            message.accessibilityLabel = value.words.loading
        }
        message.text = word; message.isHidden = word == nil
        if value.presentation.messageStyle == .leadingFootnote { message.font = UKFont.preferred(.footnote); message.textAlignment = .natural }
        footnote.text = note; footnote.isHidden = note == nil
        if !rows.isEmpty || !isPlaceholder { apply(rows) }
        if wasPlaceholder && !isPlaceholder && !rows.isEmpty { carousel.show(page: 0, animated: false) }
        setNeedsLayout(); ukRemeasureContainers()
    }
    func setState(_ phase: ServerUIRowCollection.Phase?, noMatch: String? = nil) {
        self.phase = phase; self.noMatch = noMatch
        if let definition, rows.isEmpty, !isPlaceholder {
            let text: String?
            switch phase {
            case .loading: text = definition.words.loading
            case .unavailable: text = definition.words.unavailable
            case .failed: text = definition.words.error
            default: text = noMatch ?? definition.words.empty
            }
            message.text = text; message.isHidden = text == nil
        }
        setNeedsLayout(); ukRemeasureContainers()
    }
    func apply(_ rows: [ServerUIRepeatEvaluation.Row]) {
        let old = self.rows
        self.rows = rows
        let keys = Set(rows.map { $0.key ?? "#\($0.baseIndex)" })
        for (key, host) in hosts where !keys.contains(key) { host.removeFromSuperview(); hosts[key] = nil; measured[key] = nil }
        for row in rows.prefix(100) {
            let key = row.key ?? "#\(row.baseIndex)"
            if let host = pool?.bind(hosts[key], row: row) as? UKServerUICellHost {
                hosts[key] = host; host.minHeight = definition?.presentation.cellMinHeight.map { CGFloat($0) }
            }
        }
        let oldKeys = old.map { $0.key ?? "#\($0.baseIndex)" }
        let newKeys = rows.map { $0.key ?? "#\($0.baseIndex)" }
        if oldKeys != newKeys && !oldKeys.isEmpty, let anchor, let position = newKeys.firstIndex(of: anchor) {
            carousel.show(page: position / max(1, carousel.geometry?.perPage ?? 1), animated: false)
        }
        if !isPlaceholder { carousel.apply(items(), minimumHeight: CGFloat(definition?.presentation.cellMinHeight ?? 0)) }
        if rows.isEmpty, phase == .loading, let definition, !placeholders.isEmpty { carousel.apply(placeholders, minimumHeight: CGFloat(definition.presentation.cellMinHeight ?? 0)) }
        if rows.isEmpty { message.isHidden = message.text == nil }
        else { message.isHidden = true; message.text = nil }
        setNeedsLayout(); ukRemeasureContainers()
    }
    private func items() -> [UKCarouselView.Item] {
        let geometry = carousel.geometry
        let active = carousel.currentPage
        let perPage = max(1, geometry?.perPage ?? 1)
        return rows.enumerated().map { index, row in
            let key = row.key ?? "#\(row.baseIndex)"
            let inRange = index < 100 || index >= max(0, (active - 1) * perPage) && index < (active + 2) * perPage
            let host = hosts[key] ?? (inRange ? pool?.bind(nil, row: row) as? UKServerUICellHost : nil) ?? UKServerUICellHost(scope: .init(index: row.index), content: UIView())
            if inRange { hosts[key] = host }
            return .init(id: key, view: host)
        }
    }
    func carouselItems() -> [UKCarouselView.Item] { items() }
    func carouselHeight(forWidth width: CGFloat) -> CGFloat {
        for (key, host) in hosts where measured[key] == nil || (rows.first { ($0.key ?? "#\($0.baseIndex)") == key }?.index ?? 0) < 100 {
            measured[key] = host.gridHeight(forWidth: width)
        }
        latestHeight = max(latestHeight, measured.values.max() ?? 0)
        return latestHeight
    }
    private func updateAnchor(_ page: Int) {
        guard let geometry = carousel.geometry else { return }
        let index = page * geometry.perPage
        if let anchor, rows.indices.contains(where: { $0 >= index && $0 < index + geometry.perPage && (rows[$0].key ?? "#\(rows[$0].baseIndex)") == anchor }) { return }
        if rows.indices.contains(index) { anchor = rows[index].key ?? "#\(rows[index].baseIndex)" }
    }
    func invalidateFit() { measured.removeAll(); latestHeight = 0; carousel.invalidateFit(); setNeedsLayout() }
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        if rows.isEmpty && placeholders.isEmpty { return max(CGFloat(definition?.presentation.messageMinHeight ?? 0), message.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height) }
        return carousel.gridHeight(forWidth: width) + (footnote.isHidden ? 0 : footnote.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }
    override func layoutSubviews() {
        super.layoutSubviews()
        let height = carousel.gridHeight(forWidth: bounds.width)
        carousel.frame = .init(x: 0, y: 0, width: bounds.width, height: height)
        message.frame = .init(x: 0, y: 0, width: bounds.width, height: bounds.height)
        footnote.frame = .init(x: 0, y: height, width: bounds.width, height: max(0, bounds.height - height))
    }
}
#endif
