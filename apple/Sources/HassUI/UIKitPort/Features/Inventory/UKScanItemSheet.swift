#if os(iOS)
import AVFoundation
import HassCore
import HassDesign
import UIKit

final class UKScanItemViewController: UKFormViewController {
    private let model: ScanItemModel
    private let camera: ScanCameraController
    private let onAdded: () -> Void
    private var reportedAdd = false
    private var cameraTask: Task<Void, Never>?
    private var cameraKey = ""
    private var lastLookup: ScanItemModel.LookupStatus = .idle
    private var lastExpiry: ScanItemModel.ExpiryStatus = .idle
    private var confirmItem: UKSheetConfirmItem?
    private var confirmTitle = ""
    private var busyCancelItem: UIBarButtonItem?

    // Rows made once and kept (a form reload would replace a control in use).
    private let finder: UKScanViewfinder
    private lazy var cameraColumn = UKScanCameraColumn(finder: finder)
    private let nameRow = UKFormFieldRow(title: "Name", placeholder: "Product Name", identifier: "scan.name", accessibilityLabel: "Product name")
    private let quantityRow = UKScanQuantityRow()
    private let hasExpiryRow = UKFormSwitchRow(title: "Expiration Date", identifier: "scan.hasExpiry")
    private let expiryDateRow = UKFormDateRow(title: "Expires", identifier: "scan.expiry", accessibilityLabel: "Expiration date")
    private let preparedRow = UKFormSwitchRow(title: "Prepared Food", identifier: "scan.prepared", actionOnly: true)
    private let scanAgain = UKFormActionRow(title: "Scan Barcode", ink: UKDesignInk.action, identifier: "scan.scanAgain")
    private let readAgain = UKFormActionRow(title: "Read Expiration Date", ink: UKDesignInk.action, identifier: "scan.readAgain")
    private let productHeader = UKScanProductHeaderView()
    private let footer = UKScanFooterView()
    private let footerHost = UIView()
    private var footerBar: UKPagePinnedBar?
    var scanGeometryFinder: UKScanViewfinder { finder }
    var scanGeometryFooterAnchor: UIView { footer.clearanceAnchor }

    init(model: ScanItemModel, camera: ScanCameraController, context: UKContext, onAdded: @escaping () -> Void) {
        self.model = model
        self.camera = camera
        self.onAdded = onAdded
        finder = UKScanViewfinder(symbol: "barcode.viewfinder", label: "Live item scan camera feed", step: .barcode)
        super.init(context: context)
        finder.onGeometryNeedsUpdate = { [weak self] in self?.cameraGeometryChanged() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: View

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        registerForTraitChanges([
            UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self, UITraitPreferredContentSizeCategory.self,
        ]) {
            (controller: UKScanItemViewController, _) in
            controller.cameraGeometryChanged()
            controller.render()
        }
        // The step's buttons are the page's pinned bar: the form scrolls under it (soft bottom edge) and clears it, never clipping at it.
        footerHost.translatesAutoresizingMaskIntoConstraints = false
        pinFooter()
        wireRows()
        // Track every stored observable property of `ScanItemModel` that `render()` reads; a new one is not re-rendered until added here.
        bag.observe(track: { [model] in
            _ = model.step
            _ = model.barcodeCameraHidden
            _ = model.expiryCameraHidden
            _ = model.cameraStatus
            _ = model.lookupStatus
            _ = model.detectedBarcode
            _ = model.expiryStatus
            _ = model.hasSuccessfulExpiryRead
            _ = model.isProcessing
            _ = model.name
            _ = model.brand
            _ = model.quantityText
            _ = model.quantityError
            _ = model.location
            _ = model.locationStatus
            _ = model.expiryDate
            _ = model.preparedFood
            _ = model.addStatus
        }, apply: { [weak self] in self?.render() })
        bag.observe { [weak self] in self?.syncCamera() }
        #if DEBUG
        // FENTON_SCAN_AUTOSIMULATE=1 reads the simulated barcode a moment after the sheet opens (screenshots, crash repros).
        if ProcessInfo.processInfo.environment["FENTON_SCAN_AUTOSIMULATE"] == "1" {
            Task { [model, camera] in
                try? await Task.sleep(for: .seconds(2))
                await camera.simulate(on: model)
            }
        }
        #endif
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let modal = navigationController as? UKHassModalController
        modal?.onAttemptToDismiss = { [weak self] in self?.requestClose() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true || view.window == nil { camera.stop() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        footerBar?.layoutChanged()
        if finder.applyGeometry(in: collectionView, before: footer.clearanceAnchor) {
            remeasureForVisibleRow(containing: cameraColumn)
            collectionView.collectionViewLayout.invalidateLayout()
            collectionView.setNeedsLayout()
        }
    }

    private func cameraGeometryChanged() {
        view.setNeedsLayout()
    }

    deinit { MainActor.assumeIsolated { camera.stop() } }

    /// The step's buttons in the bar under the form (they join the form's last row at accessibility sizes and come back after).
    private func pinFooter() {
        guard footer.superview !== footerHost else { return }
        footer.translatesAutoresizingMaskIntoConstraints = false
        footerHost.addSubview(footer)
        NSLayoutConstraint.activate([
            footer.topAnchor.constraint(equalTo: footerHost.topAnchor, constant: HassTokens.Spacing.s),
            footer.bottomAnchor.constraint(equalTo: footerHost.bottomAnchor, constant: -HassTokens.Spacing.s),
            footer.leadingAnchor.constraint(equalTo: footerHost.leadingAnchor, constant: HassTokens.Spacing.l),
            footer.trailingAnchor.constraint(equalTo: footerHost.trailingAnchor, constant: -HassTokens.Spacing.l),
        ])
    }

    /// The rows' callbacks into the model.
    private func wireRows() {
        nameRow.onChange = { [model] text in model.setName(text) }
        quantityRow.onChange = { [model] text in model.setQuantityText(text) }
        quantityRow.onStep = { [model] value in model.setQuantityText(String(Int(value))) }
        quantityRow.onSubmit = { [model] in _ = model.validateQuantity() }
        hasExpiryRow.onToggle = { [model] on in
            model.setExpiryDate(on ? model.calendar.isoString(model.calendar.today) : "")
        }
        expiryDateRow.onChange = { [model] date in model.setExpiryDate(model.calendar.isoString(date)) }
        preparedRow.onToggle = { [model] _ in model.togglePreparedFood() }
        scanAgain.addAction(UIAction { [weak self, model, camera] _ in
            camera.resumeScanning()
            model.scanBarcodeAgain()
        }, for: .touchUpInside)
        readAgain.addAction(UIAction { [model] _ in model.readExpiryAgain() }, for: .touchUpInside)
        finder.onSimulate = { [model, camera] in Task { await camera.simulate(on: model) } }
        footer.onForward = { [model] in
            switch model.step {
            case .barcode: model.goToExpiryStep()
            case .expiry: model.goToReviewStep()
            default: break
            }
        }
        footer.onReadExpiry = { [model, camera] in Task { await camera.captureExpiry(for: model) } }
    }

    // MARK: Camera

    /// `.task(id: CameraKey(step:, wanted:))`: starts the camera the step wants, or stops it.
    private func syncCamera() {
        let key = "\(model.step.rawValue)|\(model.wantedCamera?.rawValue ?? "-")"
        guard key != cameraKey else { return }
        cameraKey = key
        cameraTask?.cancel()
        cameraTask = Task { [model, camera] in await camera.sync(with: model) }
    }

    // MARK: Render

    private var isAccessibilityLayout: Bool { traitCollection.ukIsAccessibilitySize }

    private func render() {
        let step = model.step
        collectionView?.accessibilityIdentifier = "scan.\(step.rawValue)"
        collectionView?.accessibilityLabel = model.subtitle
        showHaptics()
        if model.addStatus == .added, !reportedAdd {
            reportedAdd = true
            onAdded()
        }

        // Row state.
        nameRow.show(model.name)
        quantityRow.show(text: model.quantityText)
        hasExpiryRow.show(isOn: !model.expiryDate.isEmpty)
        expiryDateRow.show(date: model.calendar.date(fromISO: model.expiryDate) ?? model.calendar.today,
                           note: model.hasSuccessfulExpiryRead ? "Read from the package" : nil)
        preparedRow.show(isOn: model.preparedFood)
        scanAgain.show(title: model.scanBarcodeTitle)
        readAgain.show(title: model.readExpiryTitle, isEnabled: camera.source != .unavailable)
        productHeader.show(name: model.name, barcode: model.detectedBarcode)
        finder.update(model: model, camera: camera)
        finder.onManual = step == .barcode ? { [model] in model.enterNameManually() }
            : { [model] in model.enterExpiryManually() }
        cameraColumn.showManual(
            title: step == .barcode ? "Manually Enter Name" : "Manually Enter Expiration Date",
            identifier: step == .barcode ? "scan.manualName" : "scan.manualExpiry"
        ) { [finder] in finder.onManual() }

        // The step's buttons: pinned below the form, or (accessibility sizes) at the end of it.
        let showsFooter = !model.isProcessing && (step == .barcode || step == .expiry)
        footer.update(model: model, camera: camera, step: step)
        let pinned = showsFooter && !isAccessibilityLayout
        if pinned {
            pinFooter()
            footerHost.isHidden = false
            if footerBar == nil {
                footerBar = UKPagePinnedBar(bar: footerHost, scrollView: collectionView, barMaterial: true)
                footerBar?.install(in: self)
            } else {
                footerBar?.follow(collectionView)
            }
        } else {
            footerHost.isHidden = true
            footerBar?.follow(nil)
            footerBar?.removeMaterial()
            footerHost.removeFromSuperview()
            if footerBar != nil { additionalSafeAreaInsets.bottom = 0 }
            footerBar = nil
        }
        footerBar?.layoutChanged()
        view.setNeedsLayout()

        setSections(sections(showsFooterInForm: showsFooter && isAccessibilityLayout), animated: false)
        updateBar()
    }

    private func showHaptics() {
        // A read lands without a sound or a look at the screen, so it is felt (owner, 2026-10-24).
        if model.lookupStatus != lastLookup {
            lastLookup = model.lookupStatus
            switch lastLookup {
            case .found: UKTapFeedback.confirmation()
            case .failed: UKTapFeedback.failure()
            default: break
            }
        }
        if model.expiryStatus != lastExpiry {
            lastExpiry = model.expiryStatus
            switch lastExpiry {
            case .found: UKTapFeedback.confirmation()
            case .failed: UKTapFeedback.failure()
            default: break
            }
        }
    }

    // MARK: Sections

    private func sections(showsFooterInForm: Bool) -> [UKFormSection] {
        var sections: [UKFormSection] = [Self.headerSection(model: model)].compactMap { $0 }
        if model.isProcessing {
            sections.append(UKFormSection(id: "processing", rows: [UKFormRow(id: "processing", .clear { Self.processingView() })]))

        } else {
            switch model.step {
            case .barcode: sections.append(contentsOf: barcodeSections())
            case .expiry: sections.append(contentsOf: expirySections())
            case .review: sections.append(contentsOf: reviewSections())
            case .adding:
                sections.append(Self.addingSection(model: model))

            }
        }
        // At accessibility sizes the step's buttons scroll with the form: pinned, they took about 40% of the iPhone screen.
        if showsFooterInForm {
            sections.append(UKFormSection(id: "footer", rows: [UKFormRow(id: "footer", .clear { [footer] in footer })]))
        }
        return sections
    }

    /// The step's instructions, led by its subtitle where the system can't draw one under the title.
    static func headerSection(model: ScanItemModel) -> UKFormSection? {
        headerSection(.init(subtitle: model.subtitle,
                            instructions: (!model.instructions.isEmpty && !model.isProcessing) ? model.instructions : nil))
    }

    /// Provider-owned step copy rendered by the shared form host.
    static func headerSection(_ header: ServerUIFormHeader) -> UKFormSection? {
        let subtitle = SheetSubtitle.isShown ? nil : header.subtitle
        let instructions = header.instructions
        let key = "\(subtitle ?? "")|\(instructions ?? "")"
        guard subtitle != nil || instructions != nil else { return nil }
        return UKFormSection(id: "header", rows: [UKFormRow(id: "header-\(key)", .clear {
            let column = UIStackView()
            column.axis = .vertical
            column.spacing = HassTokens.Spacing.xs
            if let subtitle {
                let label = UILabel.uk(.subheadline, weight: .semibold, ink: UKDesignInk.secondary)
                label.text = subtitle
                label.accessibilityIdentifier = "scan.subtitle"
                column.addArrangedSubview(label)
            }
            if let instructions {
                let label = UILabel.uk(.body, ink: UKDesignInk.secondary)
                let paragraph = NSMutableParagraphStyle()
                paragraph.paragraphSpacing = 8
                label.attributedText = NSAttributedString(string: instructions, attributes: [.paragraphStyle: paragraph])
                column.addArrangedSubview(label)
            }
            let inset = UKScanInset(column, horizontal: HassTokens.Spacing.l, vertical: HassTokens.Spacing.s)
            inset.isAccessibilityElement = true
            inset.accessibilityLabel = [subtitle, instructions].compactMap { $0 }.joined(separator: ", ")
            return inset
        })])
    }

    static func processingView() -> UIView {
        let arc = UKArcSpinnerView(.compact, label: "Processing")
        arc.isAccessibilityElement = false
        let label = UILabel.uk(.headline, ink: UKDesignInk.primary)
        label.text = "Processing…"
        let row = UIStackView(arrangedSubviews: [arc, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = HassTokens.Spacing.m
        let holder = UKWrapHost()
        holder.labels = [label]
        holder.reserved = 2 * HassTokens.Spacing.l + 40
        holder.minimumHeight = 120
        row.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: holder.centerXAnchor), row.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            holder.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
        holder.isAccessibilityElement = true
        holder.accessibilityLabel = "Processing…"
        holder.accessibilityIdentifier = "scan.processing"
        return holder
    }

    private func statusSection() -> UKFormSection? {
        guard let status = model.status else { return nil }
        return Self.statusSection(status)
    }

    static func statusSection(_ status: ServerUIFormStatus) -> UKFormSection {
        let severity: UKInlineAlertView.Severity = switch status.severity {
        case .info: .info
        case .warning: .warning
        case .error: .error
        }
        return UKFormSection(id: "status", rows: [UKFormRow(id: "status-\(status.message)-\(status.severity)", .clear {
            let alert = UKInlineAlertView(status.message, severity: severity, stacksAtAccessibilitySizes: true)
            let inset = UKScanInset(alert, horizontal: HassTokens.Spacing.l, vertical: HassTokens.Spacing.xs)
            inset.isAccessibilityElement = true
            inset.accessibilityIdentifier = status.identifier
            inset.accessibilityLabel = alert.accessibilityLabel
            inset.accessibilityTraits = .staticText
            return inset
        })])
    }

    private func cameraSection(finder: UKScanViewfinder, manualTitle: String, manualID: String, manual: @escaping () -> Void) -> UKFormSection {
        cameraColumn.showManual(title: manualTitle, identifier: manualID, action: manual)
        return UKFormSection(id: "camera", rows: [
            UKFormRow(id: "viewfinder-\(finder.step.rawValue)",
                      .clear { [cameraColumn] in cameraColumn }, measuresInnerView: true),
        ])
    }

    private func barcodeSections() -> [UKFormSection] {
        if !model.barcodeCameraHidden {
            return [cameraSection(finder: finder, manualTitle: "Manually Enter Name", manualID: "scan.manualName") { [model] in model.enterNameManually() }]
        }
        return [statusSection()].compactMap { $0 } + [
            UKFormSection(id: "name", header: "What item are you adding?", headerStyle: .system, rows: [
                UKFormRow(id: "name", .custom { [nameRow] in nameRow }),
                UKFormRow(id: "scanAgain", .custom { [scanAgain] in scanAgain }),
            ]),
        ]
    }

    private func expirySections() -> [UKFormSection] {
        if !model.expiryCameraHidden {
            return [cameraSection(finder: finder, manualTitle: "Manually Enter Expiration Date", manualID: "scan.manualExpiry") { [model] in model.enterExpiryManually() }]
        }
        var result = [statusSection()].compactMap { $0 }
        result.append(UKFormSection(id: "when", header: "When does it expire?", headerStyle: .system, rows: expiryFieldRows()))
        result.append(UKFormSection(id: "quick", header: "Quick Expiration Dates", headerStyle: .system, rows: ScanItemModel.QuickExpiry.allCases.map { quick in
            UKFormRow(id: "quick-\(quick.rawValue)", identifier: "scan.quick.\(quick.rawValue)",
                      .option(title: quick.title, subtitle: nil, swatch: [], isSelected: model.selectedQuickExpiry == quick) { [model] in model.selectQuickExpiry(quick) })
        }))
        result.append(UKFormSection(id: "readAgain", rows: [UKFormRow(id: "readAgain", .custom { [readAgain] in readAgain })]))
        return result
    }

    /// Optional date: a toggle plus a picker, as the web's empty-able date input. "Read from the package" under Expires once the camera read it.
    private func expiryFieldRows() -> [UKFormRow] {
        var rows = [UKFormRow(id: "hasExpiry", .custom { [hasExpiryRow] in hasExpiryRow })]
        if !model.expiryDate.isEmpty { rows.append(UKFormRow(id: "expiryDate", .custom { [expiryDateRow] in expiryDateRow })) }
        return rows
    }

    /// Review (mockup n6-scan-review): the product, its details in one group, then where it goes.
    private func reviewSections() -> [UKFormSection] {
        var sections = [UKFormSection(id: "product", rows: [UKFormRow(id: "product", .custom { [productHeader] in productHeader })])]
        sections.append(UKFormSection(id: "item", header: "What item are you adding?", footer: model.quantityError,
                                      headerStyle: .system, rows: [
            UKFormRow(id: "name", .custom { [nameRow] in nameRow }),
            UKFormRow(id: "quantity", .custom { [quantityRow] in quantityRow }),
        ]))
        sections.append(UKFormSection(id: "location", header: "Where should it be stored?", footer: model.locationHint, headerStyle: .system,
                                      rows: model.locationOptions.map { location in
                                          UKFormRow(id: "location-\(location.rawValue)", identifier: "scan.location.\(location.rawValue)",
                                                    .option(title: location.title, subtitle: nil, swatch: [], isSelected: model.location == location) { [model] in model.selectLocation(location) })
                                      }))
        sections.append(UKFormSection(id: "expiration", header: "When does it expire?", headerStyle: .system, rows: expiryFieldRows()))
        sections.append(UKFormSection(id: "prepared", footer: InventoryEditorModel.preparedFoodNote,
                                      headerStyle: .system, rows: [UKFormRow(id: "prepared", .custom { [preparedRow] in preparedRow })]))
        if let error = model.addError {
            sections.append(UKFormSection(id: "addError", rows: [UKFormRow(id: "addError-\(error)", .custom {
                let alert = UKInlineAlertView(error, severity: .error)
                alert.accessibilityIdentifier = "scan.addError"
                return alert
            })]))
        }
        return sections
    }

    static func addingSection(model: ScanItemModel) -> UKFormSection {
        let added = model.addStatus == .added
        let location = model.location.title
        return UKFormSection(id: "adding", rows: [UKFormRow(id: "adding-\(added)", .clear {
            let column = UIStackView()
            column.axis = .vertical
            column.alignment = .center
            column.spacing = HassTokens.Spacing.m
            let text = UILabel.uk(.headline, ink: UKDesignInk.primary, alignment: .center)
            if added {
                let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 64)))
                check.tintColor = UKDesignInk.success
                check.isAccessibilityElement = false
                check.accessibilityLabel = "Item added successfully"
                column.addArrangedSubview(check)
                text.text = "Added to \(location)"
            } else {
                let arc = UKArcSpinnerView(.compact, label: "Adding")
                arc.isAccessibilityElement = false
                column.addArrangedSubview(arc)
                text.text = "Adding to \(location)…"
            }
            column.addArrangedSubview(text)
            let holder = UKWrapHost()
            holder.labels = [text]
            holder.reserved = 2 * HassTokens.Spacing.l
            holder.minimumHeight = 180
            column.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(column)
            NSLayoutConstraint.activate([
                column.centerXAnchor.constraint(equalTo: holder.centerXAnchor), column.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
                column.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor),
                holder.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            ])
            column.isAccessibilityElement = false
            text.isAccessibilityElement = false
            holder.isAccessibilityElement = true
            holder.accessibilityLabel = added ? "Item added successfully. \(text.text ?? "Item added")" : (text.text ?? "Adding item")
            holder.accessibilityTraits = .staticText
            holder.accessibilityIdentifier = "scan.result"
            return holder
        })])
    }

    // MARK: Bar

    /// Cancel on the first step, Back on the later ones (direction G, Sheets: "Multi-step flows put Back leading on later steps"), Add as
    /// the filled check on review, and Close once the item is added.
    private func updateBar() {
        UKSheetSubtitle.apply(model.subtitle, to: navigationItem)
        var left: UIBarButtonItem?
        var right: UIBarButtonItem?
        let busy = model.isProcessing || model.lookupStatus == .resolving
            || model.expiryStatus == .reading || model.addStatus == .adding
        if busy {
            left = retainedBusyCancel()
        } else {
            switch model.step {
            case .barcode:
                left = UKSheetItems.cancel(identifier: "scan.cancel",
                    hasChanges: model.hasDraft, presenter: self) { [weak self] in self?.requestClose() }
            case .expiry:
                left = UKSheetItems.back(identifier: "scan.back", hasChanges: false, presenter: self) { [model] in
                    model.goBack()
                }
            case .review:
                left = UKSheetItems.back(identifier: "scan.back", hasChanges: false, presenter: self) { [model] in
                    model.goBack()
                }
                let title = "Add to \(model.location.title)"
                if confirmItem == nil || confirmTitle != title {
                    confirmTitle = title
                    confirmItem = UKSheetConfirmItem(title, isEnabled: model.canAdd, identifier: "scan.add") { [model] in Task { await model.add() } }
                }
                confirmItem?.update(isEnabled: model.canAdd)
                right = confirmItem?.barButtonItem
            case .adding where model.addStatus == .added:
                right = UKSheetItems.close(identifier: "scan.done") { [weak self] in self?.close() }
            case .adding:
                break
            }
        }
        if navigationItem.leftBarButtonItem !== left { navigationItem.leftBarButtonItem = left }
        if navigationItem.rightBarButtonItem !== right { navigationItem.rightBarButtonItem = right }
        UKDiscardGuard.apply(to: self, hasChanges: model.hasDraft)
    }

    private func retainedBusyCancel() -> UIBarButtonItem {
        if let busyCancelItem { return busyCancelItem }
        let item = UKSheetItems.cancel(identifier: "scan.cancelBusy") { [weak self] in self?.requestClose() }
        busyCancelItem = item
        return item
    }

    private func requestClose() {
        if model.addStatus == .adding {
            UKAlerts.alert(.init(title: "Stop Waiting?", message: "The item may still be added to \(model.location.title).",
                                 confirm: .init(title: "Stop", role: .destructive)), from: self) { [weak self] in
                guard let self else { return }
                model.cancelInFlight()
                camera.stop()
                close()
            }
            return
        }
        model.cancelInFlight()
        camera.stop()
        close()
    }

    private func close() {
        if let modal = navigationController as? UKHassModalController { modal.close() } else { dismiss(animated: true) }
    }
}

// MARK: - Pieces

/// "How Many": the typed quantity (validated on Add, as on the web) with a stepper beside it.
final class UKScanQuantityRow: UKRowView {
    var onChange: (String) -> Void = { _ in }
    var onStep: (Double) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    private let field = UITextField()
    private let stepper = UIStepper()

    init() {
        super.init(UKRowContent("How Many", style: .form))
        field.font = .ukFont(.body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = UKDesignInk.primary
        field.textAlignment = .right
        field.keyboardType = .decimalPad
        field.ukAddKeyboardDone()
        field.accessibilityIdentifier = "scan.quantity"
        field.accessibilityLabel = "Quantity"
        field.addAction(UIAction { [weak self] _ in self?.onChange(self?.field.text ?? "") }, for: .editingChanged)
        field.addAction(UIAction { [weak self] _ in self?.onSubmit() }, for: .editingDidEnd)
        field.widthAnchor.constraint(lessThanOrEqualToConstant: 80).isActive = true
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        stepper.minimumValue = 1
        stepper.maximumValue = InventoryCatalog.maxQuantity
        stepper.stepValue = 1
        stepper.accessibilityLabel = "How Many"
        stepper.accessibilityIdentifier = "scan.quantity.stepper"
        stepper.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onStep(self.stepper.value)
        }, for: .valueChanged)
        stepper.setContentHuggingPriority(.required, for: .horizontal)
        let controls = UIStackView(arrangedSubviews: [field, stepper])
        controls.axis = .horizontal
        controls.alignment = .center
        controls.spacing = HassTokens.Spacing.m
        setAccessory(controls)
        isTextAccessible = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: CGSize {
        let fieldHeight = field.systemLayoutSizeFitting(
            UIView.layoutFittingCompressedSize,
            withHorizontalFittingPriority: .fittingSizeLevel, verticalFittingPriority: .fittingSizeLevel
        ).height
        let accessoryHeight = max(fieldHeight, stepper.intrinsicContentSize.height)
        return CGSize(
            width: UIView.noIntrinsicMetric,
            height: max(HassTokens.minTarget, accessoryHeight + 2 * HassTokens.Spacing.xs)
        )
    }

    /// Shows the model's text unless the person is typing it; the stepper shows its whole number within its range (1 when it isn't one).
    func show(text: String) {
        if field.text != text, !field.isFirstResponder { field.text = text }
        let value = Double(text.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
        let shown = value.map { Int(min(max($0, 1), InventoryCatalog.maxQuantity)) } ?? 1
        if stepper.value != Double(shown) { stepper.value = Double(shown) }
    }
}

/// "Manually Enter Name" under the camera, in the action tint (mockup n6-scan-item).
final class UKScanManualButton: UIButton {
    /// Runs the manual-entry transition owned by the camera row.
    var onAction: () -> Void

    init(title: String, identifier: String, action: @escaping () -> Void) {
        onAction = action
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: "keyboard")
        configuration.imagePadding = HassTokens.Spacing.s
        configuration.baseForegroundColor = UKDesignInk.action
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.hyphenationFactor = 0
            paragraph.usesDefaultHyphenation = false
            attributes.paragraphStyle = paragraph
            return attributes
        }
        self.configuration = configuration
        accessibilityIdentifier = identifier
        accessibilityLabel = title
        addAction(UIAction { [weak self] _ in self?.onAction() }, for: .touchUpInside)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        updateImagePlacement()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (button: UKScanManualButton, _) in
            button.updateImagePlacement()
            (button.superview as? UKScanCameraColumn)?.remeasureMinimumHeight()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func updateImagePlacement() {
        guard var configuration else { return }
        configuration.imagePlacement = traitCollection.ukIsAccessibilitySize ? .top : .leading
        self.configuration = configuration
    }
}

/// The product at the top of Add Item's review step (``ScanProductHeader``; mockup n6-scan-review): a glyph tile, the name and the
/// scanned barcode.
final class UKScanProductHeaderView: UIView {
    private let tile = UIImageView()
    private let nameLabel = UILabel.uk(.headline, ink: UKDesignInk.primary)
    private let barcodeLabel = UILabel.uk(.subheadline, ink: UKDesignInk.secondary)
    private var tileSize: NSLayoutConstraint!
    private var tileHeight: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        tile.contentMode = .center
        tile.tintColor = UKDesignInk.secondary
        tile.backgroundColor = .tertiarySystemFill
        tile.layer.cornerRadius = HassTokens.Radius.chip
        tile.layer.cornerCurve = .continuous
        tile.clipsToBounds = true
        tile.isAccessibilityElement = false
        tile.translatesAutoresizingMaskIntoConstraints = false
        tileSize = tile.widthAnchor.constraint(equalToConstant: 56)
        tileHeight = tile.heightAnchor.constraint(equalToConstant: 56)
        tile.setContentHuggingPriority(.required, for: .horizontal)
        let texts = UIStackView(arrangedSubviews: [nameLabel, barcodeLabel])
        texts.axis = .vertical
        texts.spacing = 2
        let row = UIStackView(arrangedSubviews: [tile, texts])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = HassTokens.Spacing.m
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            tileSize, tileHeight,
            row.topAnchor.constraint(equalTo: topAnchor, constant: HassTokens.Spacing.xs), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -HassTokens.Spacing.xs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityIdentifier = "scan.product"
        rescale()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKScanProductHeaderView, _) in self.rescale() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func rescale() {
        let side = UIFontMetrics(forTextStyle: .headline).scaledValue(for: 56, compatibleWith: traitCollection)
        tileSize.constant = side
        tileHeight.constant = side
        tile.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title2)
    }

    func show(name: String, barcode: String?) {
        tile.image = UIImage(systemName: barcode == nil ? "square.and.pencil" : "barcode")
        let title = name.isEmpty ? "New Item" : name
        nameLabel.text = title
        barcodeLabel.text = barcode.map { "Barcode \($0)" }
        barcodeLabel.isHidden = barcode == nil
        accessibilityLabel = [title, barcode.map { "Barcode \($0)" }].compactMap { $0 }.joined(separator: ", ")
    }
}

/// What the Add Item camera is doing, on a dark capsule over the feed with an inline arc (``CameraStatusPill``; mockup n6-scan-item:
/// "Looking for a Barcode"). Content over the camera, not navigation, so a material rather than glass.
final class UKCameraStatusPill: UIView {
    private let label = UILabel()
    private let arc = UKArcSpinnerView(.compact, label: "")
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private static let compactHorizontalPadding = HassTokens.Spacing.m + 2
    private static let expandedHorizontalPadding = compactHorizontalPadding + 8
    private var leadingPadding: NSLayoutConstraint!
    private var trailingPadding: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        blur.clipsToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blur)
        label.font = UKFont.rowTitle()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.numberOfLines = 0
        arc.color = .white
        arc.isAccessibilityElement = false
        let row = UIStackView(arrangedSubviews: [arc, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = HassTokens.Spacing.s
        row.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(row)
        leadingPadding = row.leadingAnchor.constraint(
            equalTo: blur.contentView.leadingAnchor, constant: Self.compactHorizontalPadding
        )
        trailingPadding = row.trailingAnchor.constraint(
            equalTo: blur.contentView.trailingAnchor, constant: -Self.compactHorizontalPadding
        )
        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor), blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor), blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: HassTokens.Spacing.s),
            row.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -HassTokens.Spacing.s),
            leadingPadding, trailingPadding,
        ])
        isAccessibilityElement = true
        accessibilityTraits = .updatesFrequently
        accessibilityIdentifier = "scan.cameraActivity"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var displayedText: String? { label.text }

    func show(_ text: String) {
        label.text = text
        accessibilityLabel = text
    }

    /// The most the pill may take: the feed's width, which the card fixes. The title wraps within it (never at the pill's own width).
    func setMaxWidth(_ width: CGFloat) {
        let padding = horizontalPadding(forWidth: width)
        let tolerance = 0.5 / max(1, traitCollection.displayScale)
        if abs(leadingPadding.constant - padding) > tolerance { leadingPadding.constant = padding }
        if abs(trailingPadding.constant + padding) > tolerance { trailingPadding.constant = -padding }
        UKWrapWidth.set(label, to: labelWidth(forWidth: width, padding: padding))
    }

    fileprivate func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        let padding = horizontalPadding(forWidth: width)
        let labelWidth = labelWidth(forWidth: width, padding: padding)
        let sizingLabel = UILabel()
        sizingLabel.font = label.font
        sizingLabel.text = label.text
        sizingLabel.numberOfLines = 0
        sizingLabel.textAlignment = label.textAlignment
        sizingLabel.preferredMaxLayoutWidth = labelWidth
        let textHeight = sizingLabel.systemLayoutSizeFitting(
            CGSize(width: labelWidth, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return ceil(2 * HassTokens.Spacing.s + max(arc.intrinsicContentSize.height, textHeight))
    }

    private func horizontalPadding(forWidth width: CGFloat) -> CGFloat {
        let available = labelWidth(forWidth: width, padding: Self.compactHorizontalPadding)
        let singleLineWidth = NSString(string: label.text ?? "").size(withAttributes: [.font: label.font as Any]).width
        return traitCollection.ukIsAccessibilitySize || singleLineWidth > available + 0.5
            ? Self.expandedHorizontalPadding : Self.compactHorizontalPadding
    }

    private func labelWidth(forWidth width: CGFloat, padding: CGFloat) -> CGFloat {
        max(1, width - 2 * padding - 24 - HassTokens.Spacing.s)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let wraps = label.bounds.height > label.font.lineHeight + 1
        blur.layer.cornerRadius = wraps || traitCollection.ukIsAccessibilitySize
            ? min(bounds.height / 2, 22)
            : bounds.height / 2
        blur.layer.cornerCurve = .continuous
    }
}

/// Lays out the camera and its manual-entry alternative as one intrinsically sized form row.
final class UKScanCameraColumn: UIView {
    private let finder: UKScanViewfinder
    private let manual = UKScanManualButton(title: "", identifier: "", action: {})
    private var onManual: () -> Void = {}
    private var measuredMinimumHeight: CGFloat = 0
    private var reportedLayoutSize: CGSize?
    private var minimumHeightRevision = 1
    private var consumedMinimumHeightRevision = 0

    init(finder: UKScanViewfinder) {
        self.finder = finder
        super.init(frame: .zero)
        finder.row.translatesAutoresizingMaskIntoConstraints = true
        manual.translatesAutoresizingMaskIntoConstraints = true
        addSubview(finder.row)
        addSubview(manual)
        manual.onAction = { [weak self] in self?.onManual() }
        measuredMinimumHeight = minimumHeight
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (column: UKScanCameraColumn, _) in
            column.remeasureMinimumHeight()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The laid-out manual alternative height, without measuring during a geometry pass.
    var manualHeight: CGFloat { max(HassTokens.minTarget, manual.bounds.height) }

    /// The row's complete height, including the manual alternative, at the card's current width.
    var minimumHeight: CGFloat {
        let width = finder.row.bounds.width > 0 ? finder.row.bounds.width : 400
        let buttonHeight = manual.systemLayoutSizeFitting(
            CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return finder.row.preferredHeight + max(HassTokens.minTarget, buttonHeight)
    }

    /// Changes the action below the camera without rebuilding the row that owns the running camera.
    func showManual(title: String, identifier: String, action: @escaping () -> Void) {
        manual.configuration?.title = title
        manual.accessibilityIdentifier = identifier
        manual.accessibilityLabel = title
        onManual = action
        remeasureMinimumHeight()
    }

    /// Refreshes the exact form-row height after the camera or manual control changes its text metrics.
    func remeasureMinimumHeight() {
        let height = minimumHeight
        guard abs(measuredMinimumHeight - height) > 0.5 else { return }
        measuredMinimumHeight = height
        minimumHeightRevision += 1
        invalidateIntrinsicContentSize()
        invalidateHostingCell()
        ukRemeasureContainers(includingSelf: true)
        finder.onGeometryNeedsUpdate()
    }

    private func invalidateHostingCell() {
        var owner: UIView? = superview
        var hostingCell: UICollectionViewCell?
        var collection: UICollectionView?
        while let current = owner {
            if hostingCell == nil, let cell = current as? UICollectionViewCell { hostingCell = cell }
            if let found = current as? UICollectionView { collection = found; break }
            owner = current.superview
        }
        guard let hostingCell, let collection else { return }
        (hostingCell as? UKFormListCell)?.setMeasuredInnerHeight(measuredMinimumHeight)
        if let path = collection.indexPath(for: hostingCell) {
            let invalidation = UICollectionViewLayoutInvalidationContext()
            invalidation.invalidateItems(at: [path])
            collection.collectionViewLayout.invalidateLayout(with: invalidation)
        } else {
            collection.collectionViewLayout.invalidateLayout()
        }
        collection.setNeedsLayout()
    }

    /// Tells the form that this row's self-sized height changed since its last geometry pass.
    func consumeMinimumHeightChange() -> Bool {
        remeasureMinimumHeight()
        guard consumedMinimumHeightRevision != minimumHeightRevision else { return false }
        consumedMinimumHeightRevision = minimumHeightRevision
        return true
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: minimumHeight) }

    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width, height: minimumHeight) }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        var size = super.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: horizontalFittingPriority,
            verticalFittingPriority: verticalFittingPriority
        )
        size.width = targetSize.width.isFinite ? targetSize.width : size.width
        size.height = max(minimumHeight, size.height.isFinite ? size.height : 0)
        return size
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        remeasureMinimumHeight()
        let cameraHeight = finder.row.preferredHeight
        finder.row.frame = CGRect(x: 0, y: 0, width: bounds.width, height: cameraHeight)
        let buttonHeight = max(HassTokens.minTarget, manual.systemLayoutSizeFitting(
            CGSize(width: bounds.width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
        manual.frame = CGRect(x: 0, y: cameraHeight, width: bounds.width, height: buttonHeight)
        remeasureMinimumHeight()
        if bounds.width > 0, reportedLayoutSize == nil
            || abs(bounds.width - (reportedLayoutSize?.width ?? 0)) > 0.5
            || abs(bounds.height - (reportedLayoutSize?.height ?? 0)) > 0.5 {
            reportedLayoutSize = bounds.size
            finder.onGeometryNeedsUpdate()
        }
    }
}

/// The camera portion of ``UKScanCameraColumn``; its intrinsic height is set by the owning sheet geometry.
final class UKScanCameraRow: UIView {
    /// The camera card height chosen by the sheet viewport and its content floor.
    var preferredHeight: CGFloat = 400 {
        didSet {
            guard preferredHeight != oldValue else { return }
            invalidateIntrinsicContentSize()
            superview?.invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: preferredHeight) }

    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width, height: preferredHeight) }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
                                          verticalFittingPriority: UILayoutPriority) -> CGSize {
        var size = super.systemLayoutSizeFitting(
            targetSize, withHorizontalFittingPriority: horizontalFittingPriority,
            verticalFittingPriority: verticalFittingPriority
        )
        size.height = max(size.height.isFinite ? size.height : 0, preferredHeight)
        return size
    }
}

/// The camera card (26 pt corners, on the sheet ground) with its status pill: the live feed, the simulated viewfinder, or the camera's
/// status.
final class UKScanViewfinder: UIView {
    var onManual: () -> Void = {}
    var onSimulate: () -> Void = {}
    /// Asks the owning form to remeasure after a camera, text-size, or geometry change.
    var onGeometryNeedsUpdate: () -> Void = {}
    private(set) var step: ScanItemModel.Step
    /// The row the form holds: the card, capped at 400 pt and centred.
    let row = UKScanCameraRow()

    private var feedLabel: String
    private let preview = CameraPreview.PreviewView()
    private let simulated = UIStackView()
    private let simulatedIcon = UIImageView()
    private let simulateButton = UIButton(type: .system)
    private let statusStack = UIStackView()
    private let statusIcon = UIImageView()
    private let statusArc = UKArcSpinnerView(.page, label: "Starting camera")
    private let statusText = UILabel()
    private let settings = UIButton(type: .system)
    private let pill = UKCameraStatusPill()
    private var aspectConstraint: NSLayoutConstraint!
    private var rowHeightConstraint: NSLayoutConstraint!
    private var reportedLayoutSize: CGSize?
    private var lastGeometry: GeometryKey?
    private weak var revealScroller: UIScrollView?
    private var revealedFor: GeometryKey?
    private var userOwnsScroll = false
    #if DEBUG
    private(set) var geometryApplyCount = 0
    private(set) var geometryLayoutPassCount = 0
    #endif

    private struct GeometryKey: Equatable {
        let input: ScanCameraGeometry.Input
        let floor: FloorSignature
        let contentSize: CGSize
    }

    private struct FloorSignature: Equatable {
        let step: ScanItemModel.Step
        let simulatedHidden: Bool
        let statusText: String?
        let pillHidden: Bool
        let pillText: String?
        let statusStackHidden: Bool
        let settingsHidden: Bool
        let contentSizeCategory: UIContentSizeCategory
    }


    init(symbol: String, label: String, step: ScanItemModel.Step) {
        feedLabel = label
        self.step = step
        super.init(frame: .zero)
        accessibilityLabel = label
        backgroundColor = .black
        layer.cornerRadius = HassTokens.Radius.module
        layer.cornerCurve = .continuous
        clipsToBounds = true
        accessibilityIdentifier = "scan.camera"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKScanViewfinder, _) in
            view.onGeometryNeedsUpdate()
        }

        preview.previewLayer.videoGravity = .resizeAspectFill
        preview.isHidden = true
        preview.isAccessibilityElement = true
        preview.accessibilityLabel = label
        addSubview(preview)

        simulatedIcon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 56))
        simulatedIcon.tintColor = UIColor.white.withAlphaComponent(0.8)
        simulatedIcon.isAccessibilityElement = false
        var prominent = UIButton.Configuration.borderedProminent()
        prominent.title = step == .barcode ? "Simulate Scan" : "Simulate Photo"
        prominent.baseBackgroundColor = UKDesignInk.actionFill
        simulateButton.configuration = prominent
        simulateButton.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        simulateButton.accessibilityIdentifier = "scan.simulate"
        simulateButton.addAction(UIAction { [weak self] _ in self?.onSimulate() }, for: .touchUpInside)
        simulated.axis = .vertical
        simulated.alignment = .center
        simulated.spacing = HassTokens.Spacing.m
        simulated.addArrangedSubview(simulatedIcon)
        simulated.addArrangedSubview(simulateButton)
        simulated.isHidden = true
        simulated.accessibilityContainerType = .semanticGroup
        simulated.accessibilityLabel = label
        addSubview(simulated)

        statusIcon.image = UIImage(systemName: "exclamationmark.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 42))
        statusIcon.tintColor = .white
        statusIcon.isAccessibilityElement = false
        statusArc.color = .white
        statusArc.isAccessibilityElement = false
        statusText.font = .ukFont(.body)
        statusText.adjustsFontForContentSizeCategory = true
        statusText.textColor = .white
        statusText.numberOfLines = 0
        statusText.textAlignment = .center
        var bordered = UIButton.Configuration.bordered()
        bordered.title = "Open Settings"
        bordered.baseForegroundColor = .white
        settings.configuration = bordered
        settings.accessibilityIdentifier = "scan.openSettings"
        settings.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        settings.addAction(UIAction { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }, for: .touchUpInside)
        let status = UIStackView(arrangedSubviews: [statusIcon, statusArc, statusText])
        status.axis = .vertical
        status.alignment = .center
        status.spacing = HassTokens.Spacing.s
        status.isAccessibilityElement = true
        status.accessibilityIdentifier = "scan.cameraStatus"
        statusStack.axis = .vertical
        statusStack.alignment = .center
        statusStack.spacing = HassTokens.Spacing.s
        statusStack.addArrangedSubview(status)
        statusStack.addArrangedSubview(settings)
        statusStack.isHidden = true
        self.statusSummary = status
        addSubview(statusStack)
        addSubview(pill)
        pill.isHidden = true
        pill.accessibilityIdentifier = "scan.cameraPill"

        // The card's row: portrait like the mockup's 4:5, capped on wide sheets, where a full-width feed pushed the manual-entry button
        // under the pinned footer.
        translatesAutoresizingMaskIntoConstraints = false
        rowHeightConstraint = row.heightAnchor.constraint(equalToConstant: 400)
        row.setContentHuggingPriority(.required, for: .vertical)
        row.setContentCompressionResistancePriority(.required, for: .vertical)
        row.addSubview(self)
        let fill = widthAnchor.constraint(equalTo: row.widthAnchor)
        fill.priority = UILayoutPriority(750)
        aspectConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: 5.0 / 4.0)
        aspectConstraint.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: row.topAnchor), bottomAnchor.constraint(equalTo: row.bottomAnchor),
            centerXAnchor.constraint(equalTo: row.centerXAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: 400), fill,
            leadingAnchor.constraint(greaterThanOrEqualTo: row.leadingAnchor), trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
            aspectConstraint, rowHeightConstraint,
        ])
    }

    private var statusSummary: UIStackView?

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onGeometryNeedsUpdate() }
    }

    /// Applies the current camera geometry during the host's layout pass.
    @discardableResult
    func applyGeometry(in scroller: UIScrollView, before footer: UIView) -> Bool {
        guard let input = geometryInput(in: scroller, before: footer) else { return false }
        installRevealTracking(in: scroller)
        #if DEBUG
        geometryLayoutPassCount += 1
        #endif
        let floor = FloorSignature(
            step: step,
            simulatedHidden: simulated.isHidden,
            statusText: statusText.text,
            pillHidden: pill.isHidden,
            pillText: pill.displayedText,
            statusStackHidden: statusStack.isHidden,
            settingsHidden: settings.isHidden,
            contentSizeCategory: traitCollection.preferredContentSizeCategory
        )
        let key = GeometryKey(input: input, floor: floor, contentSize: scroller.contentSize)
        if key == lastGeometry { return false }
        lastGeometry = key

        let output = ScanCameraGeometry.resolve(input, floor: minimumCardHeight(forWidth:))
        var changed = false
        if abs(aspectConstraint.multiplier - output.multiplier) > 0.001 {
            aspectConstraint.isActive = false
            aspectConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: output.multiplier)
            aspectConstraint.isActive = true
            changed = true
        }
        let priority: UILayoutPriority = input.usesFullWidth ? .init(rawValue: 1) : .init(rawValue: 999)
        if aspectConstraint.priority != priority {
            aspectConstraint.priority = priority
            changed = true
        }
        let pixelTolerance = 0.5 / input.displayScale
        if abs(rowHeightConstraint.constant - output.cap) >= pixelTolerance {
            rowHeightConstraint.constant = output.cap
            changed = true
        }
        if abs(row.preferredHeight - output.cap) >= pixelTolerance {
            row.preferredHeight = output.cap
            changed = true
        }
        if (row.superview as? UKScanCameraColumn)?.consumeMinimumHeightChange() == true {
            changed = true
        }
        if changed {
            invalidateIntrinsicContentSize()
            row.invalidateIntrinsicContentSize()
            (row.superview as? UKScanCameraColumn)?.remeasureMinimumHeight()
            row.superview?.invalidateIntrinsicContentSize()
            ukRemeasureContainers()
            #if DEBUG
            geometryApplyCount += 1
            #endif
        }
        revealIfNeeded(in: scroller, input: input, key: key)
        return changed
    }

    func geometryInput(in scroller: UIScrollView, before footer: UIView) -> ScanCameraGeometry.Input? {
        guard let window, row.bounds.width > 0, scroller.bounds.height > 0 else { return nil }
        let manualHeight = (row.superview as? UKScanCameraColumn)?.manualHeight ?? HassTokens.minTarget
        let rowTopAtRest = row.convert(.zero, to: scroller).y + scroller.adjustedContentInset.top
        let footerVisible = footer.window === window && !footer.isHidden && footer.alpha > 0 && footer.bounds.height > 0
        let scrollerTopInWindow = scroller.convert(scroller.bounds.origin, to: nil).y
        let clearBottom = footerVisible
            ? footer.convert(.zero, to: nil).y - scrollerTopInWindow
            : scroller.bounds.height - scroller.adjustedContentInset.bottom
        let displayScale = max(1, traitCollection.displayScale)
        guard rowTopAtRest.isFinite, clearBottom.isFinite, clearBottom > 0,
              manualHeight.isFinite, displayScale.isFinite else { return nil }
        return ScanCameraGeometry.Input(
            landscape: window.bounds.width > window.bounds.height,
            rowWidth: row.bounds.width,
            usesFullWidth: traitCollection.ukIsAccessibilitySize,
            rowTopAtRest: rowTopAtRest,
            clearBottom: clearBottom,
            manualHeight: manualHeight,
            displayScale: displayScale,
            floorKey: []
        )
    }

    private func installRevealTracking(in scroller: UIScrollView) {
        guard revealScroller !== scroller else { return }
        revealScroller?.panGestureRecognizer.removeTarget(self, action: #selector(scrollerPanned(_:)))
        revealScroller = scroller
        lastGeometry = nil
        revealedFor = nil
        userOwnsScroll = false
        scroller.panGestureRecognizer.addTarget(self, action: #selector(scrollerPanned(_:)))
    }

    @objc private func scrollerPanned(_ recognizer: UIPanGestureRecognizer) {
        if recognizer.state == .began { userPanned() }
    }

    func userPanned() {
        userOwnsScroll = true
    }

    private func revealIfNeeded(in scroller: UIScrollView, input: ScanCameraGeometry.Input, key: GeometryKey) {
        if step != revealedFor?.floor.step { userOwnsScroll = false }
        guard !userOwnsScroll, !traitCollection.ukIsAccessibilitySize,
              !scroller.isTracking, !scroller.isDragging, !scroller.isDecelerating,
              key != revealedFor, let column = row.superview as? UKScanCameraColumn else { return }

        let minimumOffset = -scroller.adjustedContentInset.top
        let maximumOffset = max(
            minimumOffset,
            scroller.contentSize.height - scroller.bounds.height + scroller.adjustedContentInset.bottom
        )
        let columnBottomInFrame = column.convert(CGPoint(x: 0, y: column.bounds.height), to: scroller).y
            - scroller.contentOffset.y
        guard minimumOffset.isFinite, maximumOffset.isFinite,
              columnBottomInFrame.isFinite, scroller.contentOffset.y.isFinite else { return }
        let baseBottom = columnBottomInFrame + scroller.contentOffset.y - minimumOffset
        let offset = ScanCameraGeometry.revealOffset(
            current: minimumOffset,
            columnBottomInFrame: baseBottom,
            clearBottom: input.clearBottom,
            minOffset: minimumOffset,
            maxOffset: maximumOffset,
            displayScale: input.displayScale
        ) ?? minimumOffset
        if abs(offset - scroller.contentOffset.y) > 0.5 / input.displayScale {
            scroller.setContentOffset(CGPoint(x: scroller.contentOffset.x, y: offset), animated: false)
        }
        revealedFor = key
    }

    func minimumCardHeight(forWidth width: CGFloat) -> CGFloat {
        let fit = CGSize(width: max(1, width - 2 * HassTokens.Spacing.l), height: 0)
        let stack = !simulated.isHidden ? simulated : !statusStack.isHidden ? statusStack : nil
        let stackHeight: CGFloat
        if stack === simulated {
            stackHeight = simulated.systemLayoutSizeFitting(
                fit, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
            ).height
        } else if stack === statusStack {
            stackHeight = fittingStatusStackHeight(forWidth: fit.width)
        } else {
            stackHeight = 0
        }
        let pillHeight = pill.isHidden ? 0 : pill.fittingHeight(forWidth: max(1, width - 2 * HassTokens.Spacing.m))
        let pillGap = pillHeight > 0 ? HassTokens.Spacing.s : 0
        return ceil(2 * HassTokens.Spacing.l + stackHeight + pillGap + pillHeight)
    }

    private func fittingStatusStackHeight(forWidth width: CGFloat) -> CGFloat {
        let stackMargins = statusStack.isLayoutMarginsRelativeArrangement
            ? statusStack.directionalLayoutMargins
            : .zero
        let summaryMargins = statusSummary?.isLayoutMarginsRelativeArrangement == true
            ? statusSummary?.directionalLayoutMargins ?? .zero
            : .zero
        let summaryWidth = max(1, width - stackMargins.leading - stackMargins.trailing
            - summaryMargins.leading - summaryMargins.trailing)
        let sizingText = UILabel()
        sizingText.font = statusText.font
        sizingText.text = statusText.text
        sizingText.numberOfLines = 0
        sizingText.textAlignment = statusText.textAlignment
        sizingText.preferredMaxLayoutWidth = summaryWidth
        let textHeight = ceil(sizingText.systemLayoutSizeFitting(
            CGSize(width: summaryWidth, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
        var summaryHeights = [CGFloat]()
        if !statusIcon.isHidden { summaryHeights.append(statusIcon.intrinsicContentSize.height) }
        if !statusArc.isHidden { summaryHeights.append(statusArc.intrinsicContentSize.height) }
        if !statusText.isHidden { summaryHeights.append(textHeight) }
        let summaryHeight = summaryHeights.reduce(0, +)
            + CGFloat(max(0, summaryHeights.count - 1)) * (statusSummary?.spacing ?? 0)
            + summaryMargins.top + summaryMargins.bottom
        let settingsWidth = max(1, width - stackMargins.leading - stackMargins.trailing)
        let settingsHeight = settings.isHidden ? 0 : fittingSettingsButtonHeight(forWidth: settingsWidth)
        let visible = [summaryHeight, settingsHeight].filter { $0 > 0 }
        return visible.reduce(0, +)
            + CGFloat(max(0, visible.count - 1)) * statusStack.spacing
            + stackMargins.top + stackMargins.bottom
    }

    private func fittingSettingsButtonHeight(forWidth width: CGFloat) -> CGFloat {
        guard let configuration = settings.configuration else { return HassTokens.minTarget }
        let label = UILabel()
        label.font = settings.titleLabel?.font ?? UKFont.preferred(.body)
        label.text = configuration.title
        label.numberOfLines = 0
        label.textAlignment = .center
        let insets = configuration.contentInsets
        let available = max(1, width - insets.leading - insets.trailing)
        label.preferredMaxLayoutWidth = available
        let textHeight = label.systemLayoutSizeFitting(
            CGSize(width: available, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return ceil(max(HassTokens.minTarget, textHeight + insets.top + insets.bottom))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        preview.frame = bounds
        let fit = CGSize(width: bounds.width - 2 * HassTokens.Spacing.l, height: bounds.height)
        UKWrapWidth.set(statusText, to: fit.width)
        pill.setMaxWidth(bounds.width - 2 * HassTokens.Spacing.m)
        let pillSize = pill.systemLayoutSizeFitting(CGSize(width: bounds.width - 2 * HassTokens.Spacing.m, height: 0), withHorizontalFittingPriority: .fittingSizeLevel,
                                                    verticalFittingPriority: .fittingSizeLevel)
        pill.frame = CGRect(x: (bounds.width - pillSize.width) / 2, y: bounds.height - HassTokens.Spacing.l - pillSize.height, width: pillSize.width, height: pillSize.height)
        let contentBottom = pill.isHidden ? bounds.height - HassTokens.Spacing.l : pill.frame.minY - HassTokens.Spacing.s
        let contentTop = HassTokens.Spacing.l
        let contentHeight = max(0, contentBottom - contentTop)
        for stack in [simulated, statusStack] {
            let size = stack.systemLayoutSizeFitting(CGSize(width: fit.width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            stack.frame = CGRect(x: (bounds.width - min(size.width, fit.width)) / 2, y: contentTop + max(0, (contentHeight - size.height) / 2),
                                 width: min(size.width, fit.width), height: size.height)
        }
        if bounds.width > 0, reportedLayoutSize == nil
            || abs(bounds.width - (reportedLayoutSize?.width ?? 0)) > 0.5
            || abs(bounds.height - (reportedLayoutSize?.height ?? 0)) > 0.5 {
            reportedLayoutSize = bounds.size
            onGeometryNeedsUpdate()
        }
    }

    /// What the running camera is doing, for the pill over the feed: "Looking for a Barcode" while scanning, "Looking Up Product" while a
    /// barcode resolves, "Reading Expiration Date" while a photo is read.
    private func activity(_ model: ScanItemModel) -> String? {
        guard model.step == .barcode, model.cameraStatus == .ready,
              model.lookupStatus == .idle || model.lookupStatus == .scanning else { return nil }
        return "Looking for a Barcode"
    }

    private func configure(for step: ScanItemModel.Step) {
        self.step = step
        let barcode = step == .barcode
        feedLabel = barcode ? "Live item scan camera feed" : "Live expiration date camera feed"
        accessibilityLabel = feedLabel
        preview.accessibilityLabel = feedLabel
        simulated.accessibilityLabel = feedLabel
        simulatedIcon.image = UIImage(systemName: barcode ? "barcode.viewfinder" : "camera",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 56))
        simulateButton.configuration?.title = barcode ? "Simulate Scan" : "Simulate Photo"
    }

    func update(model: ScanItemModel, camera: ScanCameraController) {
        configure(for: model.step)
        switch camera.source {
        case .live:
            preview.isHidden = false
            if preview.previewLayer.session !== camera.previewSession { preview.previewLayer.session = camera.previewSession }
            simulated.isHidden = true
        case .simulated:
            preview.isHidden = true
            simulated.isHidden = false
        case .unavailable:
            preview.isHidden = true
            simulated.isHidden = true
        }
        let status = model.cameraStatus
        statusStack.isHidden = status == .ready
        if status != .ready {
            if case let .failed(message) = status {
                statusIcon.isHidden = false
                statusArc.isHidden = true
                statusText.text = message
            } else {
                statusIcon.isHidden = true
                statusArc.isHidden = false
                statusText.text = "Starting camera…"
            }
            statusSummary?.accessibilityLabel = statusText.text
            settings.isHidden = !ScanCameraController.offersSettings(status)
        }
        if let text = activity(model) {
            pill.show(text)
            pill.isHidden = false
        } else {
            pill.isHidden = true
        }
        setNeedsLayout()
        ukRemeasureContainers(includingSelf: true)
        onGeometryNeedsUpdate()
    }
}

/// The step's buttons: one filled button at most (direction G, Controls: Primary buttons): the step's forward action once there is
/// something to carry forward, else Read Expiration Date; the other is a grey capsule. Made once; each is shown or hidden.
final class UKScanFooterView: UIView {
    var onForward: () -> Void = {}
    var onReadExpiry: () -> Void = {}
    private let column = UIStackView()
    private lazy var forwardPrimary = UKPrimaryButton("Next") { [weak self] in self?.onForward() }
    private lazy var forwardSecondary = UKScanFooterView.secondary("Next") { [weak self] in self?.onForward() }
    private lazy var readPrimary = UKPrimaryButton("Read Expiration Date") { [weak self] in self?.onReadExpiry() }
    private lazy var readSecondary = UKScanFooterView.secondary("Read Expiration Date") { [weak self] in self?.onReadExpiry() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        column.axis = .vertical
        column.spacing = HassTokens.Spacing.s
        column.alignment = .fill
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor), column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor), column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        forwardPrimary.accessibilityIdentifier = "scan.forward"
        forwardSecondary.accessibilityIdentifier = "scan.forward"
        readPrimary.accessibilityIdentifier = "scan.readExpiry"
        readSecondary.accessibilityIdentifier = "scan.readExpiry"
        [readPrimary, readSecondary, forwardPrimary, forwardSecondary].forEach(column.addArrangedSubview)
    }

    /// The highest visible action, so scroll clearance meets the actual pinned control rather than its host.
    var clearanceAnchor: UIView {
        [readPrimary, readSecondary, forwardPrimary, forwardSecondary]
            .filter { !$0.isHidden && $0.alpha > 0 }
            .min { $0.frame.minY < $1.frame.minY } ?? self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A grey capsule (mockup `.n6-btn.sec`), tinted with ink.
    private static func secondary(_ title: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.bordered()
        configuration.cornerStyle = .capsule
        configuration.buttonSize = .large
        configuration.title = title
        configuration.baseForegroundColor = UKDesignInk.primary
        configuration.background.backgroundColor = UKDesignInk.primary.withAlphaComponent(0.2)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UKFont.preferred(.headline)
            return attributes
        }
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    func update(model: ScanItemModel, camera: ScanCameraController, step: ScanItemModel.Step) {
        let atBarcode = step == .barcode
        let atExpiry = step == .expiry
        let forwardTitle = atBarcode ? model.barcodeForwardTitle : model.expiryForwardTitle
        let forwardProminent = atBarcode ? model.hasBarcodeValue : model.hasExpiryValue
        let forwardDisabled = atBarcode ? model.barcodeForwardDisabled : model.expiryForwardDisabled
        let showsRead = atExpiry && model.canReadExpiry
        forwardPrimary.title = forwardTitle
        forwardPrimary.isEnabled = !forwardDisabled
        forwardSecondary.configuration?.title = forwardTitle
        forwardSecondary.isEnabled = !forwardDisabled
        forwardPrimary.isHidden = !forwardProminent
        forwardSecondary.isHidden = forwardProminent
        // Read Expiration Date is the filled button until there is a date to carry forward.
        let readProminent = !model.hasExpiryValue
        readPrimary.title = model.readExpiryTitle
        readSecondary.configuration?.title = model.readExpiryTitle
        readPrimary.isHidden = !(showsRead && readProminent)
        readSecondary.isHidden = !(showsRead && !readProminent)
        accessibilityElements = [readPrimary, readSecondary, forwardPrimary, forwardSecondary]
            .filter { !$0.isHidden && $0.alpha > 0 }
        column.setNeedsLayout()
        setNeedsLayout()
        invalidateIntrinsicContentSize()
        ukRemeasureContainers(includingSelf: true)
    }

}

private final class UKScanInset: UIView {
    private let child: UIView
    private let horizontal: CGFloat
    private let vertical: CGFloat
    private var measuredWidth: CGFloat = -1

    init(_ child: UIView, horizontal: CGFloat = 0, vertical: CGFloat = 0) {
        self.child = child
        self.horizontal = horizontal
        self.vertical = vertical
        super.init(frame: .zero)
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontal),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontal),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if abs(measuredWidth - bounds.width) > 0.5 {
            measuredWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        let width = targetSize.width.isFinite
            ? max(1, targetSize.width - 2 * horizontal)
            : UIView.layoutFittingCompressedSize.width
        let fitted = child.systemLayoutSizeFitting(
            CGSize(width: width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        return CGSize(
            width: targetSize.width.isFinite ? targetSize.width : fitted.width + 2 * horizontal,
            height: fitted.height + 2 * vertical
        )
    }

    override var intrinsicContentSize: CGSize {
        guard bounds.width > 0 else {
            return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
        }
        return CGSize(
            width: UIView.noIntrinsicMetric,
            height: systemLayoutSizeFitting(
                CGSize(width: bounds.width, height: 0),
                withHorizontalFittingPriority: .fittingSizeLevel,
                verticalFittingPriority: .fittingSizeLevel
            ).height
        )
    }
}

#endif
