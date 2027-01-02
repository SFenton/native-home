#if os(iOS)
import HassCore
import UIKit

@MainActor
enum UKServerUIActionHost {
    static func prompt(_ step: JSONValue, message: String, page: UKServerUIPage?, renderer: UKServerUIRenderer?) async -> String? {
        guard let page, let renderer, renderer.senderStack(page) != nil, renderer.activeAlert == nil else { return nil }
        let choosing = step["type"]?.string == "choose-sheet"
        let style: UIAlertController.Style = choosing || step["style"]?.string == "dialog" ? .actionSheet : .alert
        let alert = UIAlertController(title: step["title"]?.string, message: message.isEmpty ? nil : message, preferredStyle: style)
        return await withCheckedContinuation { continuation in
            var done = false
            func answer(_ value: String?) { guard !done else { return }; done = true; continuation.resume(returning: value) }
            if choosing {
                for option in step["options"]?.array ?? [] {
                    guard let id = option["id"]?.string, let label = option["label"]?.string else { continue }
                    alert.addAction(UIAlertAction(title: label, style: option["destructive"] == .bool(true) ? .destructive : .default) { _ in answer(id) })
                }
            } else if let label = step["confirmLabel"]?.string {
                let confirm = UIAlertAction(title: label, style: step["destructive"] == .bool(true) ? .destructive : .default) { _ in answer("confirm") }
                alert.addAction(confirm)
                if step["destructive"] != .bool(true) { alert.preferredAction = confirm }
            }
            alert.addAction(UIAlertAction(title: step["cancelLabel"]?.string ?? "Cancel", style: .cancel) { _ in answer(nil) })
            if let popover = alert.popoverPresentationController { popover.sourceView = page.view; popover.sourceRect = page.view.bounds }
            page.ukPresent(alert, identifiers: [:]) {}
        }
    }

    static func photosDenied(from page: UKServerUIPage) {
        let alert = UIAlertController(title: "Allow Photos Access", message: "Allow access to save snapshots to Photos.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Open Settings", style: .default) { _ in if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } })
        page.ukPresent(alert, identifiers: [:]) {}
    }

    static func navigation(_ raw: JSONValue) -> ServerUICompositionDocument.Action? {
        typealias D = ServerUICompositionDocument
        switch raw["type"]?.string {
        case "push":
            guard let id = raw["pageId"]?.string else { return nil }
            return .push(.init(pageId: id, arguments: .init(), origin: .sender, duplicate: .reuseNearest))
        case "select-tab": return raw["tabId"]?.string.map { .selectTab(tabId: $0) }
        case "present": return raw["modalId"]?.string.map { .present(modalId: $0, arguments: .init(), ifPresented: raw["ifPresented"]?.string == "replace" ? .replace : .reject) }
        case "back": return .back
        case "dismiss": return .dismiss(scope: .currentModal)
        case "dismiss-then-push":
            if let raw = raw["destination"], case .push(let push)? = navigation(raw) { return .dismissThenPush(push) }
            return nil
        default: return nil
        }
    }
}
#endif
