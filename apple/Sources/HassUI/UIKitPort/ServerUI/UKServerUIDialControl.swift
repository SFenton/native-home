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

    private struct Preview {
        let value: Double
        var until: Double?
    }

    let dial = UKDialControlView()
    private let failure = TransientFailure()
    private let column = UIStackView()
    private let engineBag = UKObservationBag()
    private var definition: ServerUIDialControl?
    private var submissions: [Int: Submission] = [:]
    private var handledFailures: Set<Int> = []
    private var temperature: TemperaturePresentation?
    private var temperatureAttempt = 0
    private var deferredTemperatureDisplay: (() -> Void)?
    private var engines: [String: UKServerUIContinuousCommit] = [:]
    private var activeStopper: String?
    private var previews: [String: Preview] = [:]
    private var authoredSource: DialControlMath.Input?
    var onContinuousCall: ((String, String, Double, @escaping @MainActor (Bool) -> Void) -> Void)?
    var onContinuousEvent: ((ServerUIContinuousAction?, String, Double, Bool, @escaping @MainActor (Bool) -> Void) -> Void)?
    var onContinuousRelease: ((ServerUIContinuousAction?, String, Double) -> Void)?
    var isContinuousFailure: ((String) -> Bool)?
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
        dial.onContinuous = { [weak self] id, kind, value in
            guard let self, let engine = self.engines[id] else { return }
            self.activeStopper = id
            switch kind {
            case "begin": engine.begin(value, tag: id)
            case "move": engine.move(value)
            case "end":
                if self.authoredSource?.stoppers.first(where: { $0.id == id })?.value != value { self.previews[id] = .init(value: value) }
                else { self.previews[id] = nil }
                engine.end(value)
            case "cancel":
                engine.cancel()
                if self.previews[id]?.until == nil { self.previews[id] = nil }
            case "step":
                let raw = self.previews[id]?.value ?? self.authoredSource?.stoppers.first(where: { $0.id == id })?.value
                if self.authoredSource?.stoppers.first(where: { $0.id == id })?.value != value { self.previews[id] = .init(value: value) }
                else { self.previews[id] = nil }
                engine.step(value, tag: id, from: raw)
            default: break
            }
            self.refreshContinuous()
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

    private var now: Double { ProcessInfo.processInfo.systemUptime * 1_000 }

    private func refreshContinuous() {
        guard let content = dial.content, let source = authoredSource else { return }
        var shown = source
        for index in shown.stoppers.indices {
            let stopper = shown.stoppers[index]
            if let raw = stopper.value { _ = engines[stopper.id]?.displayed(raw) }
            if let raw = stopper.value, let preview = previews[stopper.id] {
                if raw == preview.value || preview.until.map({ now >= $0 }) == true { previews[stopper.id] = nil }
                else { shown.stoppers[index].value = preview.value }
            }
        }
        dial.apply(content, source: shown)
    }

    func continuousValues(id: String, value: Double) -> [String: JSONValue] {
        guard let source = authoredSource else { return [id: .number(value)] }
        var values = source.stoppers.compactMap { item in item.value.map { (item.id, JSONValue.number($0)) } }
        for (key, preview) in previews {
            if let index = values.firstIndex(where: { $0.0 == key }) { values[index].1 = .number(preview.value) }
        }
        values.removeAll { $0.0 == id }; values.append((id, .number(value)))
        return Dictionary(uniqueKeysWithValues: values)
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
            engines.removeAll()
            engineBag.removeAll()
            previews.removeAll()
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
        authoredSource = source
        dial.usesContinuous = definition.temperatureCommand == nil
        if dial.usesContinuous {
            for stopper in definition.stoppers {
                let lane = definition.action == nil ? definition.node.id + "#" + stopper.id : definition.node.id
                let key = definition.action == nil ? stopper.id : definition.stoppers.first?.id ?? stopper.id
                if key != stopper.id, let shared = engines[key] { engines[stopper.id] = shared; continue }
                guard engines[stopper.id] == nil else { continue }
                let engine = UKServerUIContinuousCommit(policy: definition.commit, min: definition.range.min, max: definition.range.max,
                                                        step: definition.range.step, hasAction: definition.action != nil || stopper.action != nil,
                                                        hasDragCall: definition.onDragChange?.hasCall == true,
                                                        primary: { [weak self] value, _, done in
                    let id = definition.action == nil ? stopper.id : (self?.engines[stopper.id]?.currentEffectTag ?? self?.engines[stopper.id]?.inFlightTag ?? self?.activeStopper ?? self?.dial.editor.activeID ?? stopper.id)
                    if let self {
                        self.previews[id] = .init(value: value, until: self.now + 4_000)
                        self.onContinuousCall?(id, lane, value) { [weak self] ok in
                            guard let self else { done(ok); return }
                            done(ok)
                            if !ok, self.engines[id]?.hasFailedHold == true {
                                if definition.action != nil { self.previews.removeAll() } else { self.previews[id] = nil }
                                if self.isContinuousFailure?(lane) != false {
                                    let text = self.dial.content?.formatted(value) ?? String(value)
                                    self.failure.show(definition.failureText.replacingOccurrences(of: "{value}", with: text))
                                }
                                self.refreshContinuous()
                            }
                        } ?? done(true)
                    } else { done(true) }
                },
                                                        drag: { [weak self] value, call, done in
                    let id = definition.action == nil ? stopper.id : (self?.engines[stopper.id]?.currentEffectTag ?? self?.activeStopper ?? stopper.id)
                    self?.onContinuousEvent?(definition.onDragChange, id, value, call, done) ?? done(true)
                }, release: { [weak self] value in
                    let id = definition.action == nil ? stopper.id : (self?.engines[stopper.id]?.currentEffectTag ?? self?.activeStopper ?? stopper.id)
                    self?.onContinuousRelease?(definition.onRelease, id, value)
                })
                engines[stopper.id] = engine
                engineBag.observe(track: { [weak engine] in _ = engine?.revision }, apply: { [weak self] in self?.refreshContinuous() })
            }
        } else { engines.removeAll() }
        column.arrangedSubviews.compactMap { $0 as? UKFailureCaption }.first?.accessibilityIdentifier = definition.node.id + ".failure"
        dial.apply(content, source: source)
        if dial.usesContinuous { refreshContinuous() }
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
