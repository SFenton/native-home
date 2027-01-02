#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Segmented choice

/// A short single choice, 2 to 4 options (`SegmentedChoice`; direction G, Controls): a segmented control, or a menu that names
/// the choice at accessibility text sizes, where segments cannot grow (HIG: Segmented controls). Choosing sends at once, and
/// the control holds no state: it shows ``selection``, so a rejected command leaves the old value on screen. Nothing is
/// selected while the device reports a value outside the options (a level between presets).
///
/// ```swift
/// let mode = UKSegmentedChoice(label: "Level", options: levels, title: \.name, selection: current, identifier: "level") { send($0) }
/// bag.observe { mode.selection = box.state.level }       // bind to the entity box
/// ```
/// XCUITest finds it by `identifier` and each option as a button named by its title.
public final class UKSegmentedChoice<Option: Hashable>: UIView {
    public var options: [Option] { didSet { rebuild() } }
    public var selection: Option? { didSet { if selection != oldValue { showSelection() } } }
    /// Off while the choice does not apply (the expiry horizon waits for its toggle): dimmed and not enabled for assistive technologies.
    public var isEnabled = true {
        didSet {
            segmentElements = nil
            segmented.isEnabled = isEnabled
            menu.isEnabled = isEnabled
            for control in [segmented, menu] {
                if isEnabled { control.accessibilityTraits.remove(.notEnabled) } else { control.accessibilityTraits.insert(.notEnabled) }
            }
        }
    }
    public let label: String
    public let identifier: String
    private let title: (Option) -> String
    /// The symbol a segment draws for an option instead of its words, and what VoiceOver adds after the label (`sh.choice-icons@1`).
    private let symbol: (Option) -> String?
    private let hint: (Option) -> String?
    private let select: (Option) -> Void
    private let segmented = UISegmentedControl()
    private let menu = UIButton(type: .system)
    private lazy var menuHeight = menu.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget)
    private var fittedMenuWidth: CGFloat?

    public init(label: String, options: [Option], title: @escaping (Option) -> String, selection: Option?, identifier: String,
                symbol: @escaping (Option) -> String? = { _ in nil }, hint: @escaping (Option) -> String? = { _ in nil },
                select: @escaping (Option) -> Void) {
        self.label = label
        self.options = options
        self.title = title
        self.symbol = symbol
        self.hint = hint
        self.selection = selection
        self.identifier = identifier
        self.select = select
        super.init(frame: .zero)
        segmented.addAction(UIAction { [weak self] _ in self?.segmentChosen() }, for: .valueChanged)
        segmented.accessibilityIdentifier = identifier
        menu.accessibilityIdentifier = identifier
        menu.showsMenuAsPrimaryAction = true
        menu.contentHorizontalAlignment = .leading
        [segmented, menu].forEach { addSubview($0); $0.ukPin(to: self) }
        segmented.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        menuHeight.isActive = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in self.rebuild() }
        registerForTraitChanges([UITraitLegibilityWeight.self]) { (self: Self, _) in
            if self.isAccessibilityLayout { self.invalidateMenuFit() }
        }
        rebuild()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private var isAccessibilityLayout: Bool { traitCollection.preferredContentSizeCategory.isAccessibilityCategory }

    private func rebuild() {
        segmentElements = nil
        segmented.isHidden = isAccessibilityLayout
        menu.isHidden = !isAccessibilityLayout
        segmented.removeAllSegments()
        for (index, option) in options.enumerated() {
            if let image = segmentImage(option) { segmented.insertSegment(with: image, at: index, animated: false) }
            else { segmented.insertSegment(withTitle: title(option), at: index, animated: false) }
        }
        showSelection()
    }

    /// The menu of options, each with its symbol and hint when it has them.
    private func menuOf(_ options: [Option]) -> UIMenu {
        UIMenu(children: options.map { option in
            UIAction(title: title(option), subtitle: hint(option), image: symbol(option).flatMap { UIImage(systemName: ServerUISymbolFallback.resolve($0)) },
                     state: option == selection ? .on : .off) { [weak self] _ in self?.choose(option) }
        })
    }

    /// The image of a segment: the symbol, named for VoiceOver by the option's words.
    private func segmentImage(_ option: Option) -> UIImage? {
        guard let name = symbol(option) else { return nil }
        let image = UIImage(systemName: ServerUISymbolFallback.resolve(name))
        image?.accessibilityLabel = title(option)
        return image
    }

    /// A segment of an icon choice as VoiceOver finds it: named by the option's words, with its hint after, selected when it is.
    private final class SegmentElement: UIAccessibilityElement {
        var onActivate: (() -> Void)?
        override func accessibilityActivate() -> Bool { onActivate?(); return true }
    }

    /// The elements of the segments, kept so VoiceOver's focus stays on one while the choice redraws; built again when the options, the
    /// selection or the enabled state change.
    private var segmentElements: [SegmentElement]?

    /// Places each element in this view's own space, mirrored in a right-to-left language where the segments run the other way.
    private func placeSegmentElements() {
        guard let elements = segmentElements, !elements.isEmpty else { return }
        let width = bounds.width / CGFloat(elements.count)
        let mirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for (index, element) in elements.enumerated() {
            let slot = mirrored ? elements.count - 1 - index : index
            element.accessibilityFrameInContainerSpace = CGRect(x: width * CGFloat(slot), y: 0, width: width, height: bounds.height)
        }
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        if prepareMenu(forWidth: bounds.width) { ukRemeasureContainers() }
        placeSegmentElements()
    }

    /// Uses the system button's width-constrained fit: its intrinsic height can stay at the minimum even when its title wraps.
    @discardableResult
    func prepareMenu(forWidth width: CGFloat) -> Bool {
        guard isAccessibilityLayout, width > 1, fittedMenuWidth != width else { return false }
        fittedMenuWidth = width
        let height = max(HassTokens.minTarget, ceil(menu.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
        guard menuHeight.constant != height else { return false }
        menuHeight.constant = height
        return true
    }

    private func invalidateMenuFit() {
        let wasFitted = fittedMenuWidth != nil
        fittedMenuWidth = nil
        if !isAccessibilityLayout { menuHeight.constant = HassTokens.minTarget }
        if isAccessibilityLayout || wasFitted { ukRemeasureContainers(includingSelf: true) }
    }

    /// With symbols or hints a segment is its own element, so each can carry its hint; without them the control describes itself.
    override public var accessibilityElements: [Any]? {
        get {
            guard !isAccessibilityLayout, options.contains(where: { symbol($0) != nil || hint($0) != nil }), !options.isEmpty else { return nil }
            if let segmentElements { return segmentElements }
            let built = options.map { option -> SegmentElement in
                let element = SegmentElement(accessibilityContainer: self)
                element.accessibilityLabel = title(option)
                element.accessibilityHint = hint(option)
                element.accessibilityIdentifier = identifier + "." + String(describing: option)
                var traits: UIAccessibilityTraits = .button
                if option == selection { traits.insert(.selected) }
                if !isEnabled { traits.insert(.notEnabled) }
                element.accessibilityTraits = traits
                element.onActivate = { [weak self] in if self?.isEnabled == true { self?.choose(option) } }
                return element
            }
            segmentElements = built
            placeSegmentElements()
            return built
        }
        set {}
    }

    private func showSelection() {
        segmentElements = nil
        let index = selection.flatMap { options.firstIndex(of: $0) }
        segmented.selectedSegmentIndex = index ?? UISegmentedControl.noSegment
        var configuration = UIButton.Configuration.plain()
        configuration.title = selection.map(title) ?? label
        configuration.image = UIImage(systemName: "chevron.up.chevron.down")
        configuration.imagePlacement = .trailing
        configuration.imagePadding = HassTokens.Spacing.s
        configuration.contentInsets = .zero
        configuration.titleLineBreakMode = .byWordWrapping
        menu.configuration = configuration
        menu.accessibilityLabel = label
        menu.accessibilityValue = selection.map(title)
        menu.menu = menuOf(options)
        invalidateMenuFit()
    }

    private func segmentChosen() {
        let index = segmented.selectedSegmentIndex
        if options.indices.contains(index) { choose(options[index]) }
        // The device's reported value is the selection: show it again until the controller echoes the new one.
        showSelection()
    }

    private func choose(_ option: Option) {
        if option != selection { select(option) }
    }
}

// MARK: - Badged segments

/// One segment of ``UKBadgedTabSegments``: an icon (with its count badge) and/or a title, at least 44 pt tall, named for
/// VoiceOver with its count ("Overdue Chores, 3 items") and marked selected (`BadgedTabSegment`).
final class UKBadgedTabSegment: UIControl {
    let title: String
    let symbol: String?
    let badge: Int
    let showsTitle: Bool
    private let image = UIImageView()
    private let label = UILabel()
    private let badgeView = UKSegmentBadge()
    private(set) var isChosen = false

    init(title: String, symbol: String?, badge: Int, badgeFace: String? = nil, spoken: String? = nil, showsTitle: Bool, position: String, identifier: String) {
        self.title = title
        self.symbol = symbol
        self.badge = badge
        self.showsTitle = showsTitle
        super.init(frame: .zero)
        let column = UIStackView()
        column.axis = .vertical
        column.alignment = .center
        column.spacing = 2
        column.isUserInteractionEnabled = false
        if let symbol {
            image.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: UKFont.preferred(showsTitle ? .body : .title3)))
            image.contentMode = .center
            image.addSubview(badgeView)
            badgeView.translatesAutoresizingMaskIntoConstraints = false
            // `.overlay(alignment: .topTrailing)` offset by (10, -8).
            NSLayoutConstraint.activate([
                badgeView.trailingAnchor.constraint(equalTo: image.trailingAnchor, constant: 10),
                badgeView.topAnchor.constraint(equalTo: image.topAnchor, constant: -8),
            ])
            badgeView.update(badgeFace ?? ModalTabBarStyle.badgeText(badge))
            column.addArrangedSubview(image)
        }
        if showsTitle {
            label.text = title
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
            label.numberOfLines = 1
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
            column.addArrangedSubview(label)
        }
        addSubview(column)
        column.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            column.centerYAnchor.constraint(equalTo: centerYAnchor),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor), column.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            column.centerXAnchor.constraint(equalTo: centerXAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: showsTitle && symbol != nil ? ModalTabBarStyle.titledSegmentHeight : ModalTabBarStyle.iconSegmentHeight),
        ])
        isAccessibilityElement = true
        accessibilityLabel = spoken ?? (badgeFace.map { "\(title), \($0)" } ?? ModalTabBarStyle.accessibilityTitle(title, badge: badge))
        accessibilityValue = position
        accessibilityIdentifier = identifier
        setChosen(false, animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setChosen(_ chosen: Bool, animated: Bool) {
        isChosen = chosen
        let color = UIColor(chosen ? HassTokens.RGB.Ink.primary : HassTokens.RGB.Ink.secondary)
        label.font = UKFont.preferred(.caption1, weight: chosen ? .semibold : .regular)
        image.tintColor = color
        label.textColor = color
        accessibilityTraits = chosen ? [.button, .selected] : .button
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: showsTitle && symbol != nil ? ModalTabBarStyle.titledSegmentHeight : ModalTabBarStyle.iconSegmentHeight)
    }
}

/// The count on a segment's icon, "9+" past nine; nothing for none. Hidden from VoiceOver because the segment's own name speaks
/// the count.
final class UKSegmentBadge: UIView {
    private let label = UILabel()

    init() {
        super.init(frame: .zero)
        backgroundColor = UIColor(HassTokens.RGB.Ink.badge)
        isAccessibilityElement = false
        // The badge rides on a small icon, so it stops at the first accessibility size.
        label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: UIFont.systemFont(ofSize: 12, weight: .bold), maximumPointSize: 12 * 1.35)
        label.textColor = .white
        addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            label.topAnchor.constraint(equalTo: topAnchor), label.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 16), heightAnchor.constraint(greaterThanOrEqualToConstant: 16),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(_ text: String?) {
        label.text = text
        isHidden = text == nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

/// The segments of a ``UKModalTabBar`` with count badges: a segmented control's look (the selected segment lifted onto the
/// sheet's cell colour) built from buttons, so each segment can carry a badge and its own spoken name. The selected capsule
/// glides to the new segment with ``UKMotion/Token/segment`` (a jump under Reduce Motion). The glass capsule around them belongs
/// to the bar (`BadgedTabSegments`).
final class UKBadgedTabSegments<Item: Hashable & Identifiable>: UIView {
    private let segments: [ModalTabSegment<Item>]
    private let lift = UIView()
    private let row = UIStackView()
    private var views: [UKBadgedTabSegment] = []
    var onSelect: (Item) -> Void = { _ in }
    var selection: Item {
        didSet { if selection != oldValue { updateSelection(animated: true) } }
    }

    init(segments: [ModalTabSegment<Item>], showsTitles: Bool, selection: Item, identifier: String, label: String) {
        self.segments = segments
        self.selection = selection
        super.init(frame: .zero)
        lift.backgroundColor = UIColor(HassTokens.RGB.Surface.sheetCell)
        lift.isUserInteractionEnabled = false
        lift.accessibilityIdentifier = "\(identifier).lift"
        addSubview(lift)
        row.axis = .horizontal
        row.distribution = .fillEqually
        addSubview(row)
        row.ukPin(to: self)
        for (index, segment) in segments.enumerated() {
            let view = UKBadgedTabSegment(
                title: segment.title, symbol: segment.symbol, badge: segment.badge, badgeFace: segment.badgeFace, spoken: segment.spoken, showsTitle: showsTitles || segment.symbol == nil,
                position: ModalTabBarStyle.positionValue(index: index, count: segments.count), identifier: "\(identifier).\(segment.id)")
            view.addAction(UIAction { [weak self] _ in self?.choose(segment.item) }, for: .touchUpInside)
            views.append(view)
            row.addArrangedSubview(view)
        }
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        accessibilityLabel = label
        accessibilityIdentifier = identifier
        updateSelection(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func choose(_ item: Item) {
        // The selected segment glides to the new one; under Reduce Motion it jumps (HIG Motion).
        selection = item
        onSelect(item)
    }

    private func updateSelection(animated: Bool) {
        for (index, segment) in segments.enumerated() { views[index].setChosen(segment.item == selection, animated: animated) }
        if animated, window != nil {
            UKMotion.animate(.segment) { [self] in placeLift() }
        } else {
            placeLift()
        }
    }

    private func placeLift() {
        layoutIfNeeded()
        guard segments.contains(where: { $0.item == selection }) else { lift.isHidden = true; return }
        lift.isHidden = false
        syncLiftFrame()
    }

    /// Puts the lift on the selected segment. The row lays its segments out in its own pass, after this view's, so it is laid
    /// out first: a stale segment frame left the lift wider or shifted past the bar after a width change.
    private func syncLiftFrame() {
        guard let index = segments.firstIndex(where: { $0.item == selection }) else { return }
        row.layoutIfNeeded()
        lift.frame = views[index].frame
        lift.layer.cornerRadius = lift.bounds.height / 2
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncLiftFrame()
    }
}

// MARK: - Modal tab bar

/// Reserves space for the capsule without taking touches in the clear padding around it.
private final class UKModalTabBarInset: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// The one section switcher for a tabbed modal (`ModalTabBar`; pattern `.agents/patterns/modal-sheet.md`): a system segmented
/// control on a glass capsule, pinned along the bottom of the modal like the web's `ModalIconTabNav`. On iPhone (compact width)
/// the segments are icons, on iPad and the unfolded Duo text titles; a bar with badges draws its own segments; at accessibility
/// text sizes it becomes a menu of text titles. Icon segments still carry their titles for VoiceOver.
///
/// ```swift
/// let bar = UKModalTabBar(tabs: Tab.allCases, label: "Thermostat sections", title: { $0.title }, symbol: { ModalTabSymbols.symbol(for: $0) },
///                         badge: nil, selection: tab, identifier: "climate.tabs") { tab = $0 }
/// let page = UKPinnedBarViewController(content: sheetContent, bar: bar.inset())     // along the bottom, over the content
/// ```
public final class UKModalTabBar<Item: Hashable & Identifiable>: UIView {
    private(set) var segments: [ModalTabSegment<Item>]
    public let label: String
    public let identifier: String
    private let hasSymbols: Bool
    private var hasBadges: Bool
    private let labels: ServerUITabBar.Labels
    private let onSelect: (Item) -> Void
    private var badged: UKBadgedTabSegments<Item>?
    private var segmented: UISegmentedControl?
    private var menuButton: UIButton?
    public var selection: Item {
        didSet {
            guard selection != oldValue else { return }
            badged?.selection = selection
            syncNative()
        }
    }

    /// - Parameter labels: What each segment shows when the document asks (`sh.tab-bar@1`); by default the size decides.
    public init(tabs: [Item], label: String, title: (Item) -> String, symbol: ((Item) -> String)? = nil, badge: ((Item) -> Int)? = nil,
                labels: ServerUITabBar.Labels = .bySize, selection: Item, identifier: String, onSelect: @escaping (Item) -> Void) {
        self.labels = labels
        segments = tabs.map { ModalTabSegment(item: $0, title: title($0), symbol: symbol?($0), badge: badge?($0) ?? 0) }
        self.label = label
        hasSymbols = symbol != nil
        hasBadges = badge != nil
        self.selection = selection
        self.identifier = identifier
        self.onSelect = onSelect
        super.init(frame: .zero)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (self: Self, _) in self.rebuild() }
        rebuild()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The bar with the padding that pins it to a modal's edge (`modalTabBar`): 16 pt each side, 8 above and below.
    public func inset() -> UIView {
        let wrapper = UKModalTabBarInset()
        wrapper.addSubview(self)
        ukPin(to: wrapper, insets: UIEdgeInsets(top: HassTokens.Spacing.s, left: HassTokens.Spacing.l, bottom: HassTokens.Spacing.s, right: HassTokens.Spacing.l))
        return wrapper
    }

    /// Refreshes counts without replacing the selected content panel.
    public convenience init(tabs: [Item], label: String, title: (Item) -> String, symbol: ((Item) -> String)? = nil, badge: ((Item) -> (text: String?, spoken: String?))?, labels: ServerUITabBar.Labels = .bySize, selection: Item, identifier: String, onSelect: @escaping (Item) -> Void) {
        self.init(tabs: tabs, label: label, title: title, symbol: symbol, badge: nil as ((Item) -> Int)?, labels: labels, selection: selection, identifier: identifier, onSelect: onSelect)
        if let badge { updateBadgeFaces(badge) }
    }
    public func updateBadgeFaces(_ badge: (Item) -> (text: String?, spoken: String?)) {
        segments = segments.map { var next = $0; next.badgeFace = badge($0.item).text; next.spoken = badge($0.item).spoken; return next }; hasBadges = segments.contains { $0.badgeFace != nil }; rebuild()
    }

    public func updateBadges(_ badge: (Item) -> Int) {
        guard segments.contains(where: { $0.badge != badge($0.item) }) else { return }
        segments = segments.map { .init(item: $0.item, title: $0.title, symbol: $0.symbol, badge: badge($0.item)) }
        rebuild()
    }

    private func rebuild() {
        subviews.forEach { $0.removeFromSuperview() }
        badged = nil
        segmented = nil
        menuButton = nil
        let form = ModalTabBarStyle.form(hasSymbols: hasSymbols, hasBadges: hasBadges, compactWidth: traitCollection.horizontalSizeClass == .compact,
                                         accessibilitySize: traitCollection.preferredContentSizeCategory.isAccessibilityCategory, labels: labels)
        let glass = UKNavigationGlassView(shape: .capsule)
        addSubview(glass)
        glass.ukPin(to: self)
        let inner = glass.contentView
        switch form {
        case .menu:
            // Titles, not icons: at accessibility sizes the section names are what a reader needs.
            let button = UIButton(type: .system)
            menuButton = button
            button.showsMenuAsPrimaryAction = true
            button.contentHorizontalAlignment = .leading
            var configuration = UIButton.Configuration.plain()
            configuration.title = segments.first { $0.item == selection }?.title
            configuration.image = UIImage(systemName: "chevron.up.chevron.down")
            configuration.imagePlacement = .trailing
            configuration.imagePadding = HassTokens.Spacing.s
            configuration.contentInsets = .zero
            button.configuration = configuration
            // One line, truncating, as a menu picker's label: a wrapped title made the bar taller than the page it covers.
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.accessibilityLabel = label
            button.accessibilityIdentifier = identifier
            inner.addSubview(button)
            button.ukPin(to: inner, insets: UIEdgeInsets(top: 0, left: HassTokens.Spacing.m, bottom: 0, right: HassTokens.Spacing.m))
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
            syncNative()
        case .badged, .badgedWithTitles:
            // A system segmented control draws a title or an image, never a badge: draw our own segments on the same capsule.
            // Titles alone: the segments drop their icons, and keep their counts in the spoken name.
            let drawn = labels == .titles ? segments.map { var next = $0; next = .init(item: $0.item, title: $0.title, symbol: nil, badge: $0.badge); next.badgeFace = $0.badgeFace; next.spoken = $0.spoken; return next } : segments
            let segmentsView = UKBadgedTabSegments(segments: drawn, showsTitles: form == .badgedWithTitles, selection: selection, identifier: identifier, label: label)
            segmentsView.onSelect = { [weak self] item in self?.choose(item) }
            badged = segmentsView
            inner.addSubview(segmentsView)
            segmentsView.ukPin(to: inner, insets: UIEdgeInsets(top: ModalTabBarStyle.glassInset, left: ModalTabBarStyle.glassInset, bottom: ModalTabBarStyle.glassInset, right: ModalTabBarStyle.glassInset))
        case .icons, .text:
            let control = UISegmentedControl()
            for (index, segment) in segments.enumerated() {
                if form == .icons, let symbol = segment.symbol, let image = UIImage(systemName: symbol) {
                    // A label, not a bare image: the segmented control reads its title to VoiceOver.
                    image.accessibilityLabel = segment.title
                    control.insertSegment(with: image, at: index, animated: false)
                } else {
                    control.insertSegment(withTitle: segment.title, at: index, animated: false)
                }
            }
            control.addAction(UIAction { [weak self, weak control] _ in
                guard let self, let control, self.segments.indices.contains(control.selectedSegmentIndex) else { return }
                self.choose(self.segments[control.selectedSegmentIndex].item)
            }, for: .valueChanged)
            control.accessibilityLabel = label
            control.accessibilityIdentifier = identifier
            segmented = control
            inner.addSubview(control)
            control.ukPin(to: inner, insets: UIEdgeInsets(top: ModalTabBarStyle.glassInset, left: ModalTabBarStyle.glassInset, bottom: ModalTabBarStyle.glassInset, right: ModalTabBarStyle.glassInset))
            // The floor the system's large segmented control already meets, stated so it holds on every OS.
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
            syncNative()
        }
    }

    private func syncNative() {
        segmented?.selectedSegmentIndex = segments.firstIndex { $0.item == selection } ?? UISegmentedControl.noSegment
        if let button = menuButton {
            let title = segments.first { $0.item == selection }?.title
            button.configuration?.title = title
            button.accessibilityValue = title
            button.menu = UIMenu(children: segments.map { segment in
                UIAction(title: segment.spoken ?? (segment.badgeFace.map { "\(segment.title), \($0)" } ?? ModalTabBarStyle.accessibilityTitle(segment.title, badge: segment.badge)),
                         state: segment.item == selection ? .on : .off) { [weak self] _ in self?.choose(segment.item) }
            })
        }
    }

    private func choose(_ item: Item) {
        selection = item
        onSelect(item)
    }
}
#endif
