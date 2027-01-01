import Foundation
import Observation

/// The owner of one attempt, distinct from the visual node that reports its feedback.
public struct ServerUIOptimisticOwner: Hashable, Sendable {
    public let visualSite: String
    public let controlKey: String
    public let generation: Int
    public init(_ visualSite: String, _ controlKey: String, _ generation: Int) {
        self.visualSite = visualSite; self.controlKey = controlKey; self.generation = generation
    }
}

/// A generic overlay target; pipeline records never mutate their cached base.
public enum ServerUIOptimisticTarget: Hashable, Sendable {
    case entity(String, [String])
    case pipeline(String, String, JSONValue)
    case local(String)
}

public struct ServerUIOptimisticLayer: Sendable {
    public let target: ServerUIOptimisticTarget
    public let owner: ServerUIOptimisticOwner
    public let value: JSONValue
    public var op: String?
    public var at: String?
    public var clearOn: OptimisticOverlay.ClearRule = .liveChange
    public var failsOnTimeout = false
    public var revertMs: Int?
    public var holdMs: Int?
    public var retained = false
    public var serial = 0
    public init(target: ServerUIOptimisticTarget, owner: ServerUIOptimisticOwner, value: JSONValue,
                op: String? = nil, at: String? = nil, clearOn: OptimisticOverlay.ClearRule = .liveChange,
                failsOnTimeout: Bool = false, revertMs: Int? = nil, holdMs: Int? = nil) {
        self.target = target; self.owner = owner; self.value = value; self.op = op; self.at = at
        self.clearOn = clearOn; self.failsOnTimeout = failsOnTimeout; self.revertMs = revertMs; self.holdMs = holdMs
    }
}

/// Ordered optimistic layers shared by all actions in a scene.
@MainActor @Observable
public final class GenericOptimisticStore {
    public typealias Owner = ServerUIOptimisticOwner
    public typealias Target = ServerUIOptimisticTarget
    private struct Entry {
        var layer: ServerUIOptimisticLayer
        let baseline: JSONValue?
        let started: Date
        var accepted: Bool = false
        var timer: (any ScheduledWork)?
        var phase = "active"
        var before: JSONValue?
        var beforeIndex: Int?
        var preceding: [String] = []
        var prior = "active"
    }
    private struct Snapshot { let state: String; let before: JSONValue?; let after: JSONValue }
    private struct Scope: Hashable { let site: String; let control: String }
    @ObservationIgnored private let scheduler: any RevertScheduler
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var timers: [String: any ScheduledWork] = [:]
    @ObservationIgnored private var generations: [Scope: Int] = [:]
    @ObservationIgnored private var snapshots: [Owner: [Snapshot]] = [:]
    @ObservationIgnored private var serial = 0
    private var layers: [Target: [Entry]] = [:]
    private var failed: Set<String> = []
    public var onTimeout: (@MainActor (String) -> Void)?
    public var localValue: (@MainActor (String) -> JSONValue?)?
    public var setLocal: (@MainActor (String, JSONValue) -> Void)?
    public var rows: (@MainActor (String) -> [JSONValue])?

    public init(scheduler: any RevertScheduler = TaskRevertScheduler(), now: @escaping @MainActor () -> Date = Date.init) {
        self.scheduler = scheduler; self.now = now
    }

    private func scope(_ owner: Owner) -> Scope { Scope(site: owner.visualSite, control: owner.controlKey) }
    public func supersede(_ owner: Owner) { generations[scope(owner)] = owner.generation }
    public func read(_ target: Target) -> JSONValue? { layers[target]?.last?.layer.value }
    public func entity(_ id: String, _ path: [String] = ["state"]) -> JSONValue? { read(.entity(id, path)) }
    public func isFailed(_ site: String) -> Bool { failed.contains(site) }
    public func markFailed(_ site: String) { failure(site) }
    public func clearFailure(_ site: String) { failed.remove(site); timers[site]?.cancel(); timers[site] = nil; failureTokens[site] = nil }
    public func legacyFailures() -> Set<String> { failed }
    public func removeLegacy(_ key: String) {
        for entry in layers[.entity(key, ["state"])] ?? [] { remove(entry.layer.owner, only: .entity(key, ["state"])) }
    }
    public func removeLegacy(_ owner: Owner) { remove(owner, only: .entity(owner.visualSite, ["state"])) }
    public func legacyPending(_ keys: [String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: keys.compactMap { key in entity(key)?.string.map { (key, $0) } })
    }
    public func isPending(_ site: String, stateOnly: Bool = false) -> Bool {
        layers.values.contains { entries in entries.contains { item in
            let owner = item.layer.owner.visualSite
            return item.phase != "settled" && (owner == site || owner.hasPrefix(site + "#")) && (!stateOnly || { if case .entity(_, let path) = item.layer.target { return path == ["state"] }; return false }())
        } }
    }
    public func commit(_ layer: ServerUIOptimisticLayer, live: JSONValue?) {
        let owner = layer.owner
        generations[scope(owner)] = owner.generation
        for entry in layers[layer.target] ?? [] where scope(entry.layer.owner) == scope(owner) {
            if entry.layer.owner == layer.owner, entry.layer.value == layer.value { return }
            remove(entry.layer.owner, only: layer.target)
        }
        if case .pipeline = layer.target {} else if layer.value == live {
            return
        }
        var layer = layer
        serial += 1; layer.serial = serial
        var entry = Entry(layer: layer, baseline: live, started: now())
        if case .pipeline(let source, let field, let key) = layer.target {
            let base = rows?(source) ?? []
            entry.beforeIndex = base.firstIndex { Self.equal($0[field], key) }
            if let index = entry.beforeIndex { entry.before = base[index] }
            entry.preceding = base.prefix(entry.beforeIndex ?? base.count).reversed().compactMap { Self.key($0[field]) }
        }
        if let ms = layer.revertMs {
            entry.timer = scheduler.schedule(after: .milliseconds(ms)) { [weak self] in
                guard let self, self.generations[self.scope(owner)] == owner.generation else { return }
                let current = self.layers[layer.target]?.first { $0.layer.owner == layer.owner }
                if current?.phase == "settled" { return }
                if current?.phase == "reversing" { self.remove(layer.owner, only: layer.target); return }
                let present = current != nil
                self.remove(layer.owner, only: layer.target)
                if present, layer.failsOnTimeout { self.failure(layer.owner.visualSite); self.onTimeout?(layer.owner.visualSite) }
            }
        }
        layers[layer.target, default: []].append(entry)
    }
    public func accepted(_ owner: Owner) {
        for (target, entries) in layers {
            for (index, entry) in entries.enumerated() where entry.layer.owner == owner {
                if case .local(let id) = target {
                    let before = localValue?(id)
                    setLocal?(id, entry.layer.value)
                    snapshots[owner, default: []].append(Snapshot(state: id, before: before, after: entry.layer.value))
                    remove(owner, only: target)
                } else if case .entity(_, let path) = target {
                    if path == ["state"], entry.layer.holdMs != nil { layers[target]?[index].accepted = true }
                } else if case .pipeline = target {
                    layers[target]?[index].accepted = true
                }
            }
        }
    }
    public func reject(_ owner: Owner) {
        let stale = generations[scope(owner)].map { $0 != owner.generation } ?? false
        let had = layers.values.contains { $0.contains { $0.layer.owner == owner } }
        remove(owner, held: true)
        if had && !stale { failure(owner.visualSite) }
    }
    public func drop(_ owner: Owner) { remove(owner) }
    public func retain(_ owners: [Owner]) {
        for target in Array(layers.keys) {
            guard var entries = layers[target] else { continue }
            for index in entries.indices where owners.contains(entries[index].layer.owner) { entries[index].layer.retained = true }
            layers[target] = entries
        }
    }
    public func releaseGroup(_ owners: [Owner]) {
        for target in Array(layers.keys) {
            guard var entries = layers[target] else { continue }
            for index in entries.indices where owners.contains(entries[index].layer.owner) && entries[index].phase == "settled" { entries[index].timer?.cancel() }
            entries.removeAll { owners.contains($0.layer.owner) && $0.phase == "settled" }
            for index in entries.indices where owners.contains(entries[index].layer.owner) { entries[index].layer.retained = false }
            layers[target] = entries
        }
    }
    public func beginUndo(_ owners: [Owner]) {
        for target in Array(layers.keys) {
            guard var entries = layers[target] else { continue }
            for index in entries.indices where owners.contains(entries[index].layer.owner) && (entries[index].phase == "active" || entries[index].phase == "settled") {
                entries[index].prior = entries[index].phase; entries[index].phase = "reversing"
            }
            layers[target] = entries
        }
    }
    public func endUndo(_ owners: [Owner], succeeded: Bool) {
        for target in Array(layers.keys) {
            guard var entries = layers[target] else { continue }
            for index in entries.indices where owners.contains(entries[index].layer.owner) && entries[index].phase == "reversing" {
                if succeeded { entries[index].timer?.cancel(); let owner = entries[index].layer.owner; let ms = entries[index].layer.revertMs ?? 30000; entries[index].timer = scheduler.schedule(after: .milliseconds(ms)) { [weak self] in self?.remove(owner, only: target) } }
                else if entries[index].prior == "active" { entries[index].phase = "active" }
                else { entries[index].timer?.cancel(); entries[index].phase = "drop" }
            }
            entries.removeAll { $0.phase == "drop" }; layers[target] = entries
        }
    }
    private static func key(_ value: JSONValue?) -> String? { value.flatMap(ServerUIRepeatCollection.rowKey) }
    private static func equal(_ a: JSONValue?, _ b: JSONValue?) -> Bool { guard let a, let b else { return a == b }; return key(a) == key(b) && key(a) != nil || a == b }
    public func snapshot(_ owner: Owner, state: String, before: JSONValue?, after: JSONValue) {
        snapshots[owner, default: []].append(Snapshot(state: state, before: before, after: after))
    }
    public func rollback(_ owner: Owner) {
        for item in (snapshots.removeValue(forKey: owner) ?? []).reversed() where localValue?(item.state) == item.after {
            if let before = item.before { setLocal?(item.state, before) }
        }
        remove(owner)
    }
    public func live(_ target: Target, _ value: JSONValue) {
        guard let entries = layers[target] else { return }
        for entry in entries {
            let layer = entry.layer
            if case .local = target { continue }
            if layer.clearOn == .confirmation ? layer.value == value : entry.baseline != value {
                if let hold = layer.holdMs, now().timeIntervalSince(entry.started) * 1000 < Double(hold) {
                    let left = max(0, hold - Int(now().timeIntervalSince(entry.started) * 1000))
                    _ = scheduler.schedule(after: .milliseconds(left)) { [weak self] in self?.remove(layer.owner, only: target) }
                } else { remove(layer.owner, only: target) }
            }
        }
    }
    public func sourcePublished(_ source: String, _ rows: [JSONValue]) { sourcePublished(source, rows, change: .replace, complete: true) }
    public enum PublishChange { case replace, append }
    public func sourcePublished(_ source: String, _ rows: [JSONValue], change: PublishChange, complete: Bool) {
        for (target, entries) in layers {
            guard case .pipeline(let id, let field, let key) = target, id == source else { continue }
            for entry in entries {
                let match = rows.first { Self.equal($0[field], key) }
                let confirmed: Bool
                switch entry.layer.op {
                case "remove": confirmed = entry.phase == "reversing" ? match != nil : match == nil && (complete || entry.beforeIndex.map { $0 < rows.count } == true)
                case "patch", "insert":
                    if entry.phase == "reversing" { confirmed = entry.layer.op == "insert" ? match == nil : !(entry.layer.value.object?.allSatisfy { match?[$0.key] == $0.value } ?? false) }
                    else { confirmed = match?.object != nil && (entry.layer.value.object?.allSatisfy { match?[$0.key] == $0.value } ?? false) }
                default: confirmed = match != nil
                }
                if change == .append && entry.layer.clearOn != .confirmation { continue }
                if entry.layer.clearOn == .liveChange && entry.accepted && entry.phase == "active" || entry.layer.clearOn == .confirmation && confirmed || entry.phase == "reversing" && confirmed {
                    if entry.phase == "active" && entry.layer.retained && entry.layer.op != nil { if let i = layers[target]?.firstIndex(where: { $0.layer.owner == entry.layer.owner }) { layers[target]?[i].phase = "settled" } }
                    else { remove(entry.layer.owner, only: target) }
                }
            }
        }
    }
    public func project(_ source: String, _ rows: [JSONValue]) -> [JSONValue] {
        var output = rows
        for (target, entries) in layers {
            guard case .pipeline(let id, let field, let key) = target, id == source else { continue }
            for entry in entries.sorted(by: { $0.layer.serial < $1.layer.serial }) {
                if entry.phase == "settled" { continue }
                let index = output.firstIndex { Self.equal($0[field], key) }
                if entry.phase == "reversing" {
                    switch entry.layer.op {
                    case "remove":
                        if index == nil, let before = entry.before {
                            let following = entry.preceding.compactMap { key in output.firstIndex { Self.key($0[field]) == key } }.first
                            output.insert(before, at: following.map { $0 + 1 } ?? 0)
                        }
                    case "patch":
                        if let index, var row = output[index].object, let fields = entry.layer.value.object, let before = entry.before?.object {
                            for key in fields.keys { row[key] = before[key] }; output[index] = .object(row)
                        }
                    case "insert": if let index { output.remove(at: index) }
                    default: break
                    }
                    continue
                }
                switch entry.layer.op {
                case "remove": if let index { output.remove(at: index) }
                case "patch":
                    if let index, var row = output[index].object, let fields = entry.layer.value.object {
                        row.merge(fields) { _, new in new }; output[index] = .object(row)
                    }
                case "insert":
                    if index == nil {
                        if entry.layer.at == "start" { output.insert(entry.layer.value, at: 0) } else { output.append(entry.layer.value) }
                    }
                default: break
                }
            }
        }
        return output
    }
    public func clear() {
        for entries in layers.values { for entry in entries { entry.timer?.cancel() } }
        for timer in timers.values { timer.cancel() }
        layers.removeAll(); failed.removeAll(); timers.removeAll(); generations.removeAll(); snapshots.removeAll()
    }
    private func failure(_ site: String) {
        failed.insert(site); timers[site]?.cancel()
        let token = UUID().uuidString
        let timer = scheduler.schedule(after: .seconds(4)) { [weak self] in
            guard let self, self.failureTokens[site] == token else { return }
            self.failed.remove(site); self.timers[site] = nil; self.failureTokens[site] = nil
        }
        timers[site] = timer; failureTokens[site] = token
    }
    @ObservationIgnored private var failureTokens: [String: String] = [:]
    private func remove(_ owner: Owner, only: Target? = nil, held: Bool = false) {
        for target in Array(layers.keys) where only == nil || target == only {
            let old = layers[target] ?? []
            let next = old.filter { entry in
                if entry.layer.owner != owner || held && entry.accepted { return true }
                entry.timer?.cancel(); return false
            }
            if next.isEmpty { layers[target] = nil } else { layers[target] = next }
        }
    }
}

private extension JSONValue {
    var object: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }
}
