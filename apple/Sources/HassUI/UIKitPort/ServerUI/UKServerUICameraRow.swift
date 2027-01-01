#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Camera row

/// A form camera row whose live hardware lifecycle is coordinated with form visibility and disposal.
@MainActor
protocol UKFormCameraControl: UKFormCameraGeometryHost {
    /// Updates whether the row is currently visible in the form's rendered sections.
    func setRowVisible(_ visible: Bool)
    /// Immediately cancels any pending start and stops live camera hardware.
    func stopCamera()
}

/// The form camera: it reads values from the feed or, with a shutter below the card, takes a photo and encodes it off the main thread.
@MainActor
final class UKServerUICameraRow: UIView, UKFormCameraControl {
    private let configuration: ServerUIFormFlow.Camera
    private let label: String
    let camera: FormCameraController
    private let armed: () -> Bool
    private let onOutput: (String) -> Void
    private let onPhoto: ((Data) -> Void)?
    private let finder: UKCameraViewfinder
    private let column: UKCameraColumn
    private let bag = UKObservationBag()
    private var cameraTask: Task<Void, Never>?
    private var detachStopTask: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var active = false
    private var rowVisible = true

    /// - Parameters:
    ///   - label: What VoiceOver calls the feed.
    ///   - armed: Whether a camera that reads values may look for one now.
    ///   - onOutput: Receives a value read from the feed, or the photo as a JPEG data URL.
    init(configuration: ServerUIFormFlow.Camera, label: String, identifier: String,
         camera: FormCameraController = FormCameraController(),
         armed: @escaping () -> Bool = { true }, onOutput: @escaping (String) -> Void, onPhoto: ((Data) -> Void)? = nil) {
        self.configuration = configuration
        self.label = label
        self.camera = camera
        self.armed = armed
        self.onOutput = onOutput
        self.onPhoto = onPhoto
        finder = UKCameraViewfinder(label: label)
        let photo: ServerUIFormFlow.Photo? = if case .photo(let photo) = configuration { photo } else { nil }
        column = UKCameraColumn(finder: finder, showsShutter: photo != nil)
        super.init(frame: .zero)
        finder.holdSpinnersStill(UKDesign.animationsPaused)
        finder.accessibilityIdentifier = identifier
        finder.onGeometryNeedsUpdate = { [weak self] in
            self?.ukRemeasureContainers(includingSelf: true)
            self?.setNeedsLayout()
        }
        if let photo {
            column.showShutter(title: photo.shutterLabel, identifier: identifier + ".shutter") { [weak self] in self?.capture() }
            finder.onSimulate = { [weak self] in self?.capture() }
        } else {
            finder.onSimulate = { [weak camera] in _ = camera?.simulate() }
            camera.onValue = { [weak self] value in
                guard let self else { return }
                UKTapFeedback.confirmation()
                self.onOutput(value)
            }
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

    /// Updates the authored enabled predicate and arming in place.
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
        if reappearing { camera.resumeDetection() }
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
        switch configuration {
        case .detect(let detect): .detect(formats: detect.formats, cooldown: .milliseconds(detect.cooldownMilliseconds))
        case .photo(let photo): .photo(maxSide: CGFloat(photo.maxSide), quality: CGFloat(photo.quality))
        }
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

    private func capture() {
        guard active, camera.status == .ready, captureTask == nil else { return }
        UKTapFeedback.tap()
        captureTask = Task { [weak self] in
            guard let self else { return }
            let data = await self.camera.capturePhoto()
            if let data {
                if let onPhoto = self.onPhoto { onPhoto(data) }
                else {
                    let base64 = await Task.detached(priority: .userInitiated) { data.base64EncodedString() }.value
                    self.onOutput("data:image/jpeg;base64," + base64)
                }
            }
            self.captureTask = nil
            self.syncCamera()
            self.render()
        }
        column.setShutterEnabled(false)
    }

    private func render() {
        let status: UKCameraViewfinder.Status = switch camera.status {
        case .ready: .ready
        case .starting, .off: .loading("Starting camera…")
        case .failed(let message): .failed(message)
        }
        let ready = active && camera.status == .ready
        let activityText: String? = if ready, case .detect(let detect) = configuration { detect.activityText } else { nil }
        finder.apply(.init(
            source: camera.source,
            label: label,
            status: status,
            activityText: activityText,
            offersSettings: FormCameraController.offersSettings(camera.status),
            preview: camera.previewSession
        ))
        column.setShutterEnabled(ready && captureTask == nil)
    }

    func applyGeometry(in scroller: UIScrollView, before footer: UIView?) -> Bool {
        finder.applyGeometry(in: scroller, before: footer)
    }
}
#endif
