#if os(iOS)
import UIKit

@MainActor
final class UKHoldRepeat {
    private var timer: Timer?
    private var calls = 0
    private var inFlight = false
    private var sent = false
    private var active = false
    private var initial: TimeInterval
    private var interval: TimeInterval
    private var send: (@escaping @MainActor @Sendable (Bool) -> Void) -> Void
    private weak var button: UIControl?
    private static let installed = NSMapTable<UIControl, UKHoldRepeat>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private var background: NSObjectProtocol?
    private var actions: [(UIAction.Identifier, UIControl.Event)] = []
    private var activeGate = false
    init(initial: TimeInterval, interval: TimeInterval, send: @escaping (@escaping @MainActor @Sendable (Bool) -> Void) -> Void) { self.initial = initial; self.interval = interval; self.send = send }
    static func install(_ button: UIControl, initial: TimeInterval, interval: TimeInterval, send: @escaping (@escaping @MainActor @Sendable (Bool) -> Void) -> Void) -> UKHoldRepeat {
        if let existing = installed.object(forKey: button) {
            existing.initial = initial; existing.interval = interval; existing.send = send; existing.activeGate = true
            return existing
        }
        let hold = UKHoldRepeat(initial: initial, interval: interval, send: send); hold.button = button; installed.setObject(hold, forKey: button)
        hold.activeGate = true
        hold.background = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak hold] _ in MainActor.assumeIsolated { hold?.cancel() } }
        let down = UIAction { [weak hold] _ in guard hold?.activeGate == true else { return }; hold?.begin() }
        let up = UIAction { [weak hold] _ in guard hold?.activeGate == true else { return }; hold?.end() }
        let cancel = UIAction { [weak hold] _ in guard hold?.activeGate == true else { return }; hold?.cancel() }
        button.addAction(down, for: .touchDown); button.addAction(up, for: .touchUpInside); button.addAction(cancel, for: [.touchUpOutside, .touchCancel, .touchDragExit])
        hold.actions = [(down.identifier, .touchDown), (up.identifier, .touchUpInside), (cancel.identifier, [.touchUpOutside, .touchCancel, .touchDragExit])]
        return hold
    }
    static func uninstall(_ button: UIControl) {
        guard let hold = installed.object(forKey: button) else { return }
        hold.cancel(); hold.activeGate = false
        for (identifier, event) in hold.actions { button.removeAction(identifiedBy: identifier, for: event) }
        hold.actions.removeAll()
        if let observer = hold.background { NotificationCenter.default.removeObserver(observer); hold.background = nil }
        installed.removeObject(forKey: button)
    }
    static func cancel(_ button: UIControl) { installed.object(forKey: button)?.cancel() }
    func begin() {
        stop(); active = true; sent = false; calls = 0
        UKTapFeedback.tap()
        timer = Timer.scheduledTimer(withTimeInterval: initial, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { guard let self, self.active else { return }; self.tick(); if self.active { self.repeatTimer() } }
        }
    }
    func end() { let held = sent; stop(); if !held { fire() } }
    func disable() { cancel() }
    func cancel() { active = false; stop(); sent = true }
    func stop() { active = false; timer?.invalidate(); timer = nil }
    private func repeatTimer() { timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } } }
    private func tick() { guard button?.window != nil || button == nil, button?.isEnabled != false else { cancel(); return }; guard !inFlight, calls < 200 else { if calls >= 200 { stop() }; return }; fire() }
    private func fire() { inFlight = true; sent = true; calls += 1; send { [weak self] success in self?.inFlight = false; if !success { self?.stop() } } }
}
#endif
