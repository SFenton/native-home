import Foundation

public enum ServerUICapability {
    public static let continuousFollow = "sh.continuous-follow@1"
}

public enum ServerUIFollowMode: String, Sendable, Equatable { case none, snap, scale }
public enum ServerUIFollowDisplay: String, Sendable, Equatable { case own, mean, max }

public struct ServerUICompositionWarning: Sendable, Equatable {
    public let code: String
    public let pointer: String
    public init(code: String, pointer: String) { self.code = code; self.pointer = pointer }
}

public struct ServerUIFollowPolicy: Sendable, Equatable, Decodable {
    public let mode: ServerUIFollowMode
    public let display: ServerUIFollowDisplay
    public let targets: [String]
    public var resolvedMode: ServerUIFollowMode { mode }
    public var resolvedDisplay: ServerUIFollowDisplay { display }
    public var resolvedTargets: [String] { targets }
    private enum CodingKeys: String, CodingKey { case mode, display, targets }
    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ value: String) { stringValue = value }
        init?(stringValue: String) { self.init(stringValue) }
        init?(intValue: Int) { return nil }
    }
    public init(mode: ServerUIFollowMode, display: ServerUIFollowDisplay, targets: [String]) {
        self.mode = mode; self.display = display; self.targets = targets
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let all = try decoder.container(keyedBy: AnyKey.self)
        guard all.allKeys.allSatisfy({ CodingKeys(rawValue: $0.stringValue) != nil }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown follow field"))
        }
        mode = try c.decode(ServerUIFollowMode.self, forKey: .mode)
        display = try c.decode(ServerUIFollowDisplay.self, forKey: .display)
        targets = try c.decode([String].self, forKey: .targets)
    }
}

extension ServerUIFollowMode: Decodable {}
extension ServerUIFollowDisplay: Decodable {}

extension ServerUICompositionShape {
    static let followPolicy: Shape = object([
        "mode": .choice(["none", "snap", "scale"]), "display": .choice(["own", "mean", "max"]),
        "targets": .followTargets
    ])
}

extension ServerUICompositionCompiler {
    mutating func followPolicy(_ owner: Cursor) throws -> ServerUIFollowPolicy? {
        guard owner.value["follow"] != nil else { return nil }
        requirements.insert(ServerUICapability.continuousFollow)
        let c = try owner.field("follow")
        return try .init(mode: c.e("mode"), display: c.e("display"), targets: c.field("targets").array().map { try $0.string() })
    }

    mutating func checkContinuousFollow(in document: JSONValue) {
        struct Node {
            let value: JSONValue
            let pointer: String
            let insideRepeat: Bool
        }
        func walk(_ root: JSONValue, at pointer: String, repeatIn: Bool, _ visit: (Node) -> Void) {
            let isRepeat = root["type"]?.string == "repeat"
            visit(.init(value: root, pointer: pointer, insideRepeat: repeatIn))
            _ = ServerUIComponentExpansion.mapChildren(root, at: pointer) { child, at in
                walk(child, at: at, repeatIn: repeatIn || isRepeat, visit); return child
            }
        }
        func follow(_ node: Node) -> (JSONValue, String)? {
            let props = node.value["props"]
            if node.value["type"]?.string == "state-tile", let value = props?["swipe"]?["follow"] { return (value, node.pointer + "/props/swipe/follow") }
            if node.value["type"]?.string == "bound-control", let value = props?["follow"] { return (value, node.pointer + "/props/follow") }
            return nil
        }
        func target(_ node: Node) -> Bool {
            if node.value["type"]?.string == "state-tile" {
                return node.value["props"]?["swipe"] != nil && node.value["binding"]?["projection"] == nil
            }
            return node.value["type"]?.string == "bound-control" && node.value["props"]?["kind"]?.string == "slider"
        }
        for body in self.components.bodies {
            walk(body.value, at: body.pointer, repeatIn: false) { node in
                if let (value, pointer) = follow(node) {
                    requirements.insert(ServerUICapability.continuousFollow)
                    _ = value
                    add(.invalidCombination, pointer)
                }
            }
        }
        for kind in ["pages", "modals", "levels"] {
            for (index, surface) in (document[kind]?.array ?? []).enumerated() {
                var nodes: [Node] = []
                for (i, node) in (surface["components"]?.array ?? []).enumerated() {
                    walk(node, at: "/document/\(kind)/\(index)/components/\(i)", repeatIn: false) { nodes.append($0) }
                }
                var targeted = Set<String>()
                for node in nodes {
                    guard let (policy, pointer) = follow(node) else { continue }
                    requirements.insert(ServerUICapability.continuousFollow)
                    if node.value["type"]?.string == "bound-control", node.value["props"]?["kind"]?.string != "slider" {
                        add(.invalidCombination, pointer)
                    }
                    if node.insideRepeat { add(.invalidCombination, pointer) }
                    if policy["mode"]?.string == "none", (policy["targets"]?.array?.isEmpty == false) {
                        warnings.append(.init(code: "follow_unused_mode", pointer: pointer + "/mode"))
                    }
                    if policy["display"]?.string == "own", let mode = policy["mode"]?.string, mode != "none" {
                        add(.invalidCombination, pointer + "/display")
                    }
                    if (policy["targets"]?.array?.count ?? 0) > 32 { continue }
                    var seen = Set<String>()
                    for (index, item) in (policy["targets"]?.array ?? []).enumerated() {
                        guard let id = item.string else { continue }
                        let at = pointer + "/targets/\(index)"
                        if !seen.insert(id).inserted { add(.duplicateID, at) }
                        if id == node.value["id"]?.string { add(.invalidCombination, at) }
                        guard let other = nodes.first(where: { $0.value["id"]?.string == id }) else { add(.invalidReference, at); continue }
                        if !target(other) { add(.bindingType, at) }
                        if follow(other) != nil { add(.invalidCombination, at) }
                        if !targeted.insert(id).inserted { add(.invalidCombination, at) }
                        if other.insideRepeat { add(.invalidCombination, at) }
                    }
                }
            }
        }
    }
}
