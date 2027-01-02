import Foundation

// MARK: - Closed Home grammar

extension ServerUICompositionShape {
    static let homeNavigationAction: Shape = {
        .variant("type", [
            "push": push,
            "select-tab": object(["type": fixed("select-tab"), "tabId": id]),
            "present": object(["type": fixed("present"), "modalId": id, "arguments": arguments, "ifPresented": fixed("reject")]),
            "dismiss-then-push": object(["type": fixed("dismiss-then-push"), "destination": push])
        ])
    }()

    /// A home navigation action, or one chosen by rule (`sh.action-rules@1`).
    static let ruledHomeNavigationAction: Shape = {
        guard case .variant(let key, let variants) = homeNavigationAction else { return homeNavigationAction }
        let choice = Shape.variant(key, variants.merging(["none": object(["type": fixed("none")])]) { $1 })
        return .variant(key, variants.merging(["conditional": object([
            "type": fixed("conditional"), "cases": array(object(["when": predicate, "then": homeNavigationAction]), 16, minimum: 1),
            "otherwise": choice])]) { $1 })
    }()
}
