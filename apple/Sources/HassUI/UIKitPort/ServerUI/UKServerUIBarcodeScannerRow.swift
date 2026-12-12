#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Barcode scanner row

/// A form camera row whose live hardware lifecycle is coordinated with form visibility and disposal.
@MainActor
protocol UKFormCameraControl: UKFormCameraGeometryHost {
    /// Updates whether the row is currently visible in the form's rendered sections.
    func setRowVisible(_ visible: Bool)
    /// Immediately cancels any pending start and stops live camera hardware.
    func stopCamera()
}

/// A model-agnostic barcode field using the shared form camera and native scan geometry.
@MainActor
final class UKServerUIBarcodeScannerRow: UIView, UKFormCameraControl {
    private let configuration: ServerUIFormFlow.Scanner
    let camera: FormCameraController
    private let armed: () -> Bool
    private let onScan: (String) -> Void
    private let finder: UKScanViewfinder
    private let column: UKScanCameraColumn
    private let bag = UKObservationBag()
    private var cameraTask: Task<Void, Never>?
    private var detachStopTask: Task<Void, Never>?
    private var active = false
    private var rowVisible = true

    init(configuration: ServerUIFormFlow.Scanner, identifier: String,
         camera: FormCameraController = FormCameraController(),
         armed: @escaping () -> Bool, onScan: @escaping (String) -> Void) {
        self.configuration = configuration
        self.camera = camera
        self.armed = armed
        self.onScan = onScan
        finder = UKScanViewfinder(
            symbol: "barcode.viewfinder", label: "Live barcode camera feed", step: .barcode
        )
        column = UKScanCameraColumn(finder: finder, showsManual: false)
        super.init(frame: .zero)
        finder.holdSpinnersStill(UKDesign.animationsPaused)
        finder.accessibilityIdentifier = identifier
        finder.onGeometryNeedsUpdate = { [weak self] in
            self?.ukRemeasureContainers(includingSelf: true)
            self?.setNeedsLayout()
        }
        finder.onSimulate = { [weak camera] in _ = camera?.simulate() }
        camera.onBarcode = { [weak self] code in
            guard let self else { return }
            UKTapFeedback.confirmation()
            self.onScan(code)
        }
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

    /// A self-sizing collection can transiently detach and reattach the camera cell while AVFoundation is starting;
    /// defer shutdown briefly so transient cell remeasurement never kills an in-flight start, while permanent removal still stops hardware.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            scheduleDetachStop()
        } else {
            detachStopTask?.cancel()
            detachStopTask = nil
            syncCamera()
        }
    }

    /// Updates the authored enabled predicate and scanner arming in place.
    func update(enabled: Bool) {
        active = enabled && armed()
        syncCamera()
        render()
    }

    func setRowVisible(_ visible: Bool) {
        let reappearing = visible && !rowVisible
        rowVisible = visible
        if !visible {
            stopCamera()
            return
        }
        if reappearing { camera.resumeScanning() }
        syncCamera()
        render()
    }

    func stopCamera() {
        detachStopTask?.cancel()
        detachStopTask = nil
        cameraTask?.cancel()
        cameraTask = nil
        if camera.mode != .off || camera.status != .off { camera.stop() }
    }

    private func scheduleDetachStop() {
        detachStopTask?.cancel()
        detachStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard let self, !Task.isCancelled, self.window == nil else { return }
            self.stopCamera()
        }
    }

    private var mode: FormCameraController.Mode {
        .barcode(
            symbologies: configuration.symbologies.map(BarcodeSymbology.init),
            cooldown: .milliseconds(configuration.cooldownMilliseconds)
        )
    }

    private func syncCamera() {
        guard window != nil, rowVisible, active else {
            if !rowVisible || !active { stopCamera() }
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

    private func render() {
        let status: UKScanViewfinder.Status = switch camera.status {
        case .ready: .ready
        case .starting, .off: .loading("Starting camera…")
        case .failed(let message): .failed(message)
        }
        finder.apply(.init(
            step: .barcode,
            source: camera.source,
            symbol: "barcode.viewfinder",
            label: "Live barcode camera feed",
            simulateTitle: "Simulate Scan",
            status: status,
            activityText: camera.status == .ready && active ? "Looking for a Barcode" : nil,
            offersSettings: FormCameraController.offersSettings(camera.status),
            preview: camera.previewSession
        ))
    }

    func applyGeometry(in scroller: UIScrollView, before footer: UIView?) -> Bool {
        finder.applyGeometry(in: scroller, before: footer)
    }
}
#endif
