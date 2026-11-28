import Foundation

// MARK: - Configured dial control

/// A generic one- or two-stopper dial control authored in a composition document.
public struct ServerUIDialControl: Equatable, Sendable {
    /// A system colour role a dial's rim, trail or reading may explicitly use.
    public enum SystemInkRole: String, Equatable, Sendable {
        case secondary
    }

    /// An exact authored colour, or an explicitly opted-in system role.
    public enum Ink: Equatable, Sendable {
        case exact(ServerUIInk)
        case system(SystemInkRole)
    }

    /// A typed setpoint action uses a declared Climate provider, never a raw service target.
    public struct TemperatureCommand: Equatable, Sendable {
        public let sourceId: String
    }

    public struct InkSlot: Equatable, Sendable {
        public let value: Ink
        public let cases: [ServerUIConditional<Ink>.Case]

        public init(value: Ink, cases: [ServerUIConditional<Ink>.Case] = []) {
            self.value = value
            self.cases = cases
        }

        public func resolved(in environment: some ServerUIReading) -> Ink {
            cases.isEmpty ? value : ServerUIConditional(cases: cases, otherwise: value).resolve(environment)
        }

        public var sourceIds: Set<String> {
            cases.reduce(into: Set<String>()) { $0.formUnion($1.when.sourceIds) }
        }
    }

    public struct Range: Equatable, Sendable {
        public let min: Double
        public let max: Double
        public let step: Double
    }

    public enum Size: String, Equatable, Sendable { case page, modal, compact }

    public struct Limit: Equatable, Sendable {
        public var min: ServerUIOperand?
        public var max: ServerUIOperand?
    }

    public enum Trail: String, Equatable, Sendable { case none, fromStart = "from-start", toEnd = "to-end" }

    public struct Stopper: Equatable, Sendable {
        public let id: String
        public let value: ServerUIOperand
        public let label: ServerUICompositionDocument.StringValue
        public let spokenValue: String?
        public let ink: InkSlot
        public var trail = Trail.none
        public var trailInk: InkSlot?
        public var limit: Limit?
        public var action: ServerUICallService?
    }

    public struct Between: Equatable, Sendable {
        public enum Rule: String, Equatable, Sendable { case free, stop }
        public let rule: Rule
        public var gap: ServerUIOperand?
    }

    public struct Reading: Equatable, Sendable {
        public let value: ServerUIOperand
        public let ink: InkSlot
    }

    public struct Band: Equatable, Sendable {
        public let from: Double
        public let to: Double
        public let ink: ServerUIInk
    }

    public struct Center: Equatable, Sendable {
        public struct Value: Equatable, Sendable {
            public let shows: String
            public let fractionDigits: Int
            public let unit: String
        }

        public enum Caption: Equatable, Sendable {
            case stoppers
            case text(ServerUICompositionDocument.StringValue)
            case stopperValues(StopperCaption)
        }

        /// Formats the drawn stoppers in order, with a unit on a lone value and an optional decorative symbol.
        public struct StopperCaption: Equatable, Sendable {
            /// Authored VoiceOver wording for the current numeral and the displayed stopper values.
            public struct Context: Equatable, Sendable {
                public let current: String
                public let unknownCurrent: String
                public let setpoints: String

                public func label(name: String, top: String?, currentText: String?) -> String {
                    let description = currentText.map { current.replacingOccurrences(of: "{value}", with: $0) } ?? unknownCurrent
                    return [name, top, description].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                }

                public func value(caption: String) -> String? {
                    caption.isEmpty ? nil : setpoints.replacingOccurrences(of: "{value}", with: caption)
                }
            }

            public let icon: ServerUICompositionDocument.Symbol?
            public let context: Context?

            /// Uses the caller's displayed values, not the operands' last source values.
            public func text(values: [Double], unit: String, fractionDigits: Int, locale: Locale = .current) -> String {
                let text = values.map { Self.number($0, fractionDigits: fractionDigits, locale: locale) }.joined(separator: " · ")
                return values.count == 1 ? text + unit : text
            }

            /// The contextual numeral drops trailing zeros, unlike the stopper caption.
            public static func number(_ value: Double, fractionDigits: Int, compact: Bool = false, locale: Locale = .current) -> String {
                let minimum = compact ? 0 : fractionDigits
                let factor = pow(10, Double(fractionDigits))
                let rounded = (value * factor).rounded() / factor + 0
                return rounded.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(minimum...fractionDigits)))
            }
        }

        public var top: ServerUICompositionDocument.StringValue?
        public let value: Value
        public var caption: Caption?
    }

    public struct Accessibility: Equatable, Sendable {
        public let label: ServerUICompositionDocument.StringValue
        public var value: ServerUICompositionDocument.StringValue?
    }

    public let node: ServerUICompositionDocument.Node
    public let range: Range
    public let size: Size
    public let stoppers: [Stopper]
    public var between: Between?
    public var reading: Reading?
    public var bands: [Band] = []
    public var ticksEvery: Double?
    public let center: Center
    public var dimmedWhen: ServerUIPredicate?
    public let unavailableText: String
    public let failureText: String
    public var mirrors = false
    public var action: ServerUICallService?
    public var temperatureCommand: TemperatureCommand? = nil
    public let accessibility: Accessibility

    /// Every entity source the control may evaluate during one live observation.
    public var sourceIds: Set<String> {
        var ids = Set<String>()
        for stopper in stoppers {
            ids.formUnion(stopper.value.sourceIds)
            ids.formUnion(ServerUIStringResolver.sourceIds(stopper.label))
            ids.formUnion(stopper.ink.sourceIds)
            ids.formUnion(stopper.trailInk?.sourceIds ?? [])
            ids.formUnion(stopper.limit?.min?.sourceIds ?? [])
            ids.formUnion(stopper.limit?.max?.sourceIds ?? [])
            ids.formUnion(stopper.action?.sourceIds ?? [])
        }
        ids.formUnion(between?.gap?.sourceIds ?? [])
        ids.formUnion(reading?.value.sourceIds ?? [])
        ids.formUnion(reading?.ink.sourceIds ?? [])
        if let top = center.top { ids.formUnion(ServerUIStringResolver.sourceIds(top)) }
        if case let .text(caption)? = center.caption { ids.formUnion(ServerUIStringResolver.sourceIds(caption)) }
        ids.formUnion(dimmedWhen?.sourceIds ?? [])
        ids.formUnion(action?.sourceIds ?? [])
        if let temperatureCommand { ids.insert(temperatureCommand.sourceId) }
        ids.formUnion(ServerUIStringResolver.sourceIds(accessibility.label))
        if let value = accessibility.value { ids.formUnion(ServerUIStringResolver.sourceIds(value)) }
        return ids
    }
}
