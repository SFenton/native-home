#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Photo capture row

/// A model-agnostic photo field with a full-width shutter and off-main data URL encoding.
@MainActor
final class UKServerUIPhotoCaptureRow: UIView, UKFormCameraGeometryHost {
    private let configuration: ServerUIFormFlow.Capture
    let camera: FormCameraController
    private let onCapture: (String) -> Void
    private let finder: UKScanViewfinder
    private let column: UKScanCameraColumn
    private let bag = UKObservationBag()
    private var cameraTask: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var active = false

    init(configuration: ServerUIFormFlow.Capture, identifier: String,
         camera: FormCameraController = FormCameraController(),
         onCapture: @escaping (String) -> Void) {
        self.configuration = configuration
        self.camera = camera
        self.onCapture = onCapture
        finder = UKScanViewfinder(symbol: "camera", label: "Live photo camera feed", step: .photo)
        column = UKScanCameraColumn(finder: finder)
        super.init(frame: .zero)
        finder.holdSpinnersStill(UKDesign.animationsPaused)
        finder.accessibilityIdentifier = identifier
        finder.onGeometryNeedsUpdate = { [weak self] in
            self?.ukRemeasureContainers(includingSelf: true)
            self?.setNeedsLayout()
        }
        column.showManual(title: configuration.shutterLabel, identifier: identifier + ".shutter") { [weak self] in
            self?.capture()
        }
        finder.onSimulate = { [weak self] in self?.capture() }
        addSubview(column)
        column.ukPin(to: self)
        bag.observe(track: { [weak self] in
            guard let self else { return }
            _ = self.camera.status
            _ = self.camera.mode
        }, apply: { [weak self] in self?.render() })
        render()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            cameraTask?.cancel()
            camera.stop()
        } else {
            syncCamera()
        }
    }

    /// Enables the shutter and camera after the authored field predicate allows interaction.
    func update(enabled: Bool) {
        active = enabled
        syncCamera()
        render()
    }

    private var mode: FormCameraController.Mode {
        .photo(maxSide: CGFloat(configuration.maxSide), quality: CGFloat(configuration.quality))
    }

    private func syncCamera() {
        guard window != nil, active else {
            cameraTask?.cancel()
            if camera.mode != .off { camera.stop() }
            return
        }
        guard camera.mode != mode else { return }
        cameraTask?.cancel()
        if camera.source == .simulated {
            camera.startSimulated(mode)
        } else {
            cameraTask = Task { [camera, mode] in await camera.start(mode) }
        }
    }

    private func capture() {
        guard active, camera.status == .ready, captureTask == nil else { return }
        UKTapFeedback.tap()
        captureTask = Task { [weak self] in
            guard let self else { return }
            let data = await self.camera.capturePhoto()
            if let data {
                let base64 = await Task.detached(priority: .userInitiated) { data.base64EncodedString() }.value
                self.onCapture("data:image/jpeg;base64," + base64)
            }
            self.captureTask = nil
            self.syncCamera()
            self.render()
        }
        column.setManualEnabled(false)
    }

    private func render() {
        let status: UKScanViewfinder.Status = switch camera.status {
        case .ready: .ready
        case .starting, .off: .loading("Starting camera…")
        case .failed(let message): .failed(message)
        }
        finder.apply(.init(
            step: .photo,
            source: camera.source,
            symbol: "camera",
            label: "Live photo camera feed",
            simulateTitle: "Simulate Photo",
            status: status,
            offersSettings: FormCameraController.offersSettings(camera.status),
            preview: camera.previewSession
        ))
        column.setManualEnabled(active && camera.status == .ready && captureTask == nil)
    }

    func applyGeometry(in scroller: UIScrollView, before footer: UIView?) -> Bool {
        finder.applyGeometry(in: scroller, before: footer)
    }
}
#endif
