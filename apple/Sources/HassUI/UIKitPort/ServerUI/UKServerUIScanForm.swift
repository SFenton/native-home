#if os(iOS)
import HassCore
import HassDesign
import Observation
import UIKit

// MARK: - Canonical scan lifecycle behind the generic form

@MainActor @Observable
final class UKServerUIScanForm: ServerUISteppedFormSession, UKServerUIFormSessionViews {
    let identity: ServerUIDraft.Identity
    let model: ScanItemModel
    let camera: ScanCameraController
    private let added: () async throws -> Void
    private var submitted = false
    private var closed = false
    private var failure: String?
    private var saving = false
    private let scanFooter = UKScanFooterView()
    private let scanProduct = UKScanProductHeaderView()
    private let scanReadAgain = UKFormActionRow(
        title: "Read Expiration Date", ink: UKDesignInk.action, identifier: "scan.readAgain"
    )

    init(sourceID: String, model: ScanItemModel, camera: ScanCameraController,
         added: @escaping () async throws -> Void) {
        identity = .init(ownerId: sourceID, recordId: UUID().uuidString)
        self.model = model; self.camera = camera; self.added = added
    }
    /// A discarded session holds nothing to guard, so the replayed exit is not asked twice.
    var hasChanges: Bool { !submitted && !closed && model.hasDraft }
    var isBusy: Bool { saving || model.isProcessing || model.addStatus == .adding || model.lookupStatus == .resolving || model.expiryStatus == .reading }
    var exitWhileBusy: ServerUIBusyExit {
        if model.addStatus == .adding || saving {
            return .confirm(title: "Stop Waiting?", message: "The item may still be added to \(model.location.title).")
        }
        return .cancel
    }
    var canSave: Bool { !closed && !isBusy && ((model.step == .review && model.canAdd) || (submitted && failure != nil)) }
    var canReset: Bool { false }
    var dismissesOnSave: Bool { false }
    var needsRefresh: Bool { submitted && failure != nil }
    var error: String? { failure ?? model.addError }
    var header: ServerUIFormHeader? {
        .init(subtitle: model.subtitle, instructions: model.isProcessing ? nil : (model.instructions.isEmpty ? nil : model.instructions))
    }
    var status: ServerUIFormStatus? { model.isProcessing ? nil : model.status }
    var saveLabelOverride: String? { needsRefresh ? "Retry Refresh" : nil }
    var progress: ServerUIFormProgress {
        let completing = submitted && failure == nil && !saving && model.addStatus == .added
        return .init(subtitle: model.subtitle,
              forwardTitle: model.step == .barcode ? model.barcodeForwardTitle : model.step == .expiry ? model.expiryForwardTitle : nil,
              forwardEnabled: !isBusy && (model.step == .barcode ? !model.barcodeForwardDisabled : !model.expiryForwardDisabled),
              hasPrevious: model.step == .expiry || model.step == .review,
              canSubmit: !completing && (model.step == .review || (submitted && failure != nil)),
              completionTitle: completing ? "Close" : nil,
              completionIdentifier: completing ? "scan.done" : nil)
    }
    var groups: [ServerUIFormGroup] {
        if model.isProcessing || model.step == .adding { return [] }
        var camera = ServerUIFormValue.text("camera", "Scan", "", control: .scanCamera)
        camera.visible = (model.step == .barcode && !model.barcodeCameraHidden)
            || (model.step == .expiry && !model.expiryCameraHidden)
        var name = ServerUIFormValue.text("name", "Name", model.name, required: true)
        name.visible = (model.step == .barcode && model.barcodeCameraHidden) || model.step == .review
        var quantity = ServerUIFormValue.number("quantity", "How Many", Double(model.quantityText) ?? 1,
                                                minimum: 1, maximum: InventoryCatalog.maxQuantity)
        quantity.visible = model.step == .review
        var hasExpiry = ServerUIFormValue.toggle("hasExpiry", "Expiration Date", !model.expiryDate.isEmpty)
        hasExpiry.visible = (model.step == .expiry && model.expiryCameraHidden) || model.step == .review
        var expiry = ServerUIFormValue.text("expiry", "Expires", model.expiryDate, control: .date)
        expiry.visible = hasExpiry.visible && !model.expiryDate.isEmpty
        var quick = ServerUIFormValue.choice("quickExpiry", "Quick Expiration Dates",
            model.selectedQuickExpiry?.rawValue ?? "",
            ScanItemModel.QuickExpiry.allCases.map { .init($0.title, $0.rawValue) }, control: .options)
        quick.visible = model.step == .expiry && model.expiryCameraHidden
        var prepared = ServerUIFormValue.toggle("prepared", "Prepared Food", model.preparedFood)
        prepared.visible = model.step == .review
        var location = ServerUIFormValue.choice("location", "Where should it be stored?", model.location.rawValue,
            model.locationOptions.map { .init($0.title, $0.rawValue) }, control: .options)
        location.visible = model.step == .review

        switch model.step {
        case .barcode:
            return [
                .init(id: "camera", fields: [camera]),
                .init(id: "item", title: "What item are you adding?", fields: [name]),
            ].filter { $0.fields.contains(where: \.visible) }
        case .expiry:
            return [
                .init(id: "camera", fields: [camera]),
                .init(id: "expiration", title: "When does it expire?", fields: [hasExpiry, expiry]),
                .init(id: "quick", title: "Quick Expiration Dates", fields: [quick]),
            ].filter { $0.fields.contains(where: \.visible) }
        case .review:
            return [
                .init(id: "item", title: "What item are you adding?", footer: model.quantityError ?? "", fields: [name, quantity]),
                .init(id: "location", title: "Where should it be stored?", footer: model.locationHint, fields: [location]),
                .init(id: "expiration", title: "When does it expire?", fields: [hasExpiry, expiry]),
                .init(id: "prepared", footer: InventoryEditorModel.preparedFoodNote, fields: [prepared]),
            ]
        case .adding:
            return []
        }
    }

    func set(_ value: ServerUICompositionDocument.LocalValue, group: String, field: String) throws {
        guard !isBusy, !closed else { throw ServerUIRecordFailure.busy }
        guard let descriptor = groups.first(where: { $0.id == group })?.fields.first(where: { $0.key == field }),
              descriptor.visible, descriptor.accepts(value) else { throw ServerUIRecordFailure.invalidField }
        switch (field, value) {
        case ("name", .string(let value)): model.setName(value)
        case ("quantity", .number(let value)): model.setQuantityText(String(Int(value)))
        case ("hasExpiry", .boolean(let value)): model.setExpiryDate(value ? model.calendar.isoString(model.calendar.today) : "")
        case ("expiry", .string(let value)):
            guard InventoryCalendar.isValidInput(value) else { throw ServerUIRecordFailure.invalidValue }
            model.setExpiryDate(value)
        case ("quickExpiry", .string(let value)):
            guard let quick = ScanItemModel.QuickExpiry(rawValue: value) else { throw ServerUIRecordFailure.invalidValue }
            model.selectQuickExpiry(quick)
        case ("prepared", .boolean(let value)):
            if model.preparedFood != value { model.togglePreparedFood() }
        case ("location", .string(let value)):
            guard let location = StorageLocation(rawValue: value) else { throw ServerUIRecordFailure.invalidValue }
            model.selectLocation(location)
        default: throw ServerUIRecordFailure.invalidField
        }
    }
    func advance() throws {
        guard progress.forwardEnabled, !closed else { throw ServerUIRecordFailure.busy }
        if model.step == .barcode { model.goToExpiryStep() }
        else if model.step == .expiry { model.goToReviewStep() }
        else { throw ServerUIRecordFailure.invalidValue }
    }
    func retreat() throws {
        guard progress.hasPrevious, !closed else { throw ServerUIRecordFailure.busy }
        if isBusy { model.cancelInFlight() }
        model.goBack()
    }
    func save() async throws {
        guard canSave else { throw ServerUIRecordFailure.invalidValue }
        saving = true
        defer { saving = false }
        if !submitted {
            await model.add()
            guard model.addStatus == .added else { throw ServerUIRecordFailure.unavailable(model.addError ?? "Unable to add this item.") }
            submitted = true
        }
        camera.stop()
        do { try await added(); failure = nil }
        catch { failure = "Item added, but the inventory refresh failed."; throw error }
    }
    func reset() throws { throw ServerUIRecordFailure.invalidValue }
    func discard() throws {
        model.cancelInFlight()
        saving = false
        camera.stop()
        closed = true
    }

    var hostsCameraViewfinder: Bool { model.wantedCamera != nil }
    var ownsStepFooter: Bool { true }

    func canRender(_ field: ServerUIFormValue) -> Bool {
        field.control == .scanCamera || (field.control == .number && field.key == "quantity")
    }

    func control(for field: ServerUIFormValue, identifier: String,
                 report: @escaping (any Error) -> Void) -> UKServerUIFormControl? {
        if field.control == .number, field.key == "quantity" {
            let control = UKScanQuantityRow()
            control.onChange = { [weak self] in if self?.isBusy == false { self?.model.setQuantityText($0) } }
            control.onStep = { [weak self] in if self?.isBusy == false { self?.model.setQuantityText(String(Int($0))) } }
            control.onSubmit = { [weak self] in _ = self?.model.validateQuantity() }
            return UKServerUIFormControl(view: control, updatesOnEveryRender: true) { [weak self] _, enabled in
                control.show(text: self?.model.quantityText ?? "")
                control.isUserInteractionEnabled = enabled
            }
        }
        guard field.control == .scanCamera else { return nil }
        let control = UKServerUIScanCamera(self)
        return UKServerUIFormControl(view: control) { _, enabled in
            control.isUserInteractionEnabled = enabled
        }
    }

    func footerView(forwardAction: @escaping () -> Void) -> (view: UIView, clearanceAnchor: UIView)? {
        guard model.step == .barcode || model.step == .expiry, !isBusy else { return nil }
        scanFooter.update(model: model, camera: camera, step: model.step)
        scanFooter.onForward = forwardAction
        scanFooter.onReadExpiry = { [weak self] in
            guard let self else { return }
            Task { await self.camera.captureExpiry(for: self.model) }
        }
        return (scanFooter, scanFooter.clearanceAnchor)
    }

    func leadingSections(render: @escaping () -> Void) -> [UKFormSection] {
        scanReadAgain.show(title: model.readExpiryTitle, isEnabled: !isBusy && camera.source != .unavailable)
        scanReadAgain.onTap = { [weak self] in
            guard let self, !self.isBusy, self.camera.source != .unavailable else { return }
            self.model.readExpiryAgain()
            render()
        }
        if model.isProcessing {
            return [.init(id: "processing", rows: [.init(id: "processing", .clear { UKScanItemViewController.processingView() })])]
        }
        if model.step == .review {
            scanProduct.show(name: model.name, barcode: model.detectedBarcode)
            return [.init(id: "product", rows: [.init(id: "product", .custom { [scanProduct] in scanProduct })])]
        }
        if model.step == .adding {
            return [UKScanItemViewController.addingSection(model: model)]
        }
        return []
    }

    func trailingRows(forGroup groupID: String, render: @escaping () -> Void) -> [UKFormRow] {
        guard groupID == "item", model.step == .barcode else { return [] }
        return [.init(id: "scan-again", identifier: "scan.scanAgain",
            .button(title: model.scanBarcodeTitle) { [weak self] in
                guard let self, !self.isBusy else { return }
                self.camera.resumeScanning()
                self.model.scanBarcodeAgain()
                render()
            })]
    }

    func trailingSections(afterGroup groupID: String, render: @escaping () -> Void) -> [UKFormSection] {
        guard groupID == "quick" else { return [] }
        return [.init(id: "read-again", rows: [.init(id: "read-again", .custom { [scanReadAgain] in scanReadAgain })])]
    }

    static func factory(sourceID: String, makeModel: @escaping () -> ScanItemModel,
                        makeCamera: @escaping () -> ScanCameraController = { ScanCameraController() },
                        available: @escaping () async throws -> Void = {},
                        added: @escaping () async throws -> Void) -> UKServerUIFormFactory {
        .init(fields: ["camera": .scanCamera, "name": .text, "quantity": .number, "hasExpiry": .toggle,
                       "expiry": .date, "quickExpiry": .options, "prepared": .toggle, "location": .options],
              selectionOnly: false) {
            try await available()
            return UKServerUIScanForm(sourceID: sourceID, model: makeModel(), camera: makeCamera(), added: added)
        }
    }
}

// MARK: - Camera atoms, not a feature controller

@MainActor
final class UKServerUIScanCamera: UIView, UKFormCameraGeometryHost {
    private let session: UKServerUIScanForm
    private let finder = UKScanViewfinder(symbol: "barcode.viewfinder", label: "Live item scan camera feed", step: .barcode)
    private var cameraColumn: UKScanCameraColumn!
    private let bag = UKObservationBag()
    private var cameraTask: Task<Void, Never>?
    private var cameraKey = ""
    private var shownStep: ScanItemModel.Step?

    init(_ session: UKServerUIScanForm) {
        self.session = session
        super.init(frame: .zero)
        finder.onGeometryNeedsUpdate = { [weak self] in
            self?.ukRemeasureContainers(includingSelf: true)
            self?.setNeedsLayout()
        }
        cameraColumn = UKScanCameraColumn(finder: finder)
        addSubview(cameraColumn); cameraColumn.ukPin(to: self)
        finder.onSimulate = { [session] in Task { await session.camera.simulate(on: session.model) } }
        bag.observe(track: { [weak self] in
            guard let model = self?.session.model else { return }
            _ = model.step
            _ = model.wantedCamera
            _ = model.cameraStatus
            _ = model.lookupStatus
            _ = model.expiryStatus
            _ = model.barcodeCameraHidden
            _ = model.expiryCameraHidden
        }, apply: { [weak self] in self?.update() })
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    /// A self-sizing collection can transiently detach and reattach the camera cell; the session owns real shutdown.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { syncCamera() }
    }
    private func syncCamera() {
        let model = session.model
        let key = "\(model.step.rawValue)|\(model.wantedCamera?.rawValue ?? "-")"
        // Only starting needs a window; a stop (manual entry, Review) must run even after the row detaches.
        guard cameraKey != key, window != nil || model.wantedCamera == nil else { return }
        cameraKey = key
        cameraTask?.cancel()
        cameraTask = Task { await session.camera.sync(with: model) }
    }
    private func update() {
        let model = session.model, camera = session.camera
        syncCamera()
        finder.update(model: model, camera: camera)
        guard shownStep != model.step else { return }
        shownStep = model.step
        finder.onManual = model.step == .barcode ? { [session] in session.model.enterNameManually() }
            : { [session] in session.model.enterExpiryManually() }
        cameraColumn.showManual(
            title: model.step == .barcode ? "Manually Enter Name" : "Manually Enter Expiration Date",
            identifier: model.step == .barcode ? "scan.manualName" : "scan.manualExpiry"
        ) { [finder] in finder.onManual() }
    }

    /// Applies the camera height after the owning collection view has laid out its cells.
    @discardableResult
    func applyGeometry(in scroller: UIScrollView, before footer: UIView?) -> Bool {
        finder.applyGeometry(in: scroller, before: footer)
    }
}
#endif
