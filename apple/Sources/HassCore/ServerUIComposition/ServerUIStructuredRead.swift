import Foundation

/// An uncoerced source value; distinct from scalar `read` operands.
public struct ServerUIStructuredRead: Equatable, Sendable {
    public let sourceId: String
    public let path: [String]
    public init(sourceId: String, path: [String]) { self.sourceId = sourceId; self.path = path }
    public func value(in reading: any ServerUIReading) -> ServerUIReadResult { reading.read(sourceId: sourceId, path: path) }
}

extension ServerUIStructuredRead {
    static func decode(_ value: JSONValue, at pointer: String, issues: inout [ServerUICompositionError]) -> Self? {
        guard case .object(let object) = value else { issues.append(.init(.invalidValue, pointer)); return nil }
        guard case .string("source") = object["type"] else { issues.append(.init(object["type"] == nil ? .missingRequired : .unknownVariant, pointer + "/type")); return nil }
        guard case .string(let id) = object["sourceId"], ServerUICompositionShape.validID(id) else {
            issues.append(.init(object["sourceId"] == nil ? .missingRequired : .invalidValue, pointer + "/sourceId")); return nil
        }
        guard case .array(let path) = object["path"] else { issues.append(.init(object["path"] == nil ? .missingRequired : .invalidValue, pointer + "/path")); return nil }
        if path.count < 1 || path.count > 8 { issues.append(.init(.limitExceeded, pointer + "/path")) }
        var segments: [String] = []
        for (index, item) in path.enumerated() {
            guard case .string(let segment) = item else { issues.append(.init(.invalidValue, pointer + "/path/\(index)")); continue }
            if segment.utf8.count > 160 || !ServerUICompositionShape.matches(segment, "^[A-Za-z0-9_-]+$") ||
                segment.allSatisfy(\.isNumber) || ["__proto__", "prototype", "constructor"].contains(segment) {
                issues.append(.init(.invalidValue, pointer + "/path/\(index)"))
            }
            segments.append(segment)
        }
        return Self(sourceId: id, path: segments)
    }
}
