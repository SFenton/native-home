import Foundation
import HassCore
import Observation
import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
#endif

/// A pure, queue-owned barcode cooldown used by both live and simulated cameras.
struct BarcodeThrottle: Sendable {
    private var lastCode: String?
    private var lastDelivery: ContinuousClock.Instant?
    private var suppressUntil: ContinuousClock.Instant?

    let cooldown: Duration

    init(cooldown: Duration = .milliseconds(800)) {
        self.cooldown = cooldown
    }

    /// Accepts a new code, or the same code once its cooldown has elapsed.
    mutating func accept(_ code: String, at now: ContinuousClock.Instant) -> Bool {
        if let suppressUntil, now < suppressUntil { return false }
        if let lastDelivery, code == lastCode, now < lastDelivery.advanced(by: cooldown) { return false }
        lastCode = code
        lastDelivery = now
        return true
    }

    /// Ignores every barcode for one cooldown after the person explicitly asks to scan again.
    mutating func resumeScanning(at now: ContinuousClock.Instant) {
        suppressUntil = now.advanced(by: cooldown)
    }
}

/// Runs the Add Item camera for ``ScanItemModel``: barcode detection on step 1, a still photo of the printed
/// date on step 2 (web `ScanItemCameraSheet` uses ZXing and a canvas grab; this uses AVFoundation).
///
/// Sources:
/// - `live`: the device's back camera.
/// - `simulated` (debug, `FENTON_SCAN_CAMERA=simulated`): a drawn viewfinder with a Simulate Scan button, so
///   journeys and screenshots can walk the whole flow on simulators, which have no camera.
/// - `unavailable`: no camera (simulator without the flag, macOS); the sheet says so and offers manual entry.
@MainActor
@Observable
final class ScanCameraController {
    private struct MissingLiveCamera: Error {}
    enum Source: Equatable { case live, simulated, unavailable }

    /// The live-camera operations an injected host test replaces without a physical device.
    struct LiveHarness {
        var start: (Bool) async throws -> Void
        var stop: () -> Void
        var capturePhoto: () async throws -> Data
        var setOnBarcode: (@escaping @Sendable (String) -> Void) -> Void
        var resumeScanning: () -> Void
    }

    let source: Source
    /// Barcode the simulated camera "reads" (`FENTON_GALLERY_BARCODE`, default the fixture's yogurt).
    let simulatedBarcode: String

    #if os(iOS)
    @ObservationIgnored let box = CaptureSessionBox()
    #endif
    @ObservationIgnored private let live: LiveHarness?
    @ObservationIgnored private var simulatedThrottle = BarcodeThrottle()
    @ObservationIgnored private var liveGeneration = 0

    init(source: Source = ScanCameraController.defaultSource,
         simulatedBarcode: String = ProcessInfo.processInfo.environment["FENTON_GALLERY_BARCODE"] ?? "0123456789012",
         live: LiveHarness? = nil) {
        self.source = source
        self.simulatedBarcode = simulatedBarcode
        self.live = live
    }

    static var defaultSource: Source {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FENTON_SCAN_CAMERA"] == "simulated" { return .simulated }
        #endif
        #if os(iOS) && !targetEnvironment(simulator)
        return AVCaptureDevice.default(for: .video) == nil ? .unavailable : .live
        #else
        return .unavailable
        #endif
    }

    static let unavailableMessage = "Camera unavailable. Enter the details manually."
    /// Whether the status is the camera-access-off refusal, which the sheet answers with an Open Settings button.
    static func offersSettings(_ status: ScanItemModel.CameraStatus) -> Bool {
        status == .failed(deniedMessage)
    }

    static let deniedMessage = "Camera access is off. Allow it in Settings, or enter the details manually."

    #if os(iOS)
    /// The live preview's one AVFoundation session; injected harnesses do not own a preview.
    var previewSession: AVCaptureSession? { live == nil ? box.session : nil }
    #endif

    /// Starts the camera `model` wants, or stops it when it wants none.
    func sync(with model: ScanItemModel) async {
        guard let wanted = model.wantedCamera else {
            stop()
            return
        }
        model.cameraWillStart()
        switch source {
        case .unavailable:
            model.cameraDidFail(Self.unavailableMessage)
        case .simulated:
            model.cameraDidStart()
        case .live:
            await startLive(barcodes: wanted == .barcode, model: model)
        }
    }

    /// Stops the camera and invalidates a start that is still suspended on permission or session setup.
    func stop() {
        liveGeneration += 1
        guard source == .live else { return }
        if let live { live.stop() }
        #if os(iOS)
        if live == nil { box.stop() }
        #endif
    }

    /// Starts a fresh barcode cooldown after the person asks to scan again.
    func resumeScanning() {
        simulatedThrottle.resumeScanning(at: .now)
        if let live { live.resumeScanning() }
        #if os(iOS)
        if live == nil, source == .live { box.resumeScanning() }
        #endif
    }

    /// The simulated camera's Simulate Scan / capture button.
    func simulate(on model: ScanItemModel) async {
        switch model.step {
        case .barcode:
            guard simulatedThrottle.accept(simulatedBarcode, at: .now) else { return }
            await model.didDetectBarcode(simulatedBarcode)
        case .expiry: await model.readExpiry(jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        default: break
        }
    }

    /// Photographs the printed date and sends it to EverShelf.
    func captureExpiry(for model: ScanItemModel) async {
        switch source {
        case .simulated:
            await simulate(on: model)
        case .live:
            do {
                let jpeg: Data
                if let live { jpeg = try await live.capturePhoto() }
                else {
                    #if os(iOS)
                    jpeg = try await box.capturePhoto()
                    #else
                    throw MissingLiveCamera()
                    #endif
                }
                stop()
                await model.readExpiry(jpeg: jpeg)
            } catch {
                model.cameraDidFail(Self.unavailableMessage)
            }
        case .unavailable:
            break
        }
    }

    private func startLive(barcodes: Bool, model: ScanItemModel) async {
        let generation = liveGeneration
        #if os(iOS)
        if live == nil {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: break
            case .notDetermined:
                guard await AVCaptureDevice.requestAccess(for: .video) else {
                    model.cameraDidFail(Self.deniedMessage)
                    return
                }
                guard generation == liveGeneration, !Task.isCancelled else { stop(); return }
            default:
                model.cameraDidFail(Self.deniedMessage)
                return
            }
        }
        #endif
        let delivery: @Sendable (String) -> Void = { [weak model] code in
            Task { @MainActor in await model?.didDetectBarcode(code) }
        }
        do {
            if let live {
                live.setOnBarcode(delivery)
                try await live.start(barcodes)
            } else {
                #if os(iOS)
                box.setOnBarcode(delivery)
                try await box.start(barcodes: barcodes)
                #else
                throw MissingLiveCamera()
                #endif
            }
            guard generation == liveGeneration, !Task.isCancelled else { stop(); return }
            model.cameraDidStart()
        } catch {
            guard generation == liveGeneration, !Task.isCancelled else { return }
            model.cameraDidFail(Self.unavailableMessage)
        }
    }
}

#if os(iOS)
/// The capture session, configured and driven on its own queue.
final class CaptureSessionBox: NSObject, @unchecked Sendable, AVCaptureMetadataOutputObjectsDelegate, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "fenton.scan.camera")
    private let metadata = AVCaptureMetadataOutput()
    private let photo = AVCapturePhotoOutput()
    private var configured = false
    private var photoContinuation: CheckedContinuation<Data, Error>?
    private var photoTimeout: DispatchWorkItem?
    private var onBarcode: (@Sendable (String) -> Void)?
    private var barcodeThrottle = BarcodeThrottle()

    private let captureTimeout: Duration

    /// Grocery barcodes: EAN/UPC plus the common case and shelf codes.
    private static let symbologies: [AVMetadataObject.ObjectType] = [.ean13, .ean8, .upce, .code128, .code39, .itf14]

    enum CaptureError: Error { case unavailable }

    init(captureTimeout: Duration = .seconds(10)) {
        self.captureTimeout = captureTimeout
    }

    func setOnBarcode(_ callback: @escaping @Sendable (String) -> Void) {
        queue.async { self.onBarcode = callback }
    }

    func resumeScanning() {
        queue.async { self.barcodeThrottle.resumeScanning(at: .now) }
    }

    func start(barcodes: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    let types = barcodes ? Self.symbologies.filter(self.metadata.availableMetadataObjectTypes.contains) : []
                    self.metadata.metadataObjectTypes = types
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async {
            self.finishPhoto(.failure(CaptureError.unavailable))
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func capturePhoto() async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            queue.async {
                guard self.session.isRunning, self.photoContinuation == nil else {
                    continuation.resume(throwing: CaptureError.unavailable)
                    return
                }
                self.photoContinuation = continuation
                let timeout = DispatchWorkItem { [weak self] in
                    self?.finishPhoto(.failure(CaptureError.unavailable))
                }
                self.photoTimeout = timeout
                self.queue.asyncAfter(deadline: .now() + Self.timeoutInterval(self.captureTimeout), execute: timeout)
                self.photo.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: self)
            }
        }
    }

    private func finishPhoto(_ result: Result<Data, Error>) {
        photoTimeout?.cancel()
        photoTimeout = nil
        let continuation = photoContinuation
        photoContinuation = nil
        continuation?.resume(with: result)
    }

    private func configure() throws {
        guard !configured else { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video) else { throw CaptureError.unavailable }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(metadata), session.canAddOutput(photo) else { throw CaptureError.unavailable }
        session.addInput(input)
        session.addOutput(metadata)
        session.addOutput(photo)
        metadata.setMetadataObjectsDelegate(self, queue: queue)
        if device.isFocusModeSupported(.continuousAutoFocus) {
            try? device.lockForConfiguration()
            device.focusMode = .continuousAutoFocus
            device.unlockForConfiguration()
        }
        configured = true
    }

    private static func timeoutInterval(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    // MARK: Delegates

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        let accepted = barcodeThrottle.accept(code, at: .now)
        guard accepted, let onBarcode else { return }
        DispatchQueue.main.async { onBarcode(code) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let result: Result<Data, Error>
        if error == nil, let data = photo.fileDataRepresentation() { result = .success(Self.downscaled(data)) }
        else { result = .failure(error ?? CaptureError.unavailable) }
        queue.async { self.finishPhoto(result) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async { self.finishPhoto(.failure(error ?? CaptureError.unavailable)) }
    }

    /// A full-resolution photo is several MB; EverShelf only needs the date legible.
    static func downscaled(_ data: Data, maxSide: CGFloat = 1600) -> Data {
        guard let image = UIImage(data: data) else { return data }
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return data }
        let scale = maxSide / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: 0.8) ?? data
    }
}

/// Live preview of a capture session.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}
#endif
