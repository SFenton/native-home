import Foundation

public enum ServerUIPresentArguments {
    public struct Parameter: Equatable, Sendable {
        public let type: String
        public let shape: ServerUIFlowShape?
        public let optional: Bool
        public let `default`: JSONValue?
        public let sample: JSONValue?
        public let label: String?
        public init(type: String, shape: ServerUIFlowShape? = nil, optional: Bool = false, default: JSONValue? = nil, sample: JSONValue? = nil, label: String? = nil) {
            self.type = type; self.shape = shape; self.optional = optional; self.default = `default`; self.sample = sample; self.label = label
        }
    }
    public static func decode(_ value: JSONValue) -> [String: Parameter] {
        guard case .object(let fields) = value else { return [:] }
        return fields.compactMapValues { item in
            guard let type = item["type"]?.string else { return nil }
            return Parameter(type: type, shape: item["shape"].flatMap(ServerUIFlowShape.init(json:)), optional: item["optional"]?.bool ?? false,
                             default: item["default"], sample: item["sample"], label: item["label"]?.string)
        }
    }
    public static func fits(_ value: JSONValue, _ parameter: Parameter) -> Bool {
        switch parameter.type {
        case "string": return value.string.map { $0.unicodeScalars.count <= 2_000 } ?? false
        case "number": return value.finiteNumber != nil
        case "boolean": return value.bool != nil
        case "entity-id": return value.string.map { ServerUICompositionShape.matches($0, "^[a-z][a-z0-9_]*\\.[a-z0-9_]+$") } ?? false
        case "record": if case .object = value { return bounded(value) && (parameter.shape.map { shapeFits(value, $0) } ?? true) }; return false
        case "list": return value.array != nil && bounded(value) && (parameter.shape.map { shapeFits(value, $0) } ?? true)
        default: return false
        }
    }
    public static func bounded(_ value: JSONValue) -> Bool { ServerUICompositionJSON.canonical(value).utf8.count <= 8_192 }
    public static func shapeFits(_ value: JSONValue, _ shape: ServerUIFlowShape) -> Bool {
        if shape == .any { return true }
        if case .union(let items) = shape { return items.contains { shapeFits(value, $0) } }
        switch (shape, value) {
        case (.null, .null), (.boolean, .bool), (.number, .number), (.string, .string): return true
        case (.array(let element), .array(let items)): return items.allSatisfy { shapeFits($0, element) }
        case (.object(let fields), .object(let actual)):
            return fields.allSatisfy { key, field in
                guard let value = actual[key] else { return field.isOptional }
                return shapeFits(value, field.shape)
            }
        default: return false
        }
    }
    public static func defaults(_ parameters: [String: Parameter]) -> [String: JSONValue] {
        parameters.compactMapValues(\.default)
    }
    public static func freeze(_ operands: [String: ServerUIOperand], parameters: [String: Parameter], environment: some ServerUIReading) -> [String: JSONValue]? {
        var failure: String?
        return freeze(operands, parameters: parameters, environment: environment, failure: &failure)
    }
    public static func freeze(_ operands: [String: ServerUIOperand], parameters: [String: Parameter], environment: some ServerUIReading, failure: inout String?) -> [String: JSONValue]? {
        var values = defaults(parameters)
        for (name, operand) in operands {
            guard let parameter = parameters[name] else { continue }
            guard let value = operand.evaluate(environment).json, value != .null, fits(value, parameter) else {
                if parameter.optional || parameter.default != nil { continue }
                failure = name
                return nil
            }
            values[name] = value
        }
        for (name, parameter) in parameters where parameter.default == nil && !parameter.optional && values[name] == nil { failure = name; return nil }
        return values
    }
}
