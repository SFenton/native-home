import Foundation
import HassCore
#if os(iOS)
import AVKit
import AVFoundation
import CoreMedia
import CoreVideo
import UIKit
#endif

@MainActor
final class StreamPiPController: NSObject {
    private(set) var active = false
    private(set) var available = false
    private var lease: ((Bool) -> Void)?
    #if os(iOS)
    private var controller: AVPictureInPictureController?
    private var sampleLayer: AVSampleBufferDisplayLayer?
    private var feed: Task<Void, Never>?
    #endif
    func configure(_ model: StreamLiveModel, lease: @escaping (Bool) -> Void) {
        self.lease = lease
        #if os(iOS)
        #if targetEnvironment(simulator)
        available = false
        #else
        guard !active else { return }
        if model.state.mode == .hls, let player = model.hlsPlayer, AVPictureInPictureController.isPictureInPictureSupported() {
            let layer = AVPlayerLayer(player: player); controller = AVPictureInPictureController(playerLayer: layer); available = controller != nil
        } else if [.webRTC, .rtsp].contains(model.state.mode), model.state.phase == .live, AVPictureInPictureController.isPictureInPictureSupported() {
            let layer = AVSampleBufferDisplayLayer(); sampleLayer = layer
            let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: StreamPiPPlayback())
            controller = AVPictureInPictureController(contentSource: source); available = controller != nil
            if available { startSampleFeed(model) }
        } else { available = false }
        #endif
        #endif
    }
    func start() -> Bool {
        guard available else { return false }
        #if os(iOS)
        guard let controller, controller.isPictureInPicturePossible else { available = false; return false }; controller.startPictureInPicture(); active = true; lease?(true); return true
        #else
        return false
        #endif
    }
    func stop() {
        #if os(iOS)
        controller?.stopPictureInPicture(); feed?.cancel(); feed = nil
        #endif
        active = false; lease?(false)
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
private final class StreamPiPPlayback: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange { CMTimeRange(start: .zero, duration: .positiveInfinity) }
    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) { completionHandler() }
}
#endif
