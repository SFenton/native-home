#if os(iOS)
import HassCore
import HassDesign
import Observation
import UIKit

// MARK: - Canonical domain atom host

@MainActor @Observable
private final class UKDeviceTimerSelection {
    var minutes: Int
    init(_ minutes: Int) { self.minutes = minutes }
}

/// One configured control, not a feature screen. Layout, tabs, collection and draft ownership stay outside.
@MainActor
final class UKServerUIRoomDeviceAtom: UIView, UKGridWrapping {
    private(set) var definition: ServerUIRoomDeviceControl?
    private(set) var source: ServerUIRoomDeviceSource?
    private var humidifierNumber: ServerUIDialHumidifierNumber?
    private var context = UKContext.sheetPlaceholder
    private let content = UIStackView()
    private let feedback = UILabel.uk(.footnote, ink: UKInk.danger)
    private let bag = UKObservationBag()
    private var selection: UKDeviceTimerSelection?
    private var choice: UKSegmentedChoice<String>?
    private var tile: UKGlassTileView?
    private var toggle: UKControllerToggle?
    private var powerButton: UKGreyCapsuleButton?
    private var sectionHeadingHost: UKGridHost?
    private var dial: UKDialControlView?
    private var stepper: UKControllerStepper?
    private var pill: UKDeviceStatusPill?
    private var picker: UKFanTimerPicker?
    private var running: UKFanTimerRunning?
    private var submission: RoomDeviceCommands.Submission?
    private var noticeMessage: String?
    private var noticeAlert: UKInlineAlertView?
    private var noticeFit = UKFitCache()
    private var lastFailure = false
    var onNavigate: ((ServerUICompositionDocument.Action, UIView) -> Void)?
    private lazy var roomClock = UKEverySecond { [weak self] now in self?.refreshRoomTile(at: now) }
    private var roomClockRunning = false

    var hasLocalEdits: Bool {
        (selection?.minutes != definition?.initialMinutes && selection != nil)
            || dial?.isEditing == true
            || dial?.editor.pending.isEmpty == false
    }
    var hasFocusedControl: Bool {
        if containsFirstResponder(self) { return true }
        if let focused = UIAccessibility.focusedElement(using: .notificationVoiceOver) as? UIView { return focused.isDescendant(of: self) }
        return false
    }

    init() {
        super.init(frame: .zero)
        content.axis = .vertical
        content.spacing = HassTokens.Spacing.m
        addSubview(content)
        content.ukPin(to: self)
        feedback.isHidden = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (atom: UKServerUIRoomDeviceAtom, _) in
            atom.refreshSectionHeading()
            atom.ukRemeasureContainers(includingSelf: true)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ definition: ServerUIRoomDeviceControl, source: ServerUIRoomDeviceSource?, context: UKContext) {
        apply(definition, humidifierNumber: nil, source: source, context: context)
    }

    func update(_ projection: ServerUIDialHumidifierNumber, source: ServerUIRoomDeviceSource?, context: UKContext) {
        apply(projection.roomDeviceControl, humidifierNumber: projection, source: source, context: context)
    }

    private func apply(_ definition: ServerUIRoomDeviceControl, humidifierNumber: ServerUIDialHumidifierNumber?,
                       source: ServerUIRoomDeviceSource?, context: UKContext) {
        let changed = self.definition != definition || self.humidifierNumber != humidifierNumber || self.source !== source
        self.definition = definition
        self.humidifierNumber = humidifierNumber
        self.source = source
        self.context = context
        if changed { build(definition) }
        bag.removeAll()
        bag.observe { [weak self] in self?.refresh() }
        if definition.control == .humidifierScheduling, let source, source.schedules != nil, !source.schedulesLoadRequested {
            Task { @MainActor in
                do { try await source.loadSchedulesIfNeeded() }
                catch { NSLog("ServerUI humidifier schedule load rejected") }
            }
        }
    }

    private func build(_ d: ServerUIRoomDeviceControl) {
        selection = nil
        submission = nil
        lastFailure = false
        noticeMessage = nil
        noticeAlert = nil
        noticeFit.invalidate()
        choice = nil; tile = nil; toggle = nil; powerButton = nil; sectionHeadingHost = nil
        dial = nil; stepper = nil; pill = nil; picker = nil
        running?.setRunning(false)
        running = nil
        var views: [UIView] = []
        if d.control.hasOptions, d.control != .fanTimer {
            let labels = Dictionary(uniqueKeysWithValues: d.options.map { ($0.value, $0.label) })
            let boundSource = source
            let choice = UKSegmentedChoice(label: d.node.title, options: d.options.map(\.value), title: { labels[$0] ?? $0 },
                                           selection: nil, identifier: d.node.id) { [weak self] in
                guard let self, self.owns(d, source: boundSource) else { return }
                self.send(.choose($0))
            }
            self.choice = choice
            views = [UKDeviceSection(title: d.node.title, footnote: d.labels.footnote.isEmpty ? nil : d.labels.footnote, content: [choice])]
        } else {
            switch d.control {
            case .fanPower, .fanLock, .fanRoom, .grillDetail:
                let tile = UKGlassTileView(model: UKGlassTileModel(title: d.node.title, symbol: d.icon.drawn, isActive: false, isUnavailable: true, identifier: d.node.id))
                self.tile = tile
                views = [UKGridHost(tile)]
            case .fanTimer:
                if selection == nil { selection = UKDeviceTimerSelection(d.initialMinutes ?? 30) }
                let minutes = d.options.compactMap { Int($0.value) }
                let picker = UKFanTimerPicker(
                    minutes: minutes, labels: Dictionary(uniqueKeysWithValues: zip(minutes, d.options.map(\.label))), identifier: d.node.id,
                    selected: { [weak self] in self?.selection?.minutes ?? d.initialMinutes ?? 30 },
                    canStart: { [weak self] in
                        guard let self, case .fan(let model) = self.source?.controller else { return false }
                        return model.canStartTimer && !self.context.valuesPending && self.source?.hasPendingIntent == false
                    }, title: { minutes in d.options.first { $0.value == String(minutes) }?.actionLabel ?? d.labels.unavailable },
                    footnote: d.labels.footnote, select: { [weak self] in self?.selection?.minutes = $0 },
                    start: { [weak self] in
                        guard let minutes = self?.selection?.minutes else { return }
                        self?.send(.startTimer(minutes))
                    })
                let running = UKFanTimerRunning(
                    identifier: d.node.id, title: d.node.title, clearTitle: d.labels.cancel, unavailableText: d.labels.unavailable,
                    remaining: { [weak self] now in
                        guard case .fan(let model) = self?.source?.controller else { return nil }
                        return model.remainingSeconds(at: now)
                    }, fraction: { [weak self] now in
                        guard case .fan(let model) = self?.source?.controller else { return nil }
                        return model.remainingFraction(at: now)
                    }, available: { [weak self] in
                        guard let self, case .fan(let model) = self.source?.controller else { return false }
                        return model.timerAvailable && self.source?.hasPendingIntent == false
                    }, cancel: { [weak self] in self?.send(.cancelTimer) })
                self.picker = picker
                self.running = running
                views = [UKDeviceSection(title: d.node.title, content: [picker, running])]
            case .humidifierPower:
                let boundSource = source
                if d.presentation == .capsule {
                    let button = UKGreyCapsuleButton(title: d.labels.loading, systemImage: "power", minWidth: 140) { [weak self] in
                        guard let self, self.owns(d, source: boundSource),
                              case .humidifier(let model) = self.source?.controller else { return }
                        self.send(.setOn(!model.powerOn))
                    }
                    if var configuration = button.configuration {
                        configuration.titleLineBreakMode = .byWordWrapping
                        button.configuration = configuration
                    }
                    button.accessibilityIdentifier = d.node.id
                    let host = UIStackView(arrangedSubviews: [button])
                    host.axis = .vertical
                    host.alignment = .center
                    button.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor).isActive = true
                    self.powerButton = button
                    views = [host]
                } else {
                    let toggle = UKControllerToggle(isOn: false) { [weak self] in
                        guard let self, self.owns(d, source: boundSource) else { return }
                        self.send(.setOn($0))
                    }
                    self.toggle = toggle
                    views = [UKToggleLine(title: d.node.title, symbol: d.icon.drawn, toggle: toggle, identifier: d.node.id)]
                }
            case .humidifierDisplay, .humidifierScheduling:
                let boundSource = source
                let toggle = UKControllerToggle(isOn: false) { [weak self] in
                    guard let self, self.owns(d, source: boundSource) else { return }
                    self.send(.setOn($0))
                }
                self.toggle = toggle
                views = [UKToggleLine(title: d.node.title, symbol: d.icon.drawn, toggle: toggle, identifier: d.node.id)]
            case .humidifierMist, .humidifierTarget:
                if case .humidifier(let model) = source?.controller {
                    let boundSource = source
                    let boundProjection = humidifierNumber
                    let dial = UKDialControlView()
                    dial.onCommit = { [weak self, weak dial] commit in
                        guard let dial else { return }
                        let transaction = dial.transaction(for: commit, grouped: true)
                        guard let self, let boundSource,
                              self.definition == d, self.humidifierNumber == boundProjection, self.source === boundSource,
                              Self.isAttached(dial) else {
                            _ = dial.rollBack(transaction)
                            return
                        }
                        guard let value = commit.values[commit.id] else {
                            _ = dial.rollBack(transaction)
                            return
                        }
                        if boundProjection != nil, !value.isFinite || value.rounded() != value {
                            _ = dial.rollBack(transaction)
                            return
                        }
                        if send(.number(value)) { refresh(handingOff: transaction) }
                        else { _ = dial.rollBack(transaction) }
                    }
                    let presentation = dialPresentation(model, d)
                    dial.apply(presentation.content, source: presentation.source)
                    dial.accessibilityIdentifier = d.node.id
                    self.dial = dial
                    views = []
                    if d.presentation == .sectionHeading {
                        let heading = UKPageSectionHeaderView(d.labels.action, inSheet: true)
                        heading.accessibilityElementsHidden = true
                        let host = UKGridHost(heading)
                        host.isHidden = true
                        sectionHeadingHost = host
                        views.append(host)
                    }
                    views.append(dial)
                    if !d.labels.footnote.isEmpty { views.append(UKDeviceText.footnote(d.labels.footnote)) }
                }
            case .humidifierTimer:
                let boundSource = source
                weak var mountedStepper: UKControllerStepper?
                let stepper = UKControllerStepper(value: 0, in: HumidifierController.timerRange, step: HumidifierController.timerStep,
                                                   title: d.node.title, format: { $0 == 0 ? d.labels.off : HumidifierController.formatMinutes($0) }) { [weak self, weak boundSource] in
                    guard let self, let boundSource, let mountedStepper, self.stepper === mountedStepper,
                          self.owns(d, source: boundSource), Self.isAttached(mountedStepper) else { return }
                    self.send(.number(Double($0)))
                }
                mountedStepper = stepper
                stepper.accessibilityIdentifier = d.node.id
                self.stepper = stepper
                views = [stepper]
            case .humidifierInfo:
                let pill = UKDeviceStatusPill(item: .init(title: d.node.title, icon: d.icon.drawn, value: d.labels.loading, tone: .neutral))
                self.pill = pill
                views = [pill]
            default: break
            }
        }
        content.ukSetArranged(d.control == .humidifierFaultNotice ? [] : views + [feedback])
    }

    private func refresh(handingOff transaction: DialControlEditor.Transaction? = nil) {
        guard let d = definition else { return }
        let loading = context.valuesPending
        if d.control == .humidifierFaultNotice {
            refreshFaultNotice(d, loading: loading)
            return
        }
        let pending = source?.hasPendingIntent == true
        isUserInteractionEnabled = (!pending || d.control == .fanRoom) && !loading && source != nil
        var visible = true
        var available = source != nil
        var showUnavailable = true
        var powerStateKnown = true
        var selected: String?
        var on = false
        var text: String?
        var warning: String?
        if let source {
            switch source.controller {
            case .purifier(let model):
                switch d.control {
                case .purifierMode: selected = model.mode; available = !model.modeUnavailable
                case .purifierAuto: selected = model.autoMode; available = !model.autoModeUnavailable; visible = model.showsAutoModes
                case .purifierSpeed: selected = model.percentage; available = !model.fanUnavailable; visible = model.showsSpeeds
                default: available = false
                }
            case .fan(let model):
                switch d.control {
                case .fanPower: on = model.powerOn; available = model.powerAvailable
                case .fanLock: on = model.locked; available = model.lockAvailable
                case .fanRoom: on = model.powerOn; available = model.powerAvailable
                case .fanTimer:
                    picker?.isHidden = model.timerPending
                    running?.isHidden = !model.timerPending
                    running?.setRunning(model.timerPending)
                    available = model.canStartTimer
                default: available = false
                }
            case .grill(let model):
                if let detail = model.config.details.first(where: { $0.entityId == d.detailEntityId }) {
                    let display = model.display(detail)
                    available = !display.isUnavailable
                    on = display.isActive
                    text = detail.isSwitch ? nil : display.value
                } else { available = false }
            case .humidifier(let model):
                func has(_ id: String) -> Bool { !EntityState.isUnavailable(model.commands.entity(id)?.state) }
                let sharedFeedback = d.faultFeedback == .shared
                func requireOutput(_ eligible: Bool) {
                    available = eligible && !model.isBlocked
                    showUnavailable = !sharedFeedback || !eligible || model.isUnavailable
                }
                if !sharedFeedback { warning = d.labels.message(for: model.fault) }
                switch d.control {
                case .humidifierMode:
                    selected = model.mode.rawValue
                    requireOutput(has(model.config.modeEntityId))
                case .humidifierPresets:
                    selected = model.powerOn ? String(model.mistLevel) : nil
                    requireOutput(!model.isSleep && has(model.config.mistLevelEntityId))
                case .humidifierWarm:
                    selected = String(model.warmLevel)
                    requireOutput(!model.isSleep && has(model.config.warmLevelEntityId))
                case .humidifierPower:
                    on = model.powerOn
                    available = model.canTogglePower
                    powerStateKnown = !model.isUnavailable
                    showUnavailable = !sharedFeedback || !powerStateKnown
                case .humidifierDisplay:
                    on = model.displayOn; visible = model.powerOn
                    requireOutput(!model.isSleep && has(model.config.displayEntityId))
                case .humidifierMist, .humidifierTarget:
                    let mist = d.control == .humidifierMist
                    visible = mist || model.mode == .targetHumidity
                    if !mist {
                        if !model.targetHumidityValid { warning = d.labels.invalidTarget }
                        else if model.targetHumidity > 60 { warning = d.labels.highTarget }
                    }
                    let valueID = mist ? model.config.mistLevelEntityId : model.config.targetHumidityEntityId
                    requireOutput(has(valueID))
                    if let dial {
                        var showsPending = false
                        if visible && available && !loading {
                            let ownsValue = submission?.isPending(valueID) == true
                            showsPending = mist
                                ? model.canSetLevel && has(model.config.modeEntityId)
                                    && (submission?.isPending(model.config.powerEntityId) == true || (model.powerOn && ownsValue))
                                : ownsValue
                        }
                        let presentation = dialPresentation(
                            model, d, interactive: available && !pending && !loading, showsPending: showsPending)
                        dial.apply(presentation.content, source: presentation.source, handingOff: transaction)
                    }
                case .humidifierTimer:
                    visible = model.powerOn
                    requireOutput(has(model.config.timerMinutesEntityId))
                    stepper?.show(model.timerMinutes)
                case .humidifierInfo:
                    if let info = d.info {
                        let projection = source.infoItem(info)
                        available = projection != nil
                        var item = projection ?? .init(title: d.node.title, icon: d.icon.drawn, value: d.labels.unavailable, tone: .unavailable)
                        item.title = d.node.title; item.icon = d.icon.drawn
                        if loading { item.value = d.labels.loading; item.tone = .neutral }
                        pill?.update(item)
                        pill?.accessibilityIdentifier = d.node.id
                    }
                case .humidifierScheduling:
                    on = source.schedules?.enabled == true
                    available = source.schedules?.toggleDisabled == false
                default: available = false
                }
            }
        }
        // Keep conditional controls in place during initial load; never flash a success-shaped selection.
        isHidden = !loading && !visible
        refreshSectionHeading(visible: visible, loading: loading)
        choice?.selection = loading ? nil : selected
        choice?.isEnabled = available && !pending && !loading
        toggle?.show(on)
        toggle?.isEnabled = available && !pending && !loading
        if let powerButton {
            powerButton.setTitle(loading ? d.labels.loading
                : !powerStateKnown ? d.labels.unavailable
                    : on ? d.labels.off : d.labels.on)
            powerButton.isEnabled = available && !pending && !loading
        }
        stepper?.isEnabled = available && !pending && !loading
        let failed = submission?.isFailed == true
        if d.control == .fanRoom {
            refreshRoomTile(at: Date())
            updateRoomClock()
        } else if let tile {
            let reading: Bool
            if case .grill(let model) = source?.controller { reading = model.config.details.first { $0.entityId == d.detailEntityId }?.isSwitch != true }
            else { reading = false }
            let phase: TileActionSpec.Phase = !available || loading ? .unavailable : pending ? .inFlight : .ready
            let spec = TileActionSpec(id: "device", verb: on ? d.labels.off : d.labels.on, symbol: d.icon.drawn, isOn: on,
                                      phase: phase, feedback: .optimistic, isError: failed)
            let value = loading ? d.labels.loading : failed ? d.labels.failed : !available ? d.labels.unavailable : text ?? (on ? d.labels.on : d.labels.off)
            var model = UKGlassTileModel(title: d.node.title, subtitle: value, symbol: d.icon.drawn, family: family(d.family),
                                        isActive: on, isUnavailable: !available || loading, isError: failed,
                                        kind: reading ? .state : .toggle, identifier: d.node.id, announcesFailure: false)
            // Only a resolved non-switch detail supplies text. Speak its authored offline subtitle.
            if text != nil, !available, !loading, !failed { model.spokenValue = value }
            if !reading { model.behavior = .perform("device"); model.actions = [spec].items }
            model.reapplyGeneration = context.store.reapplyGeneration
            tile.configure(model, environment: UKTileEnvironment(context: context), animated: window != nil,
                           perform: { [weak self] _ in self?.send(.setOn(!on)) })
        }
        let message = loading ? d.labels.loading : failed ? d.labels.failed
            : warning ?? (!available && showUnavailable ? d.labels.unavailable : nil)
        feedback.text = message
        feedback.textColor = failed || warning != nil ? UKInk.danger : UKDesignInk.secondary
        feedback.isHidden = message == nil
        if failed && !lastFailure { UIAccessibility.post(notification: .announcement, argument: "\(d.node.title), \(d.labels.failed)") }
        lastFailure = failed
        ukRemeasureContainers(includingSelf: true)
    }

    private func refreshFaultNotice(_ d: ServerUIRoomDeviceControl, loading: Bool) {
        let message = loading ? nil : d.labels.message(for: source?.humidifierFault)
        isUserInteractionEnabled = false
        isHidden = message == nil
        guard noticeMessage != message else { return }
        noticeMessage = message
        let alert = message.map { UKInlineAlertView($0, symbol: d.icon.drawn, alignment: .top) }
        alert?.accessibilityIdentifier = d.node.id
        noticeAlert = alert
        noticeFit.invalidate()
        content.ukSetArranged(alert.map { [$0] } ?? [])
        ukRemeasureContainers(includingSelf: true)
    }

    private func refreshSectionHeading(visible: Bool? = nil, loading: Bool? = nil) {
        guard let sectionHeadingHost, definition?.presentation == .sectionHeading else { return }
        let shown: Bool
        if let visible {
            shown = visible
        } else if case .humidifier(let model) = source?.controller {
            shown = model.mode == .targetHumidity
        } else {
            shown = false
        }
        sectionHeadingHost.isHidden = (loading ?? context.valuesPending)
            || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            || !shown
    }

    private func refreshRoomTile(at now: Date) {
        guard let d = definition, d.control == .fanRoom, let rail = d.fanRail, let tile, case .fan(let model) = source?.controller else { return }
        let loading = context.valuesPending
        let text: String
        if loading { text = d.labels.loading }
        else if model.commandFailed { text = d.labels.failed }
        else if !model.powerAvailable { text = d.labels.unavailable }
        else if !model.powerOn { text = d.labels.off }
        else if let seconds = model.remainingSeconds(at: now), seconds > 0 {
            text = "\(d.labels.action) \(BathroomFanController.formatRemaining(seconds))"
        } else { text = d.labels.on }
        var ordered = model.railSpecs
        if rail.order.first == "power" { ordered.reverse() }
        let specs = ordered.map { original in
            var spec = original.with(phase: loading ? .unavailable : source?.hasPendingIntent == true ? .inFlight : original.phase)
            if spec.id == "power" {
                spec.symbol = rail.powerIcon.drawn
                spec.verb = model.powerOn ? rail.powerOff : rail.powerOn
            } else if spec.id == "lock" {
                spec.symbol = model.locked ? rail.lockedIcon.drawn : rail.unlockedIcon.drawn
                spec.verb = model.locked ? rail.unlock : rail.lock
            }
            return spec
        }
        var spoken = [loading ? d.labels.loading : model.powerOn ? d.labels.on : d.labels.off]
        if !loading, model.powerOn, let seconds = model.remainingSeconds(at: now), seconds > 0 {
            spoken.append("\(d.labels.action) \(BathroomFanController.spokenCountdown(seconds))")
        }
        if !loading, model.lockAvailable, model.locked { spoken.append(rail.locked) }
        var tileModel = UKGlassTileModel(title: d.node.title, subtitle: text, symbol: d.icon.drawn, family: family(d.family),
                                         isActive: model.powerOn, isUnavailable: !model.powerAvailable || loading,
                                         isError: model.commandFailed, behavior: .navigate, actions: specs.items,
                                         identifier: d.node.id, spokenValue: !model.powerAvailable ? d.labels.unavailable : spoken.joined(separator: ", "),
                                         announcesFailure: false)
        tileModel.stateCandidates = [d.labels.on, d.labels.off, d.labels.failed, d.labels.unavailable, d.labels.loading]
        tileModel.reapplyGeneration = context.store.reapplyGeneration
        tile.configure(tileModel, environment: UKTileEnvironment(context: context), animated: window != nil,
                       action: { [weak self, weak tile] in
            guard let self, let tile, let action = self.definition?.navigationAction else { return }
            self.onNavigate?(action, tile)
        }, perform: { [weak self] id in
            guard let self else { return }
            do {
                guard let source = self.source, !self.context.valuesPending else { throw ServerUIRoomDeviceSource.Failure.unavailable }
                if id == "power" { self.submission = try source.perform(.fanPower, intent: .setOn(!model.powerOn)) }
                else if id == "lock" { self.submission = try source.perform(.fanLock, intent: .setOn(!model.locked)) }
                else { throw ServerUIRoomDeviceSource.Failure.invalidIntent }
            } catch {
                self.feedback.text = d.labels.failed
                self.feedback.isHidden = false
                UIAccessibility.post(notification: .announcement, argument: "\(d.node.title), \(d.labels.failed)")
                NSLog("ServerUI fan rail intent rejected")
            }
        })
    }

    private func updateRoomClock() {
        let shouldRun: Bool
        if definition?.control == .fanRoom, case .fan(let model) = source?.controller { shouldRun = window != nil && model.showsCountdown }
        else { shouldRun = false }
        if shouldRun != roomClockRunning {
            roomClockRunning = shouldRun
            roomClock.setRunning(shouldRun)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateRoomClock()
    }

    private struct DialPresentation {
        let content: UKDialControlContent
        let source: DialControlMath.Input
    }

    private func dialPresentation(_ model: HumidifierController, _ d: ServerUIRoomDeviceControl,
                                  interactive: Bool = false, showsPending: Bool = false) -> DialPresentation {
        var configuration = d.control == .humidifierMist
            ? HumidifierDials.mist(model, title: d.node.title, actionLabel: d.labels.action, handleLabel: d.node.title,
                                  offText: d.labels.off, sleepText: d.labels.sleep)
            : HumidifierDials.target(model, title: d.node.title, actionLabel: d.labels.action, handleLabel: d.node.title)
        configuration.isInteractive = interactive && (d.control != .humidifierMist || model.canSetLevel)
        let stopperValue: Double?
        switch configuration.targets {
        case let .single(value)?: stopperValue = value
        default: stopperValue = nil
        }
        let style = configuration.valueStyle
        let ink = style.map { UIColor(dial: $0.tint) } ?? UIColor(HassTokens.RGB.Ink.secondary)
        let stopper = UKDialControlContent.Stopper(
            id: "value",
            label: style?.handleLabel ?? d.node.title,
            spokenValue: style.map {
                $0.spokenUnit.isEmpty ? "{value}" : "{value} \($0.spokenUnit)"
            },
            ink: ink,
            trail: .none,
            trailInk: nil)
        let caption: UKDialControlContent.Caption = configuration.caption(for: configuration.targets)
            .map { .text($0) } ?? .none
        let content = UKDialControlContent(
            nodeID: d.node.id,
            title: configuration.title,
            size: d.control == .humidifierMist ? .modal : .compact,
            stoppers: [stopper],
            reading: configuration.current,
            readingInk: ink,
            bands: style?.trails.map {
                .init(from: $0.from, to: $0.to, ink: UIColor(dial: $0.tint))
            } ?? [],
            ticks: nil,
            center: .init(
                top: configuration.actionText,
                shows: "value",
                fractionDigits: 0,
                unit: configuration.primaryUnit ?? "",
                caption: caption,
                primaryText: configuration.primaryValueOverride
                    ?? (configuration.isUnavailable ? "--" : nil),
                numeralEmphasis: d.control == .humidifierTarget ? .prominent : .standard),
            dimmed: configuration.isInactive,
            mirrors: false,
            enabled: configuration.acceptsInput,
            unavailableText: d.labels.unavailable,
            accessibilityLabel: configuration.readoutAccessibilityLabel,
            accessibilityValue: configuration.readoutAccessibilityValue(for: configuration.targets),
            pendingStopperIDs: showsPending ? [stopper.id] : [])
        return DialPresentation(
            content: content,
            source: .init(
                range: .init(min: configuration.min, max: configuration.max, step: configuration.step),
                stoppers: [.init(id: "value", value: stopperValue)]))
    }

    private static func isAttached(_ view: UIView) -> Bool {
        view.window != nil && !sequence(first: view as UIView, next: { $0.superview }).contains(where: \.isHidden)
    }

    @discardableResult
    private func send(_ intent: ServerUIRoomDeviceSource.Intent) -> Bool {
        guard let d = definition else { return false }
        do {
            guard !context.valuesPending, let source else { throw ServerUIRoomDeviceSource.Failure.unavailable }
            submission = try source.perform(d.control, intent: intent, detailEntityId: d.detailEntityId)
            return true
        } catch {
            feedback.text = d.labels.failed
            feedback.isHidden = false
            UIAccessibility.post(notification: .announcement, argument: "\(d.node.title), \(d.labels.failed)")
            NSLog("ServerUI room-device intent rejected")
            return false
        }
    }

    private func owns(_ definition: ServerUIRoomDeviceControl, source: ServerUIRoomDeviceSource?) -> Bool {
        self.definition == definition && self.source === source
    }

    private func family(_ family: ServerUIRoomDeviceControl.Family) -> ColorFamily? {
        switch family {
        case .neutral: nil
        case .air: .air
        case .security: .securityHome
        case .cooking: .cooking
        case .water: .water
        }
    }

    private func containsFirstResponder(_ view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains { containsFirstResponder($0) }
    }

    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        if definition?.control == .humidifierFaultNotice {
            guard let noticeAlert else { return 0 }
            let category = traitCollection.preferredContentSizeCategory
            let weight = traitCollection.legibilityWeight
            if let height = noticeFit.height(forWidth: width, category: category, weight: weight) { return height }
            let token = noticeFit.token
            let height = noticeAlert.fittedHeight(forWidth: width)
            noticeFit.store(height, width: width, category: category, weight: weight, since: token)
            return height
        }
        choice?.prepareMenu(forWidth: width)
        return ceil(content.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                                                   withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
    }
}
#endif
