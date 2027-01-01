import Foundation
@preconcurrency import HAKit
@preconcurrency import HAKit_Mocks
@testable import HassCore
import HassTestSupport
import Testing

@MainActor
struct HassRegistryStoreTests {
    @Test func facetsAndRegistryLifecycle() async throws {
        let replies: [String: JSONValue] = [
            "config/area_registry/list": .array([.object(["area_id": .string("room"), "name": .string("Room")])]),
            "config/device_registry/list": .array([.object(["id": .string("dev"), "area_id": .string("room"), "labels": .array([.string("device")])])]),
            "config/entity_registry/list": .array([
                .object(["entity_id": .string("light.demo_a"), "device_id": .string("dev"), "labels": .array([.string("own")])]),
                .object(["entity_id": .string("light.demo_hidden"), "hidden_by": .string("user")]),
                .object(["entity_id": .string("light.demo_disabled"), "disabled_by": .string("user")])]),
            "config/label_registry/list": .array([.object(["label_id": .string("own"), "name": .string("Own")])])]
        let store = HassRegistryStore(command: { replies[$0] ?? .null })
        store.reload()
        for _ in 0..<100 where store.status == .loading { try await Task.sleep(for: .milliseconds(2)) }
        #expect(store.status == .ready)
        #expect(store.areas.first?.name == "Room")
        #expect(store.select(domain: ["light"], areaId: ["room"], labelId: ["device"], entityIds: ["light.demo_a", "light.demo_hidden", "light.demo_disabled", "light.demo_none"]).ids == ["light.demo_a"])
        #expect(store.select(domain: ["light"], labelId: [], entityIds: ["light.demo_a"]).ids.isEmpty)
        #expect(store.select(domain: ["light"], includeHidden: true, includeDisabled: true, limit: 1, entityIds: ["light.demo_hidden", "light.demo_disabled"]).truncated)
        #expect(store.select(domain: ["light"], entityIds: ["light.demo_none"]).ids == ["light.demo_none"])
    }

    @Test func failuresAreUnavailable() async throws {
        let store = HassRegistryStore(command: { _ in throw CancellationError() })
        store.reload()
        for _ in 0..<100 where store.status == .loading { try await Task.sleep(for: .milliseconds(2)) }
        #expect(store.status == .unavailable)
    }

    @Test func homeZoneInvalidatesAndFollowsCoreConfig() async throws {
        let response = Locked<JSONValue>(.object(["time_zone": .string("America/Los_Angeles")]))
        let callbacks = Locked<[String: @Sendable () -> Void]>([:])
        let store = HassRegistryStore(command: { command in
            command == "get_config" ? response.withLock { $0 } : .array([])
        }, subscribe: { event, callback in
            callbacks.withLock { $0[event] = callback }
            return {}
        })
        store.start()
        store.loadHomeZone()
        for _ in 0..<100 where store.homeTimeZone == nil { try await Task.sleep(for: .milliseconds(2)) }
        #expect(store.homeTimeZone == "America/Los_Angeles")
        response.withLock { $0 = .object(["time_zone": .string("Europe/London")]) }
        callbacks.withLock { $0["core_config_updated"] }?()
        for _ in 0..<100 where store.homeTimeZone != "Europe/London" { try await Task.sleep(for: .milliseconds(2)) }
        #expect(store.homeTimeZone == "Europe/London")
        response.withLock { $0 = .object(["time_zone": .string("invalid/zone")]) }
        callbacks.withLock { $0["core_config_updated"] }?()
        for _ in 0..<100 where store.homeTimeZone != nil { try await Task.sleep(for: .milliseconds(2)) }
        #expect(store.homeTimeZone == nil)
        store.stop()
    }

    @Test func homeZoneCachesResolvedAndRefusedReadsUntilCoreConfigOrReconnect() async throws {
        let calls = Locked<Int>(0)
        let callbacks = Locked<[String: @Sendable () -> Void]>([:])
        let refused = Locked<Bool>(false)
        let store = HassRegistryStore(command: { command in
            guard command == "get_config" else { return .array([]) }
            calls.withLock { $0 += 1 }
            if refused.withLock({ $0 }) { throw CancellationError() }
            return .object(["time_zone": .string("UTC")])
        }, subscribe: { event, callback in callbacks.withLock { $0[event] = callback }; return {} })
        store.start()
        store.loadHomeZone(); store.loadHomeZone()
        #expect(await eventually { store.homeZone == .resolved("UTC") })
        store.loadHomeZone(); store.loadHomeZone()
        try await Task.sleep(for: .milliseconds(20))
        #expect(calls.withLock { $0 } == 1)
        refused.withLock { $0 = true }
        callbacks.withLock { $0["core_config_updated"] }?()
        #expect(await eventually { store.homeZone == .refused })
        store.loadHomeZone(); store.loadHomeZone()
        try await Task.sleep(for: .milliseconds(20))
        #expect(calls.withLock { $0 } == 2)
        store.stop(); store.start()
        refused.withLock { $0 = false }
        store.loadHomeZone()
        #expect(await eventually { store.homeZone == .resolved("UTC") })
        #expect(calls.withLock { $0 } == 3)
        store.stop()
    }

    @Test func serviceCatalogReadOnlyProofMatchesStudio() {
        let services: [String: Any] = [
            "todo": ["get_items": ["response": ["optional": false]], "add_item": ["response": ["optional": true]]],
            "script": ["refresh": ["response": ["optional": false]]],
            "conversation": ["process": ["response": ["optional": false]]]]
        #expect(HassServices.readsOnly(domain: "todo", service: "get_items", services: services) == "reads")
        #expect(HassServices.readsOnly(domain: "todo", service: "add_item", services: services) == "changes")
        #expect(HassServices.readsOnly(domain: "script", service: "refresh", services: services) == "changes")
        #expect(HassServices.readsOnly(domain: "conversation", service: "process", services: services) == "changes")
        #expect(HassServices.readsOnly(domain: "todo", service: "missing", services: services) == "unknown")
    }

    @Test func registryInvalidationAndHomeZoneFailureAreObservable() async throws {
        let callbacks = Locked<[String: @Sendable () -> Void]>([:])
        let calls = Locked<Int>(0)
        let store = HassRegistryStore(command: { command in
            if command == "get_config" {
                calls.withLock { $0 += 1 }
                throw CancellationError()
            }
            return .array([])
        }, subscribe: { event, callback in
            callbacks.withLock { $0[event] = callback }
            return {}
        })
        store.start()
        store.start()
        #expect(callbacks.withLock { $0.count } == 5)
        store.loadHomeZone()
        #expect(await eventually { calls.withLock { $0 } == 1 })
        #expect(store.homeTimeZone == nil)
        callbacks.withLock { $0["entity_registry_updated"] }?()
        #expect(await eventually { store.registryRevision == 1 })
        store.stop()
        #expect(!store.hasStarted)
    }

    @Test func connectionServiceAndCameraCommandsUseTheMock() async throws {
        let mock = HAMockConnection()
        let snapshot = EntitySnapshotCache(fileURL: FileManager.default.temporaryDirectory.appending(path: "registry-\(UUID()).json"))
        let connection = HassConnection(server: .example, store: EntityStore(), snapshotCache: snapshot, connection: mock)
        let call = Task { try await connection.callService("light", "toggle", data: ["entity_id": "light.demo_sample"]) }
        #expect(await eventually { !mock.pendingRequests.isEmpty })
        let request = try #require(mock.pendingRequests.first)
        request.completion(.success(HAData(value: [:])))
        try await call.value
        let toggle = Task { try await connection.toggle("switch.demo_sample") }
        #expect(await eventually { mock.pendingRequests.count >= 2 })
        mock.pendingRequests[1].completion(.success(HAData(value: [:])))
        try await toggle.value
        let camera = Task { try await connection.cameraStreamPath(entityId: "camera.demo_sample") }
        #expect(await eventually { mock.pendingRequests.count >= 3 })
        mock.pendingRequests[2].completion(.success(HAData(value: ["url": "/stream"])))
        #expect(try await camera.value == "/stream")
        let signed = Task { try await connection.signPath("/stream") }
        #expect(await eventually { mock.pendingRequests.count >= 4 })
        mock.pendingRequests[3].completion(.success(HAData(value: ["path": "/signed"])))
        #expect(try await signed.value == "/signed")
    }

    @Test func registrySkipsMalformedRowsAndKeepsLastGoodDataOnRefusal() async throws {
        let response = Locked<JSONValue>(.object(["time_zone": .string("UTC")]))
        let store = HassRegistryStore(command: { command in
            switch command {
            case "config/area_registry/list": .array([.null, .object(["area_id": .string("room"), "name": .string("Room")])])
            case "config/device_registry/list": .array([.null, .object(["id": .string("dev"), "area_id": .string("room"), "labels": .array([.string("device")])])])
            case "config/entity_registry/list": .array([.null, .object(["entity_id": .string("light.demo_sample"), "device_id": .string("dev"), "labels": .array([.string("own")])])])
            case "config/label_registry/list": .array([.null, .object(["label_id": .string("own"), "name": .string("Own")])])
            default: response.withLock { $0 }
            }
        })
        store.reload()
        #expect(await eventually { store.status == .ready })
        #expect(store.select(areaId: ["room"], labelId: ["own"], entityIds: ["light.demo_sample"]).ids == ["light.demo_sample"])
        store.loadHomeZone()
        #expect(await eventually { store.homeTimeZone == "UTC" })
        response.withLock { $0 = .null }
        store.stop()
        #expect(store.homeTimeZone == nil)
    }
}
