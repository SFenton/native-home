#if os(iOS)
import UIKit
import HassCore

// MARK: - Rules on controls and actions (`sh.enabled-when@1`, `sh.action-rules@1`)

/// A reader that knows nothing: every source is unavailable. A text slot read before a renderer exists draws as unavailable.
struct UKEmptyReading: ServerUIReading {
    var viewer: ServerUIViewer? { nil }
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
}

/// Stable non-bound node rules use the renderer's scope; bound controls own a scope per callback installation.
typealias UKEnabledMemory = ServerUIEnabledMemory

extension UKServerUIRenderer {
    /// Whether the node's own `enabledWhen` lets it act now. Call it inside an observation: the entities it reads re-run the caller.
    func isEnabled(node: ServerUICompositionDocument.Node, key: String? = nil) -> Bool {
        enabledMemory.isEnabled(node.enabledWhen, id: key ?? node.id, in: reader())
    }
}
#endif
