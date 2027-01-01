#if os(iOS)
import UIKit

@MainActor
final class UKHoldRepeat {
    private var timer: Timer?
    private var calls = 0
    private var inFlight = false
    private var sent = false
    private var active = false
    private let initial: TimeInterval
    private let interval: TimeInterval
    private var send: (@escaping @MainActor @Sendable (Bool) -> Void) -> Void
    private weak var button: UIControl?
    private static let installed = NSMapTable<UIControl, UKHoldRepeat>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private var background: NSObjectProtocol?
    init(initial: TimeInterval, interval: TimeInterval, send: @escaping (@escaping @MainActor @Sendable (Bool) -> Void) -> Void) { self.initial = initial; self.interval = interval; self.send = send }
    static func install(_ button: UIControl, initial: TimeInterval, interval: TimeInterval, send: @escaping (@escaping @MainActor @Sendable (Bool) -> Void) -> Void) -> UKHoldRepeat {
        if let existing = installed.object(forKey: button) { existing.send = send; return existing }
        let hold = UKHoldRepeat(initial: initial, interval: interval, send: send); hold.button = button; installed.setObject(hold, forKey: button)
        hold.background = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak hold] _ in MainActor.assumeIsolated { hold?.cancel() } }
        button.addAction(UIAction { [weak hold] _ in hold?.begin() }, for: .touchDown)
        button.addAction(UIAction { [weak hold] _ in hold?.end() }, for: .touchUpInside)
        button.addAction(UIAction { [weak hold] _ in hold?.cancel() }, for: [.touchUpOutside, .touchCancel, .touchDragExit])
        return hold
    }
    func begin() {
        stop(); active = true; sent = false; calls = 0
        timer = Timer.scheduledTimer(withTimeInterval: initial, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { guard let self, self.active else { return }; self.tick(); if self.active { self.repeatTimer() } }
        }
    }
    func end() { let held = sent; stop(); if !held { fire() } }
    func cancel() { active = false; stop(); sent = true }
    func stop() { active = false; timer?.invalidate(); timer = nil }
    private func repeatTimer() { timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } } }
    private func tick() { guard button?.window != nil || button == nil, button?.isEnabled != false else { cancel(); return }; guard !inFlight, calls < 200 else { if calls >= 200 { stop() }; return }; fire() }
    private func fire() { inFlight = true; sent = true; calls += 1; send { [weak self] success in self?.inFlight = false; if !success { self?.stop() } } }
}
#endif
