import Foundation
import HassCore
import Observation
#if os(iOS)
@preconcurrency import AVKit
import AVFoundation
import CoreMedia
import CoreVideo
import UIKit
#endif

@MainActor @Observable
final class StreamPiPController: NSObject {
    private(set) var active = false
    private(set) var available = false
    @ObservationIgnored private var lease: ((Bool) -> Void)?
    @ObservationIgnored private var stopped: (() -> Void)?
    #if os(iOS)
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var delegate: StreamPiPDelegate?
    @ObservationIgnored private var sampleLayer: AVSampleBufferDisplayLayer?
    @ObservationIgnored private var feed: Task<Void, Never>?
    @ObservationIgnored private let playback = StreamPiPPlayback()
    @ObservationIgnored private var configuredMode: StreamMode?
    @ObservationIgnored private weak var configuredPlayer: AVPlayer?
    #endif
    func configure(_ model: StreamLiveModel, lease: @escaping (Bool) -> Void, stopped: @escaping () -> Void = {}) {
        self.lease = lease; self.stopped = stopped
        #if os(iOS)
        #if targetEnvironment(simulator)
        available = false
        #else
        guard !active else { return }
        if configuredMode == model.state.mode && (model.state.mode != .hls || configuredPlayer === model.hlsPlayer) && available { return }
        configuredMode = model.state.mode; configuredPlayer = model.hlsPlayer
        if model.state.mode == .hls, let player = model.hlsPlayer, AVPictureInPictureController.isPictureInPictureSupported() {
            let layer = AVPlayerLayer(player: player); controller = AVPictureInPictureController(playerLayer: layer); delegate = StreamPiPDelegate(start: { [weak self] in self?.started() }, failure: { [weak self] in self?.available = false; self?.ended() }, stop: { [weak self] in self?.ended() }); controller?.delegate = delegate; available = controller != nil
        } else if [.webRTC, .rtsp].contains(model.state.mode), model.state.phase == .live, AVPictureInPictureController.isPictureInPictureSupported() {
            let layer = AVSampleBufferDisplayLayer(); sampleLayer = layer
            let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: playback)
            controller = AVPictureInPictureController(contentSource: source); delegate = StreamPiPDelegate(start: { [weak self] in self?.started() }, failure: { [weak self] in self?.available = false; self?.ended() }, stop: { [weak self] in self?.ended() }); controller?.delegate = delegate; available = controller != nil
            if available { startSampleFeed(model) }
        } else { available = false }
        #endif
        #endif
    }
    func start() -> Bool {
        guard available else { return false }
        #if os(iOS)
        guard let controller, controller.isPictureInPicturePossible else { available = false; return false }; controller.startPictureInPicture(); return true
        #else
        return false
        #endif
    }
    func stop() {
        #if os(iOS)
        controller?.stopPictureInPicture(); feed?.cancel(); feed = nil
        #endif
        #if os(iOS)
        if controller == nil { ended() }
        #else
        ended()
        #endif
    }
    func started() { active = true; lease?(true) }
    func ended() { if active { active = false; lease?(false) }; stopped?()
        #if os(iOS)
        feed?.cancel(); feed = nil
        #endif
    }
    #if os(iOS)
    private func startSampleFeed(_ model: StreamLiveModel) {
        feed?.cancel(); feed = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(66))
                guard !Task.isCancelled, let self, let frame = model.liveFrameSource(), let image = await frame.image(), let layer = self.sampleLayer else { continue }
                var buffer: CVPixelBuffer?
                let width = image.width, height = image.height
                guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess, let buffer else { continue }
                CVPixelBufferLockBaseAddress(buffer, []); defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) { context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }
                var format: CMVideoFormatDescription?; CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format)
                var sample: CMSampleBuffer?; var timing = CMSampleTimingInfo(duration: CMTime.invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: CMTime.invalid)
                if let format { CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample); if let sample { layer.enqueue(sample) } }
            }
        }
    }
    #endif
}
#if os(iOS)
private final class StreamPiPDelegate: NSObject, AVPictureInPictureControllerDelegate, @unchecked Sendable {
    private let start: @MainActor () -> Void
    private let failure: @MainActor () -> Void
    private let stop: @MainActor () -> Void
    init(start: @escaping @MainActor () -> Void, failure: @escaping @MainActor () -> Void, stop: @escaping @MainActor () -> Void) { self.start = start; self.failure = failure; self.stop = stop }
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) { Task { @MainActor in start() } }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) { Task { @MainActor in failure() } }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) { Task { @MainActor in stop() } }
}
#endif
#if os(iOS)
private final class StreamPiPPlayback: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange { CMTimeRange(start: .zero, duration: .positiveInfinity) }
    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) { completionHandler() }
}
#endif
