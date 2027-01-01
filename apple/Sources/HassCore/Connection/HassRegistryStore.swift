import Foundation
import Observation

/// The shared, read-only Home Assistant registry snapshot used by Data Flow selectors.
@MainActor
@Observable
public final class HassRegistryStore {
    public enum Status: Equatable, Sendable { case loading, ready, unavailable }
    public enum HomeZone: Equatable, Sendable { case pending, resolved(String), refused }
    public struct Named: Equatable, Sendable {
        public var id: String
        public var name: String
    }
    public struct Entity: Equatable, Sendable {
        public var entityId: String
        public var areaId: String?
        public var labels: [String] = []
        public var hidden = false
        public var disabled = false
    }
    public struct Selection: Equatable, Sendable {
        public var ids: [String] = []
        public var truncated = false
    }
    public private(set) var status: Status = .loading
    public private(set) var registryRevision = 0
    public private(set) var areas: [Named] = []
    public private(set) var labels: [Named] = []
    public private(set) var entities: [Entity] = []
    public private(set) var rawEntities: JSONValue = .null
    public var hasStarted: Bool { !subscriptions.isEmpty }
    public private(set) var homeZone: HomeZone = .pending
    public var homeTimeZone: String? { if case .resolved(let zone) = homeZone { return zone }; return nil }

    @ObservationIgnored private let command: @Sendable (String) async throws -> JSONValue
    @ObservationIgnored private let subscribe: (String, @escaping @Sendable () -> Void) -> @Sendable () -> Void
    @ObservationIgnored private var subscriptions: [@Sendable () -> Void] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var homeZoneTask: Task<Void, Never>?
    @ObservationIgnored private var homeZoneGeneration = 0

    public init(command: @escaping @Sendable (String) async throws -> JSONValue,
                subscribe: @escaping (String, @escaping @Sendable () -> Void) -> @Sendable () -> Void = { _, _ in {} }) {
        self.command = command
        self.subscribe = subscribe
    }

    public func start() {
        guard subscriptions.isEmpty else { return }
        for kind in ["area", "device", "entity", "label"] {
            subscriptions.append(subscribe("\(kind)_registry_updated") { [weak self] in
                Task { @MainActor [weak self] in self?.changed() }
            })
        }
        subscriptions.append(subscribe("core_config_updated") { [weak self] in
            Task { @MainActor [weak self] in self?.reloadHomeZone() }
        })
        reload()
    }

    public func stop() {
        for cancel in subscriptions { cancel() }
        subscriptions = []
        task?.cancel()
        debounce?.cancel()
        homeZoneTask?.cancel()
        homeZoneTask = nil
        homeZoneGeneration += 1
        homeZone = .pending
        generation += 1
    }

    private func changed() {
        debounce?.cancel()
        debounce = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.debounce = nil
            self.registryRevision += 1
            self.reload()
        }
    }

    public func reload() {
        generation += 1
        let mine = generation
        task?.cancel()
        status = entities.isEmpty && areas.isEmpty && labels.isEmpty ? .loading : .ready
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                async let area = self.command("config/area_registry/list")
                async let device = self.command("config/device_registry/list")
                async let entity = self.command("config/entity_registry/list")
                async let label = self.command("config/label_registry/list")
                let result = try await (area, device, entity, label)
                guard mine == self.generation, !Task.isCancelled else { return }
                guard let areaRows = result.0.array, let deviceRows = result.1.array,
                      let entityRows = result.2.array, let labelRows = result.3.array else { self.status = .unavailable; return }
                self.apply(areaRows, deviceRows, entityRows, labelRows)
                self.rawEntities = .array(entityRows)
                self.status = .ready
            } catch {
                guard mine == self.generation, !Task.isCancelled else { return }
                self.status = .unavailable
            }
        }

    }

    public func loadHomeZone() {
        guard homeZone == .pending, homeZoneTask == nil else { return }
        fetchHomeZone()
    }

    private func reloadHomeZone() {
        homeZoneTask?.cancel()
        homeZoneTask = nil
        homeZone = .pending
        fetchHomeZone()
    }

    private func fetchHomeZone() {
        homeZoneGeneration += 1
        let mine = homeZoneGeneration
        homeZoneTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.homeZoneGeneration == mine { self.homeZoneTask = nil } }
            do {
                let value = try await self.command("get_config")
                guard mine == self.homeZoneGeneration, !Task.isCancelled else { return }
                let zone = value["time_zone"]?.string
                self.homeZone = zone.flatMap { TimeZone(identifier: $0) == nil ? nil : $0 }.map(HomeZone.resolved) ?? .refused
            } catch {
                guard mine == self.homeZoneGeneration, !Task.isCancelled else { return }
                self.homeZone = .refused
            }
        }
    }

    private func apply(_ areaRows: [JSONValue], _ deviceRows: [JSONValue], _ entityRows: [JSONValue], _ labelRows: [JSONValue]) {
        func text(_ value: JSONValue?) -> String? { value?.string.flatMap { $0.isEmpty || $0.count > 255 ? nil : $0 } }
        func names(_ rows: [JSONValue], _ key: String) -> [Named] {
            rows.compactMap { row in guard let id = text(row[key]), let name = text(row["name"]) else { return nil }; return Named(id: id, name: name) }
        }
        func rowLabels(_ row: JSONValue) -> [String] { row["labels"]?.array?.compactMap(text) ?? [] }
        areas = names(areaRows, "area_id")
        labels = names(labelRows, "label_id")
        let devices = Dictionary(deviceRows.compactMap { row -> (String, JSONValue)? in guard let id = text(row["id"]) else { return nil }; return (id, row) }, uniquingKeysWith: { first, _ in first })
        entities = entityRows.compactMap { row in
            guard let id = text(row["entity_id"]), let dot = id.firstIndex(of: "."), dot != id.startIndex,
                  id.index(after: dot) != id.endIndex else { return nil }
            let device = text(row["device_id"]).flatMap { devices[$0] }
            let area = text(row["area_id"]) ?? device.flatMap { text($0["area_id"]) }
            return Entity(entityId: id, areaId: area, labels: Array(Set(rowLabels(row) + (device.map(rowLabels) ?? []))).sorted(),
                          hidden: row["hidden_by"]?.string != nil, disabled: row["disabled_by"]?.string != nil)
        }
    }

    public func select(domain: [String]? = nil, areaId: [String]? = nil, labelId: [String]? = nil, includeHidden: Bool = false,
                       includeDisabled: Bool = false, limit: Int = 100, entityIds: some Sequence<String>) -> Selection {
        let byId = Dictionary(entities.map { ($0.entityId, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = Set(entityIds).filter { id in
            let entity = byId[id]
            if entity?.hidden == true && !includeHidden || entity?.disabled == true && !includeDisabled { return false }
            if let domain, !domain.contains(id.split(separator: ".").first.map(String.init) ?? "") { return false }
            if let areaId, entity?.areaId.map({ areaId.contains($0) }) != true { return false }
            if let labelId, !labelId.contains(where: { entity?.labels.contains($0) == true }) { return false }
            return true
        }.sorted()
        let limit = max(0, min(200, limit))
        return Selection(ids: Array(ids.prefix(limit)), truncated: ids.count > limit)
    }
}
