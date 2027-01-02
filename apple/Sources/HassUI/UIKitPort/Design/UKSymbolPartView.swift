#if os(iOS)
import CoreImage
import HassCore
import UIKit

// MARK: - Symbol part

/// One SF Symbol drawn on its own (`sh.symbol-part@1`): a size that scales with Dynamic Type, a rendering, a tint for a monochrome one, the
/// trim of its leading ink and a turn in degrees.
///
/// It takes the symbol's name, not the rule that chose it: the renderer resolves the rule from state and calls ``show(name:)``, so a change of
/// state is one image swap. A name this device cannot draw is replaced before it gets here (``ServerUISymbolFallback``). An `image` part is a
/// VoiceOver image with its label; a `hidden` one is skipped.
@MainActor
final class UKSymbolPartView: UIView, UKStackMeasuring {
    private let imageView = UIImageView()
    private let lightContrast = UIImageView()
    /// The circle behind the symbol (`sh.symbol-disc@1`), hidden without one.
    private let disc = UIView()
    private var discDiameter: CGFloat? { applied?.disc.map { CGFloat($0.size / size.points) * drawnPoints } }
    /// The circle's colour and frame now, for tests.
    var drawnDisc: (color: UIColor?, frame: CGRect)? { applied?.disc == nil ? nil : (disc.backgroundColor, disc.frame) }
    /// The symbol name drawn now.
    private(set) var name = ""
    /// How many times the image was built, for tests that a tick which changes nothing builds none.
    private(set) var drawCount = 0
    /// The part drawn now.
    private(set) var applied: ServerUISymbolPart?
    private var appliedLabel: String?
    private var appliedOnce = false
    private var size = ServerUISymbolPart.Size(points: 17)
    private var rendering = ServerUISymbolPart.Rendering.monochrome
    private var trim = ServerUISymbolPart.Trim.none
    private(set) var degrees = 0.0
    private var inset: CGFloat = 0

    /// The size the symbol is drawn at now, after Dynamic Type, for tests and for a caller that needs it.
    private(set) var drawnPoints: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        disc.isUserInteractionEnabled = false
        addSubview(disc)
        addSubview(imageView)
        addSubview(lightContrast)
        disc.layer.zPosition = -2
        lightContrast.layer.zPosition = -1
        lightContrast.contentMode = .scaleAspectFit
        lightContrast.tintColor = UIColor.black.withAlphaComponent(0.20)
        lightContrast.isHidden = true
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKSymbolPartView, _) in
            view.redraw()
            view.ukRemeasureContainers(includingSelf: true)
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: UKSymbolPartView, _) in
            if view.rendering == .multicolor { view.redraw() } else { view.updateContrast() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Draws the part's fixed fields; the name follows with ``show(name:)``.
    func apply(_ value: ServerUISymbolPart, label: String?) {
        // An observation tick that changes neither the part nor its label draws nothing again.
        if applied == value, appliedLabel == label, appliedOnce { return }
        applied = value
        appliedLabel = label
        appliedOnce = true
        size = value.size
        rendering = value.rendering
        trim = value.trim
        imageView.tintColor = value.tint.map(UKStyledText.color) ?? .label
        disc.isHidden = value.disc == nil
        disc.backgroundColor = value.disc.map { UKStyledText.color($0.fill) }
        switch value.accessibility {
        case .hidden:
            isAccessibilityElement = false
            accessibilityLabel = nil
        case .image:
            isAccessibilityElement = true
            accessibilityTraits = .image
            accessibilityLabel = label
        }
        redraw()
    }

    /// Shows the symbol `name`.
    func show(name: String) {
        guard name != self.name else { return }
        self.name = name
        redraw()
        ukRemeasureContainers(includingSelf: true)
    }

    /// Turns the symbol by `degrees`, clockwise. A turn is a state, not a movement, so it is not animated.
    func turn(by degrees: Double) {
        guard degrees != self.degrees else { return }
        self.degrees = degrees
        imageView.transform = CGAffineTransform(rotationAngle: CGFloat(degrees * .pi / 180))
    }

    /// The point size at the person's text size: scaled as `relativeTo` is, and never more than `maxScale` times the authored size.
    private func points() -> CGFloat {
        guard let relativeTo = size.relativeTo else { return CGFloat(size.points) }
        let scaled = UIFontMetrics(forTextStyle: UKStyledText.textStyle(relativeTo)).scaledValue(for: CGFloat(size.points), compatibleWith: traitCollection)
        return size.maxScale.map { min(scaled, CGFloat(size.points * $0)) } ?? scaled
    }

    private func redraw() {
        drawCount += 1
        drawnPoints = points()
        var configuration = UIImage.SymbolConfiguration(pointSize: drawnPoints, weight: .regular)
        if rendering == .multicolor { configuration = configuration.applying(UIImage.SymbolConfiguration.preferringMulticolor()) }
        let image = name.isEmpty ? nil : UIImage(systemName: name, withConfiguration: configuration)
        let light = traitCollection.userInterfaceStyle == .light
        if rendering == .monochrome || name == "wind" {
            imageView.image = image?.withRenderingMode(.alwaysTemplate)
        } else if rendering == .multicolor, light, let image {
            imageView.image = UKSymbolLightInk.image(image, name: name, points: drawnPoints)
        } else {
            imageView.image = image
        }
        lightContrast.image = rendering == .multicolor && light && name != "wind" ? image.flatMap { UKSymbolLightInk.shadow($0, name: name, points: drawnPoints) } : nil
        updateContrast()
        inset = trim == .leading ? image.map { UKSymbolInk.leadingInset(of: $0, name: name, points: drawnPoints) } ?? 0 : 0
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func updateContrast() {
        lightContrast.isHidden = rendering != .multicolor || name == "wind" || traitCollection.userInterfaceStyle != .light
    }

    override var intrinsicContentSize: CGSize {
        if let discDiameter { return CGSize(width: ceil(discDiameter), height: ceil(discDiameter)) }
        guard let image = imageView.image else { return CGSize(width: drawnPoints, height: drawnPoints) }
        return CGSize(width: ceil(image.size.width - inset), height: ceil(drawnPoints))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }

    override func layoutSubviews() {
        super.layoutSubviews()
        let natural = imageView.image?.size ?? .zero
        // The drawn width sits on the leading edge of whatever the page gives this view; inside a stack the two are the same.
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let drawn = max(0, natural.width - inset)
        let midX = rtl ? bounds.width - drawn / 2 : drawn / 2
        var center = CGPoint(x: midX - (rtl ? -inset : inset) / 2, y: bounds.midY)
        if let discDiameter {
            disc.frame = CGRect(x: rtl ? bounds.width - discDiameter : 0, y: (bounds.height - discDiameter) / 2, width: discDiameter, height: discDiameter)
            disc.layer.cornerRadius = discDiameter / 2
            center = CGPoint(x: disc.frame.midX, y: disc.frame.midY)
        }
        let transform = imageView.transform
        imageView.transform = .identity
        imageView.bounds = CGRect(origin: .zero, size: natural)
        imageView.center = center
        imageView.transform = transform
        lightContrast.bounds = imageView.bounds.insetBy(dx: -2, dy: -2)
        lightContrast.center = CGPoint(x: center.x, y: center.y + 0.6)
        lightContrast.transform = transform
    }

    var stackNaturalWidth: CGFloat { intrinsicContentSize.width }
    var stackFillsWidth: Bool { false }
    var stackShrinks: Bool { false }
}

extension UKSymbolPartView: UKGridMeasuring {
    func gridHeight(forWidth width: CGFloat) -> CGFloat { intrinsicContentSize.height }
}

// MARK: - Light multicolor ink

/// Apple's multicolor clouds and smoke are white and its highlights are bright yellow; only those inks change on a light surface.
@MainActor
private enum UKSymbolLightInk {
    private static var images: [String: UIImage] = [:]
    private static var shadows: [String: UIImage] = [:]

    static func image(_ image: UIImage, name: String, points: CGFloat) -> UIImage {
        let key = "\(name)@\(points)@light"
        if let known = images[key] { return known }
        guard let bitmap = bitmap(image), let data = bitmap.context.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        let stride = bitmap.context.bytesPerRow
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                let i = y * stride + x * 4, alpha = CGFloat(data[i + 3]) / 255
                guard alpha > 0 else { continue }
                let r = CGFloat(data[i]) / (255 * alpha), g = CGFloat(data[i + 1]) / (255 * alpha), b = CGFloat(data[i + 2]) / (255 * alpha)
                let low = min(r, g, b), high = max(r, g, b)
                let factors: (CGFloat, CGFloat, CGFloat)
                if low > 0.78, high - low < 0.16 { factors = (0.45, 0.52, 0.62) }
                else if r > 0.88, g > 0.68, b < 0.28 { factors = (0.88, 0.55, 0.08) }
                else { continue }
                data[i] = UInt8(min(255, Int((r * factors.0 * 255 * alpha).rounded())))
                data[i + 1] = UInt8(min(255, Int((g * factors.1 * 255 * alpha).rounded())))
                data[i + 2] = UInt8(min(255, Int((b * factors.2 * 255 * alpha).rounded())))
            }
        }
        guard let cg = bitmap.context.makeImage() else { return image }
        let result = UIImage(cgImage: cg, scale: 4, orientation: .up).withRenderingMode(.alwaysOriginal)
        let format = UIGraphicsImageRendererFormat(); format.scale = 4; format.opaque = false; format.preferredRange = .standard
        let sized = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            result.draw(in: CGRect(origin: .zero, size: image.size))
        }.withRenderingMode(.alwaysOriginal)
        images[key] = sized
        return sized
    }

    /// A soft, offset silhouette under the remapped glyph; the glyph itself remains crisp.
    static func shadow(_ image: UIImage, name: String, points: CGFloat) -> UIImage? {
        let key = "\(name)@\(points)@light-shadow"
        if let known = shadows[key] { return known }
        guard let bitmap = bitmap(image), let data = bitmap.context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = bitmap.context.bytesPerRow
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                let i = y * stride + x * 4
                data[i] = 0; data[i + 1] = 0; data[i + 2] = 0
            }
        }
        guard let cg = bitmap.context.makeImage() else { return nil }
        let padding: CGFloat = 2
        let size = CGSize(width: image.size.width + 2 * padding, height: image.size.height + 2 * padding)
        let format = UIGraphicsImageRendererFormat(); format.scale = 4; format.opaque = false; format.preferredRange = .standard
        let silhouette = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: cg, scale: 4, orientation: .up).draw(in: CGRect(x: padding, y: padding, width: image.size.width, height: image.size.height))
        }
        guard let input = CIImage(image: silhouette) else { return nil }
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 0.6).cropped(to: input.extent)
        guard let cg = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(blurred, from: input.extent) else { return nil }
        let result = UIImage(cgImage: cg, scale: 4, orientation: .up).withRenderingMode(.alwaysTemplate)
        shadows[key] = result
        return result
    }

    private static func bitmap(_ image: UIImage) -> (context: CGContext, width: Int, height: Int)? {
        let format = UIGraphicsImageRendererFormat(); format.scale = 4; format.opaque = false; format.preferredRange = .standard
        let raster = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.withRenderingMode(.alwaysOriginal).draw(at: .zero)
        }
        guard let cg = raster.cgImage else { return nil }
        let width = Int(ceil(image.size.width * 4)), height = Int(ceil(image.size.height * 4))
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (context, width, height)
    }
}

// MARK: - Leading ink

/// The empty space before a symbol's ink, measured once for each name and size (`trim: leading`), so symbols of different widths line up.
@MainActor
enum UKSymbolInk {
    private static var memo: [String: CGFloat] = [:]

    /// The points between the image's leading edge and its first inked column.
    static func leadingInset(of image: UIImage, name: String, points: CGFloat) -> CGFloat {
        let key = "\(name)@\(points)"
        if let known = memo[key] { return known }
        let scale: CGFloat = 4
        let width = Int(ceil(image.size.width * scale)), height = Int(ceil(image.size.height * scale))
        let stride = width * 4
        let bitmap = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap) else { return 0 }
        // SF Symbols are vector images and do not necessarily vend a CGImage.
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let raster = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.withRenderingMode(.alwaysOriginal).draw(at: .zero)
        }
        guard let cgImage = raster.cgImage else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) as UnsafeMutablePointer<UInt8>? else { return 0 }
        var first = width
        for column in 0..<width where first == width {
            for row in 0..<height where data[row * stride + 4 * column + 3] > 8 { first = column; break }
        }
        let inset = first == width ? 0 : CGFloat(first) / scale
        memo[key] = inset
        return inset
    }
}
#endif
