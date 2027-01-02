import Foundation

/// Pure, shared carousel geometry. Page stops are distinct from item snapping stops.
public struct ServerUICarouselLayout: Equatable, Sendable {
    public var edgeInset: Double = 0
    public var viewport: Double = 0
    public var reserve: Double = 0
    public var usable: Double = 0
    public var columns = 1
    public var activeRows = 1
    public var perPage = 1
    public var pageCount = 0
    public var itemWidth: Double = 0
    public var pageWidth: Double = 0
    public var stride: Double = 0
    public var totalCols = 0
    public var trailingPad: Double = 0
    public var contentWidth: Double = 0
    public var maxOffset: Double = 0
    public var pageStops: [Double] = []
    public var snapStops: [Double] = []

    public init(width: Double, gap: Double, itemCount: Int, isRegular: Bool, textStep: Int,
                presentation: ServerUICarouselPresentation) {
        let width = max(0, width), gap = max(0, gap), itemCount = max(0, itemCount)
        activeRows = isRegular ? (presentation.regularRows ?? presentation.rows ?? 1) : (presentation.rows ?? 1)
        func cols(_ usable: Double) -> Int {
            switch presentation.sizing {
            case .page: return 1
            case .count(let compact, let regular, let minimum, let scale):
                let base = isRegular ? regular : compact
                let factor = scale.flatMap { $0.indices.contains(textStep) ? $0[textStep] : nil } ?? 1
                return max(minimum ?? 1, min(base, Int((Double(base) * factor).rounded())))
            case .width(let minimum, _):
                return max(1, min(12, Int(floor((usable + gap) / (Double(minimum) + gap)))))
            }
        }
        func pages(_ columns: Int) -> Int { itemCount == 0 ? 0 : Int(ceil(Double(itemCount) / Double(max(1, columns * activeRows)))) }
        let cols0 = cols(max(1, width)), pages0 = pages(cols0)
        let edge = presentation.buttons == .regularWidth && isRegular && presentation.buttonPlacement == .edges && width >= 148
        edgeInset = edge && pages0 > 1 ? 52 : 0
        viewport = max(1, width - 2 * edgeInset)
        let cols1 = cols(viewport), pages1 = pages(cols1)
        reserve = presentation.peek > 0 && pages1 > 1 ? Double(presentation.peek) + gap : 0
        usable = max(1, viewport - reserve)
        columns = cols(usable); perPage = max(1, columns * activeRows); pageCount = pages(columns)
        let cap: Double
        if case .width(_, let maximum) = presentation.sizing { cap = Double(maximum) } else { cap = .infinity }
        itemWidth = min(cap, max(1, (usable - Double(columns - 1) * gap) / Double(columns)))
        pageWidth = Double(columns) * itemWidth + Double(columns - 1) * gap
        stride = pageWidth + gap
        totalCols = presentation.snap == .item ? itemCount : pageCount * columns
        trailingPad = presentation.snap == .page ? max(0, viewport - pageWidth) : 0
        if itemCount == 0 { contentWidth = viewport }
        else if presentation.snap == .page { contentWidth = max(viewport, Double(pageCount - 1) * stride + pageWidth + trailingPad) }
        else { contentWidth = max(viewport, Double(totalCols) * (itemWidth + gap) - gap) }
        maxOffset = max(0, contentWidth - viewport)
        if maxOffset == 0 && itemCount > 0 { pageCount = 1; pageStops = [0] }
        else { pageStops = (0..<pageCount).map { min(Double($0) * stride, maxOffset) } }
        if presentation.snap == .page { snapStops = pageStops }
        else if maxOffset == 0 && itemCount > 0 { snapStops = [0] }
        else { snapStops = (0..<itemCount).map { min(Double($0) * (itemWidth + gap), maxOffset) } }
    }

    public func currentPage(offset: Double) -> Int {
        guard pageCount > 0 else { return 0 }
        if maxOffset > 0 && offset >= maxOffset - 0.5 { return pageCount - 1 }
        var best = 0
        for index in pageStops.indices where abs(pageStops[index] - offset) < abs(pageStops[best] - offset) { best = index }
        return best
    }

    public func nearestStop(offset: Double) -> Int {
        guard !snapStops.isEmpty else { return 0 }
        var best = 0
        for index in snapStops.indices where abs(snapStops[index] - offset) < abs(snapStops[best] - offset) { best = index }
        return best
    }
}
