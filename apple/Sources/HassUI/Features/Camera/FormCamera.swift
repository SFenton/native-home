import Foundation
import HassCore
import Observation
import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
#endif

// MARK: - Detection

/// A pure, queue-owned cooldown used by both live and simulated cameras.
struct DetectionThrottle: Sendable {
    private var lastValue: String?
    private var lastDelivery: ContinuousClock.Instant?
    private var suppressUntil: ContinuousClock.Instant?

    let cooldown: Duration

    init(cooldown: Duration = .milliseconds(800)) {
        self.cooldown = cooldown
    }

    /// Accepts a new value, or the same value once its cooldown has elapsed.
    mutating func accept(_ value: String, at now: ContinuousClock.Instant) -> Bool {
        if let suppressUntil, now < suppressUntil { return false }
        if let lastDelivery, value == lastValue, now < lastDelivery.advanced(by: cooldown) { return false }
        lastValue = value
        lastDelivery = now
        return true
    }

    /// Ignores every value for one cooldown, so a camera that comes back does not reread what is still in view.
    mutating func resumeDetection(at now: ContinuousClock.Instant) {
        suppressUntil = now.advanced(by: cooldown)
    }
}

// MARK: - Form camera

/// Runs a form camera without knowing what consumes the value or photo.
@MainActor
@Observable
final class FormCameraController {
    /// The camera operation requested by a form control.
    enum Mode: Equatable, Sendable {
        case off
        case detect(formats: [String], cooldown: Duration)
        case photo(maxSide: CGFloat, quality: CGFloat)
    }

    /// The available camera implementation.
    enum Source: Equatable, Sendable { case live, simulated, unavailable }

    /// The camera lifecycle state exposed to form controls.
    enum Status: Equatable, Sendable { case off, starting, ready, failed(String) }

    /// The live-camera operations an injected host test replaces without a physical device.
    struct LiveHarness {
        var start: ([String]?, Duration) async throws -> Void
        var stop: () -> Void
        var capturePhoto: (CGFloat, CGFloat) async throws -> Data
        var setOnValue: (@escaping @Sendable (String) -> Void) -> Void
        var resumeDetection: () -> Void

        init(start: @escaping ([String]?, Duration) async throws -> Void,
             stop: @escaping () -> Void,
             capturePhoto: @escaping (CGFloat, CGFloat) async throws -> Data,
             setOnValue: @escaping (@escaping @Sendable (String) -> Void) -> Void,
             resumeDetection: @escaping () -> Void) {
            self.start = start
            self.stop = stop
            self.capturePhoto = capturePhoto
            self.setOnValue = setOnValue
            self.resumeDetection = resumeDetection
        }

    }

    private struct MissingLiveCamera: Error {}

    let source: Source
    /// The value the simulated camera reads (`FENTON_FORM_CAMERA_VALUE`).
    let simulatedValue: String
    private(set) var mode: Mode = .off
    private(set) var status: Status = .off

    /// Receives values read from the feed in both live and simulated mode.
    @ObservationIgnored var onValue: ((String) -> Void)?

    #if os(iOS)
    @ObservationIgnored let box = CaptureSessionBox()
    #endif
    @ObservationIgnored private let live: LiveHarness?
    @ObservationIgnored private var throttle = DetectionThrottle()
    @ObservationIgnored private var liveGeneration = 0
    @ObservationIgnored private var startToken = 0

    /// Creates a camera controller using the selected source and optional live test implementation.
    init(source: Source = FormCameraController.defaultSource,
         simulatedValue: String = ProcessInfo.processInfo.environment["FENTON_FORM_CAMERA_VALUE"] ?? "0123456789012",
         live: LiveHarness? = nil) {
        self.source = source
        self.simulatedValue = simulatedValue
        self.live = live
    }

    /// Resolves the device-appropriate camera source unless a test or gallery selects simulation.
    static var defaultSource: Source {
        source(for: ProcessInfo.processInfo.environment)
    }

    /// Resolves a camera source from the supplied launch environment.
    static func source(for environment: [String: String]) -> Source {
        #if DEBUG
        if environment["FENTON_FORM_CAMERA"] == "simulated" { return .simulated }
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

    #if os(iOS)
    /// The live preview's one AVFoundation session; injected harnesses do not own a preview.
    var previewSession: AVCaptureSession? { live == nil ? box.session : nil }
    #endif

    /// Starts the requested operation, or stops the camera for `.off`.
    func start(_ mode: Mode) async {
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

    /// Synchronously arms the simulated camera so a tap on `formCamera.simulate` cannot outpace an async start Task.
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

    /// Starts a fresh cooldown when the row comes back, so the camera does not reread what is still in view.
    func resumeDetection() {
        throttle.resumeDetection(at: .now)
        if let live { live.resumeDetection() }
        #if os(iOS)
        if live == nil, source == .live { box.resumeDetection() }
        #endif
    }

    /// Delivers one simulated value when the requested mode reads values.
    @discardableResult
    func simulate() -> String? {
        guard case .detect = mode, throttle.accept(simulatedValue, at: .now) else { return nil }
        onValue?(simulatedValue)
        return simulatedValue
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

    private func select(mode: Mode) {
        self.mode = mode
        if case let .detect(_, cooldown) = mode, throttle.cooldown != cooldown {
            throttle = DetectionThrottle(cooldown: cooldown)
        }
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
        let delivery: @Sendable (String) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in self?.deliver(value) }
        }
        do {
            let formats: [String]?
            let cooldown: Duration
            switch mode {
            case let .detect(authored, authoredCooldown): (formats, cooldown) = (authored, authoredCooldown)
            case .photo: (formats, cooldown) = (nil, .milliseconds(800))
            case .off: return
            }
            if let live {
                live.setOnValue(delivery)
                try await live.start(formats, cooldown)
            } else {
                #if os(iOS)
                box.setOnValue(delivery)
                try await box.start(formats: formats, cooldown: cooldown)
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

    private func deliver(_ value: String) {
        guard case .detect = mode else { return }
        onValue?(value)
    }
}

#if os(iOS)
// MARK: - Capture session

/// The capture session, configured and driven on its own queue.
final class CaptureSessionBox: NSObject, @unchecked Sendable, AVCaptureMetadataOutputObjectsDelegate, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "fenton.form.camera")
    private let metadata = AVCaptureMetadataOutput()
    private let photo = AVCapturePhotoOutput()
    private var configured = false
    private var photoContinuation: CheckedContinuation<Data, Error>?
    private var photoTimeout: DispatchWorkItem?
    private var photoMaxSide: CGFloat = 1600
    private var photoQuality: CGFloat = 0.8
    private var onValue: (@Sendable (String) -> Void)?
    private var throttle = DetectionThrottle()

    private let captureTimeout: Duration

    enum CaptureError: Error { case unavailable }

    init(captureTimeout: Duration = .seconds(10)) {
        self.captureTimeout = captureTimeout
    }

    func setOnValue(_ callback: @escaping @Sendable (String) -> Void) {
        queue.async { self.onValue = callback }
    }

    func resumeDetection() {
        queue.async { self.throttle.resumeDetection(at: .now) }
    }

    /// Runs the session, reading the authored formats this device knows; `nil` reads none.
    func start(formats: [String]?, cooldown: Duration) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    if self.throttle.cooldown != cooldown {
                        self.throttle = DetectionThrottle(cooldown: cooldown)
                    }
                    let types = Set(formats ?? []).map(AVMetadataObject.ObjectType.init(rawValue:))
                        .filter(self.metadata.availableMetadataObjectTypes.contains)
                    guard formats == nil || !types.isEmpty else { throw CaptureError.unavailable }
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
        guard let value = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        let accepted = throttle.accept(value, at: .now)
        guard accepted, let onValue else { return }
        DispatchQueue.main.async { onValue(value) }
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
