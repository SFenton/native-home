import Foundation
@testable import HassCore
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
}
