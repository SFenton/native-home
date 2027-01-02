import Foundation

// MARK: - Static operand kind

extension ServerUIOperand {
    /// The kind of value an operand gives, when it can be told from the document alone (the Studio's `operandKind`).
    ///
    /// `nil` means the kind depends on what is read at run time, or on an operand this table does not know; the compiler lets it pass.
    enum StaticKind: Equatable, Sendable { case string, number, boolean, structure }

    /// See ``StaticKind``.
    var staticKind: StaticKind? {
        switch self {
        case .literal(let value):
            switch value {
            case .string: .string
            case .number: .number
            case .bool: .boolean
            case .null: nil
            default: .structure
            }
        case .read(_, _, let kind), .keyedRead(_, _, let kind, _), .localState(_, let kind): kind == .number ? .number : kind == .boolean ? .boolean : kind == .list ? .structure : .string
        case .viewer(let field): field == .isAdmin ? .boolean : .string
        case .format, .rawState, .lastChanged: .string
        case .listCount, .count: .number
        case .listIncludes: .boolean
        case .section(let field): field == .key ? nil : .number
        case .math: .number
        case .object, .list: .structure
        case .map(_, _, let otherwise): otherwise.staticKind
        case .text(let op, _, _): op == "length" ? .number : ["contains", "starts-with"].contains(op) ? .boolean : op == "split" ? .structure : .string
        case .collection(let op, _, _, _, _): ["some", "every"].contains(op) ? .boolean : ["map", "flat-map", "filter", "concat"].contains(op) ? .structure : op == "join" ? .string : nil
        case .calendar(let op, _, _, _): op == "weekday" ? .number : .string
        case .draft, .result, .input, .step, .control, .controlStopper, .item, .param, .clock, .date, .progress, .secondsBetween, .index, .choose, .presentArg: nil
        }
    }
}
