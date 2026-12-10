#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Generic native form host

/// A canonical inset-grouped form, embedded without a second vertical scroll owner.
@MainActor
final class UKServerUIFormView: UIView, UKGridMeasuring, UITextFieldDelegate {
    private(set) var session: (any ServerUIFormSession)?
    private(set) var opening = false
    private(set) var definition: ServerUICompositionDocument.Form?
    private weak var page: UKServerUIPage?
    private var form: UKFormViewController?
    private var controls: [String: UKServerUIFormControl] = [:]
    private var schedules: [String: UKServerUIScheduleFields] = [:]
    private let bag = UKObservationBag()
    private var openTask: Task<Void, Never>?
    private var failure: String?
    private var sizeObservation: NSKeyValueObservation?
    private var confirm: UKSheetConfirmItem?
    private var measuredWidth: CGFloat = 0
    private let forward = UKPrimaryButton("Next") {}
    private let forwardHost = UIView()
    private let scanFooter = UKScanFooterView()
    private var confirmTitle: String?
    /// Bar items are created once per kind and updated in place, so an observation tick never rebuilds the bar.
    private var leaveItem: UIBarButtonItem?
    private var leaveDepth: Bool?
    private var stepBackItem: UIBarButtonItem?
    private var doneItem: UIBarButtonItem?
    private var announcedStatus: String?
    private var chromePending = false
    private var forwardBar: UKPagePinnedBar?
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
    private let scanProduct = UKScanProductHeaderView()
    private let scanReadAgain = UKFormActionRow(title: "Read Expiration Date", ink: UKDesignInk.action, identifier: "scan.readAgain")

    var blocksPublication: Bool { blocksExit || session?.hasChanges == true }
    var blocksExit: Bool {
        guard !opening, !commandPrompt else { return true }
        let allowsBusyExit = session?.isBusy == true && session?.exitWhileBusy != .blocked
        return (saving || session?.isBusy == true) && !allowsBusyExit
    }
    /// An edited draft always asks before it is dropped (modal-sheet rule 15), also while a `.cancel` busy exit
    /// would end in-flight work; only a `.confirm` busy exit asks its own question instead.
    var needsDiscard: Bool {
        guard definition?.selectionOnly == false, session?.hasChanges == true else { return false }
        return busyExitConfirmation == nil
    }
    var busyExitConfirmation: (title: String, message: String)? {
        guard session?.isBusy == true, case let .confirm(title, message)? = session?.exitWhileBusy else { return nil }
        return (title, message)
    }

    init() { super.init(frame: .zero) }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func bind(_ definition: ServerUICompositionDocument.Form, factory: UKServerUIFormFactory, page: UKServerUIPage) {
        self.page = page
        self.factory = factory
        if form == nil {
            let controller = UKFormViewController(context: page.context, embedded: true)
            page.addChild(controller)
            controller.loadViewIfNeeded()
            // The sheet already owns the grouped ground. The content-height form must not draw a second surface over it.
            if page.isSheet { controller.view.backgroundColor = .clear }
            addSubview(controller.view)
            controller.didMove(toParent: page)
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
                identifier: definition.node.id + ".save") { [weak self] in self?.save() }
            confirmTitle = definition.saveLabel
        }
        if session == nil, !opening {
            opening = true
            failure = nil
            render()
            openTask = Task { [weak self] in
                do {
                    let session = try await factory.open()
                    guard !Task.isCancelled else { try session.discard(); return }
                    guard let self else { try session.discard(); return }
                    let groups = session.groups
                    guard Set(groups.map(\.id)).count == groups.count,
                          groups.allSatisfy({ Set($0.fields.map(\.key)).count == $0.fields.count }),
                          groups.flatMap(\.fields).allSatisfy({ factory.fields[$0.key] == $0.control && $0.isValidDescriptor }),
                          (!factory.fields.values.contains(.attachment) || session is any ServerUIAttachmentFormSession),
                          (!factory.fields.values.contains(.scanCamera) || session is UKServerUIScanForm) else {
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
                    self?.failure = error.localizedDescription
                    self?.render()
                    page.renderer?.onError(.init(code: .unavailableSource, pointer: "/document/form"))
                }
            }
        } else { render() }
    }

    var hostsScanCamera: Bool { session is UKServerUIScanForm }

    /// Applies camera geometry synchronously from the page's layout pass.
    func applyScanCameraGeometry() {
        guard hostsScanCamera, let form, let scroller = page?.pageScroll else { return }
        let cameras = controls.values.compactMap { $0.view as? UKServerUIScanCamera }
        guard !cameras.isEmpty else { return }
        form.collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        forwardBar?.layoutChanged()
        let footer = scanFooter.clearanceAnchor
        var changed = false
        for camera in cameras where camera.applyGeometry(in: scroller, before: footer) {
            changed = true
        }
        if changed {
            cameras.forEach { form.remeasureForVisibleRow(containing: $0) }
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
                identifier: definition.node.id + ".save") { [weak self] in self?.save() }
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
        UKDiscardGuard.apply(to: page, hasChanges: !definition.selectionOnly && session?.hasChanges == true, isBusy: blocksExit)
        if let stepped = session as? any ServerUISteppedFormSession {
            let progress = stepped.progress
            page.setNavigationSubtitleOverride(progress.subtitle, for: .form)
            if progress.hasPrevious {
                if stepBackItem == nil {
                    stepBackItem = UKSheetItems.back(hasChanges: false, isEnabled: !blocksExit, presenter: page) { [weak self] in
                        guard let self else { return }
                        do { try (session as? any ServerUISteppedFormSession)?.retreat() } catch { failure = error.localizedDescription }
                        render()
                    }
                }
                stepBackItem?.isEnabled = !blocksExit
                left = stepBackItem.map { [$0] } ?? []
            }
            if !progress.canSubmit { page.navigationItem.rightBarButtonItems = [] }
            if let title = progress.forwardTitle {
                forward.title = title
                forward.isEnabled = progress.forwardEnabled
                forward.action = { [weak self] in
                    do { try stepped.advance() } catch { self?.failure = error.localizedDescription }
                    self?.render()
                }
                if let scan = session as? UKServerUIScanForm {
                    scanFooter.update(model: scan.model, camera: scan.camera, step: scan.model.step)
                    scanFooter.onForward = forward.action
                    scanFooter.onReadExpiry = { Task { await scan.camera.captureExpiry(for: scan.model) } }
                }
                let footer = session is UKServerUIScanForm ? scanFooter : forward
                if !traitCollection.ukIsAccessibilitySize {
                    if footer.superview !== forwardHost {
                        forwardHost.addSubview(footer); footer.ukPin(to: forwardHost)
                    }
                    if forwardBar == nil {
                        let bar = UKPagePinnedBar(bar: forwardHost, edge: .bottom, spacing: HassTokens.Spacing.l, scrollView: page.pageScroll)
                        forwardBar = bar
                        bar.install(in: page)
                    }
                    forwardHost.isHidden = false
                } else {
                    removeForwardBar()
                }
                forwardBar?.layoutChanged()
            } else {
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
        try session?.discard()
        ended = true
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
        var focusField: UITextField?
        var submitOnReturn = false
        if let message = failure ?? session?.error {
            sections.append(.init(id: "error", rows: [.init(id: "error." + message, .custom { UKInlineAlertView(message, severity: .error) })]))
        }
        if session == nil, !opening, let factory, let page {
            sections.append(.init(id: "retry", rows: [.init(id: "retry", .button(title: AlertCopy.tryAgain) { [weak self] in
                self?.bind(definition, factory: factory, page: page)
            })]))
        }
        if opening {
            sections.append(.init(id: "loading", rows: [.init(id: "loading", .custom { UKTodoSpinnerRow(label: "Loading") })]))
        }
        if let session {
            if let inventory = session as? ServerUIInventoryForm { page?.title = inventory.model.title }
            if let header = session.header, let section = UKScanItemViewController.headerSection(header) {
                sections.append(section)
            }
            if let status = session.status {
                sections.append(UKScanItemViewController.statusSection(status))
                if announcedStatus != status.message {
                    announcedStatus = status.message
                    UIAccessibility.post(notification: .announcement, argument: status.message)
                }
            } else {
                announcedStatus = nil
            }
            if let scan = session as? UKServerUIScanForm {
                scanReadAgain.show(title: scan.model.readExpiryTitle, isEnabled: !scan.isBusy && scan.camera.source != .unavailable)
                scanReadAgain.onTap = { [weak self] in
                    guard !scan.isBusy, scan.camera.source != .unavailable else { return }
                    scan.model.readExpiryAgain(); self?.render()
                }
                if scan.model.isProcessing {
                    sections.append(.init(id: "processing", rows: [.init(id: "processing", .clear { UKScanItemViewController.processingView() })]))
                } else if scan.model.step == .review {
                    scanProduct.show(name: scan.model.name, barcode: scan.model.detectedBarcode)
                    sections.append(.init(id: "product", rows: [.init(id: "product", .custom { [scanProduct] in scanProduct })]))
                } else if scan.model.step == .adding {
                    sections.append(UKScanItemViewController.addingSection(model: scan.model))
                }
            }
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
                for field in definition.fields {
                    guard var value = group.fields.first(where: { $0.key == field.key }), value.visible else { continue }
                    value.label = field.label
                    let key = "\(group.id.utf8.count):\(group.id).\(field.key)"
                    if value.control == .weekdays, case .string(let csv) = value.value {
                        let selected = Set(csv.split(separator: ",").map(String.init))
                        for day in DonetickTaskForm.weekdays {
                            rows.append(.init(id: key + "." + day.value,
                                .option(title: day.label, subtitle: nil, swatch: [], isSelected: selected.contains(day.value)) { [weak self] in
                                    guard !session.isBusy, value.enabled else { return }
                                    var next = selected
                                    if !next.insert(day.value).inserted { next.remove(day.value) }
                                    do { try session.set(.string(DonetickTaskForm.weekdays.map(\.value).filter(next.contains).joined(separator: ",")),
                                                         group: group.id, field: field.key) }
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
                                    do { try session.set(.string(option.id), group: group.id, field: field.key) }
                                    catch { self?.failure = error.localizedDescription }
                                    self?.render()
                                }))
                        }
                        continue
                    }
                    let control = controls[key] ?? UKServerUIFormControl(value, identifier: definition.node.id + "." + key,
                        session: session, page: page, report: { [weak self] in self?.failure = $0.localizedDescription; self?.render() }) { [weak self] next in
                        do {
                            if field.key == "prepared", let inventory = session as? ServerUIInventoryForm, let page = self?.page {
                                try inventory.prepared(group: group.id, from: page) { [weak self] in self?.failure = $0.localizedDescription }
                            } else { try session.set(next, group: group.id, field: field.key) }
                            self?.failure = nil
                        } catch { self?.failure = error.localizedDescription }
                        self?.render()
                    }
                    controls[key] = control
                    control.update(value, !session.isBusy && !saving && value.enabled)
                    control.textField?.delegate = self
                    if field.key == presentation?.initialFocus {
                        focusField = control.textField
                        submitOnReturn = presentation?.submitOnReturn == true
                    }
                    if value.control == .scanCamera {
                        rows.append(.init(id: key, .clear { control.view }, measuresInnerView: true))
                    }
                    else { rows.append(.init(id: key, .custom { control.view })) }
                }
                if group.id == "item", let scan = session as? UKServerUIScanForm {
                    if scan.model.step == .barcode {
                        rows.append(.init(id: "scan-again", identifier: "scan.scanAgain",
                            .button(title: scan.model.scanBarcodeTitle) { [weak self] in
                            guard !scan.isBusy else { return }
                            scan.camera.resumeScanning()
                            scan.model.scanBarcodeAgain()
                            self?.render()
                        }))
                    }
                }
                sections.append(.init(id: group.id, header: header, footer: footer, headerStyle: .system, rows: rows))
                if group.id == "quick", session is UKServerUIScanForm {
                    sections.append(.init(id: "read-again", rows: [.init(id: "read-again", .custom { [scanReadAgain] in scanReadAgain })]))
                }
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
            if traitCollection.ukIsAccessibilitySize,
               let stepped = session as? any ServerUISteppedFormSession, stepped.progress.forwardTitle != nil {
                let footer: UIView = session is UKServerUIScanForm ? scanFooter : forward
                sections.append(.init(id: "step-footer", rows: [.init(id: "step-footer", .clear { footer })]))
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
        page?.view.setNeedsLayout()
        if let inventory = session as? ServerUIInventoryForm, inventory.model.isFinished, !finishedNavigation {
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

    private func save() {
        guard !blocksExit, !finishedNavigation, let session, session.canSave, let page,
              (session as? any ServerUISteppedFormSession)?.progress.canSubmit != false else { return }
        saving = true
        page.view.endEditing(true)
        Task { [self] in
            do {
                try await session.save()
                saving = false
                failure = nil
                if !(session is UKServerUIScanForm), let action = definition?.success {
                    finishedNavigation = true
                    page.renderer?.activate(action, from: page)
                }
            } catch {
                saving = false
                failure = session.error ?? error.localizedDescription
                page.renderer?.onError(.init(code: .unavailableSource, pointer: "/document/form"))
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
        MainActor.assumeIsolated {
            do { try session?.discard() }
            catch { NSLog("ServerUI form release failed: %@", String(describing: type(of: error))) }
        }
    }
}

// MARK: - Retained canonical controls

@MainActor
private final class UKServerUIFormControl {
    let view: UIView
    let update: (ServerUIFormValue, Bool) -> Void
    private(set) var textField: UITextField?

    init(_ field: ServerUIFormValue, identifier: String, session: any ServerUIFormSession,
         page: UIViewController?, report: @escaping (any Error) -> Void,
         change: @escaping (ServerUICompositionDocument.LocalValue) -> Void) {
        switch field.control {
        case .scheduleDateTime:
            let control = UKServerUIScheduleFields()
            view = control
            update = { field, enabled in
                do { try control.apply([field], enabled: enabled) { _, seconds in change(.number(seconds)) } }
                catch { report(error) }
            }
        case .text:
            let control = UKTodoTextField(placeholder: field.label, identifier: identifier)
            textField = control
            control.addAction(UIAction { _ in change(.string(control.text ?? "")) }, for: .editingChanged)
            view = control.rowView
            update = { field, enabled in
                if case .string(let value) = field.value, !control.isFirstResponder { control.text = value }
                control.isEnabled = enabled
            }
        case .multiline:
            let control = UKTodoTextView(placeholder: field.label, identifier: identifier, lines: 3...8)
            control.onChange = { change(.string($0)) }
            control.onHeightChange = { [weak control] in control?.ukRemeasureContainers() }
            view = control
            update = { field, enabled in
                if case .string(let value) = field.value, !control.textView.isFirstResponder { control.text = value }
                control.textView.isEditable = enabled
            }
        case .toggle:
            let control = UKFormSwitchRow(title: field.label, identifier: identifier)
            control.onToggle = { change(.boolean($0)) }
            view = control
            update = { field, enabled in
                if case .boolean(let value) = field.value { control.show(isOn: value, isEnabled: enabled) }
            }
        case .number:
            if let scan = session as? UKServerUIScanForm, field.key == "quantity" {
                let control = UKScanQuantityRow()
                control.onChange = { if !scan.isBusy { scan.model.setQuantityText($0) } }
                control.onStep = { if !scan.isBusy { scan.model.setQuantityText(String(Int($0))) } }
                control.onSubmit = { _ = scan.model.validateQuantity() }
                view = control
                update = { _, enabled in control.show(text: scan.model.quantityText); control.isUserInteractionEnabled = enabled }
                break
            }
            let control = UKFormStepperRow(title: field.label, identifier: identifier)
            control.onChange = { change(.number($0)) }
            view = control
            update = { field, enabled in
                if case .number(let value) = field.value, case .number(let min, let max, let step) = field.rule {
                    control.stepper.stepValue = step
                    control.show(current: value, minimum: min, maximum: max, display: InventoryFormat.quantity(value),
                                 isEnabled: enabled, label: field.label)
                }
            }
        case .choice, .options:
            let control = UKTodoPickerRow(title: field.label, identifier: identifier)
            view = control
            update = { field, enabled in
                if case .string(let value) = field.value, case .choice(let options) = field.rule {
                    control.update(options: options.map { .init($0.label, $0.id) }, selected: value) { change(.string($0)) }
                }
                control.isUserInteractionEnabled = enabled
            }
        case .percent:
            let control = UKPercentSliderRow(field.label, value: 0, identifier: identifier) { change(.number($0)) }
            view = control
            update = { field, enabled in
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
            update = { field, enabled in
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
            update = { field, enabled in
                if case .string(let value) = field.value, let date = formatter.date(from: value), control.date != date { control.date = date }
                control.isEnabled = enabled
            }
        case .weekdays:
            view = UKServerUIRejected.view("weekdays control")
            update = { _, _ in }
        case .attachment:
            if let session = session as? any ServerUIAttachmentFormSession, let page {
                let control = UKServerUIAttachments(session: session, page: page, report: report)
                view = control
                update = { _, _ in control.update() }
            } else {
                view = UKServerUIRejected.view("attachment session")
                update = { _, _ in }
                report(UKServerUIRendererError(code: .unavailableSource, pointer: "/document/forms"))
            }
        case .scanCamera:
            guard let session = session as? UKServerUIScanForm else {
                view = UKServerUIRejected.view("scan session")
                update = { _, _ in }
                report(UKServerUIRendererError(code: .unavailableSource, pointer: "/document/forms"))
                break
            }
            let control = UKServerUIScanCamera(session)
            view = control
            update = { _, enabled in control.isUserInteractionEnabled = enabled }
        }
    }
}
#endif
