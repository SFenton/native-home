import UIKit
@MainActor final class PictureSurfaceTouch: UITouch {
    var position=CGPoint.zero
    var currentPhase=UITouch.Phase.began
    override func location(in view:UIView?)->CGPoint { position }
    override var phase:UITouch.Phase { currentPhase }
    override var tapCount:Int { 1 }
    override var timestamp:TimeInterval { Date().timeIntervalSinceReferenceDate }
}
