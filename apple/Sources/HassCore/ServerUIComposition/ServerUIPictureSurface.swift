import Foundation

/// The generic picture surface, authored by Studio.
public struct ServerUIPictureSurface: Equatable, Sendable {
    public enum Corner: String, Sendable { case card, none }
    public enum SurfaceCommand: String, CaseIterable, Sendable { case resetView = "reset-view", zoomIn = "zoom-in", zoomOut = "zoom-out", toggleDraw = "toggle-draw", clearZones = "clear-zones" }
    public enum Size: Equatable, Sendable { case height(Double), ratio(Double) }
    public enum Image: Equatable, Sendable { case entity(sourceId: String?, entity: ServerUIOperand?, revision: ServerUIOperand?, refresh: Int?), http(ServerUIHttpReference, Int?) }
    public struct Orientation: Equatable, Sendable {
        public var rotationDegrees: Int = 0
        public var flipHorizontal = false
        public var flipVertical = false
        public init(rotationDegrees: Int = 0, flipHorizontal: Bool = false, flipVertical: Bool = false) {
            self.rotationDegrees = rotationDegrees; self.flipHorizontal = flipHorizontal; self.flipVertical = flipVertical
        }
    }
    public struct PanZoom: Equatable, Sendable { public var minScale: Double; public var maxScale: Double }
    public struct Style: Equatable, Sendable {
        public var fill: ServerUIInk?; public var stroke: ServerUIInk?; public var strokeWidth: Double?
        public var dash: [Double]?; public var hatch: Hatch?
        public struct Hatch: Equatable, Sendable { public var ink: ServerUIInk; public var spacing: Double }
    }
    public enum Badge: Equatable, Sendable { case selectionOrder, value(ServerUIOperand) }
    public struct Layer: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case regions, paths, pins }
        public var id: String; public var kind: Kind; public var items: ServerUIOperand
        public var visibility: ServerUIVisibility?; public var style: Style; public var selected: ServerUIOperand?
        public var selectedStyle: Style?; public var badge: Badge?; public var showsLabel = false
        public var tapEnabledWhen: ServerUIPredicate?; public var onRegionTap: ServerUICompositionDocument.Action?
        public var opacity: Double?; public var symbol: ServerUITileParts.Disc?; public var tint: ServerUIInk?
        public var disc: ServerUIInk?; public var halo: ServerUIInk?; public var size: Double?
    }
    public struct Selection: Equatable, Sendable {
        public enum Mode: String, Sendable { case none, single, multi }
        public var mode: Mode; public var stateId: String; public var maxItems: Int? = nil; public var editable: ServerUIOperand?
        public var minimumSize: ServerUIOperand?; public var frameId: ServerUIOperand?
        public var style: Style?; public var onZonesChange: ServerUICompositionDocument.Action?
    }
    public var node: ServerUICompositionDocument.Node
    public var size: Size
    public var label: ServerUICompositionDocument.StringValue
    public var image: Image?
    public var contentAspect: ServerUIOperand?
    public var background: ServerUIInk?
    public var corner: Corner = .card
    public var orientation = Orientation()
    public var panZoom: PanZoom?
    public var layers: [Layer]
    public var selection: Selection?
    public var controls: [ServerUIMapControlGroup]
    public var loadingText: String
    public var unavailableText: String
    public var unavailableWhen: ServerUIPredicate?
    public var dimmedWhen: ServerUIPredicate?
}
