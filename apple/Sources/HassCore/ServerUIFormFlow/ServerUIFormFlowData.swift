import Foundation

// MARK: - Evaluated operation input

struct ServerUIFormFlowOperationInput: Equatable, Sendable {
    let target: JSONValue?
    let data: JSONValue
    let fingerprint: String
}

/// Pure input, JSON and payload-boundary rules for form-flow operations.
enum ServerUIFormFlowData {
    static let maximumRequestBytes = 2 * 1024 * 1024
    static let maximumResponseBytes = 256 * 1024

    enum EvaluationError: Error, Equatable {
        case invalidTarget
        case requestPayloadTooLarge
        case responsePayloadTooLarge
    }

    @MainActor
    static func operationInput(for operation: ServerUIFormFlow.Operation,
                               reading: some ServerUIReading) throws -> ServerUIFormFlowOperationInput {
        let target = operation.target.map { $0.evaluate(reading).json ?? .null }
        if operation.target != nil, target != nil {
            switch target! {
            case .object, .array: break
            default: throw EvaluationError.invalidTarget
            }
        }

        var values: [String: JSONValue] = [:]
        for entry in operation.data {
            switch entry {
            case .value(let key, let operand, let when):
                if let when, when.evaluate(reading) != .yes { continue }
                guard let value = operand.evaluate(reading).json,
                      value != .null || !isDefinitelyUnavailable(operand, reading: reading) else { continue }
                values[key] = value
            case .pick(let keys, let reference):
                guard reading.formFlow?.state(reference.operation) == .succeeded,
                      let root = reading.formFlow?.result(operation: reference.operation, path: reference.path).json,
                      case let .object(object) = root else { continue }
                for key in keys {
                    guard let value = object[key], present(value) else { continue }
                    values[key] = value
                }
            case .draft(let key, let source, let encoding, let pluck, let when):
                if let when, when.evaluate(reading) != .yes { continue }
                guard let value = reading.formFlow?.draft("$rows:\(source)").json ?? reading.formFlow?.draft(source).json else { continue }
                if let pluck, case .array(let rows) = value {
                    values[key] = .array(rows.compactMap { $0["values"]?[pluck] })
                } else if encoding == "csv", case .array(let items) = value {
                    values[key] = .string(items.compactMap(\.string).joined(separator: ","))
                } else if case .array(let rows) = value {
                    values[key] = .array(rows.map { $0["values"] ?? $0 })
                } else { values[key] = value }
            case .uploads(let key, let field, let path, let when):
                if let when, when.evaluate(reading) != .yes { continue }
                let files = reading.formFlow?.draft("$uploads:\(field)").json?.array ?? []
                if let path {
                    var extracted: [JSONValue] = []
                    for file in files {
                        let value = path.reduce(file) { $0[$1] ?? .null }
                        guard value != .null else { throw EvaluationError.invalidTarget }
                        extracted.append(value)
                    }
                    values[key] = .array(extracted)
                } else { values[key] = .array(files) }
            }
        }
        let data = JSONValue.object(values)
        return ServerUIFormFlowOperationInput(target: target, data: data, fingerprint: "")
    }

    /// Canonical sorted-key JSON, evaluated away from the main actor by async callers.
    nonisolated static func canonical(_ value: JSONValue) -> String {
        ServerUICompositionJSON.canonical(value)
    }

    /// The exact JSON byte count, computed without holding the main actor.
    static func byteCount(_ value: JSONValue) async -> Int {
        await Task.detached(priority: .userInitiated) {
            canonical(value).utf8.count
        }.value
    }

    /// A canonical idempotency fingerprint, computed without holding the main actor.
    static func fingerprint(target: JSONValue?, data: JSONValue) async -> String {
        let value: JSONValue = target.map { .object(["target": $0, "data": data]) } ?? .object(["data": data])
        return await Task.detached(priority: .userInitiated) { canonical(value) }.value
    }

    @MainActor
    private static func isDefinitelyUnavailable(_ operand: ServerUIOperand, reading: some ServerUIReading) -> Bool {
        switch operand {
        case .draft(let key, _):
            return reading.formFlow?.draft(key).json == nil
        case .result(let operation, let path, _):
            return reading.formFlow?.result(operation: operation, path: path).json == nil
        case .input:
            return reading.formFlow?.input == nil
        case .read(let sourceId, let path, _):
            return reading.read(sourceId: sourceId, path: path).json == nil
        default:
            return false
        }
    }

    static func present(_ value: JSONValue) -> Bool {
        switch value {
        case .null: false
        case .string(let string): !string.isEmpty
        case .array(let array): !array.isEmpty
        case .object(let object): !object.isEmpty
        default: true
        }
    }

    static func requiredPresent(_ value: JSONValue?) -> Bool {
        guard let value, present(value) else { return false }
        if case let .string(string) = value { return !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return true
    }
}
