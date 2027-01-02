#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Auto Layout bridge

/// Bridges system fitting into the existing page/grid measurement contract.
@MainActor
class UKServerUIFittingView: UIView, UKGridMeasuring, UKFitCaching {
    override init(frame: CGRect) {
        super.init(frame: frame)
        // A text size change re-wraps the rows below; the hand-laid column above must measure again.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (view: UKServerUIFittingView, _) in
            view.ukRemeasureContainers(includingSelf: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func wrapping(_ content: UIView) -> UKServerUIFittingView {
        let host = UKServerUIFittingView(frame: .zero)
        host.addSubview(content)
        content.ukPin(to: host)
        return host
    }

    /// The measuring done so far; `fits` counts real measurements, not cache hits.
    private(set) var fitCache = UKFitCache()

    override func invalidateIntrinsicContentSize() {
        fitCache.invalidate()
        super.invalidateIntrinsicContentSize()
    }

    func invalidateFit() { fitCache.invalidate() }

    var gridMinimumWidth: CGFloat { 0 }

    /// The height at `width`, kept per width and content size category until a child reports a content change
    /// (`ukRemeasureContainers`) or the page does (`ukInvalidateFits`), so a scrolling page measures once, not on every frame.
    ///
    /// A real measurement lays the view out once at `width`, then fits once. Rows set their label wrap widths from their own width in
    /// `layoutSubviews` (`UKRow.swift`, `UKWrapWidth`), so wrapped text is only known after a layout at the width it will get.
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        let category = traitCollection.preferredContentSizeCategory
        let weight = traitCollection.legibilityWeight
        if let kept = fitCache.height(forWidth: width, category: category, weight: weight) { return kept }
        let token = fitCache.token
        ukPrepareMeasuredViews(in: self, width: width)
        // A view lays out at its own bounds. When those differ from `width` (unplaced, or placed at an earlier width), the measurement
        // borrows `width` and gives the old width back, so the height kept under `width` is the height at `width`.
        let originalWidth = bounds.width
        let borrowed = width > 1 && abs(originalWidth - width) > 0.5
        if borrowed { bounds.size.width = width }
        if width > 1 {
            setNeedsLayout()
            layoutIfNeeded()
        }
        let height = ceil(systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                                                  withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
        if borrowed {
            bounds.size.width = originalWidth
            setNeedsLayout()
        }
        fitCache.store(height, width: width, category: category, weight: weight, since: token)
        return height
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: gridHeight(forWidth: size.width))
    }
}

// MARK: - Sections and keyed rows

@MainActor
final class UKServerUIRow: UKServerUIFittingView {
    private let row = UKRowView(.init(""))
    private var button: UKRowButton?
    /// The last answer of each text slot of this row instance (primary, secondary, value), for `sh.text-keep@1`.
    private var memories = [ServerUITextMemory](repeating: ServerUITextMemory(), count: 3)

    init() { super.init(frame: .zero) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(_ value: ServerUICompositionDocument.Row, bindings: UKServerUIBindings, surface: TileSurface,
               enabled: Bool, action: @escaping () -> Void) {
        func text(_ binding: ServerUICompositionDocument.StringValue, slot: Int) -> String {
            switch bindings.string(binding, memory: &memories[slot]) {
            case .ready(let value): value
            case .loading: value.loadingText
            case .unavailable: value.unavailableText
            }
        }
        var content = UKRowContent(text(value.primary, slot: 0), subtitle: text(value.secondary, slot: 1).nilIfEmpty,
                                   value: text(value.value, slot: 2).nilIfEmpty, symbol: value.icon?.drawn,
                                   showsChevron: value.accessory == .disclosure)
        content.identifier = value.node.id
        row.update(content)
        row.surface = surface
        if value.action != nil {
            if button == nil {
                row.removeFromSuperview()
                let button = UKRowButton(row)
                self.button = button
                addSubview(button)
                button.ukPin(to: self)
            }
            button?.onTap = action
            button?.isEnabled = enabled
            button?.accessibilityIdentifier = value.node.id
        } else {
            if let button { button.removeFromSuperview(); self.button = nil; row.removeFromSuperview() }
            if row.superview !== self { addSubview(row); row.ukPin(to: self) }
        }
        ukRemeasureContainers(includingSelf: true)
    }
}

@MainActor
final class UKServerUIPrimaryButton: UKServerUIFittingView {
    let button = UKPrimaryButton("") {}

    init() {
        super.init(frame: .zero)
        addSubview(button)
        button.ukPin(to: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Sets the title and glyph, and clears the kept height when either changed (a longer title can wrap).
    func show(title: String, symbol: String?) {
        let changed = button.title != title || button.systemImage != symbol
        button.title = title
        button.systemImage = symbol
        if changed { ukRemeasureContainers(includingSelf: true) }
    }
}

/// Optional feedback a native child can contribute to its unowned section footer.
@MainActor
struct UKServerUISectionFooterContribution: Equatable {
    let text: String
    let accessibilityIdentifier: String?
    let showsSection: Bool

    init(text: String, accessibilityIdentifier: String?, showsSection: Bool = true) {
        self.text = text
        self.accessibilityIdentifier = accessibilityIdentifier
        self.showsSection = showsSection
    }
}

/// A section-owned footer source. The section binds this only for a single child, never an ambiguous group.
@MainActor
protocol UKServerUISectionFooterContributing: AnyObject {
    var sectionFooterContribution: UKServerUISectionFooterContribution? { get }
    var sectionFooterContributionDidChange: (@MainActor () -> Void)? { get set }
}

@MainActor
final class UKServerUISection: UIView, UKGridMeasuring {
    private let column = UKColumnView()
    private let header = UKPageSectionHeaderView("")
    private let footer = UILabel.uk(.footnote, ink: UKDesignInk.secondary)
    private var body: UIView?
    private var children: [UIView] = []
    private var style: ServerUICompositionDocument.Section.Style?
    private var density: ServerUICompositionDocument.Section.Density?
    private var hasGlyphs: Bool?
    private var authoredFooter = ""
    private var allowsFooterContribution = false
    /// What the section's `visibleWhen` last said. The section also hides itself (its provider or its single child may ask for that),
    /// so it combines the answers in ``updateVisibility()`` instead of having `isHidden` set from outside.
    var isShownByRule = true { didSet { updateVisibility() } }
    private var presentationVisible = true
    private var showsHeader = false
    private var surface: TileSurface = .page
    private weak var footerContributor: (any UKServerUISectionFooterContributing)?

    init() {
        super.init(frame: .zero)
        addSubview(column)
        shouldGroupAccessibilityChildren = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func needsReparent(_ value: ServerUICompositionDocument.Section, children: [UIView]) -> Bool {
        self.children != children || style != value.style || density != value.density || hasGlyphs != value.hasGlyphs
    }

    func clear() {
        footerContributor?.sectionFooterContributionDidChange = nil
        footerContributor = nil
        (body as? UKColumnView)?.setViews([])
        body?.subviews.compactMap { $0 as? UKModuleListView }.forEach { $0.setRows([]) }
        children = []
    }

    func apply(_ value: ServerUICompositionDocument.Section, children: [UIView], surface: TileSurface,
               state: UKServerUISectionState = .init()) {
        if needsReparent(value, children: children) {
            clear()
            body?.removeFromSuperview()
            if value.style == .moduleList {
                body = UKServerUIFittingView.wrapping(UKModuleListView(value.density == .dense ? .dense : .thin,
                                                                     hasGlyphs: value.hasGlyphs, surface: surface,
                                                                     rows: children.map(ukStackRow)))
            } else {
                let column = UKColumnView()
                column.spacing = value.spacing.points
                column.setViews(children)
                body = column
            }
            // The list draws the group: a settings link or dropdown in it is a row, not a card. In a plain section it keeps its pill/card.
            for case let link as UKServerUISettingsLink in children { link.cell.isListRow = value.style == .moduleList }
            for case let localControl as UKServerUILocalControl in children { localControl.isListRow = value.style == .moduleList }
            self.children = children
            style = value.style
            density = value.density
            hasGlyphs = value.hasGlyphs
            bindFooterContributor()
        }
        body?.subviews.compactMap { $0 as? UKModuleListView }.forEach { $0.surface = surface }
        if let column = body as? UKColumnView { column.spacing = value.spacing.points }
        column.spacing = value.spacing.points
        let title = state.header ?? value.header
        authoredFooter = state.footer ?? value.footer
        allowsFooterContribution = state.footer == nil && value.footer.isEmpty
        presentationVisible = state.visible
        showsHeader = !title.isEmpty || state.detail != nil
        self.surface = surface
        header.configure(title: title, detail: value.headerDetail ?? state.detail,
                         placement: value.headerDetail == nil ? .trailing : .supporting)
        header.surface = surface
        refreshFooter()
    }

    private func bindFooterContributor() {
        footerContributor?.sectionFooterContributionDidChange = nil
        guard children.count == 1, let contributor = children[0] as? any UKServerUISectionFooterContributing else {
            footerContributor = nil
            return
        }
        footerContributor = contributor
        contributor.sectionFooterContributionDidChange = { [weak self] in self?.refreshFooter() }
    }

    private func refreshFooter() {
        let contribution = allowsFooterContribution ? footerContributor?.sectionFooterContribution : nil
        let description = authoredFooter.isEmpty ? contribution?.text ?? "" : authoredFooter
        footer.text = description
        footer.textColor = surface == .sheet ? UKDesignInk.secondary : UKInk.onDarkSecondary
        footer.accessibilityIdentifier = authoredFooter.isEmpty ? contribution?.accessibilityIdentifier : nil
        let wanted = (showsHeader ? [header] : []) + [body].compactMap { $0 } + (description.isEmpty ? [] : [footer])
        updateVisibility()
        if column.views != wanted { column.setViews(wanted) }
        ukRemeasureContainers(includingSelf: true)
    }

    private func updateVisibility() {
        let contribution = allowsFooterContribution ? footerContributor?.sectionFooterContribution : nil
        isHidden = !isShownByRule || !presentationVisible || contribution?.showsSection == false
    }

    func gridHeight(forWidth width: CGFloat) -> CGFloat { column.gridHeight(forWidth: width) }
    override func sizeThatFits(_ size: CGSize) -> CGSize { column.sizeThatFits(size) }
    override func layoutSubviews() { super.layoutSubviews(); column.frame = bounds }
}

/// A bounded collection uses the existing module rows, retaining each row instance by provider key.
///
/// With a `rowAction` (`sh.list-parts@1`) each row is a ``UKRowButton`` that reports its tap; without one the rows are the plain rows.
@MainActor
final class UKServerUIRowCollection: UKServerUIFittingView {
    private let stack = UIStackView()
    private let list = UKModuleListView(hasGlyphs: false)
    private let message = UILabel.uk(.body, ink: UKDesignInk.secondary)
    private let detail = UILabel.uk(.footnote, ink: UKDesignInk.secondary)
    private(set) var rows: [String: UKRowView] = [:]
    private var buttons: [String: UKRowButton] = [:]
    private var order: [String] = []
    private var tappable = false
    private weak var model: ServerUIRowCollection?
    /// Whether pulling the page runs the provider again (`refreshable`).
    private(set) var pullsToRefresh = false

    init() {
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.spacing = HassTokens.Spacing.s
        stack.addArrangedSubview(message)
        stack.addArrangedSubview(detail)
        stack.addArrangedSubview(list)
        addSubview(stack)
        stack.ukPin(to: self)
        message.accessibilityTraits = .staticText
        detail.accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Runs the provider again, for the page's pull to refresh.
    func refresh() async { await model?.refresher?() }

    /// Draws the rows of `model`.
    /// - Parameters:
    ///   - emptyDetail: The line under the empty title (`emptyMessage`), resolved by the caller.
    ///   - onSelect: A tap on a row, when the collection has a `rowAction`.
    func apply(_ value: ServerUICompositionDocument.RowCollection, model: ServerUIRowCollection, surface: TileSurface,
               emptyDetail: String? = nil, onSelect: ((ServerUIRowItem) -> Void)? = nil) {
        self.model = model
        pullsToRefresh = value.refreshable && model.refresher != nil
        var retained: [String: UKRowView] = [:]
        var retainedButtons: [String: UKRowButton] = [:]
        if (onSelect != nil) != tappable { tappable = onSelect != nil; order = []; buttons = [:] }
        for item in model.rows {
            var content = UKRowContent(item.title, subtitle: item.subtitle, value: item.value)
            content.identifier = value.node.id + "." + item.id
            content.showsChevron = onSelect != nil
            let row = rows[item.id] ?? UKRowView(content, surface: surface)
            row.update(content)
            row.surface = surface
            row.accessibilityIdentifier = value.node.id + "." + item.id
            retained[item.id] = row
            if let onSelect {
                let button = buttons[item.id] ?? UKRowButton(row)
                button.onTap = { onSelect(item) }
                button.surface = surface
                button.accessibilityIdentifier = value.node.id + "." + item.id
                retainedButtons[item.id] = button
            }
        }
        let nextOrder = model.rows.map(\.id)
        if nextOrder != order {
            list.setRows(nextOrder.compactMap { onSelect == nil ? retained[$0] : retainedButtons[$0] })
            order = nextOrder
        }
        rows = retained
        buttons = retainedButtons
        list.surface = surface
        switch model.phase {
        case .loading: message.text = value.loadingText
        case .ready: message.text = model.rows.isEmpty ? value.emptyText : nil
        case .stale: message.text = value.staleText
        case .failed: message.text = value.errorText
        case .unavailable: message.text = value.unavailableText
        }
        message.isHidden = message.text == nil
        detail.text = model.phase == .ready && model.rows.isEmpty ? emptyDetail : nil
        detail.isHidden = detail.text == nil
        list.isHidden = model.rows.isEmpty
        ukRemeasureContainers(includingSelf: true)
    }
}

// MARK: - Value controls

/// The canonical value controls over a ``UKServerUIControlBinding``: scene-local state (`local-control`) or a Home Assistant
/// entity with authored service calls (`bound-control`). The controls show the value they are given and report intent through
/// `send`; no optimistic domain or automation semantics live here.
@MainActor
final class UKServerUILocalControl: UKServerUIFittingView {
    typealias D = ServerUICompositionDocument
    private var spec: UKServerUIControlSpec?
    private var content: UIView?
    private var row: UKRowView?
    private var control: UIView?
    private var show: (D.LocalValue) -> Void = { _ in }
    private var enable: (Bool) -> Void = { _ in }
    private var sliderEngine: UKServerUIContinuousCommit?
    private let sliderBag = UKObservationBag()
    private weak var links: UKServerUIContinuousLinks?
    private var sliderToken: UUID?
    private var sliderID: String?
    private var sliderRead: (() -> Double?)?
    private var sliderAllowed = true
    private var sliderPreview: Double?
    private var sliderDriving = false
    private var sliderDirect = false
    private var sliderRange: ContinuousFollowRange?
    private var sliderFollow: ServerUIFollowPolicy?
    private var ruleDisabled = false
    /// The authored bound definition that owns the installed callbacks. Equal-looking controls may still have another source or call.
    private var boundControl: D.BoundControl?
    /// The one installation whose callbacks may report from this retained face.
    private var boundCallbackInstallation: UKServerUIBoundCallbackInstallation?
    /// A bound toggle's own row or check row (`sh.bound-row-parts@1`, `sh.check-face@1`), when it has parts or an icon.
    private var rowToggle: UKServerUIRowToggle?
    /// A dropdown choice's full-row pill; flattened when hosted inside a `.moduleList` section.
    private var dropdownRow: UKDropdownRow?
    /// `true` when hosted inside a `.moduleList` section whose outer card owns the pill background.
    var isListRow = false {
        didSet { dropdownRow?.isListRow = isListRow }
    }
    /// What the last ``apply(_:surface:enabled:)`` drew that changes the text (availability words, the failure caption, the row details).
    private var drawn: (available: Bool, details: UKServerUIRowDetails?, enabled: Bool)?

    init() { super.init(frame: .zero) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        let links = links, token = sliderToken, id = sliderID
        MainActor.assumeIsolated { if let token, let id { links?.unregister(id: id, token: token) } }
    }

    func showAccepted(_ value: D.LocalValue) { show(value) }

    /// The control currently drawn, for hosted tests and accessibility checks.
    var drawnControl: UIView? { control }

    override func gridHeight(forWidth width: CGFloat) -> CGFloat {
        if let picker = control as? UKColorPickerControl { return picker.gridHeight(forWidth: width) }
        return super.gridHeight(forWidth: width)
    }

    /// A scene-local control: the field's value, written through `send`.
    func apply(_ definition: D.LocalControl, field: D.LocalField, value: D.LocalValue,
               surface: TileSurface, send: @escaping (D.LocalValue) -> Void) {
        guard let binding = UKServerUILocalBinding(definition, field: field, value: value, send: send) else {
            // A document field that does not fit its control stays an inert titled row; nothing is sent.
            spec = nil
            boundControl = nil
            boundCallbackInstallation = nil
            content?.removeFromSuperview()
            let inert = UKRowView(.init(definition.node.title), surface: surface)
            content = inert
            addSubview(inert)
            inert.ukPin(to: self)
            return
        }
        apply(binding, surface: surface)
    }

    /// Draws `binding`'s control (rebuilt only when what it draws changes) and shows its value; `nil` is unavailable.
    func apply(_ binding: some UKServerUIControlBinding, surface: TileSurface, enabled: Bool = true,
               boundInstallation: UKServerUIBoundCallbackInstallation? = nil, links: UKServerUIContinuousLinks? = nil) {
        let spec = binding.spec
        let nextBoundControl = (binding as? UKServerUIBoundBinding)?.control
        let nextBoundInstallation = nextBoundControl == nil ? nil : boundInstallation
        let send: (D.LocalValue) -> Void = { [weak self] value in
            guard let self, self.boundCallbackInstallation === nextBoundInstallation else { return }
            binding.send(value.json)
        }
        let bindingChanged = self.boundControl != nextBoundControl
            || self.boundCallbackInstallation !== nextBoundInstallation
        if bindingChanged, let token = sliderToken, let id = sliderID { self.links?.unregister(id: id, token: token); sliderToken = nil; sliderID = nil }
        self.boundControl = nextBoundControl
        self.boundCallbackInstallation = nextBoundInstallation
        self.links = links
        sliderAllowed = enabled
        if let bound = binding as? UKServerUIBoundBinding, bound.control.kind == .slider {
            sliderRead = { if case .number(let value) = binding.value() { return value }; return nil }
            sliderRange = .init(min: Double(bound.control.range?.minimum ?? 0), max: Double(bound.control.range?.maximum ?? 100),
                                step: Double(bound.control.range?.step ?? 5))
            sliderFollow = bound.control.follow
        } else { sliderRead = nil; sliderRange = nil; sliderFollow = nil }
        if self.spec != spec || bindingChanged {
            sliderEngine = nil
            sliderBag.removeAll()
            content?.removeFromSuperview()
            rowToggle = nil
            dropdownRow = nil
            drawn = nil
            self.spec = spec
            build(spec, surface: surface, send: send, binding: binding)
        }
        (content as? UKSurfaceStyled)?.surface = surface
        let raw = binding.value()
        let value = (binding as? UKServerUIBoundBinding)?.control.kind == .colorPicker && raw != nil ? .string("") : sliderValue(raw.flatMap(D.LocalValue.init(json:)))
        let available = (binding as? UKServerUIBoundBinding).flatMap {
            if $0.control.kind == .textSubmit && $0.control.value == nil { return true }
            return $0.control.kind == .colorPicker ? $0.isColorAvailable : nil
        } ?? (value != nil)
        if let bound = binding as? UKServerUIBoundBinding, bound.control.kind == .colorPicker, let picker = control as? UKColorPickerControl {
            show = { [weak picker] _ in
                guard let picker else { return }
                for channel in bound.control.color?.channels ?? [] {
                    if let value = bound.colorValue(channel.mode) { picker.show(mode: channel.mode, value: value) }
                    else { picker.showNeutral(mode: channel.mode) }
                }
                if let mode = bound.colorMode { picker.active(mode) }
            }
            show(.string(""))
        }
        let details = binding.rowDetails()
        if let bound = binding as? UKServerUIBoundBinding, let picker = control as? UKDatePickerLine {
            let min = bound.control.limits?.min?.evaluate(bound.reader).json?.string
            let max = bound.control.limits?.max?.evaluate(bound.reader).json?.string
            picker.applyLimits(min: min, max: max)
        }
        rowToggle?.update(details)
        setAvailable(available, spec: spec)
        if (binding as? UKServerUIBoundBinding)?.control.kind != .colorPicker, let value { show(value) }
        setEnabledByRule(enabled, spec: spec)
        if let id = sliderID { links?.noteChildChanged(id: id) }
        // A subtitle, an unavailable word or a failure caption can add a line. Clear this view's kept height too, not only the
        // containers above it: a view that keeps its fit has to forget it itself.
        let now = (available: available, details: details, enabled: enabled)
        let changed = drawn.map { $0.available != now.available || $0.details != now.details || $0.enabled != now.enabled } ?? false
        drawn = now
        if changed { ukRemeasureContainers(includingSelf: true) }
    }

    private func sliderValue(_ own: D.LocalValue?) -> D.LocalValue? {
        guard let range = sliderRange else { return own }
        let number: Double?
        if case .number(let value) = own { number = value } else { number = nil }
        let effective = sliderFollow?.display == .mean || sliderFollow?.display == .max
            ? (sliderID.flatMap { links?.aggregate(for: $0, own: number) } ?? number) : number
        guard let effective else { return nil }
        let shown = sliderPreview ?? sliderEngine?.displayed(effective) ?? effective
        return .number(ContinuousFollowMath.quantize(shown, range))
    }

    private func sliderShown() -> Double? {
        guard let own = sliderRead?() ?? nil else {
            return sliderValue(nil).flatMap { if case .number(let value) = $0 { return value }; return nil }
        }
        return sliderValue(.number(own)).flatMap { if case .number(let value) = $0 { return value }; return nil }
    }

    private func sliderParticipates() -> Bool {
        sliderAllowed && UKServerUIContinuousLinks.visible(self) && sliderRead?() != nil
    }

    private func sliderFeed(_ input: ContinuousFollowSession.Input) {
        switch input {
        case .begin(let value): sliderEngine?.begin(value)
        case .move(let value): sliderEngine?.move(value)
        case .release(let value): sliderEngine?.end(value)
        case .step(let from, let value): sliderEngine?.step(value, from: from)
        case .cancel: sliderEngine?.cancel()
        }
        if let id = sliderID { links?.noteChildChanged(id: id) }
    }

    private func sliderPreview(_ value: Double?) {
        sliderPreview = value
        if let value, let slider = control as? UKValueSliderRow { slider.value = value }
        else if let shown = sliderShown(), let slider = control as? UKValueSliderRow { slider.value = shown }
    }

    /// `enabledWhen`: while it says no the control cannot be touched and reads as dimmed and not enabled; when it says yes again the
    /// control goes back to whatever availability alone gave it.
    private func setEnabledByRule(_ enabled: Bool, spec: UKServerUIControlSpec) {
        if let rowToggle {
            // The row dims its own glyph and says "not enabled"; the title keeps its contrast.
            rowToggle.setRuleEnabled(enabled)
            ruleDisabled = !enabled
            return
        }
        if !enabled {
            ruleDisabled = true
            control?.isUserInteractionEnabled = false
            control?.alpha = 0.5
            enable(false)
            control?.accessibilityTraits.insert(.notEnabled)
        } else if ruleDisabled {
            ruleDisabled = false
            if spec.unavailableText == nil {
                control?.isUserInteractionEnabled = true
                control?.alpha = 1
                enable(true)
            }
            control?.accessibilityTraits.remove(.notEnabled)
        }
    }

    private func setAvailable(_ available: Bool, spec: UKServerUIControlSpec) {
        guard spec.unavailableText != nil else { return }
        if let rowToggle {
            rowToggle.setAvailable(available)
            return
        }
        control?.isUserInteractionEnabled = available
        control?.alpha = available ? 1 : 0.5
        if let dropdownRow {
            dropdownRow.setSubtitle(available ? nil : spec.unavailableText)
        } else if let row, !(row is UKValueSliderRow) {
            // Keep the accessory (the switch or picker): `update` drops a row's accessory unless it is passed again.
            row.update(UKRowContent(spec.title, subtitle: available ? nil : spec.unavailableText), accessory: row.accessory)
        }
        enable(available)
        control?.accessibilityValue = available ? control?.accessibilityValue : spec.unavailableText
    }

    private func build(_ spec: UKServerUIControlSpec, surface: TileSurface, send: @escaping (D.LocalValue) -> Void,
                       binding: some UKServerUIControlBinding) {
        let row = UKRowView(.init(spec.title), surface: surface)
        self.row = row
        enable = { _ in }
        var host: UIView = row
        if let bound = binding as? UKServerUIBoundBinding {
            switch bound.control.kind {
            case .textSubmit:
                let input = bound.control.input
                let view = UKTextSubmitRow(title: spec.title, label: input?.submitLabel ?? "Send", placeholder: input?.placeholder,
                    identifier: spec.identifier, maxLength: input?.maxLength ?? 1000, trim: input?.trim ?? true,
                    clearOnSubmit: input?.clearOnSubmit ?? true, autocorrect: input?.autocorrect ?? false) { text, done in bound.sendText(text, completion: done) }
                control = view; show = { if case .string(let text) = $0 { view.show(text) } }; content = view; addSubview(view); view.ukPin(to: self); return
            case .colorPicker:
                let view = UKColorPickerControl(title: spec.title, presets: bound.control.color?.presets ?? [], identifier: spec.identifier, channels: bound.control.color?.channels ?? []) { mode, value in bound.sendColor(mode, value) }
                if case .settle(let ms) = bound.control.commit { view.quiet(ms) }
                view.completion = { mode, value, done in bound.sendColor(mode, value, completion: done) }
                control = view; content = view; addSubview(view); view.ukPin(to: self); return
            case .timePicker, .datePicker:
                let date = bound.control.kind == .datePicker
                var timer: Task<Void, Never>?
                let quiet: Int = if case .settle(let ms) = bound.control.commit { ms } else { 600 }
                let view = UKDatePickerLine(title: spec.title, mode: date ? .date : .time, date: Date(), identifier: spec.identifier) { value in
                    let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = date ? "yyyy-MM-dd" : "HH:mm"
                    let text = formatter.string(from: value)
                    timer?.cancel()
                    timer = Task { @MainActor in try? await Task.sleep(for: .milliseconds(quiet)); if !Task.isCancelled { binding.send(.string(text)) } }
                }
                let min = bound.control.limits?.min?.evaluate(bound.reader).json?.string
                let max = bound.control.limits?.max?.evaluate(bound.reader).json?.string
                let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = date ? "yyyy-MM-dd" : "HH:mm"
                if let min, let max, min > max { view.picker.isEnabled = false }
                if let min, let value = formatter.date(from: min) { view.picker.minimumDate = value }
                if let max, let value = formatter.date(from: max) { view.picker.maximumDate = value }
                view.picker.addAction(UIAction { _ in
                    timer?.cancel(); let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = date ? "yyyy-MM-dd" : "HH:mm"; binding.send(.string(formatter.string(from: view.picker.date)))
                }, for: [.editingDidEnd, .touchUpInside])
                control = view; show = { if case .string(let text) = $0 { let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = date ? "yyyy-MM-dd" : "HH:mm"; if let value = formatter.date(from: text) { view.picker.date = value } } }
                content = view; addSubview(view); view.ukPin(to: self); return
            default: break
            }
        }
        switch spec.face {
        case .toggle where spec.row != nil:
            // A toggle with its own parts or icon is the module row (or check row) the vacuum and climate atoms drew.
            let toggle = UKServerUIRowToggle(spec: spec, row: spec.row ?? .init(), surface: surface) { send(.boolean($0)) }
            rowToggle = toggle
            control = toggle.control
            show = { if case .boolean(let value) = $0 { toggle.show(value) } }
            enable = { _ in }
            self.row = nil
            content = toggle.view
            addSubview(toggle.view)
            toggle.view.ukPin(to: self)
            return
        case .toggle:
            let toggle = UKControllerToggle(isOn: false) { send(.boolean($0)) }
            toggle.accessibilityLabel = spec.title
            toggle.accessibilityIdentifier = spec.identifier + ".value"
            row.setAccessory(toggle)
            row.isTextAccessible = false
            control = toggle
            show = { if case .boolean(let value) = $0 { toggle.show(value) } }
        case .stepper(let minimum, let maximum, let step, let format):
            let stepper = UKControllerStepper(value: minimum, in: minimum...maximum, step: step, title: spec.title,
                                              format: { format?.replacingOccurrences(of: "{value}", with: "\($0)") ?? "\($0)" }) {
                send(.number($0))
            }
            stepper.accessibilityIdentifier = spec.identifier + ".value"
            row.setBody(stepper)
            row.isTextAccessible = false
            control = stepper
            enable = { stepper.isEnabled = $0 }
            show = { if case .number(let value) = $0 { stepper.show(value) } }
        case .slider(let minimum, let maximum, let step, let format):
            let slider = UKValueSliderRow(spec.title, value: minimum, identifier: spec.identifier + ".value",
                                           range: minimum...maximum, step: step, format: format) { send(.number($0)) }
            if let bound = binding as? UKServerUIBoundBinding {
                if let ticks = bound.control.ticks { slider.ticks(interval: ticks.interval, labels: ticks.labels) }
                let follow = bound.control.follow
                let following = follow != nil && follow?.mode != .none
                let engine = UKServerUIContinuousCommit(policy: bound.control.commit, min: minimum, max: maximum, step: step,
                                                        hasAction: !following && bound.control.action != nil,
                                                        hasDragCall: !following && bound.control.onDragChange?.hasCall == true,
                                                        primary: { value, _, done in if following { done(true) } else { bound.sendContinuous(value, completion: done) } },
                                                        drag: following ? nil : { value, call, done in bound.drag(value, call: call, completion: done) },
                                                        release: following ? nil : { value in bound.release(value) })
                sliderEngine = engine
                let id = bound.control.node.id
                sliderID = id
                if let links {
                    sliderToken = links.register(id: id, participant: .init(
                        range: .init(min: minimum, max: maximum, step: step), follow: follow,
                        displayed: { [weak self] in self?.sliderShown() },
                        isHolding: { [weak engine] in engine?.isHolding == true },
                        participates: { [weak self] in self?.sliderParticipates() == true },
                        isDragging: { [weak self] in self?.sliderDirect == true || self?.sliderEngine?.isDragging == true },
                        feed: { [weak self] input, _ in self?.sliderFeed(input) },
                        setFollowPreview: { [weak self] value in self?.sliderPreview(value) }))
                }
                slider.canBegin = { [weak self] in self?.links?.canBegin(id) != false }
                slider.onBegin = { [weak self] value in
                    guard let self, self.links?.canBegin(id) != false else { return }
                    self.sliderDirect = true
                    self.sliderDriving = self.links?.begin(parentId: id, startValue: value, now: ProcessInfo.processInfo.systemUptime * 1_000) == true
                    if !self.sliderDriving { engine.begin(value) } else { engine.align(value) }
                }
                slider.onChange = { [weak self] value in
                    guard let self, self.sliderDirect else { return }
                    if self.sliderDriving { self.links?.move(parentId: id, value: value, now: ProcessInfo.processInfo.systemUptime * 1_000) }
                    else { engine.move(value) }
                }
                slider.onEnd = { [weak self] value in
                    guard let self, self.sliderDirect else { return }
                    self.sliderDirect = false
                    if !self.sliderDriving { engine.end(value) }
                    self.links?.release(parentId: id, value: value, now: ProcessInfo.processInfo.systemUptime * 1_000)
                    self.sliderDriving = false
                    self.links?.noteChildChanged(id: id)
                }
                slider.onCancel = { [weak self] in
                    guard let self, self.sliderDirect else { return }
                    self.sliderDirect = false
                    if !self.sliderDriving { engine.cancel() }
                    self.links?.cancel(parentId: id, now: ProcessInfo.processInfo.systemUptime * 1_000)
                    self.sliderDriving = false
                    self.links?.noteChildChanged(id: id)
                }
                slider.onStep = { [weak self] value in
                    guard let self, self.links?.canBegin(id) != false else { return }
                    if let follow, follow.mode != .none {
                        _ = self.links?.step(parentId: id, value: value, now: ProcessInfo.processInfo.systemUptime * 1_000)
                        return
                    }
                    engine.step(value)
                    self.links?.noteChildChanged(id: id)
                }
                sliderBag.observe(track: { [weak self, weak engine] in
                    _ = engine?.revision
                    if follow?.display == .mean || follow?.display == .max { _ = self?.links?.aggregate(for: id, own: nil) }
                }, apply: { [weak self] in
                    guard let self, let value = self.sliderValue(self.sliderRead?().map { .number($0) }) else { return }
                    self.show(value)
                    self.links?.noteChildChanged(id: id)
                })
            }
            host = slider
            self.row = slider
            control = slider
            enable = { slider.isEnabled = $0 }
            show = { [weak self] value in
                guard case .number(let number) = value else { return }
                let shown = self?.sliderPreview ?? self?.sliderEngine?.displayed(number) ?? number
                slider.value = ContinuousFollowMath.quantize(shown, .init(min: minimum, max: maximum, step: step))
            }
        case .choice(let options):
            let dropdown = UKDropdownRow(title: spec.title, symbol: spec.symbol,
                                         identifier: spec.identifier + ".value", surface: surface)
            dropdown.isListRow = isListRow
            let updateMenu: (String?) -> Void = { selected in
                let label = options.first { $0.id == selected }?.label ?? ""
                dropdown.update(value: label, actions: options.map { option in
                    UIAction(title: option.label,
                             image: option.symbol.flatMap { UIImage(systemName: $0.name) },
                             state: option.id == selected ? .on : .off) { _ in send(.string(option.id)) }
                })
            }
            updateMenu(options.first?.id)
            host = dropdown
            self.row = nil
            dropdownRow = dropdown
            control = dropdown.button
            enable = { dropdown.setEnabled($0) }
            show = { if case .string(let value) = $0 { updateMenu(value) } }
        case .segmented(let options):
            let names = Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0.label) })
            let icons = Dictionary(options.compactMap { option in option.symbol.map { (option.id, $0.name) } }, uniquingKeysWith: { first, _ in first })
            let hints = Dictionary(options.compactMap { option in option.hint.map { (option.id, $0) } }, uniquingKeysWith: { first, _ in first })
            let segmented = UKSegmentedChoice(label: spec.title, options: options.map(\.id), title: { names[$0] ?? $0 },
                                              selection: nil, identifier: spec.identifier + ".value",
                                              symbol: { icons[$0] }, hint: { hints[$0] }) { send(.string($0)) }
            row.setBody(segmented)
            control = segmented
            enable = { segmented.isEnabled = $0 }
            show = { if case .string(let value) = $0 { segmented.selection = options.contains { $0.id == value } ? value : nil } }
        case .text(let placeholder):
            let field = UITextField()
            field.font = UKFont.preferred(.body)
            field.adjustsFontForContentSizeCategory = true
            field.textColor = UKDesignInk.primary
            field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [.foregroundColor: UKDesignInk.secondary])
            field.accessibilityLabel = spec.title
            field.accessibilityIdentifier = spec.identifier + ".value"
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
            field.addAction(UIAction { [weak field] _ in
                guard let field, field.markedTextRange == nil else { return }
                send(.string(field.text ?? ""))
            }, for: .editingChanged)
            field.returnKeyType = .done
            field.addAction(UIAction { [weak field] _ in field?.resignFirstResponder() }, for: .editingDidEndOnExit)
            row.setBody(field)
            control = field
            show = { if case .string(let value) = $0, field.text != value { field.text = value } }
        }
        content = host
        addSubview(host)
        host.ukPin(to: self)
    }
}

// MARK: - Retained local tabs

/// All panels retain their keyed children. Only the displayed panel belongs to the accessibility tree.
@MainActor
final class UKServerUILocalTabs: UIView, UKGridMeasuring {
    typealias D = ServerUICompositionDocument
    private struct TabID: Hashable, Identifiable { let id: String }
    private let column = UKColumnView(spacing: HassTokens.Spacing.m)
    private var panels: [String: UKColumnView] = [:]
    private var swap: UKSmoothContentSwapView<String>?
    /// The areas of a container drawn from `blocks` (`sh.tab-blocks@1`); one stack for the container's life.
    private let areaStack = UKServerUIAreaStack()
    private var lastSelection: String?
    private var choice: UKSegmentedChoice<String>?
    private var definition: D.LocalTabs?
    private var tabBar: UKModalTabBar<TabID>?
    private var pinnedBar: UKPagePinnedBar?
    private var barHost: UIView?
    private weak var page: UKServerUIPage?
    private var centerWhenFits = false
    private var automatic = ServerUIAutomaticSelection()
    private var scopeInitialized = false
    private var scopedInitial: String?
    private var scopedAllowed: [String] = []
    var isTransitioning: Bool { swap?.isTransitioning == true }

    init() {
        super.init(frame: .zero)
        addSubview(column)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func needsReparent(_ value: D.LocalTabs, children: [[UIView]], areaChildren: [[UIView]] = []) -> Bool {
        zip(value.tabs, children).contains { panels[$0.0.id]?.views != $0.1 }
            || panels.keys.contains { id in !value.tabs.contains { $0.id == id } }
            || areaStack.needsReparent(areas: value.areas, children: areaChildren)
    }

    func clear() {
        for panel in panels.values {
            panel.setViews([])
        }
        areaStack.clear()
    }

    func prepareScope(_ scope: UKServerUITabScope, stateID: String, state: ServerUILocalState) throws {
        guard !scopeInitialized || scopedAllowed != scope.allowedTabIDs || scopedInitial != scope.initialTabID else { return }
        let selection: String
        if scopeInitialized, case .string(let current) = state.values[stateID], scope.allowedTabIDs.contains(current) {
            selection = current
        } else {
            selection = scope.initialTabID
        }
        try state.set(.string(selection), for: stateID)
        automatic = .init()
        scopeInitialized = true
        scopedInitial = scope.initialTabID
        scopedAllowed = scope.allowedTabIDs
    }

    func resolveSelection(_ scope: UKServerUITabScope?, stored: String, value: D.LocalTabs) throws -> String {
        guard let scope else { return stored }
        let proposed = scope.automaticSelection?() ?? stored
        return try automatic.resolve(proposed, initial: scope.initialTabID, allowed: scope.allowedTabIDs,
                                     retainsEngaged: value.retainsAutomaticSelection)
    }

    func departed() {
        if let scopedInitial { automatic.departed(initial: scopedInitial, retainsEngaged: definition?.retainsAutomaticSelection == true) }
    }

    func apply(_ value: D.LocalTabs, children: [[UIView]], areaChildren: [[UIView]] = [], shownAreas: [String] = [],
               selection: String, page: UKServerUIPage, badges: [String: (text: String?, spoken: String?)] = [:], send: @escaping (String) -> Void) {
        self.page = page
        centerWhenFits = value.tabs.first(where: { $0.id == selection })?.centerWhenFits == true
        for (tab, views) in zip(value.tabs, children) {
            let panel = panels[tab.id] ?? UKColumnView()
            panel.spacing = HassTokens.Spacing.m
            panel.shouldGroupAccessibilityChildren = true
            if panel.views != views { panel.setViews(views) }
            panels[tab.id] = panel
        }
        panels = panels.filter { entry in value.tabs.contains { $0.id == entry.key } }
        if !value.areas.isEmpty {
            areaStack.apply(areas: value.areas, children: areaChildren, showing: shownAreas, animated: lastSelection != nil && lastSelection != selection)
        }
        lastSelection = selection
        if definition != value {
            detach()
            column.setViews([])
            let names = Dictionary(value.tabs.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
            let choice = UKSegmentedChoice(label: value.node.title, options: value.tabs.map(\.id), title: { names[$0] ?? $0 },
                                           selection: selection, identifier: value.node.id + ".tabs", select: send)
            // A container drawn from areas keeps one stack for its life; the shipped shape swaps whole panels.
            let swap = value.areas.isEmpty ? UKSmoothContentSwapView(initial: selection) { [weak self] key in
                guard let panel = self?.panels[key] else { return UIView() }
                return panel
            } : nil
            swap?.didSwap = { [weak self] _ in self?.ukRemeasureContainers(includingSelf: true) }
            let displayed: UIView = swap.map { swap in
                UKServerUISwapMeasurement(swap) { [weak self, weak swap] width in
                    guard let self, let swap, let panel = self.panels[swap.displayed] else { return 0 }
                    return panel.gridHeight(forWidth: width)
                }
            } ?? areaStack
            let icons = Dictionary(value.tabs.compactMap { tab in tab.icon.map { (tab.id, $0.drawn) } }, uniquingKeysWith: { first, _ in first })
            func makeBar() -> UKModalTabBar<TabID> {
                UKModalTabBar(tabs: value.tabs.map { TabID(id: $0.id) }, label: value.node.title,
                    title: { names[$0.id] ?? $0.id }, symbol: { icons[$0.id] ?? "circle" },
                    badge: { badges[$0.id] ?? (nil, nil) }, labels: value.tabBar?.labels ?? .bySize,
                    selection: TabID(id: selection), identifier: value.node.id + ".tabs", onSelect: { send($0.id) })
            }
            if value.pinned {
                let bar = makeBar()
                let host = bar.inset()
                let pinned = UKPagePinnedBar(bar: host, scrollView: page.body)
                pinned.install(in: page)
                tabBar = bar; pinnedBar = pinned; barHost = host
                column.setViews([displayed])
                self.choice = nil
            } else if value.showsSelector, let setting = value.tabBar, setting.labels != .bySize {
                // A top bar that asks for icons, titles or both draws the section bar's own forms at the head of the container.
                let bar = makeBar()
                tabBar = bar
                column.setViews([UKServerUIFittingView.wrapping(bar), displayed])
                self.choice = nil
            } else {
                column.setViews(value.showsSelector ? [UKServerUIFittingView.wrapping(choice), displayed] : [displayed])
                self.choice = value.showsSelector ? choice : nil
            }
            self.swap = swap
            definition = value
        }
        choice?.selection = selection
        choice?.isHidden = value.tabs.count <= 1
        choice?.superview?.isHidden = value.tabs.count <= 1
        tabBar?.isHidden = value.tabs.count <= 1
        tabBar?.superview?.isHidden = value.tabs.count <= 1
        barHost?.isHidden = value.tabs.count <= 1
        tabBar?.selection = TabID(id: selection)
        tabBar?.updateBadgeFaces { badges[$0.id] ?? (nil, nil) }
        swap?.show(selection)
        layoutChanged()
    }

    func detach() {
        pinnedBar?.follow(nil)
        barHost?.removeFromSuperview()
        if pinnedBar != nil { page?.additionalSafeAreaInsets.bottom = 0 }
        pinnedBar = nil; barHost = nil; tabBar = nil
    }

    func layoutChanged() { pinnedBar?.layoutChanged() }

    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        let natural = column.gridHeight(forWidth: width)
        guard centerWhenFits, let scroll = page?.body else { return natural }
        return max(natural, scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom
                   - scroll.padding.top - scroll.padding.bottom)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }
    override func layoutSubviews() {
        super.layoutSubviews()
        let height = centerWhenFits ? min(bounds.height, column.gridHeight(forWidth: bounds.width)) : bounds.height
        column.frame = CGRect(x: 0, y: centerWhenFits ? max(0, (bounds.height - height) / 2) : 0, width: bounds.width, height: height)
        layoutChanged()
    }
}

/// Gives the canonical swap its displayed panel's natural height without introducing a second layout solver.
@MainActor
private final class UKServerUISwapMeasurement: UIView, UKGridMeasuring {
    private let content: UIView
    private let height: (CGFloat) -> CGFloat
    init(_ content: UIView, height: @escaping (CGFloat) -> CGFloat) {
        self.content = content
        self.height = height
        super.init(frame: .zero)
        addSubview(content)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { height(width) }
    override func layoutSubviews() { super.layoutSubviews(); content.frame = bounds }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
#endif
