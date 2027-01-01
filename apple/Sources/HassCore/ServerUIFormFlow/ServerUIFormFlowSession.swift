import Foundation
import Observation

// MARK: - Presentation values

/// One currently visible form-flow field, including its live scalar value and enabled state.
public struct ServerUIFormFlowPresentedField: Equatable, Sendable {
    /// The stable authored field identity.
    public let id: String
    /// The bound draft key, when the control edits one.
    public let key: String?
    /// The displayed label.
    public let label: String
    /// The authored control configuration.
    public let control: ServerUIFormFlow.Control
    /// The input placeholder, when authored.
    public let placeholder: String?
    /// The current scalar value, when one is present.
    public let value: JSONValue?
    /// Whether the field is required on submit.
    public let required: Bool
    /// Whether the field accepts interaction now.
    public let enabled: Bool

    /// Creates a presentation field.
    public init(id: String, key: String?, label: String, control: ServerUIFormFlow.Control,
                placeholder: String?, value: JSONValue?, required: Bool, enabled: Bool) {
        self.id = id
        self.key = key
        self.label = label
        self.control = control
        self.placeholder = placeholder
        self.value = value
        self.required = required
        self.enabled = enabled
    }
}

/// One currently visible group in the active form-flow step.
public struct ServerUIFormFlowPresentedGroup: Equatable, Sendable {
    /// The stable authored group id.
    public let id: String
    /// The evaluated group title.
    public let title: String
    /// The evaluated group footer.
    public let footer: String
    /// The group's visible fields in authored order.
    public let fields: [ServerUIFormFlowPresentedField]

    /// Creates a presentation group.
    public init(id: String, title: String, footer: String, fields: [ServerUIFormFlowPresentedField]) {
        self.id = id
        self.title = title
        self.footer = footer
        self.fields = fields
    }
}

// MARK: - Session

/// Presentation and action dispatch over a form-flow engine, ready for the N4 UIKit bridge without coupling to UI code.
@MainActor
@Observable
public final class ServerUIFormFlowSession {
    /// The engine this session presents.
    public let engine: ServerUIFormFlowEngine

    /// Creates a session over an engine.
    public init(engine: ServerUIFormFlowEngine) { self.engine = engine }

    /// The visible groups and fields on the active step, without hidden fields.
    public var visibleGroups: [ServerUIFormFlowPresentedGroup] {
        let step = engine.flow.steps[stepIndex]
        let visibleIDs = Set(engine.visibleFieldIDs)
        let busy = engine.isBusy
        return step.groups.compactMap { group -> ServerUIFormFlowPresentedGroup? in
            guard engine.evaluate(group.visibleWhen ?? .all([])) else { return nil }
            let fields = group.fields.compactMap { field -> ServerUIFormFlowPresentedField? in
                guard let id = field.identity, visibleIDs.contains(id) else { return nil }
                let enabled = !busy && (field.enabledWhen.map(engine.evaluate) ?? true)
                return ServerUIFormFlowPresentedField(id: id, key: field.key, label: field.label,
                                                        control: field.control, placeholder: field.placeholder,
                                                        value: field.key.flatMap { engine.draft[$0] },
                                                        required: field.required, enabled: enabled)
            }
            return ServerUIFormFlowPresentedGroup(id: group.id, title: text(group.title) ?? "", footer: text(group.footer) ?? "", fields: fields)
        }
    }

    /// The active subtitle and joined instruction paragraphs.
    public var header: ServerUIFormHeader? {
        let step = engine.flow.steps[stepIndex]
        let instructions = step.instructions.map(text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return ServerUIFormHeader(subtitle: text(engine.flow.subtitle), instructions: instructions.isEmpty ? nil : instructions)
    }

    /// The active status line.
    public var status: ServerUIFormStatus? {
        guard let status = engine.status else { return nil }
        let severity: ServerUIFormStatus.Severity = switch status.severity {
        case .info: .info
        case .warning: .warning
        case .error: .error
        }
        return ServerUIFormStatus(message: status.text, severity: severity, identifier: "formflow.status")
    }

    /// The generic stepped-form progress projection.
    public var progress: ServerUIFormProgress {
        let step = engine.flow.steps[stepIndex]
        let enabled = !engine.isBusy && (step.primary.enabledWhen.map(engine.evaluate) ?? true)
        let title = engine.done ? text(engine.flow.submit.done.title) : text(step.primary.label)
        return ServerUIFormProgress(
            subtitle: header?.subtitle ?? "",
            forwardTitle: text(step.primary.label),
            forwardEnabled: enabled,
            hasPrevious: engine.canGoBack(),
            canSubmit: engine.canSubmit,
            completionTitle: engine.done ? title : nil,
            completionIdentifier: engine.done ? "formflow.done" : nil
        )
    }

    /// The authored copy for the first blocking operation currently running.
    public var busyText: String? {
        guard let operand = runningBlockingOperation()?.busyText else { return nil }
        return text(operand)
    }

    /// The evaluated completion title, if present.
    public var doneTitle: String? { engine.done ? text(engine.flow.submit.done.title) : nil }

    /// The evaluated completion message, if present.
    public var doneMessage: String? { engine.done ? text(engine.flow.submit.done.message) : nil }

    /// The copy required to confirm an exit while a blocking operation runs.
    public var exitConfirmation: ServerUIFormFlow.Confirmation? {
        guard let running = runningBlockingOperation(),
              (running.exitWhileBusy ?? engine.flow.exit?.whileBusy) == .confirm else { return nil }
        return engine.flow.exit?.confirmation
    }

    /// Whether a blocking operation is running.
    public var isBusy: Bool { engine.isBusy }

    /// Whether no current operation blocks submission.
    public var canSubmit: Bool { engine.canSubmit }

    /// Sets one scalar draft value.
    public func set(_ key: String, _ value: JSONValue) { engine.set(key, value) }

    /// Clears one scalar draft value.
    public func clear(_ key: String) { engine.clear(key) }

    /// Dispatches a primary, secondary, Back, preset or field-button action.
    public func press(_ target: String) async { await engine.press(target) }

    /// Dispatches a value the camera read to the active camera field.
    public func detect(_ value: String) async { await engine.detect(value) }

    /// Dispatches a JPEG data URL to the active camera field.
    public func capture(_ dataURL: String) async { await engine.capture(dataURL) }
    public func capture(_ data: Data) async { await engine.capture(data) }

    /// Returns the engine's exact exit decision.
    public func exit(confirmed: Bool = false) -> ServerUIFormFlowExitDecision { engine.exit(confirmed: confirmed) }

    /// Whether the current navigation can return to a previous visit.
    public func canGoBack() -> Bool { engine.canGoBack() }

    /// Whether a preset matches the current draft value.
    public func presetSelected(fieldId: String, presetIndex: Int) -> Bool {
        engine.presetSelected(fieldId: fieldId, presetIndex: presetIndex)
    }

    /// Closes the session and abandons running work.
    public func close() { engine.close() }

    /// Returns the authored unavailable copy if the submit service is not installed.
    public func checkAvailability() async throws -> String? { try await engine.checkAvailability() }

    // MARK: Helpers

    private var stepIndex: Int {
        engine.flow.steps.firstIndex { $0.id == engine.stepID } ?? 0
    }

    private func runningBlockingOperation() -> ServerUIFormFlow.Operation? {
        engine.flow.operations.first { $0.mode == .blocking && engine.states[$0.id] == .running }
    }

    private func text(_ operand: ServerUIOperand?) -> String? {
        guard let operand, let value = engine.evaluate(operand), value != .null else { return nil }
        return ServerUIOperand.scalarText(value)
    }

    private func text(_ operand: ServerUIOperand) -> String { text(Optional(operand)) ?? "" }
}
