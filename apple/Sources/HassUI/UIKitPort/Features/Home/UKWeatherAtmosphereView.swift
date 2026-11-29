#if os(iOS)
import HassCore
import HassDesign
import HassTelemetry
import QuartzCore
import UIKit

/// A full-bleed, values-only Weather ground drawn with system layers. It is deliberately noninteractive and hidden from assistive
/// technologies; the host owns entity binding and sheet installation.
@MainActor
final class UKWeatherAtmosphereView: UIView {
    private let gradient = CAGradientLayer()
    private let decoration = UKWeatherAtmosphereDecorationView()
    private let onBaseColorChange: ((UIColor) -> Void)?
    private var accessibilityObservers: UKObserverTokens?
    private var lifecycleObservers: UKObserverTokens?
    private var isPageScrolling = false
    private var isApplicationActive = UIApplication.shared.applicationState == .active
    private(set) var scene: WeatherScene
    /// The opaque lower stop used by the host when the gradient is covered or being installed.
    private(set) var baseColor: UIColor = .clear

    init(scene: WeatherScene, onBaseColorChange: ((UIColor) -> Void)? = nil) {
        self.scene = scene
        self.onBaseColorChange = onBaseColorChange
        super.init(frame: .zero)
        backgroundColor = .clear
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        layer.addSublayer(gradient)
        addSubview(decoration)
        apply()
        accessibilityObservers = NotificationCenter.default.ukObserveAccessibility { [weak self] in self?.apply() }
        lifecycleObservers = UKObserverTokens([
            (UIApplication.willResignActiveNotification, false),
            (UIApplication.didEnterBackgroundNotification, false),
            (UIApplication.didBecomeActiveNotification, true),
        ].map { name, active in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isApplicationActive = active
                    self.apply()
                }
            }
        })
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (view: UKWeatherAtmosphereView, _) in view.apply() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the projected scene in place without replacing the view or its gradient layer.
    func configure(scene newScene: WeatherScene) {
        guard newScene != scene else { return }
        scene = newScene
        apply()
    }

    /// Changes compositor motion only at the page's scroll lifecycle edges, never for an offset frame.
    func setPageScrolling(_ scrolling: Bool) {
        guard scrolling != isPageScrolling else { return }
        isPageScrolling = scrolling
        apply()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        apply()
    }

    override var isHidden: Bool {
        didSet { if isHidden != oldValue { apply() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
        decoration.frame = bounds
        decoration.setNeedsLayout()
        decoration.layoutIfNeeded()
    }

    private func apply() {
        let palette = WeatherAtmosphereStyle.palette(
            for: scene,
            increasedContrast: traitCollection.accessibilityContrast == .high
        )
        let bottom = UIColor(palette.bottom)
        if bottom != baseColor {
            baseColor = bottom
            onBaseColorChange?(bottom)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = [UIColor(palette.top).cgColor, bottom.cgColor]
        CATransaction.commit()

        let presentation = WeatherAtmosphereStyle.presentation(
            scene: scene,
            isAttached: window != nil && !isHidden,
            isActive: isApplicationActive,
            reduceMotion: UKDesign.reduceMotion,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled,
            increasedContrast: traitCollection.accessibilityContrast == .high,
            animationsPaused: UKDesign.animationsPaused
        )
        decoration.configure(
            scene: scene,
            visible: presentation.showsDecoration && !UKPerfSwitches.isOff(.ukDecoration),
            animated: presentation.animatesDecoration && !isPageScrolling
        )
        decoration.frame = bounds
        setNeedsLayout()
    }
}

/// Still clouds, stars and glow plus the five compositor-driven rain/snow paths from the shipped Weather sheet.
@MainActor
private final class UKWeatherAtmosphereDecorationView: UIView {
    private var scene: WeatherScene = .neutral
    private var visible = false
    private var animated = false
    private var stillLayers: [CALayer] = []
    private var fallingLayers: [CAShapeLayer] = []
    private var runInterval: Telemetry.Interval?
    private let sunnyGlow = CALayer()
    private var builtFor: BuildKey?

    private struct BuildKey: Equatable {
        let scene: WeatherScene
        let width: CGFloat
        let height: CGFloat
        let displayScale: CGFloat
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        sunnyGlow.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(scene newScene: WeatherScene, visible newVisible: Bool, animated newAnimated: Bool) {
        scene = newScene
        visible = newVisible
        animated = newAnimated
        isHidden = !visible
        if !visible {
            clearLayers()
            return
        }
        rebuild()
        syncAnimation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncAnimation()
    }

    override var isHidden: Bool {
        didSet { if isHidden { stopAnimation() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuild()
        syncAnimation()
    }

    private func rebuild() {
        let size = bounds.size
        guard visible, size.width > 0, size.height > 0 else { return }
        let displayScale = max(1, window?.screen.scale ?? traitCollection.displayScale)
        let key = BuildKey(scene: scene, width: size.width, height: size.height, displayScale: displayScale)
        guard key != builtFor else { return }
        clearLayers()
        builtFor = key
        rebuildStillDecoration(in: size, displayScale: displayScale)
        rebuildFallingDecoration(in: size)
    }

    private func clearLayers() {
        stopAnimation(cause: "rebuild")
        stillLayers.forEach { $0.removeFromSuperlayer() }
        fallingLayers.forEach { $0.removeFromSuperlayer() }
        stillLayers = []
        fallingLayers = []
        builtFor = nil
    }

    // MARK: Still decoration

    private struct Star {
        var x: Double
        var y: Double
        var size: Double
        var opacity: Double
    }

    private static let stars: [Star] = (0..<34).map { index in
        let x = (Double(index) * 0.6180339887).truncatingRemainder(dividingBy: 1)
        let y = (Double(index) * 0.3247179572 + 0.17).truncatingRemainder(dividingBy: 1)
        return Star(
            x: x,
            y: y,
            size: index % 7 == 0 ? 2.4 : index % 3 == 0 ? 1.8 : 1.2,
            opacity: index % 7 == 0 ? 0.5 : 0.24 + Double(index % 4) * 0.04
        )
    }

    private static let banks: [(x: Double, y: Double, width: Double)] = [
        (-0.1, 0.08, 0.7), (0.4, 0.22, 0.8), (-0.05, 0.42, 0.65), (0.5, 0.6, 0.7), (0.0, 0.78, 0.75),
    ]

    private func rebuildStillDecoration(in size: CGSize, displayScale: CGFloat) {
        switch scene {
        case .night:
            for star in Self.stars {
                let shape = CAShapeLayer()
                let side = star.size
                let rect = CGRect(
                    x: star.x * size.width,
                    y: star.y * size.height * 0.7,
                    width: side,
                    height: side
                )
                shape.path = CGPath(ellipseIn: rect, transform: nil)
                shape.fillColor = UIColor.white.withAlphaComponent(star.opacity).cgColor
                shape.frame = bounds
                shape.actions = ["path": NSNull(), "fillColor": NSNull()]
                layer.addSublayer(shape)
                stillLayers.append(shape)
            }
        case .clouds, .fog, .wind, .neutral, .exceptional:
            for (index, bank) in Self.banks.enumerated() {
                let cloud = CALayer()
                let height = size.height * 0.16
                cloud.frame = CGRect(
                    x: bank.x * size.width,
                    y: bank.y * size.height,
                    width: size.width * bank.width,
                    height: height
                )
                cloud.cornerRadius = height / 2
                cloud.cornerCurve = .continuous
                let opacity = scene == .fog ? 0.07 : 0.045 + Double(index % 2) * 0.015
                cloud.backgroundColor = UIColor.white.withAlphaComponent(opacity).cgColor
                cloud.actions = ["bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull(), "backgroundColor": NSNull()]
                layer.addSublayer(cloud)
                stillLayers.append(cloud)
            }
        case .sunny:
            let glowWidth = size.width * 0.9
            let glowFrame = CGRect(
                x: size.width * 0.55,
                y: -size.height * 0.12,
                width: glowWidth,
                height: glowWidth
            )
            sunnyGlow.frame = glowFrame
            sunnyGlow.contentsScale = displayScale
            sunnyGlow.contents = Self.renderSunnyGlow(
                in: glowFrame.size,
                center: CGPoint(x: size.width - glowFrame.minX, y: -glowFrame.minY),
                radius: size.width * 0.5,
                scale: displayScale
            )
            layer.addSublayer(sunnyGlow)
            stillLayers.append(sunnyGlow)
        case .rain, .storm, .snow:
            break
        }
    }

    private static func renderSunnyGlow(
        in size: CGSize,
        center: CGPoint,
        radius: CGFloat,
        scale: CGFloat
    ) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.addEllipse(in: CGRect(origin: .zero, size: size))
            context.clip()
            let colors = [
                UIColor.white.withAlphaComponent(0.16).cgColor,
                UIColor.clear.cgColor,
            ] as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0, 1]
            ) else { return }
            context.drawRadialGradient(
                gradient,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: radius,
                options: []
            )
        }.cgImage
    }

    // MARK: Falling decoration

    private static let speedClasses = 5

    private var fallingSpec: (count: Int, slant: Double, length: Double, opacity: Double)? {
        switch scene {
        case .rain, .storm: (36, 0.18, 26, 0.16)
        case .snow: (30, 0.04, 5, 0.30)
        default: nil
        }
    }

    private func rebuildFallingDecoration(in size: CGSize) {
        guard let spec = fallingSpec else { return }
        let travel = size.height + spec.length
        let paths = (0..<Self.speedClasses).map { _ in CGMutablePath() }
        for index in 0..<spec.count {
            let seed = Double(index) * 0.618033988
            let x = seed.truncatingRemainder(dividingBy: 1) * size.width
            let progress = (seed * 3).truncatingRemainder(dividingBy: 1)
            let y = progress * travel - spec.length
            for offset in [travel, 0] as [Double] {
                paths[index % Self.speedClasses].move(to: CGPoint(x: x, y: y + offset))
                paths[index % Self.speedClasses].addLine(
                    to: CGPoint(x: x + spec.length * spec.slant, y: y + offset + spec.length)
                )
            }
        }
        for path in paths {
            let fall = CAShapeLayer()
            fall.anchorPoint = .zero
            fall.bounds = CGRect(x: 0, y: 0, width: size.width, height: 2 * travel)
            fall.position = CGPoint(x: 0, y: -travel)
            fall.path = path
            fall.fillColor = nil
            fall.lineCap = .butt
            fall.strokeColor = UIColor.white.withAlphaComponent(spec.opacity).cgColor
            fall.lineWidth = spec.length > 10 ? 1 : 2.5
            fall.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()]
            layer.addSublayer(fall)
            fallingLayers.append(fall)
        }
    }

    private func stopAnimation(cause: String = "paused") {
        for layer in fallingLayers {
            layer.removeAnimation(forKey: "fall")
        }
        if let runInterval {
            _ = Telemetry.end(runInterval, detail: cause)
            self.runInterval = nil
        }
    }

    private func syncAnimation() {
        guard let spec = fallingSpec, !fallingLayers.isEmpty, visible, animated, window != nil, !isHidden,
              UIApplication.shared.applicationState == .active else {
            stopAnimation()
            return
        }
        let travel = bounds.height + spec.length
        if runInterval == nil {
            runInterval = Telemetry.begin(Telemetry.Name.weatherAtmosphereRun, page: "Weather", "fall")
        }
        for (index, layer) in fallingLayers.enumerated() {
            guard layer.animation(forKey: "fall") == nil else { continue }
            let speed = 0.12 + Double(index) * 0.03
            let animation = CABasicAnimation(keyPath: "position.y")
            animation.fromValue = -travel
            animation.toValue = 0
            animation.duration = 1 / speed
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 24, preferred: 24)
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: "fall")
        }
    }
}
#endif
