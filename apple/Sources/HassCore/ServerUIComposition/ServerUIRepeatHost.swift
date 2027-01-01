import Foundation

extension ServerUIRepeatHost {
    static func resolve(_ props: JSONValue, node: JSONValue, siblings: [JSONValue]) -> Self {
        if props["layout"] == .string("horizontal-carousel") { return .strip }
        guard props["layout"] == .string("list") || props["layout"] == .string("grid") else { return .inline }
        let scrolling = siblings.filter {
            guard $0["layout"]?["foldSide"] == nil else { return false }
            return $0["type"] == .string("collection") || $0["type"] == .string("repeat") && [.string("list"), .string("grid")].contains($0["props"]?["layout"])
        }
        return scrolling.count == 1 && scrolling.first?["id"] == node["id"] && node["layout"]?["foldSide"] == nil ? .page : .inline
    }
}
