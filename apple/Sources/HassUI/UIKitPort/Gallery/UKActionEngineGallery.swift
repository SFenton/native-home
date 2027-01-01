#if os(iOS) && DEBUG
import HassCore
import HassDesign
import UIKit

extension UKGallery {
    static func actionEngine(_ page: ComponentGallery.Page) -> UIViewController? {
        page == .actionEngine ? UKActionEngineGallery() : nil
    }
}

/// Isolated Undo toast and failure feedback; it never sends Home Assistant calls.
final class UKActionEngineGallery: UIViewController {
    private static let undoDuration = 5_000
    private static let failureDuration = 4_000
    private let status = UILabel()
    private var local: [String: JSONValue] = [:]
    private var engine: ServerUIActionEngine?
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Action Engine"
        view.backgroundColor = .systemBackground
        let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 16
        for (title, action) in [("Show Undo", #selector(showUndo)), ("Show failure", #selector(showFailure)), ("Run sequence", #selector(runSequence))] {
            let button = UIButton(type: .system); button.setTitle(title, for: .normal); button.addTarget(self, action: action, for: .touchUpInside)
            button.accessibilityIdentifier = title == "Show Undo" ? "gallery.action-engine.undo" : title == "Run sequence" ? "gallery.action-engine.sequence" : "gallery.action-engine.failure"
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            stack.addArrangedSubview(button)
        }
        status.text = "Ready"; status.accessibilityIdentifier = "gallery.action-engine.status"; stack.addArrangedSubview(status)
        view.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: view.centerXAnchor), stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
    }
    @objc private func showUndo() {
        UKActionToastHost.shared.show("Action completed.", label: "Undo", duration: Self.undoDuration) { [weak self] in
            self?.status.text = "Undone"
        }
    }
    @objc private func showFailure() {
        UKActionToastHost.shared.show("Couldn't complete the action.", duration: Self.failureDuration, error: true)
    }
    @objc private func runSequence() {
        local["value"] = .string("Ready"); status.text = "Ready"
        var host = ServerUIActionHost { _ in .null }
        host.localValue = { [weak self] in self?.local[$0] }
        host.setLocal = { [weak self] key, value in
            self?.local[key] = value; self?.status.text = value.string; return true
        }
        host.confirm = { [weak self] _, _ in await self?.prompt(choices: ["Continue"]) != nil }
        host.choose = { [weak self] _, _ in await self?.prompt(choices: ["Apply", "Skip"]) }
        let engine = ServerUIActionEngine(host: host); self.engine = engine
        let literal = JSONValue.object(["type": .string("literal"), "value": .string("Applied")])
        let message = JSONValue.object(["type": .string("literal"), "value": .string("Sequence completed.")])
        let confirm = JSONValue.object(["type": .string("confirm"), "id": .string("confirm")])
        let choose = JSONValue.object(["type": .string("choose-sheet"), "id": .string("choose"), "options": .array([
            .object(["id": .string("Apply"), "steps": .array([.object(["type": .string("set-local"), "stateId": .string("value"), "value": literal])])]),
            .object(["id": .string("Skip")])
        ])])
        let sequence = ServerUIActionSequence(evaluating: .object(["steps": .array([confirm, choose]),
            "undo": .object(["message": message, "rollback": .bool(true)])]))
        Task { @MainActor [weak self] in
            let outcome = await engine.sequence(sequence, controlKey: "gallery.sequence") { message, label, duration, undo in
                UKActionToastHost.shared.show(message, label: label, duration: duration, undo: undo, key: "gallery.sequence")
            }
            if outcome.state != .succeeded { self?.status.text = outcome.state.rawValue }
        }
    }
    private func prompt(choices: [String]) async -> String? {
        let alert = UIAlertController(title: "Action sequence", message: nil, preferredStyle: .actionSheet)
        return await withCheckedContinuation { continuation in
            for choice in choices { alert.addAction(UIAlertAction(title: choice, style: .default) { _ in continuation.resume(returning: choice) }) }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: nil) })
            if let popover = alert.popoverPresentationController { popover.sourceView = view; popover.sourceRect = view.bounds }
            present(alert, animated: true)
        }
    }
}
#endif
