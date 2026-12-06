#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Bedroom primitive adapter

struct UKServerUIBedTargetAttachment: Equatable {
    let session: ObjectIdentifier
    let authSession: ObjectIdentifier?
    let connection: ObjectIdentifier?
    let page: ObjectIdentifier
    let surfaceID: String
    let visitID: String
    let nodeID: String
    let provider: ObjectIdentifier
}

/// One configured atomic control. UIKit fields and canonical bedroom controls retain native input/AX behavior.
@MainActor
final class UKServerUIBedroomControl: UIStackView, UKGridWrapping, UKFitCaching, UIPopoverPresentationControllerDelegate {
    private enum Definition: Equatable {
        case bedroom(ServerUIBedroomControl)
        case bedSideTarget(ServerUIDialBedSideTarget)

        var nodeID: String {
            switch self {
            case .bedroom(let value): value.node.id
            case .bedSideTarget(let value): value.node.id
            }
        }
        var unavailableText: String {
            switch self {
            case .bedroom(let value): value.unavailableText
            case .bedSideTarget(let value): value.unavailableText
            }
        }
    }
    private final class TargetOwner {
        let id = UUID().uuidString
        let attachment: UKServerUIBedTargetAttachment
        let isCurrent: @MainActor () -> Bool
        var edit: BedSideController.TargetEdit?
        var submittedValue: Double?

        init(attachment: UKServerUIBedTargetAttachment, isCurrent: @escaping @MainActor () -> Bool) {
            self.attachment = attachment
            self.isCurrent = isCurrent
        }
    }

    private var definition: Definition?
    private var providerIdentity: ObjectIdentifier?
    private var targetAttachment: UKServerUIBedTargetAttachment?
    private var targetOwner: TargetOwner?
    private weak var targetBed: BedSideController?
    private weak var targetDial: UKDialControlView?
    private var sharedFeedback = false
    private let bag = UKObservationBag()
    private let errorLabel = UILabel.uk(.footnote, ink: UKDesignInk.primary)
    private var refresh: () -> Void = {}
    private var releaseBinding: () -> Void = {}
    private var scopeVisible = false
    private weak var scopeAlert: UIAlertController?
    private var presentedScopeRequest: BedSideController.ScopeRequest?
    private var presentedScopeOwnerID: String?
    private var localError: String?
    private var now = Date()
    private var completed: () -> Void = {}
    private lazy var clock = UKEverySecond { [weak self] now in self?.now = now; self?.tick() }
    private var refreshCountdown: (() -> Void)?

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = HassTokens.Spacing.s
        // A text size or Bold Text change re-wraps the tiles; the column above must measure again.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (view: UKServerUIBedroomControl, _) in
            view.ukRemeasureContainers(includingSelf: true)
        }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var hasTargetInteraction: Bool {
        targetDial?.isEditing == true
            || (targetOwner != nil && (scopeAlert != nil || scopeVisible))
            || targetOwner.map { targetBed?.hasTargetTransport(ownerId: $0.id) == true } == true
    }

    func configure(_ value: ServerUIBedroomControl, provider: UKServerUIBedroomProvider,
                   presenter: @escaping () -> UIViewController?, onError: @escaping (UKServerUIRendererError) -> Void,
                   context: UKContext = .sheetPlaceholder,
                   sharedFeedback: Bool = false,
                   targetAttachment: UKServerUIBedTargetAttachment? = nil,
                   targetCurrent: (@MainActor () -> Bool)? = nil,
                   navigate: @escaping (ServerUICompositionDocument.Action, UIView) -> Void = { _, _ in },
                   completed: @escaping () -> Void = {}) {
        configure(.bedroom(value), provider: provider, presenter: presenter, onError: onError,
                  context: context, sharedFeedback: sharedFeedback, targetAttachment: targetAttachment,
                  targetCurrent: targetCurrent, navigate: navigate, completed: completed)
    }

    func configure(_ value: ServerUIDialBedSideTarget, provider: UKServerUIBedroomProvider,
                   presenter: @escaping () -> UIViewController?, onError: @escaping (UKServerUIRendererError) -> Void,
                   targetAttachment: UKServerUIBedTargetAttachment,
                   targetCurrent: @escaping @MainActor () -> Bool,
                   context: UKContext = .sheetPlaceholder) {
        configure(.bedSideTarget(value), provider: provider, presenter: presenter, onError: onError,
                  context: context, sharedFeedback: false, targetAttachment: targetAttachment,
                  targetCurrent: targetCurrent)
    }

    private func configure(_ definition: Definition, provider: UKServerUIBedroomProvider,
                           presenter: @escaping () -> UIViewController?, onError: @escaping (UKServerUIRendererError) -> Void,
                           context: UKContext,
                           sharedFeedback: Bool,
                           targetAttachment: UKServerUIBedTargetAttachment?,
                           targetCurrent: (@MainActor () -> Bool)?,
                           navigate: @escaping (ServerUICompositionDocument.Action, UIView) -> Void = { _, _ in },
                           completed: @escaping () -> Void = {}) {
        self.completed = completed
        guard self.definition != definition || providerIdentity != provider.identity
                || self.sharedFeedback != sharedFeedback || self.targetAttachment != targetAttachment else {
            refresh()
            return
        }
        releaseBinding()
        releaseBinding = {}
        self.definition = definition
        providerIdentity = provider.identity
        self.targetAttachment = targetAttachment
        targetOwner = nil
        targetBed = nil
        targetDial = nil
        self.sharedFeedback = sharedFeedback
        bag.removeAll()
        clock.setRunning(false)
        refreshCountdown = nil
        localError = nil
        let control: UIView
        switch definition {
        case .bedSideTarget(let value):
            guard let targetAttachment, case .bed(let bed) = provider else {
                control = UKServerUIRejected.view("bed-side target over a non-bed provider",
                                                  pointer: "/document/dataSources", onError: onError)
                refresh = {}
                break
            }
            control = makeBedTarget(.projected(value), bed: bed, attachment: targetAttachment,
                                    isCurrent: targetCurrent ?? { true },
                                    presenter: presenter, onError: onError)
        case .bedroom(let value):
            if value.kind == .addAlarm {
                let button = UKPrimaryButton(value.label, systemImage: "plus") { [weak self] in
                    guard let self, let action = value.action else { return }
                    navigate(action, self)
                }
                refresh = { [weak button] in
                    switch provider {
                    case .bed(let bed): button?.isEnabled = bed.alarmsEditable
                    case .wake(let wake): button?.isEnabled = wake.canEdit && wake.live.available && !wake.configurationPending
                    case .draft: button?.isEnabled = false
                    }
                }
                control = button
            } else if value.kind == .bedTile || value.kind == .wakeTile {
                let open: () -> Void = { [weak self] in
                    guard let self, let action = value.action else { return }
                    navigate(action, self)
                }
                switch provider {
                case .bed(let bed):
                    let tile = UKGlassTileView(model: Self.bedTile(bed, now: .now), environment: UKTileEnvironment(context: context),
                                               action: open)
                    control = UKMeasuredView(tile)
                    refreshCountdown = { [weak self, weak tile] in
                        guard let self, let tile else { return }
                        tile.configure(Self.bedTile(bed, now: now), action: open)
                    }
                    refresh = { [weak self] in
                        self?.clock.setRunning(bed.hotFlashHolding)
                    }
                case .wake(let wake):
                    let tile = UKGlassTileView(model: UKServerUIBedroomProvider.tileFace(wake, symbol: "sunrise"),
                                               environment: UKTileEnvironment(context: context), action: open)
                    control = UKMeasuredView(tile)
                    refresh = { [weak tile] in tile?.configure(UKServerUIBedroomProvider.tileFace(wake, symbol: "sunrise"), action: open) }
                case .draft:
                    control = UKServerUIRejected.view("bedroom tile over a draft", pointer: "/document/dataSources", onError: onError)
                    refresh = {}
                }
            } else {
                control = make(value, provider: provider, presenter: presenter, onError: onError,
                               targetAttachment: targetAttachment, targetCurrent: targetCurrent)
            }
        }
        control.accessibilityIdentifier = definition.nodeID + ".input"
        errorLabel.accessibilityIdentifier = definition.nodeID + ".error"
        ukSetArranged([control, errorLabel])
        bag.observe { [weak self] in
            guard let self else { return }
            refresh()
            if case .draft(let draft) = provider { control.isUserInteractionEnabled = !draft.busy && !draft.completed }
            let suppressProviderError: Bool
            if case .bedroom(let value) = definition {
                suppressProviderError = value.kind == .wakeSummary || value.kind == .feedback || sharedFeedback
            } else {
                suppressProviderError = false
            }
            errorLabel.text = localError ?? (suppressProviderError ? nil
                : provider.error ?? (provider.available ? nil : definition.unavailableText))
            errorLabel.isHidden = errorLabel.text == nil
            self.isHidden = control.isHidden && errorLabel.isHidden
            ukRemeasureContainers(includingSelf: true)
        }
    }

    func showUnavailable(_ value: ServerUIBedroomControl, message: String) {
        showUnavailable(.bedroom(value), label: value.label, message: message)
    }

    func showUnavailable(_ value: ServerUIDialBedSideTarget, message: String) {
        showUnavailable(.bedSideTarget(value), label: value.node.title, message: message)
    }

    private func showUnavailable(_ definition: Definition, label: String, message: String) {
        releaseBinding()
        releaseBinding = {}
        bag.removeAll()
        clock.setRunning(false)
        self.definition = nil
        providerIdentity = nil
        targetAttachment = nil
        targetOwner = nil
        targetBed = nil
        targetDial = nil
        refresh = {}
        isHidden = false
        errorLabel.text = label + ": " + message
        errorLabel.isHidden = false
        errorLabel.accessibilityIdentifier = definition.nodeID + ".error"
        ukSetArranged([errorLabel])
    }

    /// The measuring done so far; `fits` counts real measurements, not cache hits.
    private(set) var fitCache = UKFitCache()

    override func invalidateIntrinsicContentSize() {
        fitCache.invalidate()
        super.invalidateIntrinsicContentSize()
    }

    func invalidateFit() { fitCache.invalidate() }

    /// The height at `width`, kept per width and content size category until the control's content changes, so a scrolling page does not
    /// walk and fit it on every frame.
    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        let category = traitCollection.preferredContentSizeCategory
        let weight = traitCollection.legibilityWeight
        if let kept = fitCache.height(forWidth: width, category: category, weight: weight) { return kept }
        let token = fitCache.token
        ukPrepareMeasuredViews(in: self, width: width)
        let height = systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        fitCache.store(height, width: width, category: category, weight: weight, since: token)
        return height
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: gridHeight(forWidth: size.width))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { releaseBinding() } else { refresh() }
    }

    private func refused(_ onError: (UKServerUIRendererError) -> Void) {
        localError = "This control changed. Review it before trying again."
        errorLabel.text = localError
        errorLabel.isHidden = false
        UIAccessibility.post(notification: .announcement, argument: localError)
        onError(.init(code: .interactionBlocked, pointer: "/document/dataSources"))
    }

    private func make(_ value: ServerUIBedroomControl, provider: UKServerUIBedroomProvider,
                      presenter: @escaping () -> UIViewController?,
                      onError: @escaping (UKServerUIRendererError) -> Void,
                      targetAttachment: UKServerUIBedTargetAttachment?,
                      targetCurrent: (@MainActor () -> Bool)?) -> UIView {
        switch provider {
        case .bed(let bed): return makeBed(value, bed: bed, presenter: presenter, onError: onError,
                                          targetAttachment: targetAttachment, targetCurrent: targetCurrent)
        case .wake(let wake): return makeWake(value, wake: wake)
        case .draft(let draft): return makeDraft(value, draft: draft, presenter: presenter, onError: onError)
        }
    }

    // MARK: - Compatibility tiles

    private func tick() {
        if let refreshCountdown { refreshCountdown() } else { refresh() }
    }

    private static func bedTile(_ controller: BedSideController, now: Date) -> UKGlassTileModel {
        let available = controller.sideAvailable
        let face = UKServerUIBedroomProvider.tileFace(controller, isAvailable: available)
        return UKGlassTileModel(title: controller.config.title, subtitle: controller.tileSubtitle(now: now),
                                symbol: "bed.double", family: face.family,
                                isActive: face.isActive, isUnavailable: !available, kind: .navigate,
                                identifier: "room.card.\(controller.config.title)")
    }

    // MARK: - Bed controls

    private enum TargetDefinition: Equatable {
        case legacy(ServerUIBedroomControl)
        case projected(ServerUIDialBedSideTarget)

        var nodeID: String {
            switch self {
            case .legacy(let value): value.node.id
            case .projected(let value): value.node.id
            }
        }
        var label: String {
            switch self {
            case .legacy(let value): value.label
            case .projected(let value): value.node.title
            }
        }
        var scope: ServerUIBedroomControl.Scope? {
            switch self {
            case .legacy(let value): value.scope
            case .projected(let value): value.scope
            }
        }
        var size: ServerUIDialControl.Size {
            switch self {
            case .legacy: .modal
            case .projected(let value): value.size
            }
        }
        var failureText: String? {
            if case .projected(let value) = self { return value.failureText }
            return nil
        }
        var unavailableText: String {
            switch self {
            case .legacy(let value): value.unavailableText
            case .projected(let value): value.unavailableText
            }
        }
        var authoredStopperLabel: String? {
            if case .projected(let value) = self { return value.stoppers.first?.label }
            return nil
        }
        var authoredAccessibilityLabel: String? {
            if case .projected(let value) = self { return value.accessibilityLabel }
            return nil
        }
    }

    private func makeBedTarget(_ target: TargetDefinition, bed: BedSideController,
                               attachment: UKServerUIBedTargetAttachment,
                               isCurrent: @escaping @MainActor () -> Bool,
                               presenter: @escaping () -> UIViewController?,
                               onError: @escaping (UKServerUIRendererError) -> Void) -> UIView {
        let dial = UKDialControlView()
        let host = UKMeasuredView(dial)
        let owner = TargetOwner(attachment: attachment, isCurrent: isCurrent)
        targetOwner = owner
        targetBed = bed
        targetDial = dial
        dial.onEditingChanged = { [weak self, weak bed, weak dial, weak owner] editing in
            guard let self, let bed, let dial, let owner,
                  ownsTarget(owner, bed: bed, dial: dial) else { return }
            if editing { owner.edit = bed.targetEdit() }
            bed.setTargetEditing(editing, controlID: owner.id)
        }
        dial.onCommit = { [weak self, weak dial, weak bed, weak owner] commit in
            guard let self, let dial, let bed, let owner else { return }
            let transaction = dial.transaction(for: commit, grouped: true)
            guard ownsTarget(owner, bed: bed, dial: dial),
                  let level = commit.values["target"], let edit = owner.edit,
                  bed.targetEdit() == edit else {
                _ = dial.rollBack(transaction)
                self.refused(onError)
                return
            }
            localError = nil
            owner.submittedValue = level
            guard bed.submitTarget(edit, value: level, ownerId: owner.id) else {
                _ = dial.rollBack(transaction)
                self.refused(onError)
                return
            }
            let presentation = Self.bedTarget(target, bed: bed)
            dial.apply(presentation.content, source: presentation.source, handingOff: transaction)
        }
        releaseBinding = { [weak self, weak bed, weak dial, weak owner] in
            guard let bed, let dial, let owner else { return }
            bed.setTargetEditing(false, controlID: owner.id)
            dial.resetEdits()
            self?.dismissScope(ownedBy: bed, ownerID: owner.id)
        }
        refresh = { [weak self, weak dial, weak bed, weak owner] in
            guard let self, let dial, let bed, let owner else { return }
            guard ownsTarget(owner, bed: bed, dial: dial) else {
                bed.setTargetEditing(false, controlID: owner.id)
                dial.resetEdits()
                if let request = bed.scopeRequest {
                    _ = bed.dismissScope(expecting: request, ownerId: owner.id)
                }
                dismissScopePresentation()
                return
            }
            let nextEdit = bed.targetEdit()
            if owner.edit != nextEdit {
                bed.setTargetEditing(false, controlID: owner.id)
                dial.resetEdits()
                owner.edit = nextEdit
            }
            let presentation = Self.bedTarget(target, bed: bed)
            dial.apply(presentation.content, source: presentation.source)
            if let failureText = target.failureText,
               bed.targetFailureOwnerId == owner.id, bed.commandError != nil,
               let value = owner.submittedValue {
                localError = failureText.replacingOccurrences(of: "{value}", with: presentation.content.formatted(value))
            }
            showScope(target.scope, bed: bed, source: dial, identifier: target.nodeID, phase: nil,
                      targetOwner: owner,
                      presenter: presenter, onError: onError)
        }
        return host
    }

    private func ownsTarget(_ owner: TargetOwner, bed: BedSideController, dial: UKDialControlView) -> Bool {
        owner.isCurrent() && targetOwner === owner && targetDial === dial && targetAttachment == owner.attachment
            && providerIdentity == ObjectIdentifier(bed) && Self.isAttached(dial)
    }

    private func makeBed(_ value: ServerUIBedroomControl, bed: BedSideController,
                         presenter: @escaping () -> UIViewController?,
                         onError: @escaping (UKServerUIRendererError) -> Void,
                         targetAttachment: UKServerUIBedTargetAttachment?,
                         targetCurrent: (@MainActor () -> Bool)?) -> UIView {
        switch value.kind {
        case .target:
            guard let targetAttachment else {
                return UKServerUIRejected.view("missing target attachment", pointer: "/document/dataSources",
                                               onError: onError)
            }
            return makeBedTarget(.legacy(value), bed: bed, attachment: targetAttachment,
                                 isCurrent: targetCurrent ?? { true },
                                 presenter: presenter, onError: onError)
        case .stage:
            guard let phase = value.parameter.flatMap(SchedulePhase.init(rawValue:)) else {
                return UKServerUIRejected.view("unknown schedule phase", pointer: "/document/dataSources", onError: onError)
            }
            let row = UKStageRowView(controller: bed, phase: phase, label: value.label)
            releaseBinding = { [weak self, weak bed] in self?.dismissScope(ownedBy: bed, ownerID: nil) }
            refresh = { [weak self, weak row] in
                self?.showScope(value.scope, bed: bed, source: row, identifier: value.node.id, phase: phase,
                                targetOwner: nil,
                                presenter: presenter, onError: onError)
            }
            return row
        case .reading:
            let row = UKBedroomRow(symbol: "", title: value.label, lines: [])
            refresh = { [weak row] in row?.setLines([Self.reading(value, bed: bed)]) }
            return row
        case .power:
            let button = UKGreyCapsuleButton(title: value.label, systemImage: "power", action: {})
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button, bed.canTogglePower else { return }
                guard bed.isOn else { bed.setPower(on: true); return }
                let ticket = bed.scope
                self.confirm(value, source: button, presenter: presenter, onError: onError) {
                    guard bed.canTogglePower, bed.isOn, bed.scope == ticket else { self.refused(onError); return }
                    bed.setPower(on: false)
                }
            }, for: .touchUpInside)
            refresh = { [weak button] in
                button?.setTitle(bed.canTogglePower ? (bed.isOn ? value.activeLabel ?? value.label : value.label) : value.unavailableText)
                button?.isHidden = !bed.scope.interactive
                button?.isEnabled = bed.canTogglePower
            }
            return button
        case .mode:
            let tile = UKGlassTileView(model: mode(value, bed: bed))
            tile.onPerform = { _ in
                guard bed.hotFlashAvailable, !bed.scope.readOnly else { return }
                if bed.hotFlashActive { bed.cancelHotFlash() } else { bed.startHotFlash() }
            }
            refresh = { [weak self, weak tile] in
                guard let self else { return }
                tile?.configure(mode(value, bed: bed))
                clock.setRunning(bed.hotFlashActive && window != nil)
            }
            return UKGridHost(tile)
        case .snooze, .stop:
            let button: UIControl = value.kind == .snooze
                ? UKGreyCapsuleButton(title: value.label, systemImage: "zzz", action: {})
                : UKPrimaryButton(value.label) {}
            button.addAction(UIAction { _ in
                guard !bed.alarmControlsReadOnly, bed.alarmState.isActive else { return }
                if value.kind == .snooze, bed.alarmState == .ringing { bed.snoozeAlarm() }
                else if value.kind == .stop { bed.stopAlarm() }
            }, for: .touchUpInside)
            refresh = { [weak button] in
                button?.isHidden = !bed.alarmState.isActive
                button?.isEnabled = !bed.alarmControlsReadOnly && (value.kind != .snooze || bed.alarmState == .ringing)
            }
            return button
        default: return UKServerUIRejected.view("control kind not served by a bed provider", pointer: "/document/dataSources", onError: onError)
        }
    }

    private func mode(_ value: ServerUIBedroomControl, bed: BedSideController) -> UKGlassTileModel {
        let shown = EntityState(entityId: bed.config.hotFlashActiveEntityId,
                                state: bed.hotFlashAvailable ? (bed.hotFlashActive ? "on" : "off") : "unavailable")
        let provider = HotFlashActions(bed.config, isReadOnly: bed.scope.readOnly)
        let active = bed.hotFlashCountdown(now: now).map { "\($0) \(value.countdownSuffix ?? "")" } ?? value.activeLabel
        return UKGlassTileModel(title: value.label, subtitle: bed.hotFlashAvailable
            ? (bed.hotFlashActive ? active : value.inactiveLabel) : value.unavailableText,
            symbol: value.icon?.drawn ?? "", family: modeFamily(value.family), isActive: bed.hotFlashActive,
            isUnavailable: !bed.hotFlashAvailable || bed.scope.readOnly,
            behavior: TileBehavior(.action(1), primary: HotFlashActions.actionId),
            actions: provider.actions(for: shown).items, identifier: value.node.id)
    }

    private func modeFamily(_ family: ServerUIBedroomControl.ModeFamily?) -> ColorFamily? {
        switch family {
        case .neutral, nil: nil
        case .lights: .lights
        case .cooling: .cooling
        case .heating: .heating
        }
    }

    private struct BedTargetPresentation {
        let content: UKDialControlContent
        let source: DialControlMath.Input
    }

    private static func bedTarget(_ value: TargetDefinition, bed: BedSideController) -> BedTargetPresentation {
        var configuration = BedDial.configuration(bed)
        configuration.title = value.label
        configuration.readoutAccessibilityLabelOverride = configuration.readoutAccessibilityLabelOverride?
            .replacingOccurrences(of: bed.config.title, with: value.label)
        let rawRange = bed.targetRange
        let rawStep = bed.targetStep
        let validRange = rawRange.lowerBound.isFinite && rawRange.upperBound.isFinite
            && rawRange.lowerBound < rawRange.upperBound && rawStep.isFinite && rawStep > 0
        let range = validRange
            ? DialControlMath.Range(min: rawRange.lowerBound, max: rawRange.upperBound, step: rawStep)
            : DialControlMath.Range(min: BedLevel.min, max: BedLevel.max, step: BedLevel.step)
        let target = validRange ? bed.displayedTarget : nil
        let edit = bed.targetEdit()
        let status = ThermostatThermalStatus(action: configuration.action)
        let ink: UIColor
        let inkIsSystem: Bool
        if status == .heat {
            ink = UIColor(ThermostatDialPalette.heatToken)
            inkIsSystem = false
        } else if status == .cool {
            ink = UIColor(ThermostatDialPalette.coolToken)
            inkIsSystem = false
        } else {
            ink = UIColor(HassTokens.RGB.Ink.secondary)
            inkIsSystem = true
        }
        let caption = configuration.caption(for: configuration.targets)
        let size: ThermostatDial.Size = switch value.size {
        case .page: .page
        case .modal: .modal
        case .compact: .compact
        }
        let content = UKDialControlContent(
            nodeID: value.nodeID,
            title: value.label,
            size: size,
            stoppers: [.init(
                id: "target", label: value.authoredStopperLabel ?? configuration.accessibilityLabel(for: .target),
                spokenValue: nil,
                ink: ink, inkUsesSystemRole: inkIsSystem, trail: .none, trailInk: nil)],
            reading: bed.isOn ? bed.currentLevel : nil,
            readingInk: ink,
            readingInkUsesSystemRole: inkIsSystem,
            bands: [],
            ticks: nil,
            center: .init(
                top: configuration.actionText,
                shows: "target",
                fractionDigits: fractionDigits(step: rawStep),
                unit: "",
                caption: caption.map { .text($0, symbol: "thermometer.medium") } ?? .none,
                primaryText: bed.sideAvailable && !bed.isOn ? "OFF" : nil,
                numberStyle: .signedLevel),
            dimmed: configuration.isInactive,
            mirrors: false,
            enabled: edit != nil,
            unavailableText: value.unavailableText,
            accessibilityLabel: value.authoredAccessibilityLabel ?? configuration.readoutAccessibilityLabel,
            accessibilityValue: configuration.readoutAccessibilityValue(for: configuration.targets),
            canShowReadout: bed.sideAvailable)
        return BedTargetPresentation(
            content: content,
            source: .init(
                range: range,
                stoppers: [.init(id: "target", value: target)]))
    }

    private static func isAttached(_ view: UIView) -> Bool {
        view.window != nil && !sequence(first: view as UIView, next: { $0.superview }).contains(where: \.isHidden)
    }

    private static func fractionDigits(step: Double) -> Int {
        var value = abs(step)
        var digits = 0
        while digits < 6, abs(value.rounded() - value) > 1e-9 {
            value *= 10
            digits += 1
        }
        return digits
    }

    private static func reading(_ value: ServerUIBedroomControl, bed: BedSideController) -> String {
        let metric = value.parameter
        let unavailable = value.unavailableText
        let config = bed.config
        if metric == "current-temperature" {
            return bed.currentTemperature.flatMap { BedFormat.temperatureText($0) } ?? unavailable
        }
        let ids = ["loop-temperature": config.pumpLoopTemperatureEntityId, "pump-rpm": config.pumpRpmEntityId,
                   "heart-rate": config.heartRateEntityId, "breathing": config.breathingRateEntityId, "hrv": config.hrvEntityId]
        if metric == "pump-status" {
            let states = [config.pumpClogEntityId, config.pumpStallEntityId].compactMap { bed.store.entity($0).state }
            guard states.count == 2, !states.contains(where: \.isUnavailable) else { return unavailable }
            return (states.contains { $0.state == "on" } ? value.activeLabel : value.inactiveLabel) ?? unavailable
        }
        guard let id = metric.flatMap({ ids[$0] }), let state = bed.store.entity(id).state, !state.isUnavailable else { return unavailable }
        return BedFormat.metricText(state) ?? unavailable
    }

    // MARK: - Wake controls

    private func makeWake(_ value: ServerUIBedroomControl, wake: WakeLightController) -> UIView {
        if value.kind == .wakeSummary {
            refresh = {}
            return UKWakeStatusView(controller: wake, identifier: value.node.id, unavailableText: value.unavailableText)
        }
        if value.kind == .wakeStop {
            if let episode = value.episode {
                let card = UKWakeEpisodeView(controller: wake, stopLabel: value.label, episode: episode,
                                             identifier: value.node.id + ".stop")
                refresh = { [weak card] in card?.refresh() }
                return card
            }
            let button = UKFilledButton(title: value.label, fill: UKDeviceStyle.danger) {
                guard wake.live.available, !wake.stopping, wake.live.episodeRef != nil else { return }
                Task { await wake.endEpisode() }
            }
            refresh = { [weak button] in
                button?.isHidden = wake.snapshot.activeOccurrences.isEmpty
                button?.isEnabled = wake.live.available && !wake.stopping
            }
            return button
        }
        let labels = Dictionary(uniqueKeysWithValues: value.options.map { ($0.value, $0.label) })
        let grid = UKChoiceGrid(title: value.label, options: value.options.map(\.value),
                               label: { labels[$0] ?? $0 }, identifier: value.node.id) { selected in
            guard let minutes = Int(selected), wake.canEdit, wake.live.available, !wake.configurationPending,
                  value.kind != .wakeHold || wake.snapshot.contractVersion >= 6 else { return }
            var next = wake.snapshot.defaults
            if value.kind == .wakeRamp {
                guard next.rampMinutes != minutes else { return }
                next.rampMinutes = minutes
            } else {
                guard next.postWakeHoldMinutes != minutes else { return }
                next.postWakeHoldMinutes = minutes
            }
            Task { await wake.updateDefaults(next) }
        }
        let note = value.showsExplanation ? UKDeviceText.footnote("") : nil
        refresh = { [weak grid, weak note] in
            let defaults = wake.snapshot.defaults
            grid?.show(selection: String(value.kind == .wakeRamp ? defaults.rampMinutes : defaults.postWakeHoldMinutes),
                       isDisabled: !wake.canEdit || !wake.live.available || wake.configurationPending
                        || (value.kind == .wakeHold && wake.snapshot.contractVersion < 6))
            note?.text = WakeLight.postWakeHoldExplanation(contractVersion: wake.snapshot.contractVersion)
        }
        if let note {
            let column = UIStackView(arrangedSubviews: [grid, note])
            column.axis = .vertical
            column.spacing = HassTokens.Spacing.xl
            return column
        }
        return grid
    }

    // MARK: - Retained draft inputs

    private func makeDraft(_ value: ServerUIBedroomControl, draft: ServerUIBedroomDraft,
                           presenter: @escaping () -> UIViewController?,
                           onError: @escaping (UKServerUIRendererError) -> Void) -> UIView {
        func edit(_ bed: (inout BedSideController.AlarmDraft) -> Void, _ wake: (inout WakeLight.Alarm) -> Void) {
            guard !draft.busy else { return }
            switch draft.value {
            case .bed(var alarm): bed(&alarm); draft.update { $0 = .bed(alarm) }
            case .wake(var alarm): wake(&alarm); draft.update { $0 = .wake(alarm) }
            }
        }
        switch value.kind {
        case .feedback:
            let column = UIStackView()
            column.axis = .vertical
            column.spacing = value.parameter == "problems" ? HassTokens.Spacing.s : 0
            var previous: [String]?
            refresh = { [weak column] in
                let messages = value.parameter == "error" ? draft.feedbackError.map { [$0] } ?? []
                    : (draft.dirty || draft.isNew ? draft.problems : [])
                guard previous != messages else { return }
                previous = messages
                column?.ukSetArranged(messages.map {
                    value.parameter == "error" ? UKInlineAlertView($0, severity: .error) : UKInlineAlertView($0)
                })
            }
            return column
        case .bedTarget:
            guard let side = value.parameter.flatMap(BedSide.init(rawValue:)) else {
                return UKServerUIRejected.view("unknown bed side", pointer: "/document/dataSources", onError: onError)
            }
            let line = UKToggleLine(title: value.label, toggle: UISwitch(), identifier: value.node.id)
            line.toggle.addAction(UIAction { [weak line] _ in
                guard let on = line?.toggle.isOn, draft.bedTargets.contains(where: { $0.side == side && $0.available }) else { return }
                edit({ _ in }, {
                    if on && !$0.bedSides.contains(side) { $0.bedSides.append(side) }
                    if !on { $0.bedSides.removeAll { $0 == side } }
                })
            }, for: .valueChanged)
            refresh = { [weak line] in
                let target = draft.bedTargets.first { $0.side == side }
                line?.isHidden = !draft.isNew || target == nil
                line?.toggle.isEnabled = !draft.busy && target?.available == true
                line?.toggle.isOn = Self.wake(draft)?.bedSides.contains(side) == true
            }
            return line
        case .weekdays:
            let spoken = Dictionary(uniqueKeysWithValues: value.options.map { ($0.value, $0.accessibilityLabel ?? $0.label) })
            let picker = UKWeekdayPicker(title: value.label, days: Self.days(draft), choices: value.options.compactMap {
                guard let day = Weekday(rawValue: $0.value) else { return nil }; return (day, $0.label)
            }, identifier: value.node.id, accessibilityLabel: { day, label in spoken[day.rawValue] ?? label }) {
                selected in edit({ $0.days = selected }, { $0.weekdays = selected })
            }
            refresh = { [weak picker] in
                picker?.show(days: Self.days(draft))
                picker?.isUserInteractionEnabled = !draft.busy
                switch draft.value {
                case .bed(let alarm): picker?.isHidden = alarm.lockedDay != nil
                case .wake(let alarm): picker?.isHidden = alarm.kind != .weekly
                }
            }
            return picker
        case .time:
            let picker = UKClockTimeField.make(title: value.label, time: Self.time(draft), identifier: value.node.id) { selected in
                edit({ $0.time = selected }, { $0.localTime = selected })
            }
            refresh = { [weak picker] in
                picker?.isUserInteractionEnabled = !draft.busy
                picker?.picker.date = ClockTimeField.date(Self.time(draft))
            }
            return picker
        case .enabled, .wakeLink:
            let line = UKToggleLine(title: value.label, toggle: UISwitch(), identifier: value.node.id)
            line.toggle.addAction(UIAction { [weak line] _ in
                guard let selected = line?.toggle.isOn else { return }
                edit({ if value.kind == .enabled { $0.enabled = selected } else { $0.wakeLightEnabled = selected } },
                     { $0.enabled = selected })
            }, for: .valueChanged)
            refresh = { [weak line] in
                line?.toggle.isEnabled = !draft.busy
                switch draft.value {
                case .bed(let alarm): line?.toggle.isOn = value.kind == .enabled ? alarm.enabled : alarm.wakeLightEnabled
                case .wake(let alarm): line?.toggle.isOn = alarm.enabled
                }
            }
            return line
        case .name:
            let field = UKOutlinedTextField(placeholder: value.label, text: Self.wake(draft)?.label ?? "", limit: 40, identifier: value.node.id)
            field.onChange = { selected in edit({ _ in }, { $0.label = selected }) }
            refresh = { [weak field] in
                field?.isUserInteractionEnabled = !draft.busy
                if field?.isFirstResponder != true { field?.show(Self.wake(draft)?.label ?? "") }
            }
            return value.showsHeading ? UKBedroomField.labeled(value.label, field: field) : field
        case .alarmKind:
            let labels = Dictionary(uniqueKeysWithValues: value.options.map { ($0.value, $0.label) })
            let choice = UKSegmentedChoice(label: value.label, options: value.options.map(\.value),
                title: { labels[$0] ?? $0 }, selection: Self.wake(draft)?.kind.rawValue ?? "weekly", identifier: value.node.id) { selected in
                    edit({ _ in }, { alarm in
                        guard let kind = WakeLight.Kind(rawValue: selected) else { return }
                        alarm.kind = kind
                        if kind == .once, alarm.date == nil {
                            alarm.date = WakeLight.dateString(Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now)
                        }
                        if kind == .weekly, alarm.weekdays.isEmpty { alarm.weekdays = Weekday.workdays }
                    })
                }
            refresh = { [weak choice] in
                choice?.selection = Self.wake(draft)?.kind.rawValue ?? "weekly"
                choice?.isUserInteractionEnabled = !draft.busy
            }
            return value.showsHeading ? UKBedroomField.labeled(value.label, field: choice) : choice
        case .ramp:
            let labels = Dictionary(uniqueKeysWithValues: value.options.map { ($0.value, $0.label) })
            let grid = UKChoiceGrid(title: value.label, options: value.options.map(\.value),
                                   label: { labels[$0] ?? $0 }, identifier: value.node.id) { selected in
                edit({ _ in }, { alarm in
                    alarm.rampMinutes = Int(selected) ?? alarm.rampMinutes
                })
            }
            refresh = { [weak grid] in
                let alarm = Self.wake(draft)
                grid?.show(selection: String(alarm?.rampMinutes ?? 0),
                           isDisabled: draft.busy)
            }
            return grid
        case .date:
            let picker = UKDatePickerLine(title: value.label, mode: .date,
                date: Self.wake(draft)?.date.flatMap { WakeLight.date($0) } ?? .now, identifier: value.node.id) { selected in
                    edit({ _ in }, { $0.date = WakeLight.dateString(selected) })
                }
            refresh = { [weak picker] in
                picker?.isHidden = Self.wake(draft)?.kind != .once
                picker?.isUserInteractionEnabled = !draft.busy
                picker?.picker.date = Self.wake(draft)?.date.flatMap { WakeLight.date($0) } ?? .now
            }
            return picker
        case .save, .delete, .reload:
            let button: UIControl
            if value.kind == .delete { button = UKFilledButton(title: value.label, fill: UKDeviceStyle.danger) {} }
            else if value.kind == .reload { button = UKBedroomField.reloadButton(title: value.label, identifier: value.node.id) }
            else { button = UKPrimaryButton(value.label) {} }
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button else { return }
                switch value.kind {
                case .save: Task { if await draft.save() { self.completed() } }
                case .reload: _ = draft.reload()
                case .delete:
                    let ticket = draft.value
                    self.confirm(value, source: button, presenter: presenter, alarm: draft.openedWakeAlarm, onError: onError) {
                        Task { if await draft.delete(confirming: ticket) { self.completed() } }
                    }
                default: break
                }
            }, for: .touchUpInside)
            refresh = { [weak button] in
                button?.isEnabled = value.kind == .save ? draft.canSave : value.kind == .delete ? draft.canDelete : !draft.busy
                if value.kind == .reload { button?.isHidden = !draft.needsReload }
                if value.kind == .delete { button?.isHidden = draft.isNew }
                if value.kind == .save { (button as? UKPrimaryButton)?.title = draft.busy ? "Saving…" : value.label }
            }
            return button
        default: return UKServerUIRejected.view("control kind not served by a draft", pointer: "/document/dataSources", onError: onError)
        }
    }

    private static func days(_ draft: ServerUIBedroomDraft) -> [Weekday] {
        switch draft.value { case .bed(let alarm): alarm.days; case .wake(let alarm): alarm.weekdays }
    }
    private static func time(_ draft: ServerUIBedroomDraft) -> String {
        switch draft.value { case .bed(let alarm): alarm.time; case .wake(let alarm): alarm.localTime }
    }
    private static func wake(_ draft: ServerUIBedroomDraft) -> WakeLight.Alarm? {
        if case .wake(let alarm) = draft.value { alarm } else { nil }
    }

    // MARK: - Mandatory native questions

    private func confirm(_ value: ServerUIBedroomControl, source: UIView, presenter: () -> UIViewController?,
                         alarm: WakeLight.Alarm? = nil, onError: (UKServerUIRendererError) -> Void, action: @escaping () -> Void) {
        guard let question = value.confirmation, let host = presenter(), host.presentedViewController == nil else {
            refused(onError); return
        }
        let message: String
        if question.messageFormat != nil {
            guard let alarm else { refused(onError); return }
            message = question.message(for: alarm)
        } else { message = question.message }
        let spec = value.kind == .delete
            ? AlertCopy.delete("Alarm", detail: message.isEmpty ? nil : message)
            : AlertCopy.Spec(
                title: question.title,
                message: message.isEmpty ? nil : message,
                confirm: .init(title: question.confirmLabel, role: .destructive),
                cancel: .init(title: question.cancelLabel, role: .cancel)
            )
        let alert = UIAlertController(title: spec.title, message: spec.message, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: spec.cancel.title, style: .cancel))
        alert.addAction(UIAlertAction(title: spec.confirm.title, style: .destructive) { _ in action() })
        UKPopoverSource.view(source).attach(to: alert.popoverPresentationController, fallback: source)
        host.ukPresent(alert, identifiers: [
            spec.confirm.title: value.node.id + ".confirm",
            spec.cancel.title: value.node.id + ".cancel"
        ])
    }

    private func showScope(_ question: ServerUIBedroomControl.Scope?, bed: BedSideController, source: UIView?,
                           identifier: String, phase: SchedulePhase?, targetOwner: TargetOwner?,
                           presenter: () -> UIViewController?, onError: @escaping (UKServerUIRendererError) -> Void) {
        let ownerID = targetOwner?.id
        guard let question, let request = bed.scopeRequest, bed.canAnswerScope(request, ownerId: ownerID),
              request.fromTarget ? targetOwner != nil : phase == request.phase else {
            dismissScopePresentation()
            return
        }
        if let targetOwner {
            guard let source, let dial = source as? UKDialControlView,
                  ownsTarget(targetOwner, bed: bed, dial: dial) else {
                _ = bed.dismissScope(expecting: request, ownerId: ownerID)
                dismissScopePresentation()
                return
            }
        }
        if presentedScopeRequest != request || presentedScopeOwnerID != ownerID { dismissScopePresentation() }
        guard !scopeVisible,
              let source, Self.isAttached(source), let host = presenter(),
              host.viewIfLoaded?.window != nil, host.presentedViewController == nil else { return }
        scopeVisible = true
        presentedScopeRequest = request
        presentedScopeOwnerID = ownerID
        let alert = UIAlertController(title: question.title, message: question.message(for: request), preferredStyle: .actionSheet)
        for (label, choice) in [(question.tonightLabel, BedTemperatureScope.tonight), (question.allNightsLabel, .allNights)] {
            alert.addAction(UIAlertAction(title: label, style: .default) { [weak self, weak source] _ in
                guard let self, let source, Self.isAttached(source),
                      presentedScopeRequest == request, presentedScopeOwnerID == ownerID else { return }
                if let targetOwner {
                    guard let dial = source as? UKDialControlView, ownsTarget(targetOwner, bed: bed, dial: dial) else {
                        _ = bed.dismissScope(expecting: request, ownerId: ownerID)
                        dismissScopePresentation()
                        refused(onError)
                        return
                    }
                }
                scopeVisible = false
                scopeAlert = nil
                presentedScopeRequest = nil
                presentedScopeOwnerID = nil
                if !bed.chooseScope(choice, expecting: request, ownerId: ownerID) { refused(onError) }
            })
        }
        alert.addAction(UIAlertAction(title: question.cancelLabel, style: .cancel) { [weak self, weak source] _ in
            guard let self, let source, presentedScopeRequest == request,
                  presentedScopeOwnerID == ownerID else { return }
            if let targetOwner {
                guard let dial = source as? UKDialControlView,
                      ownsTarget(targetOwner, bed: bed, dial: dial) else {
                    _ = bed.dismissScope(expecting: request, ownerId: ownerID)
                    dismissScopePresentation()
                    refused(onError)
                    return
                }
            }
            scopeVisible = false
            scopeAlert = nil
            presentedScopeRequest = nil
            presentedScopeOwnerID = nil
            if !bed.dismissScope(expecting: request, ownerId: ownerID) { refused(onError) }
        })
        scopeAlert = alert
        attachScopeSource(source, to: alert.popoverPresentationController)
        host.ukPresent(alert, identifiers: [
            question.tonightLabel: identifier + ".scope.tonight",
            question.allNightsLabel: identifier + ".scope.allNights",
            question.cancelLabel: identifier + ".scope.cancel"
        ])
    }

    private func attachScopeSource(_ source: UIView, to popover: UIPopoverPresentationController?) {
        let dial = source as? UKDialControlView
        if #available(iOS 26.0, *), dial?.traitCollection.preferredContentSizeCategory.isAccessibilityCategory == true {
            return // UIKit's source-free action sheet exposes Cancel and gives the copy more room.
        }
        UKPopoverSource.view(source).attach(to: popover, fallback: source)
        if let dial, let popover {
            popover.sourceRect = Self.scopeHandleAnchor(in: dial) ?? dial.bounds
            popover.delegate = self
        }
    }

    /// Re-evaluate the same question's source after a fold or rotation without re-presenting it.
    func popoverPresentationController(_ popover: UIPopoverPresentationController, willRepositionPopoverTo rect: UnsafeMutablePointer<CGRect>,
                                       in view: AutoreleasingUnsafeMutablePointer<UIView>) {
        guard let scopeAlert, popover.presentedViewController === scopeAlert,
              let dial = popover.sourceView as? UKDialControlView, Self.isAttached(dial) else { return }
        view.pointee = dial
        rect.pointee = Self.scopeHandleAnchor(in: dial) ?? dial.bounds
    }

    private static func scopeHandleAnchor(in dial: UKDialControlView) -> CGRect? {
        guard let window = dial.window, let handle = dial.handleViews["target"], isAttached(handle) else { return nil }
        let safeArea = window.safeAreaLayoutGuide.layoutFrame
        let dialFrame = dial.convert(dial.bounds, to: window)
        let clearance = max(dialFrame.minY - safeArea.minY, safeArea.maxY - dialFrame.maxY)
        // The default contextual question needs 345 pt beside the dial in the measured native presentation.
        guard clearance < 345 || dial.traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { return nil }
        let visible = sequence(first: handle as UIView, next: { $0.superview })
            .filter(\.clipsToBounds)
            .reduce(handle.convert(handle.bounds, to: window).intersection(safeArea)) {
                $0.intersection($1.convert($1.bounds, to: window))
            }
        return visible.isEmpty ? nil : dial.convert(visible, from: window)
    }

    private func dismissScope(ownedBy bed: BedSideController?, ownerID: String?) {
        guard let request = presentedScopeRequest, scopeAlert != nil || scopeVisible else { return }
        guard presentedScopeOwnerID == ownerID else { return }
        if let bed { _ = bed.dismissScope(expecting: request, ownerId: ownerID) }
        dismissScopePresentation()
    }

    private func dismissScopePresentation() {
        let alert = scopeAlert
        scopeAlert = nil
        presentedScopeRequest = nil
        presentedScopeOwnerID = nil
        scopeVisible = false
        alert?.dismiss(animated: false)
    }
}
#endif
