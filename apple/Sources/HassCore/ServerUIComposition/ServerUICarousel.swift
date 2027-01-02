import Foundation

/// The shared carousel presentation. `page` is reserved for static, heterogeneous pages.
public struct ServerUICarouselPresentation: Equatable, Sendable {
    public enum Sizing: Equatable, Sendable {
        case page
        case count(compact: Int, regular: Int, minimum: Int? = nil, scaleByTextSize: [Double]? = nil)
        case width(minItemWidth: Int, maxItemWidth: Int)
    }
    public enum Snap: String, Sendable { case item, page }
    public enum Indicator: String, Sendable { case none, dots, pillDots = "pill-dots" }
    public enum Buttons: String, Sendable { case never, regularWidth = "regular-width" }
    public enum ButtonPlacement: String, Sendable { case footer, edges }
    public var sizing: Sizing
    public var rows: Int?
    public var regularRows: Int?
    public var snap: Snap
    public var peek: Int
    public var indicator: Indicator
    public var buttons: Buttons
    public var buttonPlacement: ButtonPlacement
    public var label: String?
    public var previousLabel: String?
    public var nextLabel: String?

    public init(sizing: Sizing, rows: Int? = nil, regularRows: Int? = nil, snap: Snap,
                peek: Int = 0, indicator: Indicator = .none, buttons: Buttons = .never,
                buttonPlacement: ButtonPlacement = .footer, label: String? = nil,
                previousLabel: String? = nil, nextLabel: String? = nil) {
        self.sizing = sizing; self.rows = rows; self.regularRows = regularRows; self.snap = snap
        self.peek = peek; self.indicator = indicator; self.buttons = buttons; self.buttonPlacement = buttonPlacement
        self.label = label; self.previousLabel = previousLabel; self.nextLabel = nextLabel
    }
}

/// A static carousel; each direct child is one heterogeneous page in page mode.
public struct ServerUICarousel: Equatable, Sendable {
    public let node: ServerUICompositionDocument.Node
    public let presentation: ServerUICarouselPresentation
    public let spacing: ServerUICompositionDocument.Space
    public internal(set) var children: [ServerUICompositionDocument.Component]
    public init(node: ServerUICompositionDocument.Node, presentation: ServerUICarouselPresentation,
                spacing: ServerUICompositionDocument.Space, children: [ServerUICompositionDocument.Component]) {
        self.node = node; self.presentation = presentation; self.spacing = spacing; self.children = children
    }
}
