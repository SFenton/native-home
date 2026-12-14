#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Form-flow factory

/// Bridges an authored form flow and its app host to the canonical native form-session protocols.
@MainActor
enum UKServerUIFormFlowFactory {
    static func make(_ form: ServerUICompositionDocument.Form, flow: ServerUIFormFlow,
                     host: any ServerUIFormFlowHost, reader: any ServerUIReading) -> UKServerUIFormFactory {
        let fields = Dictionary(form.fields.map { ($0.key, $0.control) }, uniquingKeysWith: { first, _ in first })
        return UKServerUIFormFactory(fields: fields, selectionOnly: false) {
            let engine = ServerUIFormFlowEngine(flow: flow, reader: reader, host: host)
            let presented = ServerUIFormFlowSession(engine: engine)
            if let unavailable = try await presented.checkAvailability() {
                throw ServerUIRecordFailure.unavailable(unavailable)
            }
            return UKServerUIFormFlowSession(ownerID: form.node.id, flow: presented)
        }
    }
}

// MARK: - Session adapter

/// Projects ``ServerUIFormFlowSession`` into the generic UIKit form protocols without a second state path.
@MainActor
final class UKServerUIFormFlowSession: ServerUISteppedFormSession, UKServerUIFormSessionViews {
    let identity: ServerUIDraft.Identity
    private let flow: ServerUIFormFlowSession
    private let footer = UKFormStepFooter()

    init(ownerID: String, flow: ServerUIFormFlowSession) {
        identity = .init(ownerId: ownerID, recordId: UUID().uuidString)
        self.flow = flow
    }

    /// The engine exposed to hosted tests; production UI still reads the session projections above.
    var engine: ServerUIFormFlowEngine { flow.engine }

    func press(_ target: String) async { await flow.press(target) }
    func scan(_ code: String) async { await flow.scan(code) }
    func capture(_ dataURL: String) async { await flow.capture(dataURL) }

    var groups: [ServerUIFormGroup] {
        guard !flow.isBusy, !flow.engine.done else { return [] }
        return flow.visibleGroups.map { group in
            ServerUIFormGroup(id: group.id, title: group.title, footer: group.footer,
                              fields: group.fields.map(value))
        }
    }

    var hasChanges: Bool { !flow.engine.closed && !flow.engine.done && !flow.engine.touched.isEmpty }
    var isBusy: Bool { !flow.engine.closed && flow.isBusy }
    var exitWhileBusy: ServerUIBusyExit {
        guard isBusy else { return .blocked }
        if let confirmation = flow.exitConfirmation {
            return .confirm(title: confirmation.title, message: confirmation.message,
                             confirmLabel: confirmation.confirmLabel)
        }
        return .cancel
    }
    var header: ServerUIFormHeader? { flow.header }
    var status: ServerUIFormStatus? {
        if flow.engine.done { return nil }
        if let status = flow.status { return status }
        if let error = flow.engine.error {
            return ServerUIFormStatus(message: error, severity: .error, identifier: "formflow.status")
        }
        if currentPrimaryIsSubmit, let blocked = flow.engine.blockingFailureMessage {
            return ServerUIFormStatus(message: blocked, severity: .error, identifier: "formflow.status")
        }
        return nil
    }
    var saveLabelOverride: String? {
        guard currentPrimaryIsSubmit else { return nil }
        return actionTitle(currentStep.primary)
    }
    var canSave: Bool {
        currentPrimaryIsSubmit && !isBusy && primaryEnabled && !flow.engine.hasUnrecoverableSubmitBlock
    }
    var error: String? { nil }
    var canReset: Bool { false }
    var resetLabel: String { "Reset Changes" }
    var dismissesOnSave: Bool { flow.engine.done && flow.engine.flow.submit.done.mode != .confirm }
    var confirmsDiscard: Bool { !flow.engine.closed && !isBusy && flow.engine.flow.exit?.withChanges == .confirm }
    var guardsInteractiveDismissal: Bool { !flow.engine.closed && ((hasChanges && confirmsDiscard) || isBusy) }

    var progress: ServerUIFormProgress {
        if flow.engine.done {
            return .init(subtitle: flow.header?.subtitle ?? "",
                         forwardTitle: nil, forwardEnabled: false, hasPrevious: false, canSubmit: false,
                         completionTitle: "Done", completionIdentifier: "formflow.done")
        }
        return .init(
            subtitle: flow.header?.subtitle ?? "",
            forwardTitle: (flow.isBusy || currentPrimaryIsSubmit) ? nil : actionTitle(currentStep.primary),
            forwardEnabled: !flow.isBusy && primaryEnabled,
            hasPrevious: flow.canGoBack(),
            canSubmit: currentPrimaryIsSubmit
        )
    }

    func set(_ value: ServerUICompositionDocument.LocalValue, group: String, field: String) throws {
        guard let authored = presentedField(id: field), let key = authored.key else {
            throw ServerUIRecordFailure.invalidField
        }
        flow.set(key, json(value))
    }

    func save() async throws { await flow.press("primary") }
    func reset() throws { throw ServerUIRecordFailure.invalidValue }
    func discard() throws { _ = flow.exit(confirmed: true) }

    func advance() throws { Task { await flow.press("primary") } }
    func retreat() throws { Task { await flow.press("__flow-back__") } }

    var hostsCameraViewfinder: Bool { currentFields.contains {
        switch $0.control { case .barcodeScanner, .photoCapture: true; default: false }
    } }
    var backIdentifier: String { "formflow.back" }
    var backWhileBusyExits: Bool { true }
    var confirmationIdentifier: String? { "formflow.primary" }
    var pinsFooterAtAccessibilitySizes: Bool { true }
    var ownsStepFooter: Bool { true }

    func canRender(_ field: ServerUIFormValue) -> Bool { presentedField(id: field.key) != nil }
    func isValidDescriptor(_ field: ServerUIFormValue) -> Bool { canRender(field) }
    func fieldIdentifier(_ field: ServerUIFormValue) -> String? {
        "formflow.\(currentStep.id).\(field.key)"
    }

    func control(for field: ServerUIFormValue, identifier: String,
                 report: @escaping (any Error) -> Void) -> UKServerUIFormControl? {
        guard let authored = presentedField(id: field.key) else { return nil }
        switch authored.control {
        case let .barcodeScanner(scanner):
            let row = UKServerUIBarcodeScannerRow(
                configuration: scanner, identifier: identifier,
                armed: { [weak self] in
                    guard let self else { return false }
                    return scanner.armedWhen.map(self.flow.engine.evaluate) ?? true
                }, onScan: { [weak self] code in
                    Task { await self?.flow.scan(code) }
                })
            return UKServerUIFormControl(view: row, measuresInnerView: true,
                                          updatesOnEveryRender: scanner.armedWhen != nil) { _, enabled in row.update(enabled: enabled) }
        case let .photoCapture(capture):
            let row = UKServerUIPhotoCaptureRow(configuration: capture, identifier: identifier) { [weak self] dataURL in
                Task { await self?.flow.capture(dataURL) }
            }
            return UKServerUIFormControl(view: row, measuresInnerView: true) { _, enabled in row.update(enabled: enabled) }
        case let .datePresets(presets, _):
            let row = UKFormDatePresetsView(presets: presets, identifier: identifier,
                selected: { [weak self] index in self?.flow.presetSelected(fieldId: field.key, presetIndex: index) == true },
                choose: { [weak self] index in Task { await self?.flow.press("\(field.key):\(index)") } })
            return UKServerUIFormControl(view: row) { _, enabled in row.update(enabled: enabled) }
        case let .button(_, role):
            let row = UKFormActionRow(title: field.label, role: role, identifier: identifier)
            row.onTap = { [weak self, weak row] in
                row?.window?.endEditing(true)
                Task { await self?.flow.press(field.key) }
            }
            return UKServerUIFormControl(view: row) { _, enabled in row.show(isEnabled: enabled) }
        case let .note(operand):
            let label = UILabel.uk(.footnote, ink: UKDesignInk.secondary)
            label.numberOfLines = 0
            label.accessibilityIdentifier = identifier
            label.adjustsFontForContentSizeCategory = true
            label.isAccessibilityElement = true
            let update: (ServerUIFormValue, Bool) -> Void = { [weak self] _, _ in
                label.text = self.flatMap { $0.flow.engine.evaluate(operand) }.flatMap(Self.scalarText) ?? ""
                label.accessibilityLabel = label.text
            }
            return UKServerUIFormControl(view: label, updatesOnEveryRender: true, update: update)
        default:
            return nil
        }
    }

    func footerView(forwardAction: @escaping () -> Void) -> (view: UIView, clearanceAnchor: UIView)? {
        guard !flow.isBusy, !flow.engine.done else { return nil }
        let primary = currentPrimaryIsSubmit ? nil : actionTitle(currentStep.primary)
        let secondary = currentStep.secondary.map(actionTitle)
        guard primary != nil || secondary != nil else { return nil }
        footer.onPrimary = { [weak self] in Task { await self?.flow.press("primary") } }
        footer.onSecondary = { [weak self] in Task { await self?.flow.press("secondary") } }
        footer.update(
            primaryTitle: primary,
            primaryEnabled: !flow.isBusy && primaryEnabled,
            secondaryTitle: secondary,
            secondaryEnabled: !flow.isBusy && secondaryEnabled
        )
        return (footer, footer.clearanceAnchor)
    }

    func leadingSections(render: @escaping () -> Void) -> [UKFormSection] {
        if flow.engine.done, let title = flow.doneTitle {
            let state = UKFormFlowDoneView(title: title, message: flow.doneMessage)
            return [.init(id: "done", rows: [.init(id: "done", .clear { state })])]
        }
        if let busy = flow.busyText {
            return [.init(id: "busy", rows: [.init(id: "busy-\(busy)", .clear { UKFormBusyRow(busy) })])]
        }
        return []
    }

    func trailingRows(forGroup groupID: String, render: @escaping () -> Void) -> [UKFormRow] { [] }
    func trailingSections(afterGroup groupID: String, render: @escaping () -> Void) -> [UKFormSection] { [] }

    // MARK: Helpers

    private var currentStep: ServerUIFormFlow.Step {
        flow.engine.flow.steps.first { $0.id == flow.engine.stepID } ?? flow.engine.flow.steps[0]
    }
    private var currentFields: [ServerUIFormFlow.Field] { currentStep.groups.flatMap(\.fields) }
    private var currentPrimaryIsSubmit: Bool { currentStep.primary.actions.last == .submit }
    private var primaryEnabled: Bool {
        currentStep.primary.enabledWhen.map(flow.engine.evaluate) ?? true
    }
    private var secondaryEnabled: Bool {
        currentStep.secondary?.enabledWhen.map(flow.engine.evaluate) ?? true
    }
    private func actionTitle(_ action: ServerUIFormFlow.StepAction) -> String {
        flow.engine.evaluate(action.label).flatMap(Self.scalarText) ?? ""
    }
    private static func scalarText(_ value: JSONValue) -> String? {
        switch value {
        case .string(let text): text
        case .number(let number): number.formatted()
        case .bool(let flag): String(flag)
        case .null, .array, .object: nil
        }
    }
    private func presentedField(id: String) -> ServerUIFormFlow.Field? {
        currentFields.first { $0.identity == id }
    }
    private func value(_ field: ServerUIFormFlowPresentedField) -> ServerUIFormValue {
        let control: ServerUICompositionDocument.Form.Control = switch field.control {
        case .text: .text
        case .multiline: .multiline
        case .number: .number
        case .toggle: .toggle
        case .choice: .choice
        case .date: .date
        case .time: .time
        case .percent: .percent
        case .segmented: .segmented
        case .datePresets: .date
        case .barcodeScanner, .photoCapture: .scanCamera
        case .button, .note: .text
        }
        let draft = field.key.flatMap { key in flow.engine.flow.draft.first { $0.key == key } }
        let rule: ServerUICompositionDocument.LocalField.Rule
        let local: ServerUICompositionDocument.LocalValue
        switch draft?.kind {
        case .number:
            rule = .number(minimum: draft?.bounds?.min ?? -1_000_000,
                           maximum: draft?.bounds?.max ?? 1_000_000,
                           step: draft?.bounds?.step ?? 1)
            local = .number(field.value?.number ?? 0)
        case .boolean:
            rule = .boolean
            local = .boolean(field.value?.bool ?? false)
        case .choice:
            rule = .choice(options: (draft?.options ?? []).map { .init(id: $0.value, label: $0.label) })
            local = .string(field.value?.string ?? "")
        case .date:
            rule = .string(maxLength: 10)
            local = .string(field.value?.string ?? "")
        default:
            rule = .string(maxLength: draft?.maxLength ?? 16_384)
            local = .string(field.value?.string ?? "")
        }
        var value = ServerUIFormValue(key: field.id, label: field.label, control: control, rule: rule,
                                      value: local, visible: true, required: field.required)
        value.enabled = field.enabled
        return value
    }
    private func json(_ value: ServerUICompositionDocument.LocalValue) -> JSONValue {
        switch value {
        case .string(let text): .string(text)
        case .number(let number): .number(number)
        case .boolean(let boolean): .bool(boolean)
        }
    }
}

// MARK: - Done state

@MainActor
private final class UKFormFlowDoneView: UIView {
    init(title: String, message: String?) {
        super.init(frame: .zero)
        let glyph = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        glyph.tintColor = UKDesignInk.success
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 64)
        glyph.isAccessibilityElement = false
        let titleLabel = UILabel.uk(.title2, weight: .bold, ink: UKDesignInk.primary, alignment: .center)
        titleLabel.text = title
        let stack = UIStackView(arrangedSubviews: [glyph, titleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = HassTokens.Spacing.s
        if let message {
            let messageLabel = UILabel.uk(.body, ink: UKDesignInk.secondary, alignment: .center)
            messageLabel.text = message
            messageLabel.numberOfLines = 0
            stack.addArrangedSubview(messageLabel)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: HassTokens.Spacing.xl),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -HassTokens.Spacing.xl),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 260),
        ])
        isAccessibilityElement = true
        accessibilityLabel = [title, message].compactMap { $0 }.joined(separator: ", ")
        accessibilityTraits = .staticText
        accessibilityIdentifier = "formflow.done.state"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
