import Foundation

public enum StreamMode: String, Sendable, CaseIterable {
    case webRTC, hls, mjpeg, rtsp
    public var firstFrameTimeout: Duration { switch self { case .webRTC: .seconds(10); case .hls: .seconds(25); case .mjpeg: .seconds(10); case .rtsp: .seconds(10) } }
}

// MARK: - State

/// The live-video state machine for one camera view: try each mode in order and fall back on failure.
///
/// The view keeps the snapshot on screen until ``phase`` is ``Phase/live``, so a slow or failed stream
/// never blanks the camera.
public struct StreamState: Equatable, Sendable {
    /// Where the stream is.
    public enum Phase: Equatable, Sendable {
        /// The current mode is connecting; the snapshot stays up.
        case connecting
        /// The current mode is showing frames.
        case live
        /// Every mode failed; the snapshot stays up with a retry.
        case failed
    }

    /// Modes to try, in order.
    public let modes: [StreamMode]
    /// Current phase.
    public private(set) var phase: Phase
    public private(set) var activeIndex = 0

    /// Creates a state that starts connecting the first mode.
    /// - Parameter modes: Modes to try, in order. Empty means no live video.
    public init(modes: [StreamMode] = [.webRTC, .hls]) {
        self.modes = modes
        phase = modes.isEmpty ? .failed : .connecting
    }

    /// The mode being connected or shown; `nil` once every mode failed.
    public var mode: StreamMode? { phase == .failed ? nil : modes[activeIndex] }

    /// The current mode showed its first frame. Events for any other mode are stale and ignored.
    public mutating func firstFrame(_ mode: StreamMode) {
        guard mode == self.mode, phase == .connecting else { return }
        phase = .live
    }

    /// The current mode failed (or dropped while live): move to the next mode, or to ``Phase/failed``.
    public mutating func failed(_ mode: StreamMode) {
        guard mode == self.mode else { return }
        if activeIndex + 1 < modes.count {
            activeIndex += 1
            phase = .connecting
        } else {
            phase = .failed
        }
    }

    /// Whether the live stream is a fallback that a more preferred mode could replace (HLS playing after WebRTC failed).
    public var canUpgrade: Bool { phase == .live && activeIndex > 0 }

    /// A more preferred mode than the live one is now showing frames: switch to it, staying live. Ignored unless the
    /// stream is live on a mode after `mode` in the order.
    public mutating func upgrade(to mode: StreamMode) {
        guard phase == .live, let target = modes.firstIndex(of: mode), target < activeIndex else { return }
        activeIndex = target
    }

    /// Starts over from the first mode (retry, or returning to the foreground).
    public mutating func restart() {
        activeIndex = 0
        phase = modes.isEmpty ? .failed : .connecting
    }
}
