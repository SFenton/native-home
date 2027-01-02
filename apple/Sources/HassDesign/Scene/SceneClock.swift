import Foundation

/// Pure scene timing; it never reads UIKit or the wall clock.
public struct SceneClock: Equatable, Sendable {
    public struct PauseReasons: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let inactive = Self(rawValue: 1 << 0)
        public static let detached = Self(rawValue: 1 << 1)
        public static let hidden = Self(rawValue: 1 << 2)
        public static let offscreen = Self(rawValue: 1 << 3)
        public static let covered = Self(rawValue: 1 << 4)
        public static let scrolling = Self(rawValue: 1 << 5)
        public static let reduceMotion = Self(rawValue: 1 << 6)
        public static let flat = Self(rawValue: 1 << 7)
        public static let debug = Self(rawValue: 1 << 8)
    }

    public static let loop = 244.0
    public static let fadeDuration = 0.8
    public private(set) var time = 0.0
    public private(set) var from: Int32
    public private(set) var to: Int32
    public private(set) var mixing = 1.0
    public var pauses: PauseReasons = []
    private var queued: Int32?
    private var elapsed = 0.0

    public init(kind: Int32 = 9) { from = kind; to = kind }
    public var fading: Bool { mixing < 1 }

    public mutating func show(_ kind: Int32) {
        if !pauses.isEmpty {
            queued = nil
            from = kind; to = kind; mixing = 1; elapsed = 0
            return
        }
        if fading { queued = kind; return }
        guard kind != to else { return }
        from = to; to = kind; mixing = 0; elapsed = 0
    }

    public mutating func advance(_ delta: Double) {
        guard pauses.isEmpty else { return }
        time = (time + min(0.1, max(0, delta))).truncatingRemainder(dividingBy: Self.loop)
        guard fading else { return }
        elapsed += min(0.1, max(0, delta))
        let share = min(1, elapsed / Self.fadeDuration)
        mixing = share * share * (3 - 2 * share)
        if mixing == 1 {
            from = to
            if let queued { self.queued = nil; if queued != to { show(queued) } }
        }
    }

    public mutating func set(_ reason: PauseReasons, _ paused: Bool) {
        if paused { pauses.insert(reason) } else { pauses.remove(reason) }
        if paused, fading, !reason.isDisjoint(with: [.reduceMotion, .flat, .inactive, .detached, .hidden, .offscreen, .covered]) {
            from = to; mixing = 1
            if let queued { self.queued = nil; if queued != to { from = queued; to = queued } }
        }
    }
}
