#if os(iOS)
import HassCore
import UIKit

@MainActor
final class UKServerUINodeBuilder {
    private let build: (ServerUICompositionDocument.Component) -> UIView
    init(_ build: @escaping (ServerUICompositionDocument.Component) -> UIView) { self.build = build }
    func node(_ component: ServerUICompositionDocument.Component) -> UIView { build(component) }
}
#endif
