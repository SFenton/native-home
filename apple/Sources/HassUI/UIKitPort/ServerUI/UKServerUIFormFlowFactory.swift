#if os(iOS)
import HassCore
import HassDesign
import Observation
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
@Observable
final class UKServerUIFormFlowSession: ServerUISteppedFormSession, UKServerUIFormSessionViews {
    let identity: ServerUIDraft.Identity
    private let flow: ServerUIFormFlowSession
    private let footer = UKFormStepFooter()
    private(set) var loadingAttachmentFields = Set<String>()

    init(ownerID: String, flow: ServerUIFormFlowSession) {
        identity = .init(ownerId: ownerID, recordId: UUID().uuidString)
        self.flow = flow
    }

    /// The engine exposed to hosted tests; production UI still reads the session projections above.
    var engine: ServerUIFormFlowEngine { flow.engine }

    func press(_ target: String) async { await flow.press(target) }
    func detect(_ value: String) async { await flow.detect(value) }
    func capture(_ dataURL: String) async { await flow.capture(dataURL) }

    var groups: [ServerUIFormGroup] {
        guard !flow.isBusy, !flow.engine.done else { return [] }
        flow.engine.reconcile()
        return flow.visibleGroups.map { group in
            ServerUIFormGroup(id: group.id, title: group.title, footer: group.footer,
                              fields: group.fields.map(value))
        }
    }

    var hasChanges: Bool { !flow.engine.closed && !flow.engine.done && flow.engine.hasDraftChanges }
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
        if currentPrimaryIsSubmit, let message = flow.engine.blockingFailureMessage { return ServerUIFormStatus(message: message, severity: .error, identifier: "formflow.status") }
        guard let error = flow.engine.error else { return nil }
        return ServerUIFormStatus(message: error, severity: .error, identifier: "formflow.status")
    }
    var saveLabelOverride: String? {
        guard currentPrimaryIsSubmit else { return nil }
        return actionTitle(currentStep.primary)
    }
    var canSave: Bool { currentPrimaryIsSubmit && !isBusy && loadingAttachmentFields.isEmpty && primaryEnabled && flow.canSubmit && !flow.engine.hasUnrecoverableSubmitBlock }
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

    func save() async throws {
        guard loadingAttachmentFields.isEmpty else { throw ServerUIRecordFailure.busy }
        await flow.press("primary")
    }
    func reset() throws { throw ServerUIRecordFailure.invalidValue }
    func discard() throws { _ = flow.exit(confirmed: true) }

    func advance() throws { Task { await flow.press("primary") } }
    func retreat() throws { Task { await flow.press("__flow-back__") } }

    var hostsCameraViewfinder: Bool { currentFields.contains(where: \.control.isCamera) }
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
        case .choice, .segmented:
            guard let key = authored.key, let definition = flow.engine.flow.draft.first(where: { $0.key == key }), let dynamic = definition.optionsFrom else { return nil }
            let row = UKTodoPickerRow(title: field.label, identifier: identifier)
            return UKServerUIFormControl(view: row, updatesOnEveryRender: true) { [weak self] _, enabled in
                guard let self else { return }
                self.flow.engine.reconcile()
                let state = self.flow.engine.choiceState(key)
                let options = self.flow.engine.options(key)
                let text = self.flow.engine.choiceInvalid(key) ? "This choice is no longer available. Choose again." : state == "loading" ? dynamic.loadingText : state == "empty" ? dynamic.emptyText : state == "error" ? dynamic.errorText : nil
                row.update(options: options.map { .init($0.label, $0.value) }, selected: self.flow.engine.draft[key]?.string ?? "", placeholder: text) { [weak self] value in self?.flow.engine.set(key, .string(value)) }
                row.isUserInteractionEnabled = enabled && !options.isEmpty
            }
        case .stringList(let config):
            let row = UKStringListView(label: config.addLabel, placeholder: config.placeholder, identifier: identifier) { [weak self] items in
                if let key = authored.key { self?.flow.engine.set(key, .array(items.map(JSONValue.string))) }
            }
            return UKServerUIFormControl(view: row, measuresInnerView: true, updatesOnEveryRender: true) { [weak self] _, _ in if let key = authored.key { row.show(self?.flow.engine.draft[key]?.array?.compactMap(\.string) ?? []) } }
        case .weekdaySelect:
            let row = UKWeekdayPicker(title: field.label, days: [], identifier: identifier) { [weak self] days in
                if let key = authored.key { self?.flow.engine.set(key, .array(days.map { .string($0.rawValue) })) }
            }
            return UKServerUIFormControl(view: row, measuresInnerView: true, updatesOnEveryRender: true) { [weak self] _, _ in if let key = authored.key { row.show(days: (self?.flow.engine.draft[key]?.array ?? []).compactMap { $0.string.flatMap(Weekday.init(rawValue:)) }) } }
        case .repeatingGroup(let config):
            let definitions = Dictionary((flow.engine.flow.draft.first { $0.key == authored.key }?.fields ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            let row = UKRepeatingRowsView(config: config, identifier: identifier, definitions: definitions,
                visible: { [weak self] row, index, predicate in guard let self, let key = authored.key else { return true }; return self.flow.engine.rowVisible(key, row: row, index: index, predicate: predicate) },
                enabled: { [weak self] row, index, predicate in guard let self, let key = authored.key else { return true }; return self.flow.engine.rowVisible(key, row: row, index: index, predicate: predicate) },
                add: { [weak self] in if let key = authored.key { self?.flow.engine.addRow(key) } })
            return UKServerUIFormControl(view: row, measuresInnerView: true, updatesOnEveryRender: true) { [weak self] _, _ in
                guard let self, let key = authored.key else { return }
                row.show(self.flow.engine.rows(key), edit: { [weak self] id, field, value in self?.flow.engine.setRow(key, rowId: id, subKey: field, value: value) },
                    move: { [weak self] id, index in self?.flow.engine.moveRow(key, rowId: id, toIndex: index) },
                    remove: { [weak self] id in self?.flow.engine.removeRow(key, rowId: id) })
                if let error = self.flow.engine.rowError, error.key == key { row.focus(row: error.row, field: error.field) }
            }
        case .attachments(let config):
            weak var mounted: UKAttachmentsView?
            let row = UKAttachmentsView(config: config, identifier: identifier) { [weak self] upload in
                guard let self, let field = authored.identity else { return }
                if !self.flow.engine.attach(field, upload) { mounted?.showError(self.flow.engine.attachmentError(field, upload)) }
                mounted?.show(self.flow.engine.attachments(field), failed: self.flow.engine.failedAttachment(field))
            }
            mounted = row
            row.onLoadingChanged = { [weak self] loading in
                guard let self, let field = authored.identity else { return }
                if loading { self.loadingAttachmentFields.insert(field) } else { self.loadingAttachmentFields.remove(field) }
            }
            row.actions(retry: { [weak self] id in Task { if let field = authored.identity { await self?.flow.engine.retry(field, id: id) } } },
                        remove: { [weak self, weak row] id in
                            guard let self, let field = authored.identity else { return }
                            self.flow.engine.detach(field, id: id)
                            row?.show(self.flow.engine.attachments(field), failed: self.flow.engine.failedAttachment(field))
                        })
            return UKServerUIFormControl(view: row, measuresInnerView: true, updatesOnEveryRender: true) { [weak self] _, enabled in
                row.isUserInteractionEnabled = enabled
                if let field = authored.identity { row.show(self?.flow.engine.attachments(field) ?? [], failed: self?.flow.engine.failedAttachment(field)) }
            }
        case let .camera(camera):
            let armedWhen: ServerUIPredicate? = if case .detect(let detect) = camera { detect.armedWhen } else { nil }
            let row = UKServerUICameraRow(
                configuration: camera, label: field.label, identifier: identifier,
                armed: { [weak self] in
                    guard let self else { return false }
                    return armedWhen.map(self.flow.engine.evaluate) ?? true
                }, onOutput: { [weak self] output in
                    Task {
                        switch camera {
                        case .detect: await self?.flow.detect(output)
                        case .photo: await self?.flow.capture(output)
                        }
                    }
                }, onPhoto: { [weak self] data in Task { await self?.flow.capture(data) } })
            return UKServerUIFormControl(view: row, measuresInnerView: true,
                                         updatesOnEveryRender: armedWhen != nil) { _, enabled in row.update(enabled: enabled) }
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
        case .camera: .camera
        case .stringList, .weekdaySelect, .repeatingGroup, .attachments: .text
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
