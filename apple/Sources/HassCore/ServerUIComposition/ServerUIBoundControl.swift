import Foundation

public enum ServerUIControlAction: Equatable, Sendable {
    case call(ServerUICallService), player(sourceId: String, command: String), local(stateId: String, value: ServerUICompositionDocument.LocalValue)
    public var call: ServerUICallService? { if case .call(let call) = self { call } else { nil } }
    public var action: ServerUICompositionDocument.Action { switch self { case .call(let call): .callService(call); case .player(let id, let command): .player(sourceId: id, command: command); case .local(let id, let value): .setLocal(stateId: id, value: value) } }
    public var confirmation: ServerUICompositionDocument.Confirmation? { call?.confirmation }
    public var usesControl: Bool { call?.usesControl ?? false }
    public var target: [String: ServerUIOperand] { call?.target ?? [:] }
    public var data: [String: ServerUIOperand] { call?.data ?? [:] }
    public var exemptUserIds: [String] { call?.exemptUserIds ?? [] }
    public var sourceIds: Set<String> { call?.sourceIds ?? [] }
    public var service: String? { call?.service }
    public var optimistic: [ServerUICallService.Optimistic] { call?.optimistic ?? [] }
    public var domain: String? { call?.domain }
    public func asksConfirmation(of viewer: ServerUIViewer?, in reader: some ServerUIReading) -> Bool { call?.asksConfirmation(of: viewer, in: reader) ?? false }
    public func resolve(_ reader: some ServerUIReading) -> ServerUICallService.Resolved? { call?.resolve(reader) }
}


// MARK: - Bound controls

extension ServerUICompositionDocument {
    /// A control whose value is read from Home Assistant and whose changes are authored service calls (`sh.bound-control@1`).
    ///
    /// It is the same canonical control a local control shows (switch, stepper, slider, segmented or menu choice, button),
    /// with the shown value coming from entity state and `send` running a ``ServerUICallService``. The control keeps no copy
    /// of its value: after a request it shows what Home Assistant reports (or the optimistic value the call declared).
    public struct BoundControl: Equatable, Sendable {
        /// The authored kind choices.
        public enum Kind: String, Sendable, CaseIterable { case toggle, stepper, slider, choice, button, colorPicker = "color-picker", textSubmit = "text-submit", timePicker = "time-picker", datePicker = "date-picker" }
        /// Where a toggle sits: a list row with a switch, or a glass tile.
        public enum Surface: String, Sendable { case row, tile, key }

        public struct Key: Equatable, Sendable {
            public enum Size: String, Sendable { case compact, regular }
            public let size: Size
            public let activeIcon: Symbol?
            public let activeLabel: String?
            public let activeFill: ServerUICompositionDocument.TileFill?
        }

        /// A stepper's whole-number range (a slider is the canonical 0 to 100 in steps of 5).
        public struct Range: Equatable, Sendable {
            public let minimum: Double
            public let maximum: Double
            public let step: Double

            /// Creates a range.
            public init(minimum: Double, maximum: Double, step: Double) {
                self.minimum = minimum
                self.maximum = maximum
                self.step = step
            }
        }

            public struct Ticks: Equatable, Sendable {
                public let interval: Double
                public let labels: [Double: String]
            }
            public struct HoldRepeat: Equatable, Sendable {
                public let initialDelayMs: Int
                public let repeatIntervalMs: Int
            }
            public struct Input: Equatable, Sendable {
                public let placeholder: String?
                public let submitLabel: String
                public let maxLength: Int
                public let trim: Bool
                public let clearOnSubmit: Bool
                public let autocorrect: Bool
            }
            public struct Limits: Equatable, Sendable { public let min: ServerUIOperand?; public let max: ServerUIOperand? }
            public struct Color: Equatable, Sendable {
                public struct Channel: Equatable, Sendable {
                    public let mode: String
                    public let value: ServerUIFormFlow.InitialValue
                    public let action: ServerUICallService
                    public let range: Range?
                    public init(mode: String, value: ServerUIFormFlow.InitialValue, action: ServerUICallService, range: Range? = nil) { self.mode = mode; self.value = value; self.action = action; self.range = range }
                }
                public struct Preset: Equatable, Sendable {
                    public let id: String; public let label: String; public let mode: String; public let value: JSONValue
                    public init(id: String, label: String, mode: String, value: JSONValue) { self.id = id; self.label = label; self.mode = mode; self.value = value }
                }
                public let channels: [Channel]
                public let activeMode: ServerUIOperand?
                public let presets: [Preset]
            }
        /// One option of a choice: shown selected while its predicate holds, sends its call when picked.
        public struct Option: Equatable, Sendable {
            public let id: String
            public let label: String
            public let selectedWhen: ServerUIPredicate
            public let action: ServerUICallService
        }

        public let node: Node
        public let icon: Symbol?
        public let kind: Kind
        public let surface: Surface
        /// Toggle: on while the predicate holds.
        public let isOn: ServerUIPredicate?
        /// Stepper and slider: the value shown (a slider reads a number from 0 to 100).
        public let value: ServerUIOperand?
        public let range: Range?
        public var ticks: Ticks?
        public var holdRepeat: HoldRepeat?
        public var input: Input?
        public var limits: Limits?
        public var color: Color?
        public var key: Key?
        /// Stepper: a pattern with a `{value}` hole for the label, or `nil` for the bare number.
        public let valueFormat: String?
        public var commit = ServerUICommitPolicy.release
        public var follow: ServerUIFollowPolicy?
        public var onDragChange: ServerUIContinuousAction?
        public var onRelease: ServerUIContinuousAction?
        public let options: [Option]
        /// Toggle: the call that turns it on.
        public let onAction: ServerUIControlAction?
        /// Toggle: the call that turns it off.
        public let offAction: ServerUIControlAction?
        /// Stepper, slider and button: the call (`{control}` is the new number).
        public let action: ServerUIControlAction?
        /// Said while the value cannot be read.
        public let unavailableText: String
        /// A choice's options read from an entity's list, the authored ``options`` standing as the fallback (`sh.bound-options-read@1`).
        public var optionsFrom: ServerUIOptionsRead? = nil
        /// A toggle row's own parts and face (`sh.bound-row-parts@1`, `sh.check-face@1`).
        public var row = ServerUIRowParts()

        /// Every call the control can send.
        public var actions: [ServerUICallService] {
            [onAction, offAction, action].compactMap { $0?.call } + options.map(\.action) + [optionsFrom?.action].compactMap { $0 } + (color?.channels.map(\.action) ?? [])
        }

        /// The source ids the shown value depends on (what an observation of the control tracks).
        public var sourceIds: Set<String> {
            var ids = isOn?.sourceIds ?? []
            ids.formUnion(value?.sourceIds ?? [])
            ids.formUnion(onDragChange?.sourceIds ?? [])
            ids.formUnion(onRelease?.sourceIds ?? [])
            for option in options { ids.formUnion(option.selectedWhen.sourceIds) }
            if let optionsFrom { ids.formUnion(optionsFrom.sourceIds) }
            if let color {
                for channel in color.channels {
                    switch channel.value {
                    case .structured(let read): ids.insert(read.sourceId)
                    case .operand(let operand): ids.formUnion(operand.sourceIds)
                    }
                }
                ids.formUnion(color.activeMode?.sourceIds ?? [])
            }
            ids.formUnion(limits?.min?.sourceIds ?? []); ids.formUnion(limits?.max?.sourceIds ?? [])
            ids.formUnion(row.sourceIds)
            return ids
        }
    }
}
