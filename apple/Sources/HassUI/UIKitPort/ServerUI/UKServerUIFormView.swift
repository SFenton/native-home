#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Form accessibility announcements

/// A test sink for status announcements; production always forwards to VoiceOver.
@MainActor
enum UKFormAnnouncements {
    static var sink: ((String) -> Void)?

    static func announce(_ message: String) {
        if let sink { sink(message) } else { UIAccessibility.post(notification: .announcement, argument: message) }
    }
}

// MARK: - Generic native form host

/// A canonical inset-grouped form, embedded without a second vertical scroll owner.
@MainActor
final class UKServerUIFormView: UIView, UKGridMeasuring, UITextFieldDelegate {
    nonisolated(unsafe) private(set) var session: (any ServerUIFormSession)?
    private(set) var opening = false
    private(set) var definition: ServerUICompositionDocument.Form?
    private weak var page: UKServerUIPage?
    private weak var standaloneParent: UIViewController?
    private var form: UKFormViewController?
    private var controls: [String: UKServerUIFormControl] = [:]
    private var schedules: [String: UKServerUIScheduleFields] = [:]
    private let bag = UKObservationBag()
    private var openTask: Task<Void, Never>?
    private var failure: String?
    private var unavailableMessage: String?
    private var sizeObservation: NSKeyValueObservation?
    private var confirm: UKSheetConfirmItem?
    private var measuredWidth: CGFloat = 0
    private let forward = UKPrimaryButton("Next") {}
    private let forwardHost = UIView()
    private var confirmTitle: String?
    /// Bar items are created once per kind and updated in place, so an observation tick never rebuilds the bar.
    private var leaveItem: UIBarButtonItem?
    private var leaveDepth: Bool?
    private var stepBackItem: UIBarButtonItem?
    private var doneItem: UIBarButtonItem?
    private var announcedStatus: String?
    private var chromePending = false
    private var forwardBar: UKPagePinnedBar?
    private weak var cameraFooterAnchor: UIView?
    private var factory: UKServerUIFormFactory?
    private var finishedNavigation = false
    private var ended = false
    private var commandPrompt = false
    private var saving = false
    private var reportedAmbiguousPresentation = false
    private var attemptedInitialFocus = false
    private var focusQueued = false
    private weak var initialField: UITextField?
    private weak var returnField: UITextField?

    var blocksPublication: Bool { blocksExit || session?.hasChanges == true }
    var blocksExit: Bool {
        guard !ended else { return false }
        guard !opening, !commandPrompt else { return true }
        let allowsBusyExit = session?.isBusy == true && session?.exitWhileBusy != .blocked
        return (saving || session?.isBusy == true) && !allowsBusyExit
    }
    /// A save (or another operation nobody may leave) is running, as opposed to the form still opening or asking something.
    var isSaving: Bool { !ended && !opening && !commandPrompt && blocksExit }
    /// The form is still here with the reason its last save or operation failed.
    var showsFailure: Bool { !ended && !blocksExit && session != nil && (failure ?? session?.error) != nil }
    /// An edited draft always asks before it is dropped (modal-sheet rule 15), also while a `.cancel` busy exit
    /// would end in-flight work; only a `.confirm` busy exit asks its own question instead.
    var needsDiscard: Bool {
        guard !ended, definition?.selectionOnly == false, session?.hasChanges == true,
              session?.confirmsDiscard != false else { return false }
        return busyExitConfirmation == nil
    }
    var busyExitConfirmation: (title: String, message: String, confirmLabel: String)? {
        guard !ended, session?.isBusy == true,
              case let .confirm(title, message, confirmLabel)? = session?.exitWhileBusy else { return nil }
        return (title, message, confirmLabel)
    }

    init() {
        super.init(frame: .zero)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (form: UKServerUIFormView, _) in
            form.render()
            form.page?.refreshChrome()
        }
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopCameras() }
    }

    func bind(_ definition: ServerUICompositionDocument.Form, factory: UKServerUIFormFactory, page: UKServerUIPage) {
        bind(definition, factory: factory, page: page, parent: page, context: page.context)
    }

    func bind(_ definition: ServerUICompositionDocument.Form, factory: UKServerUIFormFactory, parent: UIViewController, context: UKContext) {
        bind(definition, factory: factory, page: nil, parent: parent, context: context)
    }

    private func bind(_ definition: ServerUICompositionDocument.Form, factory: UKServerUIFormFactory, page: UKServerUIPage?,
                      parent: UIViewController, context: UKContext) {
        self.page = page
        standaloneParent = page == nil ? parent : nil
        self.factory = factory
        if form == nil {
            let controller = UKFormViewController(context: context, embedded: true)
            parent.addChild(controller)
            controller.loadViewIfNeeded()
            // The sheet already owns the grouped ground. The content-height form must not draw a second surface over it.
            if page?.isSheet == true { controller.view.backgroundColor = .clear }
            addSubview(controller.view)
            controller.didMove(toParent: parent)
            controller.collectionView.isScrollEnabled = false
            controller.collectionView.contentInsetAdjustmentBehavior = .never
            form = controller
            sizeObservation = controller.collectionView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, let collection = self.form?.collectionView else { return }
                    let height = collection.contentSize.height
                    guard height.isFinite else { return }
                    let target = max(1, ceil(height))
                    guard abs(self.bounds.height - target) > 0.5 / max(1, self.traitCollection.displayScale) else { return }
                    self.ukRemeasureContainers(includingSelf: true)
                } }
            }
        }
        let changed = self.definition != definition
        self.definition = definition
        if confirm == nil || changed {
            confirm = UKSheetConfirmItem(definition.saveLabel, isEnabled: false, busyTitle: "Saving",
                identifier: (session as? any UKServerUIFormSessionViews)?.confirmationIdentifier
                    ?? definition.node.id + ".save") { [weak self] in self?.save() }
            confirmTitle = definition.saveLabel
        }
        if session == nil, !opening {
            opening = true
            failure = nil
            unavailableMessage = nil
            render()
            openTask = Task { [weak self] in
                do {
                    let session = try await factory.open()
                    guard !Task.isCancelled else { try session.discard(); return }
                    guard let self else { try session.discard(); return }
                    let groups = session.groups
                    let sessionViews = session as? any UKServerUIFormSessionViews
                    guard Set(groups.map(\.id)).count == groups.count,
                          groups.allSatisfy({ Set($0.fields.map(\.key)).count == $0.fields.count }),
                          groups.flatMap(\.fields).allSatisfy { field in
                              (sessionViews?.isValidDescriptor(field) ?? field.isValidDescriptor)
                                  && (factory.fields[field.key] == field.control || sessionViews?.canRender(field) == true)
                          },
                          (!factory.fields.values.contains(.attachment) || session is any ServerUIAttachmentFormSession) else {
                        try session.discard()
                        throw ServerUIRecordFailure.invalidField
                    }
                    self.session = session
                    self.opening = false
                    self.bag.observe(track: { [weak self] in
                        guard let session = self?.session else { return }
                        _ = session.groups
                        _ = session.hasChanges
                        _ = session.isBusy
                        _ = session.canSave
                        _ = session.error
                        _ = session.header
                        _ = session.status
                        _ = session.saveLabelOverride
                        if let stepped = session as? any ServerUISteppedFormSession { _ = stepped.progress }
                    }, apply: { [weak self] in self?.render(tracked: true) })
                } catch {
                    self?.opening = false
                    if case let ServerUIRecordFailure.unavailable(message) = error {
                        self?.unavailableMessage = message
                        self?.failure = nil
                    } else {
                        self?.failure = error.localizedDescription
                    }
                    self?.render()
                    page?.renderer?.onError(.init(code: .unavailableSource, pointer: "/document/form"))
                }
            }
        } else { render() }
    }

    /// Exposes the in-place update count to hosted performance assertions.
    func retainedControlUpdateCount(_ identifier: String) -> Int? {
        controls[identifier]?.updateCount
    }

    func control(_ identifier: String) -> UKServerUIFormControl? { controls[identifier] }

    var hostsCamera: Bool {
        // The session is authoritative even before the queued observation removes a retained row from the collection.
        session?.groups.contains { $0.fields.contains { $0.visible && $0.control == .camera } } == true
    }

    /// Applies camera geometry synchronously from the page's layout pass.
    func applyCameraGeometry() {
        guard hostsCamera, let form, let scroller = page?.pageScroll else { return }
        let cameras = controls.values.compactMap { control -> (view: UIView, host: any UKFormCameraGeometryHost)? in
            guard control.view.window != nil, !control.view.isHidden, control.view.alpha > 0,
                  let host = control.view as? any UKFormCameraGeometryHost else { return nil }
            return (control.view, host)
        }
        guard !cameras.isEmpty else { return }
        form.collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        forwardBar?.layoutChanged()
        let footer = cameraFooterAnchor
        var changed = false
        for camera in cameras where camera.host.applyGeometry(in: scroller, before: footer) {
            changed = true
        }
        if changed {
            cameras.forEach { form.remeasureForVisibleRow(containing: $0.view) }
            form.collectionView.collectionViewLayout.invalidateLayout()
            form.collectionView.setNeedsLayout()
            ukRemeasureContainers(includingSelf: true)
            page?.view.setNeedsLayout()
        }
    }

    func applyChrome() {
        guard let page, let definition else { return }
        let title = session?.saveLabelOverride ?? definition.saveLabel
        if confirmTitle != title {
            confirmTitle = title
            confirm = UKSheetConfirmItem(title, isEnabled: false, busyTitle: "Saving",
                identifier: (session as? any UKServerUIFormSessionViews)?.confirmationIdentifier
                    ?? definition.node.id + ".save") { [weak self] in self?.save() }
        }
        page.navigationItem.hidesBackButton = true
        page.navigationController?.interactivePopGestureRecognizer?.isEnabled = !blocksPublication
        let leave = { [weak self, weak page] in
            guard let self, let page else { return }
            page.renderer?.activate(page.depth > 0 ? .back : .dismiss(scope: .currentModal), from: page)
            _ = self
        }
        let pushed = page.depth > 0
        if leaveItem == nil || leaveDepth != pushed {
            leaveDepth = pushed
            leaveItem = pushed
                ? UKSheetItems.back(hasChanges: false, isEnabled: !blocksExit, presenter: page, action: leave)
                : UKSheetItems.cancel(isEnabled: !blocksExit, action: leave)
        }
        leaveItem?.isEnabled = !blocksExit
        var left: [UIBarButtonItem] = leaveItem.map { [$0] } ?? []
        confirm?.update(isEnabled: session?.canSave == true && !blocksExit, isBusy: session?.isBusy == true)
        page.navigationItem.rightBarButtonItems = confirm.map { [$0.barButtonItem] } ?? []
        UKDiscardGuard.apply(to: page,
            hasChanges: (!definition.selectionOnly && session?.hasChanges == true && session?.confirmsDiscard != false)
                || session?.guardsInteractiveDismissal == true,
            isBusy: blocksExit)
        if let stepped = session as? any ServerUISteppedFormSession {
            let progress = stepped.progress
            page.setNavigationSubtitleOverride(progress.subtitle, for: .form)
            if progress.hasPrevious {
                if stepBackItem == nil {
                    stepBackItem = UKSheetItems.back(
                        identifier: (session as? any UKServerUIFormSessionViews)?.backIdentifier ?? "sheet.back",
                        hasChanges: false, isEnabled: true, presenter: page
                    ) { [weak self] in
                        guard let self else { return }
                        if self.session?.isBusy == true,
                           (self.session as? any UKServerUIFormSessionViews)?.backWhileBusyExits == true {
                            self.page?.renderer?.activate(.dismiss(scope: .currentModal), from: page)
                        } else {
                            do { try (self.session as? any ServerUISteppedFormSession)?.retreat() }
                            catch { self.failure = error.localizedDescription }
                            self.render()
                        }
                    }
                }
                stepBackItem?.isEnabled = true
                left = stepBackItem.map { [$0] } ?? []
            }
            page.navigationItem.rightBarButtonItems = progress.canSubmit ? confirm.map { [$0.barButtonItem] } ?? [] : []
            if let title = progress.forwardTitle {
                forward.title = title
                forward.isEnabled = progress.forwardEnabled
                forward.action = { [weak self] in
                    do { try stepped.advance() } catch { self?.failure = error.localizedDescription }
                    self?.render()
                }
            }
            if let footer = activeFooter() {
                cameraFooterAnchor = footer.clearanceAnchor
                if !usesInlineStepFooter {
                    for child in forwardHost.subviews where child !== footer.view { child.removeFromSuperview() }
                    if footer.view.superview !== forwardHost {
                        forwardHost.addSubview(footer.view)
                        footer.view.ukPin(to: forwardHost)
                    }
                    if forwardBar == nil {
                        let bar = UKPagePinnedBar(bar: forwardHost, edge: .bottom, spacing: HassTokens.Spacing.l,
                                                  scrollView: page.pageScroll)
                        forwardBar = bar
                        bar.install(in: page)
                    }
                    forwardHost.isHidden = false
                    page.view.bringSubviewToFront(forwardHost)
                } else {
                    removeForwardBar()
                }
                forwardBar?.layoutChanged()
            } else {
                cameraFooterAnchor = nil
                removeForwardBar()
            }
        } else if let subtitle = definition.presentation?.subtitle {
            page.setNavigationSubtitleOverride(subtitle, for: .form)
        } else {
            page.removeNavigationSubtitleOverride(for: .form)
        }
        if let stepped = session as? any ServerUISteppedFormSession,
           stepped.progress.completionTitle != nil, !stepped.isBusy {
            left = []
            if doneItem == nil {
                doneItem = UKSheetItems.close(
                    identifier: stepped.progress.completionIdentifier ?? definition.node.id + ".done") { [weak page] in
                    guard let page else { return }
                    page.renderer?.activate(definition.success ?? .dismiss(scope: .currentModal), from: page)
                }
            }
            doneItem?.accessibilityLabel = stepped.progress.completionTitle
            page.navigationItem.rightBarButtonItems = doneItem.map { [$0] } ?? []
        }
        let columns = page.parent as? UKColumnsViewController
        if columns != nil { left = [] }
        setLeft(left, on: page.navigationItem)
        columns?.pageStateChanged()
    }

    private var usesInlineStepFooter: Bool {
        (traitCollection.ukIsAccessibilitySize || page?.traitCollection.ukIsAccessibilitySize == true)
            && (session as? any UKServerUIFormSessionViews)?.pinsFooterAtAccessibilitySizes != true
    }

    private func activeFooter() -> (view: UIView, clearanceAnchor: UIView)? {
        guard let session, let stepped = session as? any ServerUISteppedFormSession else { return nil }
        if let views = session as? any UKServerUIFormSessionViews {
            if let custom = views.footerView(forwardAction: forward.action) { return custom }
            if views.ownsStepFooter { return nil }
        }
        guard stepped.progress.forwardTitle != nil else { return nil }
        return (forward, forward)
    }

    private func removeForwardBar() {
        forwardHost.isHidden = true
        guard let forwardBar else { return }
        forwardBar.follow(nil)
        forwardBar.removeMaterial()
        forwardHost.removeFromSuperview()
        if self.forwardBar != nil { page?.additionalSafeAreaInsets.bottom = 0 }
        self.forwardBar = nil
    }

    /// Assigns the leading items only when the set changed, so UIKit keeps the same item instances between ticks.
    private func setLeft(_ items: [UIBarButtonItem], on item: UINavigationItem) {
        guard (item.leftBarButtonItems ?? []) != items else { return }
        item.leftBarButtonItems = items
    }

    /// Chrome is refreshed one turn after an observation tick, outside the tracked closure, so what chrome reads is not tracked.
    private func scheduleChrome() {
        guard !chromePending else { return }
        chromePending = true
        DispatchQueue.main.async { [weak self] in
            self?.chromePending = false
            self?.page?.refreshChrome()
        }
    }

    func discard() throws {
        guard !blocksExit else { throw ServerUIRecordFailure.busy }
        stopCameras()
        try session?.discard()
        ended = true
    }

    private func stopCameras() {
        for control in controls.values {
            (control.view as? any UKFormCameraControl)?.stopCamera()
        }
    }

    func reopenIfNeeded() {
        guard ended, !opening, let definition, let factory, let page else { return }
        ended = false
        finishedNavigation = false
        session = nil
        controls = [:]
        bag.removeAll()
        bind(definition, factory: factory, page: page)
    }

    private func render(tracked: Bool = false) {
        guard let definition, let form else { return }
        var sections: [UKFormSection] = []
        var visibleControlKeys = Set<String>()
        var focusField: UITextField?
        var submitOnReturn = false
        if let message = unavailableMessage {
            sections.append(.init(id: "unavailable", rows: [.init(id: "unavailable", .clear {
                let state = UKStateMessageView(symbol: "exclamationmark.triangle", title: "Form Unavailable",
                                               message: message, identifier: "content-unavailable")
                state.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
                return state
            })]))
        } else if let message = failure ?? session?.error {
            sections.append(.init(id: "error", rows: [.init(id: "error." + message, .custom { UKInlineAlertView(message, severity: .error) })]))
        }
        if unavailableMessage == nil, session == nil, !opening, let factory, let page {
            sections.append(.init(id: "retry", rows: [.init(id: "retry", .button(title: AlertCopy.tryAgain) { [weak self] in
                self?.bind(definition, factory: factory, page: page)
            })]))
        }
        if opening {
            sections.append(.init(id: "loading", rows: [.init(id: "loading", .custom { UKTodoSpinnerRow(label: "Loading") })]))
        }
        if let session {
            if let inventory = session as? ServerUIInventoryForm { page?.title = inventory.model.title }
            if let header = session.header, let section = UKFormChromeSections.header(header) {
                sections.append(section)
            }
            if let status = session.status {
                sections.append(UKFormChromeSections.status(status))
                if announcedStatus != status.message {
                    announcedStatus = status.message
                    UKFormAnnouncements.announce(status.message)
                }
            } else {
                announcedStatus = nil
            }
            sections.append(contentsOf: (session as? any UKServerUIFormSessionViews)?.leadingSections { [weak self] in self?.render() } ?? [])
            let groups = session.groups
            let presentation = groups.count == 1 ? definition.presentation : nil
            if groups.count > 1, definition.presentation?.requiresSingleGroup == true, !reportedAmbiguousPresentation {
                reportedAmbiguousPresentation = true
                DispatchQueue.main.async { [weak page] in
                    page?.renderer?.onError(.init(code: .unavailableSource, pointer: "/document/form/props/presentation"))
                }
            }
            for group in groups {
                var rows: [UKFormRow] = []
                let visible = group.fields.filter(\.visible)
                let header = presentation?.sectionHeader ?? (group.title.isEmpty ? nil : group.title)
                let footer = presentation?.sectionFooter ?? (group.footer.isEmpty ? nil : group.footer)
                if !visible.isEmpty, visible.allSatisfy({ $0.control == .scheduleDateTime }) {
                    let schedule = schedules[group.id] ?? UKServerUIScheduleFields()
                    schedules[group.id] = schedule
                    do {
                        try schedule.apply(visible.map { value in
                            var value = value
                            value.label = definition.fields.first { $0.key == value.key }?.label ?? value.label
                            return value
                        }, enabled: !session.isBusy) { [weak self] key, seconds in
                            do { try session.set(.number(seconds), group: group.id, field: key) }
                            catch { self?.failure = error.localizedDescription }
                            self?.render()
                        }
                    } catch {
                        let message = error.localizedDescription
                        failure = message
                        sections.append(.init(id: group.id + ".error",
                            rows: [.init(id: group.id + ".error", .custom { UKInlineAlertView(message, severity: .error) })]))
                        continue
                    }
                    sections.append(.init(id: group.id, header: header, footer: footer, rows: [.init(id: group.id, .clear { schedule })]))
                    continue
                }
                for original in group.fields where original.visible {
                    var value = original
                    value.label = definition.fields.first { $0.key == value.key }?.label ?? value.label
                    let key = "\(group.id.utf8.count):\(group.id).\(value.key)"
                    if value.control == .weekdays, case .string(let csv) = value.value {
                        let selected = Set(csv.split(separator: ",").map(String.init))
                        for day in [Weekday.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday] {
                            rows.append(.init(id: key + "." + day.rawValue,
                                .option(title: day.label, subtitle: nil, swatch: [], isSelected: selected.contains(day.rawValue)) { [weak self] in
                                    guard !session.isBusy, value.enabled else { return }
                                    var next = selected
                                    if !next.insert(day.rawValue).inserted { next.remove(day.rawValue) }
                                    do { try session.set(.string([Weekday.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday].map(\.rawValue).filter(next.contains).joined(separator: ",")),
                                                         group: group.id, field: value.key) }
                                    catch { self?.failure = error.localizedDescription }
                                    self?.render()
                                }))
                        }
                        continue
                    }
                    if value.control == .options, case .choice(let options) = value.rule {
                        for option in options {
                            rows.append(.init(id: key + "." + option.id, identifier: definition.node.id + "." + key + "." + option.id,
                                .option(title: option.label, subtitle: value.optionDetails[option.id], swatch: [],
                                        isSelected: value.value == .string(option.id)) { [weak self] in
                                    guard !session.isBusy, value.enabled else { return }
                                    do { try session.set(.string(option.id), group: group.id, field: value.key) }
                                    catch { self?.failure = error.localizedDescription }
                                    self?.render()
                                }))
                        }
                        continue
                    }
                    let identifier = (session as? any UKServerUIFormSessionViews)?.fieldIdentifier(value)
                        ?? definition.node.id + "." + key
                    let controlKey = identifier
                    let control = controls[controlKey] ?? UKServerUIFormControls.make(
                        value, identifier: identifier, session: session, page: page,
                        report: { [weak self] in self?.failure = $0.localizedDescription; self?.render() }
                    ) { [weak self] next in
                        do {
                            if value.key == "prepared", let inventory = session as? ServerUIInventoryForm, let page = self?.page {
                                try inventory.prepared(group: group.id, from: page) { [weak self] in self?.failure = $0.localizedDescription }
                            } else { try session.set(next, group: group.id, field: value.key) }
                            self?.failure = nil
                        } catch { self?.failure = error.localizedDescription }
                        self?.render()
                    }
                    controls[controlKey] = control
                    visibleControlKeys.insert(controlKey)
                    control.update(value, !session.isBusy && !saving && value.enabled)
                    control.textField?.delegate = self
                    if value.key == presentation?.initialFocus {
                        focusField = control.textField
                        submitOnReturn = presentation?.submitOnReturn == true
                    }
                    if control.measuresInnerView || value.control == .camera {
                        rows.append(.init(id: controlKey, .clear { control.view }, measuresInnerView: true))
                    }
                    else { rows.append(.init(id: controlKey, .custom { control.view })) }
                }
                rows.append(contentsOf: (session as? any UKServerUIFormSessionViews)?.trailingRows(forGroup: group.id) { [weak self] in self?.render() } ?? [])
                sections.append(.init(id: group.id, header: header, footer: footer, headerStyle: .system, rows: rows))
                sections.append(contentsOf: (session as? any UKServerUIFormSessionViews)?.trailingSections(afterGroup: group.id) { [weak self] in self?.render() } ?? [])
                if let inventory = session as? ServerUIInventoryForm,
                   inventory.model.batches.first(where: { $0.key == group.id })?.addressable == true {
                    sections.append(.init(id: "delete." + group.id,
                        footer: "Deleting asks first and applies at once. It is not part of Save.",
                        rows: [.init(id: "delete." + group.id, .button(title: "Delete") { [weak self] in
                            guard let self, let page else { return }
                            do { try inventory.delete(group: group.id, from: page, source: self) { [weak self] in self?.failure = $0.localizedDescription } }
                            catch { failure = error.localizedDescription; render() }
                        })]))
                }
            }
            if session.canReset {
                sections.append(.init(id: "reset", rows: [.init(id: "reset", .button(title: session.resetLabel) { [weak self] in
                    do { try session.reset() } catch { self?.failure = error.localizedDescription }
                    self?.render()
                })]))
            }
            if !finishedNavigation, let deletable = session as? any ServerUIDeletableFormSession, let deletion = deletable.deletion {
                sections.append(.init(id: "delete-record", rows: [.init(id: "delete-record", .custom { [weak self] in
                    let row = UKTodoButtonRow(title: deletion.title, ink: UKDesignInk.danger, identifier: definition.node.id + ".delete") {
                        self?.delete(deletable, deletion: deletion)
                    }
                    row.isEnabled = !session.isBusy && self?.commandPrompt != true
                    return row
                })]))
            }
            if usesInlineStepFooter, let footer = activeFooter() {
                sections.append(.init(id: "step-footer", rows: [.init(id: "step-footer", .clear { footer.view })]))
            }
        }
        initialField = focusField
        let submitField = submitOnReturn ? focusField : nil
        if returnField !== submitField {
            returnField?.delegate = nil
            returnField?.returnKeyType = .default
            returnField = submitField
            submitField?.returnKeyType = .done
            submitField?.delegate = self
        }
        form.setSections(sections, animated: false)
        for (controlKey, control) in controls {
            (control.view as? any UKFormCameraControl)?.setRowVisible(visibleControlKeys.contains(controlKey))
        }
        page?.view.setNeedsLayout()
        if let inventory = session as? ServerUIInventoryForm, inventory.model.isFinished, !finishedNavigation {
            finishedNavigation = true
            Task { [weak self] in
                guard let self, let page else { return }
                page.renderer?.activate(definition.success ?? .dismiss(scope: .currentModal), from: page)
            }
        } else if let flowSession = session as? UKServerUIFormFlowSession, flowSession.dismissesOnSave, !finishedNavigation {
            finishedNavigation = true
            Task { [weak self] in
                guard let self, let page else { return }
                page.renderer?.activate(definition.success ?? .dismiss(scope: .currentModal), from: page)
            }
        }
        if tracked { scheduleChrome() } else { page?.refreshChrome() }
        ukRemeasureContainers(includingSelf: true)
        requestInitialFocus()
    }

    /// Waits for the page to appear and the provider's text field to be mounted and enabled.
    func requestInitialFocus() {
        guard !attemptedInitialFocus, !focusQueued, let page, page.formAppearanceIsSettled, session != nil else { return }
        guard definition?.presentation?.initialFocus != nil, !UIAccessibility.isVoiceOverRunning else {
            attemptedInitialFocus = true
            return
        }
        guard let field = initialField, field.isEnabled, field.window != nil, !field.bounds.isEmpty else { return }
        focusQueued = true
        DispatchQueue.main.async { [weak self, weak field] in
            guard let self else { return }
            focusQueued = false
            guard let page = self.page, page.formAppearanceIsSettled, page.presentedViewController == nil, let field,
                  field === initialField, field.isEnabled, let window = field.window, !field.bounds.isEmpty else { return }
            attemptedInitialFocus = true
            func hasFirstResponder(_ view: UIView) -> Bool {
                view.isFirstResponder || view.subviews.contains(where: hasFirstResponder)
            }
            guard !UIAccessibility.isVoiceOverRunning, !hasFirstResponder(window) else { return }
            field.becomeFirstResponder()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard textField === returnField else {
            textField.resignFirstResponder()
            return false
        }
        save()
        return false
    }

    /// Saves the draft; also the seam a hosted test presses Save through.
    func save() {
        guard !blocksExit, !finishedNavigation, let session, session.canSave, let parent = page ?? standaloneParent,
              (session as? any ServerUISteppedFormSession)?.progress.canSubmit != false else { return }
        saving = true
        parent.view.endEditing(true)
        Task { [self] in
            do {
                try await session.save()
                saving = false
                failure = nil
                if session.dismissesOnSave,
                   let page, let action = definition?.success ?? (session is UKServerUIFormFlowSession ? .dismiss(scope: .currentModal) : nil) {
                    finishedNavigation = true
                    page.renderer?.activate(action, from: page)
                }
            } catch {
                saving = false
                failure = session.error ?? error.localizedDescription
                page?.renderer?.onError(.init(code: .unavailableSource, pointer: "/document/form"))
            }
            render()
        }
    }

    private func delete(_ session: any ServerUIDeletableFormSession, deletion: ServerUIFormDeletion) {
        guard !blocksExit, let page else { return }
        commandPrompt = true
        render()
        UKServerUIRecordPrompts.confirm(AlertCopy.delete(deletion.noun, named: deletion.name), from: page, source: self,
            cancel: { [weak self] in self?.commandPrompt = false; self?.render() },
            submit: { [self] in
                commandPrompt = false
                try await session.delete()
                finishedNavigation = true
                if let action = definition?.success { page.renderer?.activate(action, from: page) }
                render()
            }, report: { [weak self] in self?.commandPrompt = false; self?.failure = $0.localizedDescription; self?.render() })
    }

    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        guard let form, width > 0 else { return 1 }
        if measuredWidth != width {
            measuredWidth = width
            form.view.frame = CGRect(x: 0, y: 0, width: width, height: max(1, form.collectionView.contentSize.height))
            form.collectionView.collectionViewLayout.invalidateLayout()
        }
        form.view.layoutIfNeeded()
        return max(1, ceil(form.collectionView.collectionViewLayout.collectionViewContentSize.height))
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }
    override func layoutSubviews() {
        super.layoutSubviews()
        form?.view.frame = bounds
        forwardBar?.layoutChanged()
        requestInitialFocus()
    }

    func detach() {
        openTask?.cancel()
        stopCameras()
        bag.removeAll()
        page?.removeNavigationSubtitleOverride(for: .form)
        do { try session?.discard() }
        catch { page?.renderer?.onError(.init(code: .interactionBlocked, pointer: "/document/form")) }
        removeForwardBar()
        form?.willMove(toParent: nil)
        form?.view.removeFromSuperview()
        form?.removeFromParent()
        form = nil
    }

    deinit {
        guard let session else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { Self.discardReleased(session) }
        } else {
            Task { @MainActor in Self.discardReleased(session) }
        }
    }

    private static func discardReleased(_ session: any ServerUIFormSession) {
        do { try session.discard() }
        catch { NSLog("ServerUI form release failed: %@", String(describing: type(of: error))) }
    }
}

// MARK: - Retained canonical controls

@MainActor
final class UKServerUIFormControl {
    let view: UIView
    private let applyUpdate: (ServerUIFormValue, Bool) -> Void
    let measuresInnerView: Bool
    private(set) var textField: UITextField?
    private let updatesOnEveryRender: Bool
    private var renderedField: ServerUIFormValue?
    private var renderedEnabled: Bool?
    private(set) var updateCount = 0

    init(view: UIView, measuresInnerView: Bool = false, updatesOnEveryRender: Bool = false,
         update: @escaping (ServerUIFormValue, Bool) -> Void) {
        self.view = view
        applyUpdate = update
        self.measuresInnerView = measuresInnerView
        self.updatesOnEveryRender = updatesOnEveryRender
    }

    init(_ field: ServerUIFormValue, identifier: String, session: any ServerUIFormSession,
         page: UIViewController?, report: @escaping (any Error) -> Void,
         change: @escaping (ServerUICompositionDocument.LocalValue) -> Void) {
        measuresInnerView = false
        updatesOnEveryRender = field.control == .attachment
        switch field.control {
        case .scheduleDateTime:
            let control = UKServerUIScheduleFields()
            view = control
            applyUpdate = { field, enabled in
                do { try control.apply([field], enabled: enabled) { _, seconds in change(.number(seconds)) } }
                catch { report(error) }
            }
        case .text:
            let control = UKTodoTextField(placeholder: field.label, identifier: identifier)
            textField = control
            control.addAction(UIAction { _ in change(.string(control.text ?? "")) }, for: .editingChanged)
            view = control.rowView
            applyUpdate = { field, enabled in
                if case .string(let value) = field.value, !control.isFirstResponder { control.text = value }
                control.isEnabled = enabled
            }
        case .multiline:
            let control = UKTodoTextView(placeholder: field.label, identifier: identifier, lines: 3...8)
            control.onChange = { change(.string($0)) }
            control.onHeightChange = { [weak control] in control?.ukRemeasureContainers() }
            view = control
            applyUpdate = { field, enabled in
                if case .string(let value) = field.value, !control.textView.isFirstResponder { control.text = value }
                control.textView.isEditable = enabled
            }
        case .toggle:
            let control = UKFormSwitchRow(title: field.label, identifier: identifier)
            control.onToggle = { change(.boolean($0)) }
            view = control
            applyUpdate = { field, enabled in
                if case .boolean(let value) = field.value { control.show(isOn: value, isEnabled: enabled) }
            }
        case .number:
            let control = UKFormStepperRow(title: field.label, identifier: identifier)
            control.onChange = { change(.number($0)) }
            view = control
            applyUpdate = { field, enabled in
                if case .number(let value) = field.value, case .number(let min, let max, let step) = field.rule {
                    control.stepper.stepValue = step
                    control.show(current: value, minimum: min, maximum: max, display: InventoryFormat.quantity(value),
                                 isEnabled: enabled, label: field.label)
                }
            }
        case .choice, .options:
            let control = UKTodoPickerRow(title: field.label, identifier: identifier)
            view = control
            applyUpdate = { field, enabled in
                if case .string(let value) = field.value, case .choice(let options) = field.rule {
                    control.update(options: options.map { .init($0.label, $0.id) }, selected: value) { change(.string($0)) }
                }
                control.isUserInteractionEnabled = enabled
            }
        case .percent:
            let control = UKValueSliderRow(field.label, value: 0, identifier: identifier) { change(.number($0)) }
            view = control
            applyUpdate = { field, enabled in
                if case .number(let value) = field.value { control.value = value }
                control.isEnabled = enabled
            }
        case .segmented:
            let options: [ServerUICompositionDocument.LocalField.Option]
            if case .choice(let values) = field.rule { options = values } else { options = [] }
            let selected: String
            if case .string(let value) = field.value { selected = value } else { selected = "" }
            let control = UKSegmentedChoice(label: field.label, options: options.map(\.id),
                title: { id in options.first(where: { $0.id == id })?.label ?? id },
                selection: selected, identifier: identifier) { change(.string($0)) }
            view = control
            applyUpdate = { field, enabled in
                if case .string(let value) = field.value { control.selection = value }
                control.isEnabled = enabled
            }
        case .date, .time:
            let control = UIDatePicker()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = field.control == .date ? "yyyy-MM-dd" : "HH:mm"
            control.datePickerMode = field.control == .date ? .date : .time
            control.preferredDatePickerStyle = .compact
            control.accessibilityLabel = field.label; control.accessibilityIdentifier = identifier
            control.addAction(UIAction { _ in change(.string(formatter.string(from: control.date))) }, for: .valueChanged)
            view = UKTodoLabeledRow(title: field.label, trailing: control)
            applyUpdate = { field, enabled in
                if case .string(let value) = field.value, let date = formatter.date(from: value), control.date != date { control.date = date }
                control.isEnabled = enabled
            }
        case .weekdays:
            view = UKServerUIRejected.view("weekdays control")
            applyUpdate = { _, _ in }
        case .attachment:
            if let session = session as? any ServerUIAttachmentFormSession, let page {
                let control = UKAdminTodoAttachments(session: session, page: page, report: report)
                view = control
                applyUpdate = { _, _ in control.update() }
            } else {
                view = UKServerUIRejected.view("attachment session")
                applyUpdate = { _, _ in }
                report(UKServerUIRendererError(code: .unavailableSource, pointer: "/document/forms"))
            }
        case .camera:
            view = UKServerUIRejected.view("camera session")
            applyUpdate = { _, _ in }
            report(UKServerUIRendererError(code: .unavailableSource, pointer: "/document/forms"))
        }
    }

    /// Applies only changed presentation state unless the control reads live session expressions directly.
    func update(_ field: ServerUIFormValue, _ enabled: Bool) {
        guard updatesOnEveryRender || renderedField != field || renderedEnabled != enabled else { return }
        renderedField = field
        renderedEnabled = enabled
        updateCount += 1
        applyUpdate(field, enabled)
    }

}


// MARK: - Form control registry

/// Resolves session-owned controls before the canonical generic form controls.
@MainActor
enum UKServerUIFormControls {
    static func make(_ field: ServerUIFormValue, identifier: String, session: any ServerUIFormSession,
                     page: UIViewController?, report: @escaping (any Error) -> Void,
                     change: @escaping (ServerUICompositionDocument.LocalValue) -> Void) -> UKServerUIFormControl {
        if let control = (session as? any UKServerUIFormSessionViews)?.control(
            for: field, identifier: identifier, report: report
        ) { return control }
        return UKServerUIFormControl(field, identifier: identifier, session: session, page: page,
                                     report: report, change: change)
    }
}
#endif
