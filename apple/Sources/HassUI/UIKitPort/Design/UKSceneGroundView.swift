#if os(iOS)
import HassCore
import HassDesign
import Metal
import QuartzCore
import UIKit

/// Full-bleed atmospheric ground. The gradient is immediately visible; Metal fades in after its first frame.
@MainActor
final class UKSceneGroundView: UIView {
    @MainActor private final class LinkTarget: NSObject {
        weak var view: UKSceneGroundView?
        init(_ view: UKSceneGroundView) { self.view = view }
        @objc func tick(_ link: CADisplayLink) { view?.frame(link) }
    }
    private struct Uniforms {
        var size: SIMD2<Float>
        var time: Float
        var from: Int32
        var to: Int32
        var mixing: Float
        var fromTop: SIMD3<Float>
        var fromBottom: SIMD3<Float>
        var toTop: SIMD3<Float>
        var toBottom: SIMD3<Float>
    }
    private let gradient = CAGradientLayer()
    private let metal = CAMetalLayer()
    private var clock = SceneClock()
    private var link: CADisplayLink?
    private var ready: UKSceneShaderCache.Ready?
    private let flight = DispatchSemaphore(value: 2)
    private var last: CFTimeInterval?
    private var shown = false
    private var attached = false
    private var palette: ScenePalette.Palette = ScenePalette.palette(kind: 9)
    private var debugTime: Double? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.firstIndex(of: "-sceneTime").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil }
        #else
        return nil
        #endif
    }

    var baseColor: UIColor { UIColor(palette.top) }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        gradient.colors = [UIColor(palette.top).cgColor, UIColor(palette.bottom).cgColor]
        layer.addSublayer(gradient)
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.framebufferOnly = true
        metal.isOpaque = true
        metal.opacity = 0
        layer.addSublayer(metal)
        clock.set(.detached, true)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(inactive), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(inactive), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(active), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(power), name: .NSProcessInfoPowerStateDidChange, object: nil)
        center.addObserver(self, selector: #selector(power), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        registerForTraitChanges([UITraitAccessibilityContrast.self, UITraitPreferredContentSizeCategory.self]) { (view: UKSceneGroundView, _) in view.configure() }
        Task { [weak self] in
            switch await UKSceneShaderCache.shared.outcome() {
            case .ready(let ready): self?.ready = ready; self?.metal.device = ready.device; self?.configure()
            case .noDevice: break
            case .failed(let reason):
                assertionFailure(reason)
                NSLog("Scene shader failed: %@", reason)
            }
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    func show(_ preset: ServerUIScenePreset) {
        clock.show(preset.kind)
        configure()
    }
    func setPageScrolling(_ scrolling: Bool) { clock.set(.scrolling, scrolling); configure() }
    func setCovered(_ covered: Bool) { clock.set(.covered, covered); configure() }
    func setOffscreen(_ offscreen: Bool) { clock.set(.offscreen, offscreen); configure() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        attached = window != nil
        clock.set(.detached, !attached)
        configure()
    }
    override var isHidden: Bool {
        didSet { clock.set(.hidden, isHidden); configure() }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds; metal.frame = bounds
        let scale = min(window?.screen.scale ?? UIScreen.main.scale, 2)
        metal.contentsScale = scale
        metal.drawableSize = clock.pauses.contains(.inactive) ? CGSize(width: 1, height: 1) :
            CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        if clock.pauses.contains(.reduceMotion) { draw(time: debugTime ?? 4) }
    }

    @objc private func inactive() {
        clock.set(.inactive, true); metal.drawableSize = CGSize(width: 1, height: 1); configure()
    }
    @objc private func active() {
        clock.set(.inactive, false); configure(); setNeedsLayout()
    }
    @objc private func power() { configure() }

    private func configure() {
        palette = ScenePalette.palette(kind: clock.to, increasedContrast: traitCollection.accessibilityContrast == .high)
        gradient.colors = [UIColor(palette.top).cgColor, UIColor(palette.bottom).cgColor]
        let flat = UIAccessibility.isReduceTransparencyEnabled || traitCollection.accessibilityContrast == .high
        clock.set(.flat, flat)
        clock.set(.reduceMotion, UIAccessibility.isReduceMotionEnabled)
        clock.set(.debug, UKDesign.animationsPaused || UKPerfSwitches.isOff(.ukDecoration))
        metal.isHidden = flat
        if clock.pauses.contains(.reduceMotion) && !flat && !clock.pauses.contains(.inactive) { draw(time: debugTime ?? 4) }
        if clock.pauses.isEmpty, ready != nil {
            if link == nil {
                let link = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.tick(_:)))
                link.add(to: .main, forMode: .common)
                self.link = link
            }
            let fast = [4, 5, 6].contains(clock.to) || clock.fading
            let low = ProcessInfo.processInfo.isLowPowerModeEnabled || [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
            link?.preferredFrameRateRange = fast && !low ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) :
                CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        } else { link?.invalidate(); link = nil; last = nil }
    }

    private func frame(_ link: CADisplayLink) {
        let delta = last.map { link.timestamp - $0 } ?? 0
        last = link.timestamp
        clock.advance(delta)
        draw(time: debugTime ?? clock.time)
        configure()
    }

    private func draw(time: Double) {
        guard let ready, !metal.isHidden, metal.drawableSize.width > 1, metal.drawableSize.height > 1 else { return }
        guard flight.wait(timeout: .now()) == .success else { return }
        guard let drawable = metal.nextDrawable(), let command = ready.queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: descriptor(drawable)) else { flight.signal(); return }
        func vector(_ rgb: HassRGB) -> SIMD3<Float> { let c = rgb.dark; return SIMD3(Float(c.red), Float(c.green), Float(c.blue)) }
        let from = ScenePalette.palette(kind: clock.from), to = ScenePalette.palette(kind: clock.to)
        var uniforms = Uniforms(size: SIMD2(Float(metal.drawableSize.width), Float(metal.drawableSize.height)), time: Float(time),
                                from: clock.from, to: clock.to, mixing: Float(clock.mixing), fromTop: vector(from.top), fromBottom: vector(from.bottom),
                                toTop: vector(to.top), toBottom: vector(to.bottom))
        encoder.setRenderPipelineState(ready.pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.addCompletedHandler { [flight] _ in flight.signal() }
        command.present(drawable); command.commit()
        if !shown {
            shown = true
            CATransaction.begin(); CATransaction.setAnimationDuration(0.25); metal.opacity = 1; CATransaction.commit()
        }
    }

    private func descriptor(_ drawable: CAMetalDrawable) -> MTLRenderPassDescriptor {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = drawable.texture
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store
        return descriptor
    }
}
#endif
