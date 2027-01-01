#if os(iOS)
import AVFoundation
import UIKit

@MainActor
final class StreamPlayerLayer: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
#endif
