#if os(iOS)
import AVFoundation
import HassCore
import HassDesign
import UIKit
#if canImport(WebRTC)
import WebRTC
#endif

@MainActor
final class UKStreamVideoView: UIView, UKGridMeasuring {
    private let poster = UKRemoteImageView(url: nil)
    private let player = StreamPlayerLayer()
    #if canImport(WebRTC)
    private let rtc = StreamVideoSurface()
    #endif
    private let still = UIImageView()
    private let placeholder = UIImageView()
    private let bag = UKObservationBag()
    private var source: UKServerUIStreamSource?
    private var value: ServerUIVideo?
    private var owner = ObjectIdentifier(UIView())
    private lazy var monitor = OnScreenMonitor(view: self) { [weak self] visible in self?.sync(visible) }
    init() { super.init(frame: .zero); isUserInteractionEnabled = false; clipsToBounds = true; [poster, player, still, placeholder].forEach(addSubview);
        #if canImport(WebRTC)
        addSubview(rtc)
        #endif
        player.isHidden = true; still.isHidden = true; still.contentMode = .scaleAspectFit; placeholder.contentMode = .center; placeholder.tintColor = .white }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func configure(_ value: ServerUIVideo, source: UKServerUIStreamSource) {
        self.value = value; self.source = source; owner = ObjectIdentifier(self)
        poster.onReadyChange = { [weak self, weak source] _ in
            guard let self, let source else { return }
            source.drawn(self.poster.hasImage)
            self.poster.isHidden = !self.poster.hasImage || self.still.image != nil || source.model.state.phase == .live
            self.placeholder.isHidden = self.poster.hasImage || self.still.image != nil || source.model.state.phase == .live
        }
        source.drawn(poster.hasImage)
        layer.cornerRadius = value.corner == "card" ? 22 : 0; layer.cornerCurve = .continuous
        placeholder.image = UIImage(systemName: value.placeholderSymbol)
        player.playerLayer.videoGravity = value.fit == "cover" ? .resizeAspectFill : .resizeAspect
        poster.contentMode = value.fit == "cover" ? .scaleAspectFill : .scaleAspectFit
        still.contentMode = value.fit == "cover" ? .scaleAspectFill : .scaleAspectFit
        still.clipsToBounds = true
        bag.observe { [weak self] in
            guard let self else { return }; let model = source.model; source.refreshPiP()
            self.poster.configure(url: source.posterURL, placeholderSymbol: value.placeholderSymbol)
            self.poster.refreshInterval = source.configuration.snapshotRefreshSeconds.map(TimeInterval.init)
            self.player.playerLayer.player = model.hlsPlayer
            #if canImport(WebRTC)
            self.rtc.fills = value.fit == "cover"
            self.rtc.setTrack(model.webRTCPeer?.videoTrack)
            self.rtc.isHidden = model.state.phase != .live || model.state.mode == .hls || model.state.mode == .mjpeg
            #endif
            self.player.isHidden = model.state.phase != .live || model.state.mode != .hls
            self.still.image = model.mjpegFrame.map { UIImage(cgImage: $0) } ?? model.pausedFrame.map { UIImage(cgImage: $0) }
            self.still.isHidden = self.still.image == nil || model.state.mode == .hls && model.state.phase == .live
            self.poster.isHidden = !self.poster.hasImage || model.state.phase == .live || self.still.image != nil
            self.placeholder.isHidden = self.poster.hasImage || self.still.image != nil || model.state.phase == .live
        }
    }
    private func sync(_ visible: Bool) { source?.visible(owner, visible) }
    override func didMoveToWindow() { super.didMoveToWindow(); monitor.windowDidChange(); if window == nil { source?.visible(owner, false) } }
    override func layoutSubviews() { super.layoutSubviews(); [poster, player, still, placeholder].forEach { $0.frame = bounds };
        #if canImport(WebRTC)
        rtc.frame = bounds
        #endif
        monitor.layoutDidRun() }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { let ratio = switch value?.aspect { case "1:1": 1.0; case "4:3": 4.0/3; case "3:2": 1.5; case "16:9": 16.0/9; case "card": 1/0.78; default: source?.configuration.aspectRatio ?? 16.0/9 }; return width / ratio }
    override func sizeThatFits(_ size: CGSize) -> CGSize { .init(width: size.width, height: gridHeight(forWidth: size.width)) }
}
#endif
