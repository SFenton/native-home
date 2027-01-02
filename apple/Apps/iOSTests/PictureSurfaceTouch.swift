import UIKit
@MainActor final class PictureSurfaceTouch: UITouch {
    var position=CGPoint.zero
    var currentPhase=UITouch.Phase.began
    override func location(in view:UIView?)->CGPoint { position }
    override var phase:UITouch.Phase { currentPhase }
}
