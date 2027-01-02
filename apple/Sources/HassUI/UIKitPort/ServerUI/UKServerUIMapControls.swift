#if os(iOS)
import HassCore
import UIKit

@MainActor
final class UKServerUIMapControls {
    private weak var page: UKServerUIPage?
    weak var sender: UIView?
    private var memory = UKServerUILayoutMemory()
    private let owner: String
    private let command: (ServerUIPictureSurface.SurfaceCommand) -> Void
    private let state: (ServerUIPictureSurface.SurfaceCommand) -> (visible: Bool, enabled: Bool, selected: Bool)
    init(page: UKServerUIPage, owner: String, onSurfaceCommand: @escaping (ServerUIPictureSurface.SurfaceCommand) -> Void, surfaceCommandState: @escaping (ServerUIPictureSurface.SurfaceCommand) -> (visible: Bool, enabled: Bool, selected: Bool)) {
        self.page = page; self.owner = owner; command = onSurfaceCommand; state = surfaceCommandState
    }
    func item(_ button: ServerUIMapControlButton) -> UKMapControlItem? {
        guard let page, let renderer = page.renderer else { return nil }
        let reader = renderer.reader(), key = "map:" + button.id
        let visible = button.look.visibility?.isShown(reader, previous: memory.discs[key]) ?? true
        memory.discs[key] = visible; guard visible else { return nil }
        var enabled = renderer.enabledMemory.isEnabled(button.look.enabledWhen, id: "\(owner):\(button.id)", in: reader)
        var selected=false
        if case .surface(let command) = button.action {
            let local = state(command); guard local.visible else { return nil }; enabled = enabled && local.enabled; selected=local.selected
        } else if case .perform(let action) = button.action, enabled { enabled = renderer.isEnabled(action, from: page) }
        let symbol = button.look.resolvedIcon(in: reader, keeping: memory.discSymbols[button.id])
        var text = memory.discLabelText[button.id] ?? ServerUITextMemory()
        let label = button.look.resolvedLabel(read: { renderer.bindings.textResult($0) }, in: reader, keeping: memory.discLabels[button.id], memory: &text)
        memory.discLabelText[button.id] = text; memory.discSymbols[button.id] = symbol; memory.discLabels[button.id] = label
        return UKMapControlItem(id: button.id, symbol: ServerUISymbolFallback.resolve(symbol.name), label: label, hint: button.hint, value: enabled ? nil : "Not available right now", identifier: button.identifier, isEnabled: enabled, selected: selected)
    }
    func press(_ button: ServerUIMapControlButton) {
        switch button.action {
        case .surface(let action): command(action)
        case .perform(let action): if let page, let renderer = page.renderer { renderer.activate(action, from: page, source: sender, site: button.identifier) }
        }
    }
}
#endif
