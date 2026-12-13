import Foundation
import HassCore
import Observation
import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
#endif

// MARK: - Barcode input

/// A barcode format the form camera can read.
enum BarcodeSymbology: CaseIterable, Equatable, Sendable {
    case ean13, ean8, upce, upcA, code128, code39, itf14, qr, dataMatrix

    static let grocery: [BarcodeSymbology] = [.ean13, .ean8, .upce, .upcA, .code128, .code39, .itf14]

    init(_ symbology: ServerUIFormFlow.Symbology) {
        self = switch symbology {
        case .ean13: .ean13
        case .ean8: .ean8
        case .upcE: .upce
        case .upcA: .upcA
        case .code128: .code128
        case .code39: .code39
        case .qr: .qr
        case .dataMatrix: .dataMatrix
        }
    }

    /// Deduplicates symbologies onto AVFoundation's metadata vocabulary while preserving order (`.upcA` shares `.ean13`).
    static func captureSymbologies(for symbologies: [BarcodeSymbology]) -> [BarcodeSymbology] {
        symbologies.reduce(into: []) { result, symbology in
            let canonical: BarcodeSymbology = symbology == .upcA ? .ean13 : symbology
            if !result.contains(canonical) { result.append(canonical) }
        }
    }

    /// Removes the EAN-13 prefix zero for UPC-A-only scans and rejects non-UPC-A 13-digit numeric EAN-13 codes.
    static func normalize(_ code: String, for symbologies: [BarcodeSymbology]) -> String? {
        guard symbologies.contains(.upcA), !symbologies.contains(.ean13), code.count == 13,
              code.allSatisfy(\.isNumber) else { return code }
        guard code.first == "0" else { return nil }
        return String(code.dropFirst())
    }
}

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

// MARK: - Form camera

/// Runs a form camera without depending on the model that consumes a barcode or photo.
@MainActor
@Observable
final class FormCameraController {
    /// The camera operation requested by a form control.
    enum Mode: Equatable, Sendable {
        case off
        case barcode(symbologies: [BarcodeSymbology], cooldown: Duration)
        case photo(maxSide: CGFloat, quality: CGFloat)
    }

    /// The available camera implementation.
    enum Source: Equatable, Sendable { case live, simulated, unavailable }

    /// The camera lifecycle state exposed to model-agnostic controls.
    enum Status: Equatable, Sendable { case off, starting, ready, failed(String) }

    /// The live-camera operations an injected host test replaces without a physical device.
    struct LiveHarness {
        var start: (Bool, [BarcodeSymbology], Duration) async throws -> Void
        var stop: () -> Void
        var capturePhoto: (CGFloat, CGFloat) async throws -> Data
        var setOnBarcode: (@escaping @Sendable (String) -> Void) -> Void
        var resumeScanning: () -> Void

        init(start: @escaping (Bool, [BarcodeSymbology], Duration) async throws -> Void,
             stop: @escaping () -> Void,
             capturePhoto: @escaping (CGFloat, CGFloat) async throws -> Data,
             setOnBarcode: @escaping (@escaping @Sendable (String) -> Void) -> Void,
             resumeScanning: @escaping () -> Void) {
            self.start = start
            self.stop = stop
            self.capturePhoto = capturePhoto
            self.setOnBarcode = setOnBarcode
            self.resumeScanning = resumeScanning
        }

        init(start: @escaping (Bool) async throws -> Void,
             stop: @escaping () -> Void,
             capturePhoto: @escaping () async throws -> Data,
             setOnBarcode: @escaping (@escaping @Sendable (String) -> Void) -> Void,
             resumeScanning: @escaping () -> Void) {
            self.init(
                start: { barcodes, _, _ in try await start(barcodes) },
                stop: stop,
                capturePhoto: { _, _ in try await capturePhoto() },
                setOnBarcode: setOnBarcode,
                resumeScanning: resumeScanning
            )
        }
    }

    private struct MissingLiveCamera: Error {}

    let source: Source
    /// Barcode the simulated camera reads (`FENTON_GALLERY_BARCODE`, default the fixture yogurt).
    let simulatedBarcode: String
    private(set) var mode: Mode = .off
    private(set) var status: Status = .off

    /// Receives decoded barcodes in both live and simulated mode.
    @ObservationIgnored var onBarcode: ((String) -> Void)?

    #if os(iOS)
    @ObservationIgnored let box = CaptureSessionBox()
    #endif
    @ObservationIgnored private let live: LiveHarness?
    @ObservationIgnored private var barcodeThrottle = BarcodeThrottle()
    @ObservationIgnored private var liveGeneration = 0
    @ObservationIgnored private var startToken = 0

    /// Creates a camera controller using the selected source and optional live test implementation.
    init(source: Source = FormCameraController.defaultSource,
         simulatedBarcode: String = ProcessInfo.processInfo.environment["FENTON_GALLERY_BARCODE"] ?? "0123456789012",
         live: LiveHarness? = nil) {
        self.source = source
        self.simulatedBarcode = simulatedBarcode
        self.live = live
    }

    /// Resolves the device-appropriate camera source unless a test or gallery selects simulation.
    static var defaultSource: Source {
        source(for: ProcessInfo.processInfo.environment)
    }

    /// Resolves a camera source from the supplied launch environment.
    static func source(for environment: [String: String]) -> Source {
        #if DEBUG
        if environment["FENTON_FORM_CAMERA"] == "simulated"
            || environment["FENTON_SCAN_CAMERA"] == "simulated" { return .simulated }
        #endif
        #if os(iOS) && !targetEnvironment(simulator)
        return AVCaptureDevice.default(for: .video) == nil ? .unavailable : .live
        #else
        return .unavailable
        #endif
    }

    static let unavailableMessage = "Camera unavailable. Enter the details manually."
    static let deniedMessage = "Camera access is off. Allow it in Settings, or enter the details manually."

    /// Whether a form camera failure should offer the Open Settings action.
    static func offersSettings(_ status: Status) -> Bool {
        status == .failed(deniedMessage)
    }

    /// Whether a failure message came from the camera permission refusal.
    static func offersSettings(_ message: String) -> Bool {
        message == deniedMessage
    }

    #if os(iOS)
    /// The live preview's one AVFoundation session; injected harnesses do not own a preview.
    var previewSession: AVCaptureSession? { live == nil ? box.session : nil }
    #endif

    /// Synchronizes the camera to the form control's requested operation.
    func sync(mode: Mode) async {
        select(mode: mode)
        guard case .off = mode else {
            status = .starting
            switch source {
            case .unavailable:
                status = .failed(Self.unavailableMessage)
            case .simulated:
                status = .ready
            case .live:
                await startLive(mode: mode)
            }
            return
        }
        stop()
    }

    /// Starts the requested operation, for callers that do not use the compatibility adapter.
    func start(_ mode: Mode) async {
        await sync(mode: mode)
    }

    /// Synchronously arms the simulated camera so a tap on `scan.simulate` cannot outpace an async start Task.
    func startSimulated(_ mode: Mode) {
        guard source == .simulated else { return }
        guard case .off = mode else {
            select(mode: mode)
            status = .ready
            return
        }
        stop()
    }

    /// Stops the camera and invalidates a start that is still suspended on permission or session setup.
    func stop() {
        liveGeneration += 1
        mode = .off
        status = .off
        guard source == .live else { return }
        if let live { live.stop() }
        #if os(iOS)
        if live == nil { box.stop() }
        #endif
    }

    /// Starts a fresh barcode cooldown after the person explicitly asks to scan again.
    func resumeScanning() {
        barcodeThrottle.resumeScanning(at: .now)
        if let live { live.resumeScanning() }
        #if os(iOS)
        if live == nil, source == .live { box.resumeScanning() }
        #endif
    }

    /// Simulates one barcode scan when the requested mode is barcode capture.
    @discardableResult
    func simulate() -> String? {
        guard case let .barcode(symbologies, _) = mode,
              let barcode = BarcodeSymbology.normalize(simulatedBarcode, for: symbologies),
              barcodeThrottle.accept(barcode, at: .now) else { return nil }
        onBarcode?(barcode)
        return barcode
    }

    /// Captures one JPEG using the current photo settings.
    func capturePhoto() async -> Data? {
        guard case let .photo(maxSide, quality) = mode else { return nil }
        switch source {
        case .simulated:
            return Self.simulatedPhoto
        case .unavailable:
            status = .failed(Self.unavailableMessage)
            return nil
        case .live:
            let generation = liveGeneration
            let token = startToken
            do {
                let jpeg: Data
                if let live { jpeg = try await live.capturePhoto(maxSide, quality) }
                else {
                    #if os(iOS)
                    jpeg = try await box.capturePhoto(maxSide: maxSide, quality: quality)
                    #else
                    throw MissingLiveCamera()
                    #endif
                }
                guard generation == liveGeneration, token == startToken, !Task.isCancelled else { return nil }
                stop()
                return jpeg
            } catch {
                guard generation == liveGeneration, token == startToken, !Task.isCancelled else { return nil }
                status = .failed(Self.unavailableMessage)
                return nil
            }
        }
    }

    /// Selects a mode without starting hardware; used by the temporary ``ScanCameraController`` adapter.
    func select(mode: Mode) {
        self.mode = mode
        if case let .barcode(_, cooldown) = mode,
           barcodeThrottle.cooldown != cooldown {
            barcodeThrottle = BarcodeThrottle(cooldown: cooldown)
        }
    }

    /// Returns the configured fixture image while the simulated controller is in photo mode.
    func simulatedPhoto() -> Data? {
        guard case .photo = mode else { return nil }
        return Self.simulatedPhoto
    }

    private static let simulatedPhoto = Data([0xFF, 0xD8, 0xFF, 0xD9])

    private func startLive(mode: Mode) async {
        startToken += 1
        let token = startToken
        let generation = liveGeneration
        #if os(iOS)
        if live == nil {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: break
            case .notDetermined:
                guard await AVCaptureDevice.requestAccess(for: .video) else {
                    guard token == startToken, generation == liveGeneration, !Task.isCancelled else { return }
                    status = .failed(Self.deniedMessage)
                    return
                }
                guard token == startToken else { return }
                guard generation == liveGeneration, !Task.isCancelled else { stop(); return }
            default:
                status = .failed(Self.deniedMessage)
                return
            }
        }
        #endif
        let delivery: @Sendable (String) -> Void = { [weak self] code in
            Task { @MainActor [weak self] in self?.deliverBarcode(code) }
        }
        do {
            let symbologies: [BarcodeSymbology]
            let cooldown: Duration
            let barcodes: Bool
            switch mode {
            case let .barcode(configuredSymbologies, configuredCooldown):
                symbologies = configuredSymbologies
                cooldown = configuredCooldown
                barcodes = true
            case .photo:
                symbologies = BarcodeSymbology.grocery
                cooldown = .milliseconds(800)
                barcodes = false
            case .off:
                return
            }
            if let live {
                live.setOnBarcode(delivery)
                try await live.start(barcodes, symbologies, cooldown)
            } else {
                #if os(iOS)
                box.setOnBarcode(delivery)
                try await box.start(barcodes: barcodes, symbologies: symbologies, cooldown: cooldown)
                #else
                throw MissingLiveCamera()
                #endif
            }
            guard token == startToken else { return }
            guard generation == liveGeneration, !Task.isCancelled else { stop(); return }
            status = .ready
        } catch {
            guard token == startToken, generation == liveGeneration, !Task.isCancelled else { return }
            status = .failed(Self.unavailableMessage)
        }
    }

    private func deliverBarcode(_ code: String) {
        guard case let .barcode(symbologies, _) = mode,
              let barcode = BarcodeSymbology.normalize(code, for: symbologies) else { return }
        if source == .simulated,
           !barcodeThrottle.accept(barcode, at: .now) { return }
        onBarcode?(barcode)
    }
}

// MARK: - Legacy adapter

/// Compatibility adapter for the legacy Add Item model, retained until that sheet is migrated.
@MainActor
@Observable
final class ScanCameraController {
    typealias Source = FormCameraController.Source
    typealias LiveHarness = FormCameraController.LiveHarness

    private static let barcodeMode = FormCameraController.Mode.barcode(
        symbologies: BarcodeSymbology.grocery,
        cooldown: .milliseconds(800)
    )
    private static let photoMode = FormCameraController.Mode.photo(maxSide: 1600, quality: 0.8)

    @ObservationIgnored private let form: FormCameraController

    let source: Source
    /// Barcode the simulated camera reads (`FENTON_GALLERY_BARCODE`, default the fixture yogurt).
    let simulatedBarcode: String
    var status: FormCameraController.Status { form.status }

    init(source: Source = ScanCameraController.defaultSource,
         simulatedBarcode: String = ProcessInfo.processInfo.environment["FENTON_GALLERY_BARCODE"] ?? "0123456789012",
         live: LiveHarness? = nil) {
        self.source = source
        self.simulatedBarcode = simulatedBarcode
        form = FormCameraController(source: source, simulatedBarcode: simulatedBarcode, live: live)
    }

    static var defaultSource: Source { FormCameraController.defaultSource }
    static var unavailableMessage: String { FormCameraController.unavailableMessage }
    static var deniedMessage: String { FormCameraController.deniedMessage }
    static func offersSettings(_ status: ScanItemModel.CameraStatus) -> Bool {
        status == .failed(FormCameraController.deniedMessage)
    }

    #if os(iOS)
    /// The live preview's one AVFoundation session; injected harnesses do not own a preview.
    var previewSession: AVCaptureSession? { form.previewSession }
    #endif

    /// Starts the camera `model` wants, or stops it when it wants none.
    func sync(with model: ScanItemModel) async {
        guard let wanted = model.wantedCamera else {
            stop()
            return
        }
        form.onBarcode = { [weak model] code in
            Task { @MainActor in await model?.didDetectBarcode(code) }
        }
        model.cameraWillStart()
        await form.sync(mode: wanted == .barcode ? Self.barcodeMode : Self.photoMode)
        switch form.status {
        case .ready:
            model.cameraDidStart()
        case let .failed(message):
            model.cameraDidFail(message)
        case .off, .starting:
            break
        }
    }

    /// Stops the camera and invalidates an in-flight live start.
    func stop() { form.stop() }

    /// Starts a fresh barcode cooldown after the person asks to scan again.
    func resumeScanning() { form.resumeScanning() }

    /// The simulated camera's Simulate Scan / capture button.
    func simulate(on model: ScanItemModel) async {
        switch model.step {
        case .barcode:
            if case .off = form.mode { form.select(mode: Self.barcodeMode) }
            let callback = form.onBarcode
            form.onBarcode = nil
            let barcode = form.simulate()
            form.onBarcode = callback
            if let barcode { await model.didDetectBarcode(barcode) }
        case .expiry:
            form.select(mode: Self.photoMode)
            if let jpeg = form.simulatedPhoto() { await model.readExpiry(jpeg: jpeg) }
        default:
            break
        }
    }

    /// Photographs the printed date and sends it to EverShelf.
    func captureExpiry(for model: ScanItemModel) async {
        switch source {
        case .simulated:
            await simulate(on: model)
        case .live:
            form.select(mode: Self.photoMode)
            if let jpeg = await form.capturePhoto() {
                await model.readExpiry(jpeg: jpeg)
            } else {
                model.cameraDidFail(Self.unavailableMessage)
            }
        case .unavailable:
            break
        }
    }
}

#if os(iOS)
// MARK: - Capture session

/// The capture session, configured and driven on its own queue.
final class CaptureSessionBox: NSObject, @unchecked Sendable, AVCaptureMetadataOutputObjectsDelegate, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "fenton.scan.camera")
    private let metadata = AVCaptureMetadataOutput()
    private let photo = AVCapturePhotoOutput()
    private var configured = false
    private var photoContinuation: CheckedContinuation<Data, Error>?
    private var photoTimeout: DispatchWorkItem?
    private var photoMaxSide: CGFloat = 1600
    private var photoQuality: CGFloat = 0.8
    private var onBarcode: (@Sendable (String) -> Void)?
    private var barcodeThrottle = BarcodeThrottle()

    private let captureTimeout: Duration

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

    func start(barcodes: Bool,
               symbologies: [BarcodeSymbology] = BarcodeSymbology.grocery,
               cooldown: Duration = .milliseconds(800)) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    if self.barcodeThrottle.cooldown != cooldown {
                        self.barcodeThrottle = BarcodeThrottle(cooldown: cooldown)
                    }
                    let types: [AVMetadataObject.ObjectType]
                    if barcodes {
                        types = BarcodeSymbology.captureSymbologies(for: symbologies)
                            .map(\.objectType)
                            .filter(self.metadata.availableMetadataObjectTypes.contains)
                    } else {
                        types = []
                    }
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

    func capturePhoto(maxSide: CGFloat = 1600, quality: CGFloat = 0.8) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            queue.async {
                guard self.session.isRunning, self.photoContinuation == nil else {
                    continuation.resume(throwing: CaptureError.unavailable)
                    return
                }
                self.photoMaxSide = maxSide
                self.photoQuality = quality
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

    // MARK: - Delegates

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        let accepted = barcodeThrottle.accept(code, at: .now)
        guard accepted, let onBarcode else { return }
        DispatchQueue.main.async { onBarcode(code) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else {
            queue.async { self.finishPhoto(.failure(error ?? CaptureError.unavailable)) }
            return
        }
        queue.async {
            let resized = Self.downscaled(data, maxSide: self.photoMaxSide, quality: self.photoQuality)
            self.finishPhoto(.success(resized))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async { self.finishPhoto(.failure(error ?? CaptureError.unavailable)) }
    }

    /// A full-resolution photo is several MB; forms only need the configured detail.
    static func downscaled(_ data: Data, maxSide: CGFloat = 1600, quality: CGFloat = 0.8) -> Data {
        guard maxSide > 0, let image = UIImage(data: data) else { return data }
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return data }
        let scale = maxSide / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: min(1, max(0, quality))) ?? data
    }
}

private extension BarcodeSymbology {
    var objectType: AVMetadataObject.ObjectType {
        switch self {
        case .ean13: .ean13
        case .ean8: .ean8
        case .upce: .upce
        case .upcA: .ean13
        case .code128: .code128
        case .code39: .code39
        case .itf14: .itf14
        case .qr: .qr
        case .dataMatrix: .dataMatrix
        }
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
