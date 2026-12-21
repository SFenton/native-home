#if os(iOS)
import Foundation
import HassCore
import HassDesign
import Observation
import UIKit

@MainActor
struct UKContinuousLane {
    let range: ContinuousFollowRange
    let follow: ServerUIFollowPolicy?
    let displayed: () -> Double?
    let isHolding: () -> Bool
    let participates: () -> Bool
    let isDragging: () -> Bool
    let feed: (ContinuousFollowSession.Input, Double) -> Void
    let setFollowPreview: (Double?) -> Void
}

@MainActor @Observable
final class UKServerUIContinuousLinks {
    static func visible(_ view: UIView) -> Bool {
        var current: UIView? = view
        while let item = current {
            if item.isHidden { return false }
            current = item.superview
        }
        return true
    }
    private struct Entry {
        let token: UUID
        let lane: UKContinuousLane
    }
    private struct Tracked: Equatable {
        let shown: Double?
        let holding: Bool
        let participates: Bool
    }
    @ObservationIgnored private var entries: [String: Entry] = [:]
    @ObservationIgnored private var tracked: [String: Tracked] = [:]
    @ObservationIgnored private var sessions: [String: ContinuousFollowSession] = [:]
    @ObservationIgnored private var stepTimers: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var activeDragId: String?
    private var revision = 0

    @discardableResult
    func register(id: String, token: UUID = UUID(), participant: UKContinuousLane) -> UUID {
        if entries[id] != nil { unregister(id: id, token: entries[id]!.token) }
        entries[id] = .init(token: token, lane: participant)
        tracked[id] = snapshot(participant)
        revision += 1
        return token
    }

    func unregister(id: String, token: UUID) {
        guard entries[id]?.token == token else { return }
        detach(childId: id)
        stepTimers[id]?.cancel(); stepTimers[id] = nil
        if var session = sessions.removeValue(forKey: id) {
            let frames = session.cancel()
            dispatch(frames, now: ProcessInfo.processInfo.systemUptime * 1_000)
        }
        entries[id] = nil; tracked[id] = nil
        if activeDragId == id { activeDragId = nil }
        revision += 1
    }

    private func snapshot(_ lane: UKContinuousLane) -> Tracked {
        .init(shown: lane.displayed(), holding: lane.isHolding(), participates: lane.participates())
    }

    func noteChildChanged(id: String) {
        guard let lane = entries[id]?.lane else { return }
        let current = snapshot(lane)
        if tracked[id] != current { tracked[id] = current; revision += 1 }
        if !current.participates { detach(childId: id) }
    }

    func canBegin(_ id: String) -> Bool { activeDragId == nil || activeDragId == id }

    private func clearStepTimer(_ id: String) {
        stepTimers[id]?.cancel()
        stepTimers[id] = nil
    }

    @discardableResult
    func begin(parentId: String, startValue: Double, now: Double) -> Bool {
        guard canBegin(parentId), let parent = entries[parentId]?.lane else { return false }
        clearStepTimer(parentId)
        activeDragId = parentId
        guard let follow = parent.follow, follow.mode != .none else {
            sessions[parentId] = nil
            return false
        }
        let children = targets(follow).map { id, lane in
            ContinuousFollowChildSnapshot(id: id, range: lane.range, value: lane.displayed(),
                                          participates: lane.participates(), dragging: lane.isDragging())
        }
        let result = ContinuousFollowSession.begin(mode: mode(follow.mode), parent: parent.range, start: startValue, children: children)
        sessions[parentId] = result.session
        dispatch(result.dispatches, now: now)
        return !result.session.lanes.isEmpty
    }

    func move(parentId: String, value: Double, now: Double) {
        guard activeDragId == parentId, var session = sessions[parentId] else { return }
        prune(parentId, now: now)
        session = sessions[parentId] ?? session
        let frames = session.move(value); sessions[parentId] = session
        dispatch(frames, now: now)
    }

    func release(parentId: String, value: Double, now: Double) {
        guard activeDragId == parentId else { return }
        clearStepTimer(parentId)
        prune(parentId, now: now)
        if var session = sessions[parentId] {
            let frames = session.release(value); sessions[parentId] = nil; dispatch(frames, now: now)
        }
        activeDragId = nil
    }

    func cancel(parentId: String, now: Double) {
        guard activeDragId == parentId else { return }
        clearStepTimer(parentId)
        if var session = sessions[parentId] {
            let frames = session.cancel(); sessions[parentId] = nil; dispatch(frames, now: now)
        }
        activeDragId = nil
    }

    func detach(childId: String) {
        for id in Array(sessions.keys) {
            guard var session = sessions[id], session.lanes.contains(where: { $0.id == childId }) else { continue }
            let frames = session.detach(childId); sessions[id] = session
            dispatch(frames, now: ProcessInfo.processInfo.systemUptime * 1_000)
        }
    }

    func step(parentId: String, value: Double, now: Double) -> Bool {
        guard activeDragId == nil || activeDragId == parentId,
              let parent = entries[parentId]?.lane, let follow = parent.follow, follow.mode != .none else { return false }
        if sessions[parentId] == nil {
            let children = targets(follow).map { id, lane in
                ContinuousFollowChildSnapshot(id: id, range: lane.range, value: lane.displayed(),
                                              participates: lane.participates(), dragging: lane.isDragging())
            }
            let result = ContinuousFollowSession.begin(mode: mode(follow.mode), parent: parent.range,
                                                       start: parent.displayed() ?? value, children: children)
            sessions[parentId] = result.session
        }
        prune(parentId, now: now)
        guard var session = sessions[parentId], !session.lanes.isEmpty else {
            sessions[parentId] = nil
            clearStepTimer(parentId)
            return false
        }
        let frames = session.step(.step(value)); sessions[parentId] = session
        dispatch(frames, now: now)
        clearStepTimer(parentId)
        stepTimers[parentId] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(ContinuousCommit.STEP_QUIET_MS))
            guard !Task.isCancelled, let self, self.activeDragId != parentId else { return }
            self.sessions[parentId] = nil; self.stepTimers[parentId] = nil
        }
        return true
    }

    func aggregate(for id: String, own: Double?) -> Double? {
        _ = revision
        guard let parent = entries[id]?.lane, let follow = parent.follow, follow.display != .own else { return own }
        let children = targets(follow).map { id, lane in
            ContinuousFollowChildSnapshot(id: id, range: lane.range, value: lane.displayed(), participates: lane.participates())
        }
        let display: ContinuousFollowDisplay = follow.display == .mean ? .mean : .max
        return ContinuousFollowMath.aggregateDisplay(display: display, own: own, children: children, parent: parent.range)
    }

    func hasActiveHold(for id: String) -> Bool {
        _ = revision
        guard let parent = entries[id]?.lane, let follow = parent.follow, follow.mode != .none else { return false }
        return targets(follow).contains { _, lane in lane.participates() && lane.isHolding() }
    }

    private func targets(_ follow: ServerUIFollowPolicy) -> [(String, UKContinuousLane)] {
        follow.targets.compactMap { id in entries[id].map { (id, $0.lane) } }
    }

    private func mode(_ mode: ServerUIFollowMode) -> ContinuousFollowMode {
        switch mode { case .none: .none; case .snap: .snap; case .scale: .scale }
    }

    private func prune(_ parent: String, now: Double) {
        guard let session = sessions[parent] else { return }
        for id in session.lanes.map(\.id) where entries[id]?.lane.participates() != true { detach(childId: id) }
    }

    private func dispatch(_ frames: [ContinuousFollowSession.Dispatch], now: Double) {
        for frame in frames {
            guard let lane = entries[frame.target]?.lane else { continue }
            lane.feed(frame.input, now)
            lane.setFollowPreview(frame.preview)
            noteChildChanged(id: frame.target)
        }
    }
}
#endif
