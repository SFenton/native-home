#if os(iOS)
import HassCore
import UIKit

// MARK: - What a control draws

/// What a value control draws, whatever backs its value (scene-local state or a Home Assistant entity).
///
/// One description serves both `local-control` and `bound-control`, so a bound control is exactly the canonical control a local
/// one is: the same switch row, stepper, picker, segmented choice and slider, never a second look.
struct UKServerUIControlSpec: Equatable {
    typealias D = ServerUICompositionDocument

    enum Face: Equatable {
        case toggle
        case stepper(minimum: Double, maximum: Double, step: Double, format: String?)
        case slider(minimum: Double, maximum: Double, step: Double, format: String?)
        /// A menu button.
        case choice([D.LocalField.Option])
        /// 2 to 4 segments (a menu at accessibility sizes).
        case segmented([D.LocalField.Option])
        case text(placeholder: String)
    }

    var title: String
    var identifier: String
    var face: Face
    /// Leading SF Symbol drawn on the row (when authored for a dropdown choice).
    var symbol: String?
    /// Said under the title while the value cannot be read (bound controls only).
    var unavailableText: String?
    /// A toggle row's own parts and face (`sh.bound-row-parts@1`, `sh.check-face@1`); `nil` is the plain switch row.
    var row: Row?
}

/// A source of a control's value and a sink for what the person asks for.
///
/// The control keeps no copy: it shows ``value()`` and, after reporting a request through ``send(_:)``, puts the shown value back
/// until the source hands it the new one (`.agents/design/controller-bound-controls.md`).
@MainActor
protocol UKServerUIControlBinding {
    var spec: UKServerUIControlSpec { get }
    /// The value now, or `nil` while it cannot be read. Call it inside an observation so a change redraws the control.
    func value() -> JSONValue?
    /// Reports what the person asked for.
    func send(_ value: JSONValue)
    /// What a toggle row's parts show now (its subtitle, glyph tint and failure); `nil` for a control with none. Call it inside an observation.
    func rowDetails() -> UKServerUIRowDetails?
}

extension UKServerUIControlBinding {
    func rowDetails() -> UKServerUIRowDetails? { nil }
}

// MARK: - Scene-local state

/// A control over a scene-local field: the value is the field's, a request writes it.
struct UKServerUILocalBinding: UKServerUIControlBinding {
    let spec: UKServerUIControlSpec
    private let current: ServerUICompositionDocument.LocalValue
    private let write: (ServerUICompositionDocument.LocalValue) -> Void

    init?(_ definition: ServerUICompositionDocument.LocalControl, field: ServerUICompositionDocument.LocalField,
          value: ServerUICompositionDocument.LocalValue, send: @escaping (ServerUICompositionDocument.LocalValue) -> Void) {
        typealias Face = UKServerUIControlSpec.Face
        let face: Face
        switch (definition.kind, field.rule) {
        case (.toggle, .boolean): face = .toggle
        case (.stepper, .number(let minimum, let maximum, let step)):
            face = .stepper(minimum: minimum, maximum: maximum, step: step, format: nil)
        case (.choice, .choice(let options)): face = .choice(options)
        case (.segmentedChoice, .choice(let options)): face = .segmented(options)
        case (.textField, .string): face = .text(placeholder: definition.placeholder)
        default: return nil
        }
        spec = UKServerUIControlSpec(title: definition.node.title, identifier: definition.node.id, face: face, unavailableText: nil)
        current = value
        write = send
    }

    func value() -> JSONValue? { current.json }
    func send(_ value: JSONValue) { if let local = ServerUICompositionDocument.LocalValue(json: value) { write(local) } }
}

// MARK: - Home Assistant entity

/// A control over entity state: the value is read from the document's `ha-entity` sources and a request sends an authored call.
struct UKServerUIBoundBinding: UKServerUIControlBinding {
    typealias D = ServerUICompositionDocument
    let control: D.BoundControl
    let reader: UKServerUIReader
    /// What a string slot says (the row's subtitle); `nil` when the control has none to resolve.
    var strings: ((D.StringValue) -> UKServerUIValue<String>)?
    /// Whether the last call from the control failed (the row's failure words show under it).
    var failed = false
    /// Sends one authored call with the control's new value (the slot names which of the control's calls it is).
    let dispatch: (ServerUICallService, JSONValue?, String) -> Void
    var sendResult: ((ServerUICallService, JSONValue, String, @escaping @MainActor @Sendable (Bool) -> Void) -> Void)?
    var player: ((ServerUIControlAction, JSONValue?, String) -> Void)?
    /// Runs the whole send (current value, polarity and dispatch) in the installing view's current cell.
    var withCurrentSender: (@escaping () -> Void) -> Void = { run in run() }
    var continuous: ((ServerUICallService, Double, @escaping @MainActor (Bool) -> Void) -> Void)?
    var event: ((ServerUIContinuousAction?, Double, Bool, @escaping @MainActor (Bool) -> Void) -> Void)?
    var releaseEvent: ((ServerUIContinuousAction?, Double) -> Void)?

    var spec: UKServerUIControlSpec {
        let face: UKServerUIControlSpec.Face
        switch control.kind {
        case .toggle, .button: face = .toggle
        case .stepper:
            let range = control.range ?? .init(minimum: 0, maximum: 100, step: 1)
            face = .stepper(minimum: range.minimum, maximum: range.maximum, step: range.step, format: control.valueFormat)
        case .slider:
            let range = control.range ?? .init(minimum: 0, maximum: 100, step: 5)
            face = .slider(minimum: Double(range.minimum), maximum: Double(range.maximum), step: Double(range.step), format: control.valueFormat)
        case .choice:
            let options = shownOptions
            switch control.row.choiceFace {
            case .dropdown: face = .choice(options)
            case .segmented: face = .segmented(options)
            default: face = options.count <= 4 ? .segmented(options) : .choice(options)
            }
        case .colorPicker: face = .text(placeholder: "")
        case .textSubmit: face = .text(placeholder: control.input?.placeholder ?? "")
        case .timePicker, .datePicker: face = .text(placeholder: "")
        }
        return UKServerUIControlSpec(title: control.node.title, identifier: control.node.id, face: face,
                                     symbol: control.kind == .choice ? control.icon?.drawn : nil,
                                     unavailableText: control.unavailableText, row: row)
    }

    /// The options a choice shows now: the entity's list when `optionsFrom` reads two or more usable items, else the authored ones
    /// (`sh.bound-options-read@1`).
    private var shownOptions: [D.LocalField.Option] {
        if let read = control.optionsFrom, let items = read.options(in: reader) {
            return items.map { D.LocalField.Option(id: $0.value, label: $0.label) }
        }
        return control.options.map { D.LocalField.Option(id: $0.id, label: $0.label) }
    }

    /// The row's structure, for a toggle drawn as a row that has any authored part; `nil` is the plain switch row.
    ///
    /// The node's `icon` is drawn only with an authored glyph (`sh.bound-row-parts@1`): a bound toggle that carries an icon and no part
    /// keeps the plain switch row it always drew, with no glyph column.
    private var row: UKServerUIControlSpec.Row? {
        guard control.kind == .toggle, control.surface == .row else { return nil }
        let parts = control.row
        guard parts.isAuthored else { return nil }
        return UKServerUIControlSpec.Row(symbol: parts.drawsIcon ? control.icon?.drawn : nil, metrics: parts.metrics,
                                         isCheck: parts.isCheck, checkTint: parts.checkTint, hint: parts.hint,
                                         failureText: parts.failureText, hasSubtitle: parts.subtitle != nil)
    }

    func rowDetails() -> UKServerUIRowDetails? {
        guard row != nil else { return nil }
        var details = UKServerUIRowDetails(failed: failed)
        if let subtitle = control.row.subtitle {
            switch strings?(subtitle) ?? .unavailable {
            case .ready(let text): details.subtitle = text
            case .loading: details.keepsSubtitle = true
            case .unavailable: break
            }
        }
        // A glyph authored for light and dark is a dynamic colour, so a trait change redraws it with no reload (`sh.solid-appearance@1`).
        if let fill = control.row.resolvedGlyph(in: reader), let pair = UKServerUIHomeViews.pair(fill) {
            details.glyph = UIColor(pair.token)
        }
        return details
    }

    func value() -> JSONValue? {
        switch control.kind {
        case .toggle:
            switch control.isOn?.evaluate(reader) {
            case .yes: return .bool(true)
            case .no: return .bool(false)
            default: return nil
            }
        case .stepper, .slider:
            guard let number = control.value?.evaluate(reader).json?.finiteNumber else { return nil }
            return .number(number)
        case .choice:
            // The options the entity's list gives: the chosen one is the item `current` equals, and none when it is none of them.
            if let read = control.optionsFrom, let items = read.options(in: reader) {
                guard let current = read.currentValue(in: reader) else { return nil }
                return .string(items.contains { $0.value == current } ? current : "")
            }
            let results = control.options.map { $0.selectedWhen.evaluate(reader) }
            if let index = results.firstIndex(of: .yes) { return .string(control.options[index].id) }
            return results.contains(.unknown) ? nil : .string("")
        case .button: return .bool(false)
        case .textSubmit, .timePicker, .datePicker: return control.value?.evaluate(reader).json
        case .colorPicker:
            guard let color = control.color else { return nil }
            let active = color.activeMode?.evaluate(reader).json?.string
            if let active, let value = colorValue(active) { return value }
            for channel in color.channels { if let value = colorValue(channel.mode) { return value } }
            return nil
        }
    }

    /// A colour channel can be used while its entity answers, even when an off light reports no colour.
    var isColorAvailable: Bool {
        guard let channels = control.color?.channels else { return false }
        return channels.contains { channel in
            if colorValue(channel.mode) != nil { return true }
            let ids: Set<String>
            switch channel.value {
            case .structured(let read): ids = [read.sourceId]
            case .operand(let operand): ids = operand.sourceIds
            }
            return !ids.isEmpty && ids.allSatisfy { id in
                guard case .value(.string(let state)) = reader.readRaw(sourceId: id) else { return false }
                return state != "unavailable" && state != "unknown"
            }
        }
    }

    func send(_ value: JSONValue) {
        withCurrentSender { resolve(value) }
    }
    func sendColor(_ mode: String, _ value: JSONValue) {
        withCurrentSender {
            if let channel = control.color?.channels.first(where: { $0.mode == mode }) { dispatch(channel.action, value, mode) }
        }
    }
    func sendText(_ value: String, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard let action = control.action?.call else { completion(false); return }
        withCurrentSender { if let sendResult { sendResult(action, .string(value), "set", completion) } else { dispatch(action, .string(value), "set"); completion(true) } }
    }
    func sendColor(_ mode: String, _ value: JSONValue, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard let action = control.color?.channels.first(where: { $0.mode == mode })?.action else { completion(false); return }
        withCurrentSender { if let sendResult { sendResult(action, value, mode, completion) } else { dispatch(action, value, mode); completion(true) } }
    }
    func colorValue(_ mode: String) -> JSONValue? {
        guard let channel = control.color?.channels.first(where: { $0.mode == mode }) else { return nil }
        let value: JSONValue?
        switch channel.value { case .operand(let operand): value = operand.evaluate(reader).json; case .structured(let read): value = read.value(in: reader).json }
        guard let value else { return nil }
        switch mode {
        case "rgb":
            guard let values = value.array, values.count == 3, values.allSatisfy({ $0.finiteNumber.map { (0...255).contains($0) } == true }) else { return nil }
        case "hs":
            guard let values = value.array, values.count == 2, let hue = values[0].finiteNumber, let saturation = values[1].finiteNumber,
                  (0...360).contains(hue), (0...100).contains(saturation) else { return nil }
        case "kelvin":
            guard let number = value.finiteNumber, channel.range.map({ ($0.minimum...$0.maximum).contains(number) }) ?? true else { return nil }
        default: return nil
        }
        return value
    }
    var colorMode: String? { control.color?.activeMode?.evaluate(reader).json?.string ?? control.color?.channels.first?.mode }

    func sendContinuous(_ value: Double, completion: @escaping @MainActor (Bool) -> Void) {
        guard let action = control.action?.call else { completion(true); return }
        withCurrentSender { continuous?(action, value, completion) ?? completion(true) }
    }

    func drag(_ value: Double, call: Bool, completion: @escaping @MainActor (Bool) -> Void) {
        if let event { event(control.onDragChange, value, call, completion) } else { completion(true) }
    }

    func release(_ value: Double) {
        releaseEvent?(control.onRelease, value)
    }

    private func resolve(_ value: JSONValue) {
        switch (control.kind, value) {
        case (.toggle, .bool(let on)):
            let current = control.isOn?.evaluate(reader) ?? .unknown
            guard current != .unknown, on != (current == .yes),
                  let call = on ? control.onAction : control.offAction else { return }
            if let action = call.call { dispatch(action, .bool(on), on ? "on" : "off") }
            else { player?(call, .bool(on), on ? "on" : "off") }
        case (.stepper, .number(let number)), (.slider, .number(let number)):
            if let call = control.action?.call { dispatch(call, .number(number), "set") }
        case (.choice, .string(let id)):
            if let read = control.optionsFrom, let items = read.options(in: reader), items.contains(where: { $0.value == id }) {
                dispatch(read.action, .string(id), "option-\(id)")
            } else if let option = control.options.first(where: { $0.id == id }) { dispatch(option.action, .string(id), "option-\(id)") }
        case (.textSubmit, .string), (.timePicker, .string), (.datePicker, .string):
            if let action = control.action?.call { dispatch(action, value, "set") }
        case (.colorPicker, _):
            let mode = value.finiteNumber != nil ? "kelvin" : value.array?.count == 2 ? "hs" : "rgb"
            if let channel = control.color?.channels.first(where: { $0.mode == mode }) { dispatch(channel.action, value, channel.mode) }
        default: break
        }
    }
}
#endif
