import Foundation

/// An authored HTTP tap action.
public struct ServerUIHttpAction: Equatable, Sendable {
    public let reference: ServerUIHttpReference
    public let body: ServerUIOperand?
    public let confirmation: ServerUICompositionDocument.Confirmation?
    public let feedback: String?
    public let refresh: [String]
}

/// A generic broker-backed image node.
public struct ServerUIRemoteImage: Equatable, Sendable {
    public enum Aspect: String, Sendable { case square = "1:1", fourThree = "4:3", threeTwo = "3:2", wide = "16:9", card
        public var ratio: Double { switch self { case .square: 1; case .fourThree: 4.0/3; case .threeTwo: 1.5; case .wide: 16.0/9; case .card: 1/0.78 } }
    }
    public enum Fit: String, Sendable { case cover, contain }
    public enum Corner: String, Sendable { case none, card; public var radius: Double { self == .card ? 22 : 0 } }
    public enum Accessibility: Equatable, Sendable { case hidden, image(ServerUICompositionDocument.StringValue) }
    public let node: ServerUICompositionDocument.Node
    public let image: ServerUIHttpReference
    public let aspect: Aspect
    public let fit: Fit
    public let corner: Corner
    public let placeholderSymbol: String
    public let a11y: Accessibility
    public let action: ServerUICompositionDocument.Action?
    public var refreshSeconds: Int? = nil
}

enum ServerUIHttpComposition {
    typealias Issue = ServerUICompositionError
    static func issues(_ root: JSONValue) -> [Issue] {
        var result: [Issue] = []
        let sources = root["document"]?["dataSources"]?.array ?? []
        let pipelines = Set(sources.filter { $0["model"] == .string("pipeline@1") }.compactMap { $0["id"]?.string })
        func walk(_ value: JSONValue, _ path: String) {
            switch value {
            case .object(let object):
                if object["type"] == .string("http-request") {
                    let slots = ["continuous", "dial", "slider", "swipe", "toggle", "map", "onDragChange", "onRelease", "commit", "onSwipe"]
                    if slots.contains(where: { path.split(separator: "/").contains(Substring($0)) }) {
                        result.append(.init(.invalidCombination, path + "/type"))
                    }
                    if let id = object["requestId"]?.string, !ServerUIHttpReference.validID(id) {
                        result.append(.init(.invalidValue, path + "/requestId"))
                    }
                    for key in ["params", "body"] where object[key] != nil {
                        if containsURL(object[key]!) { result.append(.init(.invalidValue, path + "/" + key)) }
                    }
                    if let refresh = object["refresh"]?.array {
                        for (index, id) in refresh.enumerated() where id.string.map({ !pipelines.contains($0) }) == true {
                            result.append(.init(.invalidReference, path + "/refresh/\(index)"))
                        }
                    }
                    if let body = object["body"], object["upload"] == .bool(true) {
                        _ = body; result.append(.init(.invalidCombination, path + "/upload"))
                    }
                }
                if let http = object["http"], http["type"] == .string("http-request") {
                    if object["service"] != nil || object["target"] != nil { result.append(.init(.invalidCombination, path + "/http")) }
                    if let seconds = object["timeoutSeconds"]?.number, !(1...30).contains(seconds) { result.append(.init(.invalidValue, path + "/timeoutSeconds")) }
                } else if object["kind"]?.string == "response" || object["kind"]?.string == "fire" {
                    if object["service"] == nil && object["id"] != nil && object["mode"] != nil { result.append(.init(.missingRequired, path + "/service")) }
                }
                if object["type"] == .string("remote-image"), object["action"] != nil, object["a11y"]?["element"] == .string("hidden") {
                    result.append(.init(.invalidCombination, path + "/a11y/element"))
                }
                for (key, child) in object { walk(child, ServerUICompositionJSON.pointer(path, key)) }
            case .array(let values):
                for (index, child) in values.enumerated() { walk(child, path + "/\(index)") }
            default: break
            }
        }
        walk(root, "")
        return result
    }
    static func containsURL(_ value: JSONValue) -> Bool {
        switch value {
        case .string(let string): string.contains("://") || string.hasPrefix("//")
        case .array(let values): values.contains(where: containsURL)
        case .object(let values): values.values.contains(where: containsURL)
        default: false
        }
    }
    static func reference(_ value: JSONValue, at: String, parser: inout ServerUIExpressionParser) -> ServerUIHttpReference? {
        guard let id = value["requestId"]?.string, case .object(let params)? = value["params"] else { return nil }
        var parsed: [String: ServerUIOperand] = [:]
        for (key, raw) in params.sorted(by: { $0.key < $1.key }) {
            guard let operand = parser.operand(raw, at: ServerUICompositionJSON.pointer(at + "/params", key)) else { return nil }
            parsed[key] = operand
        }
        return .init(requestId: id, params: parsed)
    }
}
