#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass

@MainActor
final class UKSurfaceDragRecognizer: UIGestureRecognizer {
    private var tracked: UITouch?
    var onStart: ((CGPoint) -> Void)?
    var onChange: ((CGPoint) -> Void)?
    var onEnd: (() -> Void)?
    var onCancel: (() -> Void)?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, let touch = touches.first else { return }
        tracked = touch; state = .began; onStart?(touch.location(in: view))
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        state = .changed; onChange?(tracked.location(in: view))
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        self.tracked = nil; state = .ended; onEnd?()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        self.tracked = nil; state = .cancelled; onCancel?()
    }
    override func reset() { super.reset(); tracked = nil }
}
@MainActor
final class UKSurfaceTapRecognizer: UITapGestureRecognizer {
    private var point: CGPoint?
    var onRecognize: ((CGPoint)->Void)?
    override func location(in view: UIView?) -> CGPoint { point ?? super.location(in:view) }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent) { super.touchesEnded(touches,with:event); if state == .ended { onRecognize?(location(in:view)) } }
    func recognize(at point:CGPoint) { self.point=point; state = .ended; onRecognize?(point); self.point=nil }
}
#endif
