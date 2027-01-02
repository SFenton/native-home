#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// A carousel's content can be static or data-backed; only the active page is exposed to VoiceOver.
@MainActor
protocol UKCarouselContent: AnyObject {
    func carouselItems() -> [UKCarouselView.Item]
    func carouselHeight(forWidth width: CGFloat) -> CGFloat
}

/// The canonical, non-paging scroll view. Stops are authored geometry, never viewport multiples.
@MainActor
final class UKCarouselView: UIView, UIScrollViewDelegate, UKGridMeasuring, UKStackMeasuring, UKFitCaching {
    struct Item {
        let id: String
        let view: UIView
    }
    private final class Button: UIButton {
        override func layoutSubviews() {
            super.layoutSubviews()
            imageView?.alpha = isEnabled ? 1 : 0.55
        }
    }
    private(set) var presentation: ServerUICarouselPresentation?
    private(set) var geometry: ServerUICarouselLayout?
    private(set) var page = 0
    private(set) var items: [Item] = []
    private var gap: CGFloat = 0
    private var mounted: [String: UIView] = [:]
    private var dragPage = 0
    private var dragOffset: CGFloat = 0
    private var anchorID: String?
    private var announced: Int?
    private var previousWidth: CGFloat = 0
    private var measuredHeight: CGFloat = 0
    private var minimumHeight: CGFloat = 0
    private var content: (any UKCarouselContent)?
    private let scrollTrack = UIScrollView()
    private let indicator = UKPageIndicator(page: 0, pageCount: 0, label: "Pages", identifier: "carousel.pages", ink: .label) { _ in }
    private let previous = Button(type: .custom), nextButton = Button(type: .custom)
    private let buttonBackground = UIColor.label.withAlphaComponent(0.08)
    var onPageChange: ((Int) -> Void)?
    var onHeightChange: (() -> Void)?
    var onGeometryChange: (() -> Void)?
    var scroller: UIScrollView { scrollTrack }
    var scrollView: UIScrollView { scrollTrack }
    var contentOffset: CGPoint { get { scrollTrack.contentOffset } set { scrollTrack.contentOffset = newValue } }
    var contentSize: CGSize { get { scrollTrack.contentSize } set { scrollTrack.contentSize = newValue } }
    var isPagingEnabled: Bool { get { scrollTrack.isPagingEnabled } set { scrollTrack.isPagingEnabled = newValue } }
    var decelerationRate: UIScrollView.DecelerationRate { get { scrollTrack.decelerationRate } set { scrollTrack.decelerationRate = newValue } }
    var isTracking: Bool { scrollTrack.isTracking }
    var isDragging: Bool { scrollTrack.isDragging }
    var isDecelerating: Bool { scrollTrack.isDecelerating }
    func setContentOffset(_ offset: CGPoint, animated: Bool) { scrollTrack.setContentOffset(offset, animated: animated) }
    var currentPage: Int { page }
    var pageCount: Int { geometry?.pageCount ?? 0 }
    var blocksPublication: Bool { isTracking || isDragging || isDecelerating }
    var stackNaturalWidth: CGFloat { 0 }
    var stackFillsWidth: Bool { true }
    var stackShrinks: Bool { false }

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollTrack.isPagingEnabled = false
        scrollTrack.decelerationRate = .fast
        scrollTrack.showsHorizontalScrollIndicator = false
        scrollTrack.showsVerticalScrollIndicator = false
        scrollTrack.alwaysBounceVertical = false
        scrollTrack.contentInsetAdjustmentBehavior = .never
        scrollTrack.clipsToBounds = true
        scrollTrack.semanticContentAttribute = .forceLeftToRight
        semanticContentAttribute = .forceLeftToRight
        scrollTrack.delegate = self
        addSubview(scrollTrack)
        addSubview(indicator)
        indicator.onSelect = { [weak self] page in self?.show(page: page) }
        for (button, name, delta) in [(previous, "chevron.left", -1), (nextButton, "chevron.right", 1)] {
            button.setImage(UIImage(systemName: name), for: .normal)
            button.tintColor = .label
            button.backgroundColor = buttonBackground
            button.layer.cornerRadius = 22
            button.accessibilityLabel = delta < 0 ? "Previous" : "Next"
            button.accessibilityIdentifier = delta < 0 ? "repeat.previous" : "repeat.next"
            button.addAction(UIAction { [weak self] _ in self?.move(delta) }, for: .touchUpInside)
            addSubview(button)
        }
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (view: UKCarouselView, _) in
            view.invalidateFit(); view.setNeedsLayout(); view.ukRemeasureContainers(includingSelf: true)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func configure(_ presentation: ServerUICarouselPresentation, spacing: CGFloat, content: (any UKCarouselContent)? = nil, label: String? = nil) {
        let changed = self.presentation != presentation || gap != spacing
        self.presentation = presentation; self.gap = spacing; self.content = content
        indicator.ink = .label
        indicator.alwaysDots = presentation.indicator == .pillDots
        indicator.label = presentation.label ?? label ?? "Pages"
        indicator.accessibilityLabel = indicator.label
        previous.accessibilityLabel = presentation.previousLabel ?? "Previous"
        nextButton.accessibilityLabel = presentation.nextLabel ?? "Next"
        if changed { invalidateFit() }
        setNeedsLayout()
    }
    func apply(_ items: [Item], minimumHeight: CGFloat = 0) {
        let old = self.items
        self.items = items; self.minimumHeight = minimumHeight
        let kept = Set(items.map(\.id))
        for (id, view) in mounted where !kept.contains(id) { view.removeFromSuperview(); mounted[id] = nil }
        if old.map(\.id) != items.map(\.id) { invalidateFit() }
        setNeedsLayout()
    }
    func invalidateFit() { measuredHeight = 0; setNeedsLayout() }
    override func invalidateIntrinsicContentSize() { super.invalidateIntrinsicContentSize(); measuredHeight = 0 }

    private func regular() -> Bool { traitCollection.horizontalSizeClass == .regular }
    private func textStep() -> Int {
        switch traitCollection.preferredContentSizeCategory {
        case .extraLarge, .extraExtraLarge, .extraExtraExtraLarge: return 1
        case .accessibilityMedium, .accessibilityLarge: return 2
        case .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge: return 3
        default: return 0
        }
    }
    private func layout(_ width: CGFloat) -> ServerUICarouselLayout? {
        guard let presentation else { return nil }
        return .init(width: Double(width), gap: Double(gap), itemCount: items.count, isRegular: regular(), textStep: textStep(), presentation: presentation)
    }
    private func height(_ view: UIView, width: CGFloat) -> CGFloat {
        if let view = view as? any UKGridMeasuring { return view.gridHeight(forWidth: width) }
        return view.systemLayoutSizeFitting(.init(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
    }
    private func trackHeight(_ layout: ServerUICarouselLayout) -> CGFloat {
        guard !items.isEmpty else { return 0 }
        let width = CGFloat(layout.itemWidth)
        var maximum = minimumHeight
        if let content { maximum = max(maximum, content.carouselHeight(forWidth: width)) }
        for item in items { maximum = max(maximum, height(item.view, width: width)) }
        return ceil(maximum)
    }
    private func footer(_ layout: ServerUICarouselLayout) -> Bool {
        guard let presentation else { return false }
        return layout.pageCount > 1 && (presentation.indicator != .none || presentation.buttons == .regularWidth && regular() && presentation.buttonPlacement == .footer)
    }
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        guard let layout = layout(width) else { return 0 }
        let track = trackHeight(layout)
        return track + (footer(layout) ? 44 : 0)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }
    override var intrinsicContentSize: CGSize { .init(width: UIView.noIntrinsicMetric, height: gridHeight(forWidth: bounds.width)) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout = layout(bounds.width), let presentation else { return }
        let width = bounds.width
        let track = trackHeight(layout)
        let footerHeight = footer(layout) ? CGFloat(44) : 0
        let edge = presentation.buttons == .regularWidth && regular() && layout.pageCount > 1 && presentation.buttonPlacement == .edges
        let previousGeometry = geometry
        geometry = layout
        if let anchorID, let index = items.firstIndex(where: { $0.id == anchorID }), previousGeometry?.perPage != layout.perPage {
            page = index / layout.perPage
        } else if previousWidth != width || previousGeometry?.pageCount != layout.pageCount {
            page = min(page, max(0, layout.pageCount - 1))
        }
        if previousGeometry?.perPage != layout.perPage { onGeometryChange?() }
        previousWidth = width
        let oldHeight = measuredHeight
        measuredHeight = track
        if oldHeight != track && oldHeight > 0 { onHeightChange?(); ukRemeasureContainers() }
        let viewport = CGFloat(layout.viewport), inset = CGFloat(layout.edgeInset)
        scrollTrack.frame = .init(x: inset, y: 0, width: viewport, height: track)
        scrollTrack.contentSize = .init(width: CGFloat(layout.contentWidth), height: track)
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let current = page
        let first = max(0, (current - 1) * layout.perPage), end = min(items.count, (current + 2) * layout.perPage)
        let visible = Set(items.indices.filter { $0 >= first && $0 < end }.map { items[$0].id })
        for (id, view) in mounted where !visible.contains(id) { view.removeFromSuperview(); mounted[id] = nil }
        for (index, item) in items.enumerated() where visible.contains(item.id) {
            let position = index / layout.perPage
            let within = index % layout.perPage
            let row = within / layout.columns, column = within % layout.columns
            let x = CGFloat(position) * CGFloat(layout.stride) + CGFloat(column) * (CGFloat(layout.itemWidth) + gap)
            let y = CGFloat(row) * (track / CGFloat(layout.activeRows))
            item.view.frame = .init(x: rtl ? max(viewport, scrollTrack.contentSize.width) - x - CGFloat(layout.itemWidth) : x, y: y,
                                    width: CGFloat(layout.itemWidth), height: track / CGFloat(layout.activeRows))
            if item.view.superview !== scrollTrack { scrollTrack.addSubview(item.view) }
            mounted[item.id] = item.view
        }
        for (button, leading) in [(previous, true), (nextButton, false)] {
            button.isHidden = !((edge || presentation.buttonPlacement == .footer) && presentation.buttons == .regularWidth && regular() && layout.pageCount > 1)
            button.alpha = 1
            button.isEnabled = leading ? page > 0 : page < layout.pageCount - 1
            button.imageView?.alpha = button.isEnabled ? 1 : 0.55
            let x = edge ? (leading ? 0 : width - 44) : (leading ? width / 2 - 80 : width / 2 + 36)
            button.frame = .init(x: x, y: edge ? (track - 44) / 2 : track, width: 44, height: 44)
        }
        indicator.isHidden = presentation.indicator == .none || layout.pageCount <= 1
        if indicator.pageCount != layout.pageCount { indicator.pageCount = layout.pageCount }
        indicator.page = page
        indicator.frame = .init(x: 0, y: track, width: width, height: footerHeight)
        if presentation.indicator == .pillDots {
            indicator.alwaysDots = CGFloat(layout.pageCount * 30) <= width - 120
        } else { indicator.alwaysDots = false }
        if layout.pageCount == 0 { accessibilityElements = [] }
        else {
            var elements: [Any] = items.indices.filter { $0 / layout.perPage == page }.compactMap { item in
                let view = items[item].view
                return view.isHidden ? nil : view
            }
            if !previous.isHidden { elements.append(previous); elements.append(nextButton) }
            if !indicator.isHidden { elements.append(indicator) }
            accessibilityElements = elements
        }
        if layout.maxOffset == 0 { contentOffset = .zero }
        else if page >= 0 && !blocksPublication { setContentOffset(.init(x: offset(page, layout: layout), y: 0), animated: false) }
        if viewport > 0 { indicator.ink = .label }
    }

    private func offset(_ page: Int, layout: ServerUICarouselLayout) -> CGFloat {
        guard layout.pageStops.indices.contains(page) else { return 0 }
        let logical = CGFloat(layout.pageStops[page])
        return effectiveUserInterfaceLayoutDirection == .rightToLeft ? CGFloat(layout.maxOffset) - logical : logical
    }
    func show(page: Int, animated: Bool = true) {
        guard let layout = geometry ?? layout(bounds.width), layout.pageCount > 0 else { return }
        let target = max(0, min(layout.pageCount - 1, page))
        rememberAnchor(page: target, perPage: layout.perPage)
        self.page = target
        setContentOffset(.init(x: offset(target, layout: layout), y: 0), animated: animated && !UKMotion.reduceMotion)
        onPageChange?(target); setNeedsLayout(); layoutIfNeeded()
        if !animated || UKMotion.reduceMotion { announce() }
    }
    func move(_ delta: Int) { show(page: page + delta) }
    private func rememberAnchor(page: Int, perPage: Int) {
        let start = page * perPage, end = start + perPage
        if let anchorID, items.indices.contains(where: { $0 >= start && $0 < end && items[$0].id == anchorID }) { return }
        if items.indices.contains(start) { anchorID = items[start].id }
    }
    func scroll(to index: Int) { show(page: index) }
    private func announce() {
        guard let count = geometry?.pageCount, count > 1, announced != page else { return }
        announced = page
        UIAccessibility.post(notification: .pageScrolled, argument: "Page \(page + 1) of \(count)")
    }
    private func logicalOffset(_ physical: CGFloat) -> CGFloat {
        effectiveUserInterfaceLayoutDirection == .rightToLeft ? CGFloat(geometry?.maxOffset ?? 0) - physical : physical
    }
    private func physicalOffset(_ logical: CGFloat) -> CGFloat {
        effectiveUserInterfaceLayoutDirection == .rightToLeft ? CGFloat(geometry?.maxOffset ?? 0) - logical : logical
    }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { dragPage = page; dragOffset = logicalOffset(scrollView.contentOffset.x) }
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard let layout = geometry else { return }
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let current = layout.nearestStop(offset: Double(logicalOffset(targetContentOffset.pointee.x)))
        let start = layout.nearestStop(offset: Double(dragOffset))
        let chosen: Int
        if abs(velocity.x) > 0.3 { chosen = max(0, min(layout.snapStops.count - 1, start + ((rtl ? -velocity.x : velocity.x) > 0 ? 1 : -1))) }
        else { chosen = current }
        if layout.snapStops.indices.contains(chosen) { targetContentOffset.pointee.x = physicalOffset(CGFloat(layout.snapStops[chosen])) }
        if presentation?.snap == .item, abs(velocity.x) > 0.3 {
            let pageTarget = max(0, min(layout.pageCount - 1, dragPage + ((rtl ? -velocity.x : velocity.x) > 0 ? 1 : -1)))
            if pageTarget != layout.currentPage(offset: Double(logicalOffset(targetContentOffset.pointee.x))) {
                let stops = layout.pageStops
                if stops.indices.contains(pageTarget) {
                    let index = layout.nearestStop(offset: stops[pageTarget])
                    targetContentOffset.pointee.x = physicalOffset(CGFloat(layout.snapStops[index]))
                }
            }
        }
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard let layout = geometry else { return }
        let next = layout.currentPage(offset: Double(logicalOffset(scrollView.contentOffset.x)))
        if page != next { rememberAnchor(page: next, perPage: layout.perPage); page = next; indicator.page = next; onPageChange?(next); setNeedsLayout() }
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { settle() } }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }
    private func settle() { setNeedsLayout(); layoutIfNeeded(); announce() }
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        let delta = direction == .left || direction == .up ? -1 : 1
        guard direction == .left || direction == .right || direction == .up || direction == .down else { return false }
        let target = page + delta
        guard target >= 0, target < pageCount else { return false }
        show(page: target); return true
    }
    override var keyCommands: [UIKeyCommand]? {
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        return [
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(keyMove(_:))),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(keyMove(_:))),
            UIKeyCommand(input: UIKeyCommand.inputHome, modifierFlags: [], action: #selector(keyMove(_:))),
            UIKeyCommand(input: UIKeyCommand.inputEnd, modifierFlags: [], action: #selector(keyMove(_:)))
        ].map { command in command.discoverabilityTitle = rtl ? "Carousel" : "Carousel"; return command }
    }
    @objc private func keyMove(_ command: UIKeyCommand) {
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        switch command.input {
        case UIKeyCommand.inputLeftArrow: move(rtl ? 1 : -1)
        case UIKeyCommand.inputRightArrow: move(rtl ? -1 : 1)
        case UIKeyCommand.inputHome: show(page: 0)
        case UIKeyCommand.inputEnd: show(page: pageCount - 1)
        default: break
        }
    }
    override var canBecomeFirstResponder: Bool { true }
}
#endif
