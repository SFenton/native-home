#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Bound authored dial

/// Keeps the reusable dial's optimistic edit beside the shared transient failure caption.
@MainActor
final class UKServerUIDialControl: UIView, UKGridWrapping {
    struct TemperaturePresentation: Equatable {
        var target: String
        var edit: ServerUIClimateAdapter.TemperatureEdit?
    }

    private struct Submission {
        let transaction: DialControlEditor.Transaction
        let value: Double?
    }

    let dial = UKDialControlView()
    private let failure = TransientFailure()
    private let column = UIStackView()
    private var definition: ServerUIDialControl?
    private var submissions: [Int: Submission] = [:]
    private var handledFailures: Set<Int> = []
    private var temperature: TemperaturePresentation?
    private var temperatureAttempt = 0
    private var deferredTemperatureDisplay: (() -> Void)?
    var onTemperatureCommit: ((DialControlEditor.Commit, ServerUIClimateAdapter.TemperatureEdit, @escaping @MainActor () -> Void) -> Void)?
    var onCommit: (DialControlEditor.Commit, @escaping (UKServerUICallSubmission) -> Void) -> Void = { _, finish in
        finish(.rejected)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        column.axis = .vertical
        column.spacing = HassTokens.Spacing.s
        column.alignment = .fill
        addSubview(column)
        column.ukPin(to: self)
        column.addArrangedSubview(dial)
        let caption = UKFailureCaption(failure)
        column.addArrangedSubview(caption)
        dial.onEditingChanged = { [weak self] editing in
            guard let self, !editing, let deferredTemperatureDisplay else { return }
            self.deferredTemperatureDisplay = nil
            deferredTemperatureDisplay()
        }
        dial.onCommit = { [weak self] commit in
            guard let self, let definition else { return }
            if definition.temperatureCommand != nil {
                submitTemperature(commit, definition: definition)
                return
            }
            let transaction = dial.transaction(for: commit, grouped: definition.action != nil)
            let submitted = Submission(
                transaction: transaction,
                value: commit.values[commit.id])
            failure.clear()
            var finished = false
            onCommit(commit) { [weak self] result in
                guard let self, !finished else { return }
                finished = true
                switch result {
                case .sent(let attempt):
                    submissions[attempt] = submitted
                    if submissions.count > 32 {
                        let removed = submissions.keys.sorted().dropLast(32)
                        for id in removed { submissions[id] = nil }
                    }
                case .rejected:
                    _ = dial.rollBack(transaction)
                }
            }
        }
    }

    private func submitTemperature(_ commit: DialControlEditor.Commit, definition: ServerUIDialControl) {
        let transaction = dial.transaction(for: commit, grouped: true)
        temperatureAttempt += 1
        let attempt = temperatureAttempt
        failure.clear()
        let rejected: @MainActor () -> Void = { [weak self] in
            guard let self, temperatureAttempt == attempt, self.definition == definition else { return }
            dial.rollBack(transaction)
            let text = commit.values[commit.id].flatMap { dial.content?.formatted($0) } ?? ""
            failure.show(definition.failureText.replacingOccurrences(of: "{value}", with: text))
        }
        guard deferredTemperatureDisplay == nil, let edit = temperature?.edit, let onTemperatureCommit else { rejected(); return }
        onTemperatureCommit(commit, edit, rejected)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        ceil(column.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: gridHeight(forWidth: size.width))
    }

    /// Applies a new house reading; an authored definition change resets a drag rather than retargeting it mid-flight.
    func apply(_ definition: ServerUIDialControl, content: UKDialControlContent, source: DialControlMath.Input, failureIDs: [Int],
               temperature: TemperaturePresentation? = nil) {
        if definition.temperatureCommand != nil, self.definition == definition, dial.isEditing,
           (self.temperature != temperature || deferredTemperatureDisplay != nil) {
            deferredTemperatureDisplay = { [weak self] in
                self?.apply(definition, content: content, source: source, failureIDs: failureIDs, temperature: temperature)
            }
            return
        }
        deferredTemperatureDisplay = nil
        if self.definition != definition {
            temperatureAttempt += 1
            dial.resetEdits()
            submissions.removeAll()
            handledFailures.removeAll()
            failure.clear()
        } else if self.temperature != temperature {
            temperatureAttempt += 1
            dial.resetEdits()
            failure.clear()
        }
        self.temperature = temperature
        self.definition = definition
        column.arrangedSubviews.compactMap { $0 as? UKFailureCaption }.first?.accessibilityIdentifier = definition.node.id + ".failure"
        dial.apply(content, source: source)
        var refused: Submission?
        for failureID in failureIDs where handledFailures.insert(failureID).inserted {
            if let submitted = submissions.removeValue(forKey: failureID),
               dial.rollBack(submitted.transaction) {
                refused = submitted
            }
        }
        if let refused {
            failure.show(definition.failureText.replacingOccurrences(
                of: "{value}",
                with: refused.value.map(content.formatted) ?? String(definition.range.min)))
        }
        if handledFailures.count > 64 {
            let removed = handledFailures.sorted().dropLast(64)
            handledFailures.subtract(removed)
        }
    }
}
#endif
