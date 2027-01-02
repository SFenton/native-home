#if os(iOS)
import Foundation
import HassCore
import HassDesign
import Observation

/// The UIKit facade of the scene-owned action engine and generic overlay.
@MainActor @Observable
final class UKServerUICallRunner {
    private final class Environment {
        var reader: @MainActor () -> (any ServerUIReading)? = { nil }
        var liveReader: @MainActor () -> (any ServerUIReading)? = { nil }
        var localValue: @MainActor (String) -> JSONValue? = { _ in nil }
        var setLocal: @MainActor (String, JSONValue) -> Bool = { _, _ in false }
        var target: @MainActor (String) -> String? = { $0 }
        var pipelineKey: @MainActor (String) -> String = { $0 }
        var rows: @MainActor (String) -> [JSONValue] = { _ in [] }
        var revision: @MainActor () -> Int = { 0 }
        var refresh: @MainActor (JSONValue) async throws -> Void = { _ in }
        var navigate: @MainActor (JSONValue) -> Void = { _ in }
        var player: @MainActor (String, String, ObjectIdentifier?) async -> ServerUIActionState = { _, _, _ in .ignored }
        var changed: @MainActor () -> Void = {}
    }
    @ObservationIgnored private let context: UKContext
    @ObservationIgnored private let environment = Environment()
    @ObservationIgnored let engine: ServerUIActionEngine
    @ObservationIgnored private var finishers: [Task<Void, Never>] = []
    @ObservationIgnored private var failureIDsBySite: [String: [Int]] = [:]
    @ObservationIgnored private var nextFailureID = 0
    @ObservationIgnored private let injectedHTTP: (any ServerUIHttpPerforming)?
    @ObservationIgnored private(set) var sentCount = 0
    private var revision = 0

    init(context: UKContext, http: (any ServerUIHttpPerforming)? = nil) {
        self.context = context
        injectedHTTP = http
        var host = ServerUIActionHost { call in
            guard let caller = context.caller else { throw ServerUIActionFailure.transport }
            var data: [String: any Sendable] = [:]
            if case .object(let values) = call.data { data = values.mapValues(\.foundationValue) }
            if case .object(let target) = call.target { for (key, value) in target { data[key] = value.foundationValue } }
            if call.response, let responder = caller as? HassServiceResponding {
                let result = try await responder.callServiceWithResponse(call.domain, call.service, data: data)
                return result.extractingServicePayload()
            }
            if call.response, let responder = caller as? HassServicePayloadCalling {
                return try await responder.callServiceForResponse(call.domain, call.service, data: data, timeout: call.timeoutMs.map { .milliseconds($0) })
            }
            try await caller.callService(call.domain, call.service, data: data)
            return .null
        }
        host.http = { call in
            guard let request = call.http else { throw ServerUIActionFailure.transport }
            let transport: any ServerUIHttpPerforming
            if let http { transport = http } else {
                guard let connection = context.connection, let tokens = context.session?.tokens else { throw ServerUIActionFailure.transport }
                transport = ServerUIHttpTransport(connection: connection, server: connection.server, tokenProvider: { try await tokens.validAccessToken() })
            }
            let response = try await transport.run(request)
            guard (200..<300).contains(response.status) else { throw ServerUIActionFailure.rejected }
            return response.body
        }
        host.failure = { UKActionToastHost.shared.show($0, duration: UKActionToastHost.failureDuration, error: true) }
        let environment = self.environment
        host.target = { environment.target($0) }
        host.pipelineKey = { environment.pipelineKey($0) }
        host.environment = { environment.reader() }
        host.liveEnvironment = { environment.liveReader() }
        host.localValue = { environment.localValue($0) }
        host.setLocal = { environment.setLocal($0, $1) }
        host.revision = { environment.revision() }
        host.notify = { environment.changed() }
        host.refresh = { try await environment.refresh($0) }
        host.navigate = { environment.navigate($0) }
        host.player = { await environment.player($0, $1, $2) }
        engine = ServerUIActionEngine(host: host)
        engine.store.rows = { environment.rows($0) }
        engine.store.onTimeout = { [weak self] site in
            self?.revision += 1
            UKActionToastHost.shared.withdraw(site)
        }
    }

    func http(_ action: ServerUIHttpAction, reader: some ServerUIReading, site: String,
              refresh: @escaping @MainActor ([String]) async -> Void) async -> Bool {
        guard injectedHTTP != nil || context.connection != nil && context.session?.tokens != nil else { return false }
        let outcome = await engine.http(action, reader: reader, controlKey: site, visualSite: site)
        guard outcome.state == .succeeded else { recordFailure(site); return false }
        await refresh(action.refresh)
        return true
    }

    func configure(reader: @escaping @MainActor () -> (any ServerUIReading)?,
                   liveReader: @escaping @MainActor () -> (any ServerUIReading)?,
                   local: @escaping @MainActor (String) -> JSONValue?,
                   setLocal: @escaping @MainActor (String, JSONValue) -> Bool,
                   target: @escaping @MainActor (String) -> String?,
                   revision: @escaping @MainActor () -> Int,
                   pipelineKey: @escaping @MainActor (String) -> String = { $0 },
                   rows: @escaping @MainActor (String) -> [JSONValue] = { _ in [] },
                   refresh: @escaping @MainActor (JSONValue) async throws -> Void = { _ in },
                   navigate: @escaping @MainActor (JSONValue) -> Void = { _ in },
                   player: @escaping @MainActor (String, String, ObjectIdentifier?) async -> ServerUIActionState = { _, _, _ in .ignored }) {
        environment.reader = reader; environment.liveReader = liveReader; environment.localValue = local
        environment.setLocal = setLocal; environment.target = target; environment.revision = revision
        environment.changed = { [weak self] in self?.revision += 1 }
        environment.pipelineKey = pipelineKey; environment.rows = rows
        environment.refresh = refresh; environment.navigate = navigate; environment.player = player
        engine.store.localValue = local
        engine.store.setLocal = { if setLocal($0, $1) {} }
    }

    func pendingState(_ entityID: String) -> String? { _ = revision; return engine.store.entity(entityID)?.string }
    func local(_ id: String) -> ServerUICompositionDocument.LocalValue? {
        _ = revision
        let value = engine.store.read(.local(id)) ?? environment.localValue(id)
        switch value {
        case .string(let value): return .string(value)
        case .number(let value): return .number(value)
        case .bool(let value): return .boolean(value)
        case .array(let value): return .list(value)
        default: return nil
        }
    }
    func live(_ entityID: String, _ path: [String], _ value: JSONValue) { engine.store.live(.entity(entityID, path), value) }
    func isBusy(node: String) -> Bool { _ = revision; return isSending(node: node) || engine.isPending(node) }
    func isSending(node: String) -> Bool { _ = revision; return engine.isSending(node: node) }
    func isPending(entityID: String, node: String) -> Bool { _ = revision; return engine.store.entity(entityID) != nil && engine.isPending(node, stateOnly: true) }
    func failureIDs(node: String) -> [Int] {
        _ = revision
        guard engine.isFailed(node) else { return [] }
        if let ids = failureIDsBySite[node], !ids.isEmpty { return ids }
        let id = nextFailureID + 1; nextFailureID = id; failureIDsBySite[node] = [id]; return [id]
    }
    func failureID(node: String) -> Int? { failureIDs(node: node).last }
    func isFailed(node: String) -> Bool { failureID(node: node) != nil }
    func recordFailure(_ site: String, id: Int? = nil) {
        engine.store.markFailed(site)
        let failure = id ?? (nextFailureID + 1)
        nextFailureID = max(nextFailureID, failure); failureIDsBySite[site, default: []].append(failure)
        revision += 1
    }

    @discardableResult
    func run(site: String, call: ServerUICallService, resolved: ServerUICallService.Resolved,
             entities: [(entityID: String, value: ServerUICallService.Optimistic)],
             clearing: OptimisticOverlay.ClearRule = .liveChange, revertAfter: TimeInterval? = nil,
             completion: (@MainActor (Bool) -> Void)? = nil,
             policy: ServerUIActionEngine.DuplicatePolicy = .latest, environment: (any ServerUIReading)? = nil) -> Int? {
        guard context.caller != nil else { completion?(false); return nil }
        if policy == .ignore, engine.isSending(site) { return nil }
        nextFailureID += 1; let id = nextFailureID
        var normalized = ServerUINormalizedCall(id: site, domain: resolved.domain, service: resolved.service)
        normalized.data = .object(resolved.data); normalized.policy = policy
        normalized.timeoutMs = call.timeoutSeconds.map { $0 * 1000 }
        normalized.optimistic = entities.map { entry in
            .object(["target": .object(["type": .string("ha-entity"), "sourceId": .string(entry.entityID), "path": .array([.string("state")])]),
                     "value": .object(["type": .string("literal"), "value": .string(entry.value.value)]),
                     "revertMs": .number(revertAfter.map { $0 * 1000 } ?? entry.value.revertAfterSeconds * 1000),
                     "holdMs": .number(1000),
                     "clearOn": .string(clearing == .confirmation ? "confirmation" : "liveChange"),
                     "failsOnTimeout": .bool(entry.value.failsOnTimeout)])
        }
        normalized.optimistic += call.optimisticEntries
        let generation = engine.nextGeneration(site)
        engine.prepare(normalized, controlKey: site, visualSite: site, generation: generation, environment: environment)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.engine.call(normalized, controlKey: site, visualSite: site, policy: policy, generation: generation, environment: environment)
            if outcome.state == .failed { self.recordFailure(site, id: id) }
            self.revision += 1; completion?(outcome.state == .succeeded)
        }
        sentCount += 1; finishers.append(task)
        if finishers.count > 64 { finishers.removeFirst(finishers.count - 63) }
        return id
    }

    func waitForCalls() async { let tasks = finishers; finishers.removeAll(); for task in tasks { await task.value } }
}
#endif
