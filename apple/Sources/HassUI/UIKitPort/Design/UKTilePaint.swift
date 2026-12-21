#if os(iOS)
import Accelerate
import HassDesign
import UIKit

/// What a tile's surface is made of: the ground, a level band, the sheen and the hairline, as plain colours. The UIKit counterpart
/// of `TileSurfaceModel`, `TintedGlassRim` and `GlassTileFace.solidGround`: the same decisions, drawn with
/// layers (``UKGlassTileFaceView``).
///
/// All colours are resolved for one trait collection, so the paint is plain values that compare and cache.
struct UKTilePaint: Equatable {
    /// A flat colour, or a vertical gradient.
    struct Fill: Equatable {
        var top: UIColor
        var bottom: UIColor?

        static func flat(_ color: UIColor) -> Fill { Fill(top: color, bottom: nil) }
    }

    /// A band from the leading edge as wide as `fraction` of the tile.
    struct Band: Equatable {
        var fill: Fill
        var fraction: Double
    }

    /// The top highlight and bottom shade over the ground.
    enum Sheen: Equatable {
        case none
        /// Tinted glass: a white highlight at the top fading to clear at ``TileFinish/Tokens/sheenClearStop`` and a black shade at the bottom.
        case glass(top: Double, bottom: Double)
        /// The solid finish's faint white highlight from the top to the centre.
        case solidHighlight(opacity: Double)
    }

    /// The 1 pt hairline.
    enum Rim: Equatable {
        case none
        /// White, lit at the top.
        case lit(top: Double, bottom: Double)
        /// One colour (a light sheet's separator).
        case solid(UIColor)
    }

    var ground: Fill
    /// A band over the ground from the leading edge.
    var band: Band?
    var sheen: Sheen
    var rim: Rim
    /// The tinted face's 1 pt stroke in the caller's tint.
    var stroke: UIColor?

    static func == (lhs: UKTilePaint, rhs: UKTilePaint) -> Bool {
        lhs.ground == rhs.ground && lhs.band == rhs.band && lhs.sheen == rhs.sheen && lhs.rim == rhs.rim && lhs.stroke == rhs.stroke
    }
}

/// The inputs that decide a tile's paint.
struct UKTilePaintInput {
    var style: TileFaceStyle
    var surface: TileSurface
    var appearance: TileAppearance
    var finish: TileFinish
    var tint: UIColor
    /// The tint made legible as a glyph on the appearance (the stroke's colour).
    var tintGlyph: UIColor
    var wash: UIColor?
    var level: Double?
    var levelTint: UIColor?
    var isEnabled: Bool
    var isUnavailable: Bool
    var isDisabled = false
    var offFill: UInt32?
    var disabledFill: UInt32?
    var reduceTransparency: Bool
    var traits: UITraitCollection
    /// The read-only face draws no sheen, hairline or tint stroke.
    var isFlat = false
    /// True when the tile has neither an explicit tint nor a non-neutral family, so an untinted progress band uses the action tint.
    var usesDefaultBandTint = false
}

extension UKTilePaint {
    /// The paint for a tile.
    static func make(_ input: UKTilePaintInput) -> UKTilePaint {
        let traits = input.traits
        func resolve(_ color: UIColor) -> UIColor { color.resolvedColor(with: traits) }
        let style = input.style
        let tokens = TileFinish.Tokens.tintedGlass(on: input.surface)
        let glass = input.finish != .solid
        var paint = UKTilePaint(ground: .flat(.clear), band: nil, sheen: .none, rim: .none, stroke: nil)
        let ground = TileSurfaceModel.ground(style: style, surface: input.surface, appearance: input.appearance, finish: input.finish,
                                              isDisabled: input.isDisabled, isUnavailable: input.isUnavailable,
                                              offFill: input.offFill, disabledFill: input.disabledFill)
        var groundColor = UIColor(ground.top)
        if let wash = input.wash, style == .error || style == .warning { groundColor = resolve(wash).ukOpacity(input.appearance.washOpacity).ukOver(groundColor) }
        if let wash = input.wash, style != .error, style != .warning { groundColor = resolve(wash).ukOpacity(input.appearance.washOpacity).ukOver(groundColor) }
        paint.ground = .flat(groundColor)
        let bandTintSource: UIColor? = input.levelTint ?? (style == .lit || style == .warning || input.usesDefaultBandTint ? nil : input.tint)
        let tint = bandTintSource.map {
            let c = $0.resolvedColor(with: traits).ukRGBA
            return HassRGB(red: Double(c.r), green: Double(c.g), blue: Double(c.b), alpha: Double(c.a))
        }
        if let band = TileSurfaceModel.band(style: style, surface: input.surface, appearance: input.appearance, finish: input.finish,
                                              level: input.level, tint: tint, isDisabled: input.isDisabled, isUnavailable: input.isUnavailable) {
            paint.band = Band(fill: Fill(top: UIColor(band.top), bottom: band.top == band.bottom ? nil : UIColor(band.bottom)), fraction: band.fraction)
        }
        let full = paint.band?.fraction == 1
        let bareLightCell = input.surface == .sheet && input.appearance == .light && !ground.custom && !full

        // The sheen and hairline.
        if glass {
            if !bareLightCell, !input.isFlat, !TileFinish.omitted.contains("sheen") {
                // A room's or Quick Link's fill in a sheet gets only the bottom shade, never a highlight.
                let highlight = !(input.surface == .sheet && style.isColored)
                paint.sheen = .glass(top: highlight ? tokens.sheenTop : 0, bottom: tokens.sheenBottom)
            }
            if !input.isFlat, !TileFinish.omitted.contains("rim") {
                let onLightCell = bareLightCell
                paint.rim = onLightCell ? .solid(resolve(UKInk.separator)) : .lit(top: tokens.rimTop, bottom: tokens.rimBottom)
            }
        } else if case let .filled(family) = style, !family.spec.darkInk {
            // The slight top highlight from the mockups.
            paint.sheen = .solidHighlight(opacity: 0.10)
        }
        if style == .tinted, !input.isFlat {
            paint.stroke = resolve(input.tintGlyph).ukOpacity(input.isEnabled ? 0.5 : 0.25).ukOpacity(input.isUnavailable ? 0.5 : 1)
        }
        // The dynamic wrappers `ukOpacity` makes resolve here, once.
        paint.stroke = paint.stroke.map { $0.resolvedColor(with: traits) }
        return paint
    }
}

// MARK: - Finish image

/// The sheen, hairline and tint stroke of a tile, drawn once as one translucent image and cached by size: a grid of equal tiles
/// shares a handful of images, and a tile never redraws them while it scrolls (performance.md: layers are real cost on a page
/// of 120 tiles; direction-g.md, Layers: no live blur).
@MainActor
enum UKTileFinishImage {
    private struct Key: Hashable {
        var width: Int
        var height: Int
        var scale: Int
        var radius: Int
        var sheen: String
        var rim: String
        var stroke: String
    }

    private static var cache: [Key: UIImage] = [:]

    /// The image for a tile of `size`, or nil when the paint has no sheen, hairline or stroke.
    static func image(size: CGSize, scale: CGFloat, radius: CGFloat, paint: UKTilePaint) -> UIImage? {
        if paint.sheen == .none, paint.rim == .none, paint.stroke == nil { return nil }
        guard size.width > 1, size.height > 1 else { return nil }
        let key = Key(width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), scale: Int(scale * 100),
                      radius: Int(radius * 100), sheen: "\(paint.sheen)", rim: "\(paint.rim)", stroke: paint.stroke.map { "\($0.ukRGBA)" } ?? "")
        if let image = cache[key] { return image }
        let image = render(size: CGSize(width: CGFloat(key.width) / scale, height: CGFloat(key.height) / scale), scale: scale, radius: radius, paint: paint)
        if cache.count > 64 { cache.removeAll() }
        cache[key] = image
        return image
    }

    private static func format(_ scale: CGFloat) -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return format
    }

    /// A black continuous rounded rectangle (alpha only), the shape every part is cut from.
    private static func shape(size: CGSize, scale: CGFloat, inset: CGFloat, radius: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: format(scale)).image { context in
            let layer = CALayer()
            // `render(in:)` draws a layer at its own origin, so the inset is a translation.
            layer.frame = CGRect(origin: .zero, size: CGSize(width: size.width - 2 * inset, height: size.height - 2 * inset))
            context.cgContext.translateBy(x: inset, y: inset)
            layer.cornerRadius = max(0, radius - inset)
            layer.cornerCurve = .continuous
            layer.backgroundColor = UIColor.black.cgColor
            layer.render(in: context.cgContext)
        }
    }

    private static func gradient(_ stops: [(UIColor, CGFloat)]) -> CGGradient {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGGradient(colorsSpace: space, colors: stops.map { $0.0.cgColor } as CFArray, locations: stops.map { $0.1 })
            ?? CGGradient(colorsSpace: space, colors: [UIColor.clear.cgColor, UIColor.clear.cgColor] as CFArray, locations: [0, 1])!
    }

    /// `paint` over the shape `mask` as a source-in fill.
    private static func fill(_ mask: UIImage, size: CGSize, scale: CGFloat, with draw: (CGContext) -> Void) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: format(scale)).image { context in
            mask.draw(in: CGRect(origin: .zero, size: size))
            context.cgContext.setBlendMode(.sourceIn)
            draw(context.cgContext)
        }
    }

    private static func render(size: CGSize, scale: CGFloat, radius: CGFloat, paint: UKTilePaint) -> UIImage {
        let rect = CGRect(origin: .zero, size: size)
        let outer = shape(size: size, scale: scale, inset: 0, radius: radius)
        var layers: [UIImage] = []

        switch paint.sheen {
        case .none: break
        case let .glass(top, bottom):
            let clearStop = CGFloat(TileFinish.Tokens.sheenClearStop)
            // Premultiplied interpolation by hand: white fading to clear, then clear fading to black.
            let g = gradient([(UIColor.white.withAlphaComponent(top), 0), (UIColor.white.withAlphaComponent(0), clearStop),
                              (UIColor.black.withAlphaComponent(0), clearStop), (UIColor.black.withAlphaComponent(bottom), 1)])
            layers.append(fill(outer, size: size, scale: scale) { $0.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: []) })
        case let .solidHighlight(opacity):
            let g = gradient([(UIColor.white.withAlphaComponent(opacity), 0), (UIColor.white.withAlphaComponent(0), 1)])
            layers.append(fill(outer, size: size, scale: scale) {
                $0.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height / 2), options: [.drawsAfterEndLocation])
            })
        }

        // The ring: the shape minus the shape inset by the line width (`strokeBorder`).
        let needsRing = paint.rim != .none || paint.stroke != nil
        if needsRing {
            let inner = shape(size: size, scale: scale, inset: 1, radius: radius)
            let ring = UIGraphicsImageRenderer(size: size, format: format(scale)).image { _ in
                outer.draw(in: rect)
                inner.draw(in: rect, blendMode: .destinationOut, alpha: 1)
            }
            switch paint.rim {
            case .none: break
            case let .lit(top, bottom):
                let g = gradient([(UIColor.white.withAlphaComponent(top), 0), (UIColor.white.withAlphaComponent(bottom), 1)])
                layers.append(fill(ring, size: size, scale: scale) { $0.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: []) })
            case let .solid(color):
                layers.append(fill(ring, size: size, scale: scale) { $0.setFillColor(color.cgColor); $0.fill(rect) })
            }
            if let stroke = paint.stroke {
                layers.append(fill(ring, size: size, scale: scale) { $0.setFillColor(stroke.cgColor); $0.fill(rect) })
            }
        }

        return UIGraphicsImageRenderer(size: size, format: format(scale)).image { _ in
            for layer in layers { layer.draw(in: rect) }
        }
    }
}

// MARK: - Swipe grabber sprites

/// A swipe pill's sharp and frosted appearances are baked once, never blurred or masked on a tile.
@MainActor
enum UKSwipeGrabberImage {
    static let sharpPad: CGFloat = 4
    static let sigma: CGFloat = 2.6
    static let frostedPad: CGFloat = ceil(3 * sigma) + 4

    struct Entry {
        var sharp: CGImage
        var frosted: CGImage
    }

    private struct Key: Hashable {
        var width: Int
        var height: Int
        var scale: Int
        var overLightGround: Bool
        var highContrast: Bool
    }

    static func size(trackHeight: CGFloat, swiping: Bool) -> CGSize {
        CGSize(width: swiping ? 13 : 11,
               height: swiping ? min(36, max(18, floor(trackHeight - 12))) : min(30, max(16, floor(trackHeight - 16))))
    }

    static func image(size: CGSize, scale: CGFloat, overLightGround: Bool, highContrast: Bool) -> Entry {
        let scale = scale > 0 ? scale : 1
        let key = Key(width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()),
                      scale: Int((scale * 100).rounded()), overLightGround: overLightGround, highContrast: highContrast)
        if let entry = cache[key] { return entry }
        let size = CGSize(width: CGFloat(key.width) / scale, height: CGFloat(key.height) / scale)
        let sharp = render(size: size, scale: scale, pad: sharpPad, overLightGround: overLightGround, highContrast: highContrast, frosted: false)
        let frosted = blur(render(size: size, scale: scale, pad: frostedPad, overLightGround: overLightGround, highContrast: highContrast, frosted: true),
                           scale: scale)
        let entry = Entry(sharp: sharp, frosted: frosted)
        if cache.count > 64 { cache.removeAll() }
        cache[key] = entry
        return entry
    }

    private static var cache: [Key: Entry] = [:]

    private static func capsule(_ rect: CGRect) -> UIBezierPath {
        UIBezierPath(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2)
    }

    private static func render(size: CGSize, scale: CGFloat, pad: CGFloat, overLightGround: Bool, highContrast: Bool, frosted: Bool) -> CGImage {
        let canvas = CGSize(width: size.width + 2 * pad, height: size.height + 2 * pad)
        let width = Int((canvas.width * scale).rounded()), height = Int((canvas.height * scale).rounded())
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        let pill = CGRect(x: pad, y: pad, width: size.width, height: size.height)
        let path = capsule(pill)
        if frosted {
            if overLightGround {
                context.setFillColor(UIColor(red: 110 / 255, green: 80 / 255, blue: 30 / 255, alpha: 0.22).cgColor)
                context.addPath(capsule(pill.insetBy(dx: -1, dy: -1)).cgPath)
                context.fillPath()
            }
        } else {
            context.saveGState()
            context.translateBy(x: 0, y: 1)
            context.setShadow(offset: .zero, blur: 2.5, color: UIColor.black.withAlphaComponent(0.22).cgColor)
            context.setFillColor(UIColor.black.withAlphaComponent(0.22).cgColor)
            context.addPath(path.cgPath)
            context.fillPath()
            context.restoreGState()
        }
        context.setFillColor(UIColor.white.withAlphaComponent(0.96).cgColor)
        context.addPath(path.cgPath)
        context.fillPath()
        if !frosted {
            let line: CGFloat = highContrast ? 1 : 0.5
            context.setStrokeColor(UIColor.black.withAlphaComponent(highContrast ? 0.32 : 0.12).cgColor)
            context.setLineWidth(line)
            context.addPath(capsule(pill.insetBy(dx: line / 2, dy: line / 2)).cgPath)
            context.strokePath()
        }
        let dragging = size.width == 13
        let barHeight = dragging ? min(18, max(8, size.height - 12)) : min(14, max(6, size.height - 12))
        let bar = CGRect(x: pill.midX - 1.5, y: pill.midY - barHeight / 2, width: 3, height: barHeight)
        let barColor = frosted && overLightGround ? 0x54545A : 0x8E8E93
        context.setFillColor(UIColor(HassRGB(rgb: UInt32(barColor))).cgColor)
        context.addPath(capsule(bar).cgPath)
        context.fillPath()
        return context.makeImage()!
    }

    private static func blur(_ image: CGImage, scale: CGFloat) -> CGImage {
        let width = image.width, height = image.height, rowBytes = width * 4
        let count = rowBytes * height
        let source = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        source.initialize(repeating: 0, count: count)
        destination.initialize(repeating: 0, count: count)
        defer { source.deinitialize(count: count); source.deallocate(); destination.deinitialize(count: count); destination.deallocate() }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: source, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowBytes, space: space,
                                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var input = vImage_Buffer(data: source, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
        var output = vImage_Buffer(data: destination, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
        let sigmaPixels = sigma * scale
        let ideal = sqrt(4 * sigmaPixels * sigmaPixels + 1)
        let kernel = UInt32(max(3, (Int(((ideal - 1) / 2).rounded()) * 2 + 1)))
        for _ in 0..<3 {
            let error = vImageBoxConvolve_ARGB8888(&input, &output, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend))
            precondition(error == kvImageNoError)
            swap(&input, &output)
        }
        let result = CGContext(data: input.data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowBytes, space: space,
                               bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        return result.makeImage()!
    }
}
#endif
