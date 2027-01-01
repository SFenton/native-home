#if os(iOS)
import Foundation
import HassCore
import Observation

// MARK: - Authored service calls

/// Runs authored `call-service` actions through the one connection and the shared optimistic path.
///
/// A call site (a control, a button, a row) owns one ``OptimisticActions``: the declared optimistic values show at once, the call
/// goes through `HassServiceCalling.callService`, and a rejected call rolls back exactly what it committed and shows the failed
/// face for four seconds. Optimistic values are feedback only; Home Assistant's own state replaces them.
///
/// Reads are observable, so a predicate or control that reads an entity through ``pendingState(_:)`` follows the optimistic value
/// and returns to the live one without a rebuild.
@MainActor
@Observable
final class UKServerUICallRunner {
    private struct FailureSlot {
        let id: Int
        let site: String
        let key: String
        let optimisticKeys: Set<String>
    }

    @ObservationIgnored private let context: UKContext
    private var models: [String: OptimisticActions] = [:]
    private var modelRules: [String: OptimisticOverlay.ClearRule] = [:]
    private var calls: [String: Int] = [:]
    private var failureSlots: [String: FailureSlot] = [:]
    @ObservationIgnored private var nextFailureID = 0
    /// Calls that were sent, by site, for tests and diagnostics.
    @ObservationIgnored private(set) var sentCount = 0
    @ObservationIgnored private var finishers: [Task<Void, Never>] = []

    init(context: UKContext) { self.context = context }

    func http(_ action: ServerUIHttpAction, reader: some ServerUIReading, refresh: @escaping @MainActor ([String]) async -> Void) async -> Bool {
        guard let connection = context.connection, let tokens = context.session?.tokens else { return false }
        let transport = ServerUIHttpTransport(connection: connection, server: connection.server, tokenProvider: { try await tokens.validAccessToken() })
        let params = action.reference.params.compactMapValues { $0.evaluate(reader).json }
        do {
            let response = try await transport.run(.init(requestId: action.reference.requestId, params: params, body: action.body?.evaluate(reader).json))
            guard (200..<300).contains(response.status) else { return false }
            await refresh(action.refresh)
            return true
        } catch { return false }
    }

    /// The optimistic state a call has put on `entityID`, or `nil` while Home Assistant's own value shows.
    func pendingState(_ entityID: String) -> String? {
        for model in models.values where model.isPending(entityID) { return model.shown(entityID) }
        return nil
    }

    /// Whether a call from `node` (a control's own id, or a slot of it) is on its way or still showing an optimistic value.
    ///
    /// A node is never hidden while this is true, so a tap in flight cannot disappear under the finger.
    func isBusy(node: String) -> Bool {
        for (site, model) in models where site == node || site.hasPrefix(node + "#") {
            if (calls[site] ?? 0) > 0 || model.overlay.trackedKeys.contains(where: { model.isPending($0) }) { return true }
        }
        return calls.contains { ($0.key == node || $0.key.hasPrefix(node + "#")) && $0.value > 0 }
    }

    /// Whether a call from `node` is on the wire now, as opposed to showing an optimistic value after Home Assistant took it.
    func isSending(node: String) -> Bool {
        calls.contains { ($0.key == node || $0.key.hasPrefix(node + "#")) && $0.value > 0 }
    }

    /// Whether a power-state transition `node` declared on `entityID` is still pending — the optimistic value shows and the
    /// house has not confirmed it yet.
    ///
    /// Unlike ``isBusy(node:)`` (any call or any optimistic value at the node), this is keyed on the one entity the tile's
    /// power disc shows: a brightness commit whose declared value equals the live state keeps no pending value, so a
    /// stay-on drag never spins the disc.
    func isPending(entityID: String, node: String) -> Bool {
        for (site, model) in models where site == node || site.hasPrefix(node + "#") {
            if model.isPending(entityID) { return true }
        }
        return false
    }

    /// Identifies every failed attempt from `node` that is still reporting a failure, including timed-out optimistic intents.
    ///
    /// Older attempts keep their own failure slots, but can neither replace nor clear the current slot.
    func failureIDs(node: String) -> [Int] {
        failureSlots.values
            .filter { $0.site == node || $0.site.hasPrefix(node + "#") }
            .filter { slot in
                guard let model = models[slot.site] else { return false }
                return model.isFailed(slot.key)
                    || slot.optimisticKeys.contains { model.isFailed($0) }
            }
            .map(\.id)
            .sorted()
    }

    /// The latest active failure id for generic failed-face consumers.
    func failureID(node: String) -> Int? { failureIDs(node: node).last }

    /// Whether the last call from `node` failed and the failed face is still showing.
    func isFailed(node: String) -> Bool { failureID(node: node) != nil }

    /// Sends one resolved call. Returns its exact attempt id, or `nil` when there is no connection to send it on.
    /// - Parameters:
    ///   - site: The call site (`"<node id>"` or `"<node id>#<slot>"`).
    ///   - entities: The entity each declared optimistic value belongs to.
    @discardableResult
    func run(site: String, call: ServerUICallService, resolved: ServerUICallService.Resolved,
             entities: [(entityID: String, value: ServerUICallService.Optimistic)],
             clearing: OptimisticOverlay.ClearRule = .liveChange, revertAfter: TimeInterval? = nil,
             completion: (@MainActor (Bool) -> Void)? = nil) -> Int? {
        guard let caller = context.caller else { completion?(false); return nil }
        var seen = Set<String>()
        let unique = entities.filter { seen.insert($0.entityID).inserted }
        let keys = Set(unique.map(\.entityID))
        let model: OptimisticActions
        if let existing = models[site], Set(existing.overlay.trackedKeys) == keys, modelRules[site] == clearing {
            model = existing
        } else {
            model = OptimisticActions(store: context.store, rules: Dictionary(uniqueKeysWithValues: keys.map { ($0, clearing) }),
                                      caller: caller)
            models[site] = model
            modelRules[site] = clearing
        }
        if let previous = failureSlots[site] { model.overlay.clearFailure(previous.key) }
        nextFailureID += 1
        let slot = FailureSlot(
            id: nextFailureID,
            site: site,
            key: site + "#attempt-\(nextFailureID)",
            optimisticKeys: keys)
        failureSlots[site] = slot
        let intents = unique.map {
            OptimisticIntent($0.entityID, $0.value.value, revertAfter: .seconds(revertAfter ?? $0.value.revertAfterSeconds),
                             failsOnTimeout: $0.value.failsOnTimeout)
        }
        calls[site, default: 0] += 1
        sentCount += 1
        var didFail = false
        let task = model.perform(resolved.domain, resolved.service, data: resolved.data.mapValues(\.foundationValue),
                                 showing: intents, failing: slot.key, onFailure: { didFail = true })
        finishers.append(Task { [weak self] in
            await task.value
            self?.calls[site, default: 1] -= 1
            completion?(!didFail)
        })
        if finishers.count > 64 { finishers.removeFirst(finishers.count - 63) }
        return slot.id
    }

    /// Waits for every call started so far (tests).
    func waitForCalls() async {
        let tasks = finishers
        finishers.removeAll()
        for task in tasks { await task.value }
    }
}
#endif
