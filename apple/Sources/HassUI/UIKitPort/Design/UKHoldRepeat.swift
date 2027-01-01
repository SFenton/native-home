#if os(iOS)
import UIKit

@MainActor
final class UKHoldRepeat {
    private var timer: Timer?
    private var calls = 0
    private var inFlight = false
    private var sent = false
    private let initial: TimeInterval
    private let interval: TimeInterval
    private let send: (@escaping (Bool) -> Void) -> Void
    init(initial: TimeInterval, interval: TimeInterval, send: @escaping (@escaping (Bool) -> Void) -> Void) { self.initial = initial; self.interval = interval; self.send = send }
    func begin() {
        stop(); sent = false; calls = 0
        timer = Timer.scheduledTimer(withTimeInterval: initial, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(); self?.repeatTimer() }
        }
    }
    func end() { let held = sent; stop(); if !held { fire() } }
    func stop() { timer?.invalidate(); timer = nil; inFlight = false }
    private func repeatTimer() { timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } } }
    private func tick() { guard !inFlight, calls < 200 else { if calls >= 200 { stop() }; return }; fire() }
    private func fire() { inFlight = true; sent = true; calls += 1; send { [weak self] success in if !success { self?.stop() } else { self?.inFlight = false } } }
}
#endif
