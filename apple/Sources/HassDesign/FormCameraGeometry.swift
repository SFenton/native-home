import Foundation

/// Pure geometry decisions for the form camera row.
public enum FormCameraGeometry {
    public struct Input: Equatable {
        public var landscape: Bool
        public var rowWidth: CGFloat
        public var usesFullWidth: Bool
        public var rowTopAtRest: CGFloat
        public var clearBottom: CGFloat
        public var shutterHeight: CGFloat
        public var displayScale: CGFloat
        public var floorKey: [CGFloat]

        public init(landscape: Bool, rowWidth: CGFloat, usesFullWidth: Bool,
                    rowTopAtRest: CGFloat, clearBottom: CGFloat, shutterHeight: CGFloat,
                    displayScale: CGFloat, floorKey: [CGFloat]) {
            self.landscape = landscape
            self.rowWidth = rowWidth
            self.usesFullWidth = usesFullWidth
            self.rowTopAtRest = rowTopAtRest
            self.clearBottom = clearBottom
            self.shutterHeight = shutterHeight
            self.displayScale = displayScale
            self.floorKey = floorKey
        }
    }

    public struct Output: Equatable {
        public var cap: CGFloat
        public var multiplier: CGFloat

        public init(cap: CGFloat, multiplier: CGFloat) {
            self.cap = cap
            self.multiplier = multiplier
        }
    }

    /// Resolves the camera's pixel-aligned cap from the current viewport and card-content floor.
    public static func resolve(_ input: Input, floor: (CGFloat) -> CGFloat) -> Output {
        let multiplier: CGFloat = input.landscape ? 9.0 / 16.0 : 5.0 / 4.0
        let maximumWidth = min(400, input.rowWidth)
        let available = max(0, input.clearBottom - input.rowTopAtRest - input.shutterHeight - HassTokens.Spacing.l)
        var cap = max(min(400, available, maximumWidth * multiplier), floor(maximumWidth))
        for _ in 0..<6 {
            let width = input.usesFullWidth
                ? maximumWidth
                : min(maximumWidth, max(1, cap / multiplier))
            let nextFloor = floor(width)
            guard nextFloor > cap + 0.5 else { break }
            cap = nextFloor
        }
        cap = (cap * input.displayScale).rounded(.down) / input.displayScale
        return Output(cap: cap, multiplier: multiplier)
    }

    /// Returns the minimum scroll offset that leaves the requested footer clearance.
    public static func revealOffset(current: CGFloat, columnBottomInFrame: CGFloat, clearBottom: CGFloat,
                                    minOffset: CGFloat, maxOffset: CGFloat, displayScale: CGFloat) -> CGFloat? {
        let overlap = columnBottomInFrame + HassTokens.Spacing.l - clearBottom
        guard overlap > 0.5 / displayScale else { return nil }
        let wanted = ((current + overlap) * displayScale).rounded(.up) / displayScale
        return min(maxOffset, max(minOffset, wanted))
    }
}
