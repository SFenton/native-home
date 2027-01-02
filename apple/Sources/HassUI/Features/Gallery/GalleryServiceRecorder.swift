#if DEBUG
import HassCore
import HassDesign
import Observation
import SwiftUI

/// Records service calls and echoes generic fixture state after a short delay.
@MainActor
@Observable
final class GalleryServiceRecorder: HassServiceCalling {
    private(set) var lastCall = "None"
    @ObservationIgnored private let store: EntityStore

    init(store: EntityStore) { self.store = store }

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        lastCall = Self.describe(domain, service, data)
        try? await Task.sleep(for: .milliseconds(400))
        echo(domain, service, data)
    }

    /// `domain.service key=value …` with keys sorted, e.g. `remote.send_command command=DPAD_UP entity_id=remote.demo_remote`.
    static func describe(_ domain: String, _ service: String, _ data: [String: any Sendable]) -> String {
        let pairs = data.keys.sorted().map { key in "\(key)=\(describeValue(data[key]!))" }
        return ([domain + "." + service] + pairs).joined(separator: " ")
    }

    private static func describeValue(_ value: any Sendable) -> String {
        if let array = value as? [any Sendable] { return "[" + array.map(describeValue).joined(separator: ",") + "]" }
        return "\(value)"
    }

    private func echo(_ domain: String, _ service: String, _ data: [String: any Sendable]) {
        let target = data["entity_id"] as? String
        func set(_ id: String, _ state: String) {
            var entity = store.value(id) ?? EntityState(entityId: id, state: state)
            entity.state = state
            store.apply([entity])
        }
        func flip(_ id: String, on: String = "on", off: String = "off") {
            set(id, ["off", "unavailable", "unknown", nil].contains(store.value(id)?.state) || store.value(id)?.state == off ? on : off)
        }
        switch (domain, service) {
        case ("media_player", "toggle"): if let target { flip(target) }
        case ("switch", "turn_on"), ("light", "turn_on"), ("fan", "turn_on"): if let target { set(target, "on") }
        case ("switch", "turn_off"), ("light", "turn_off"), ("fan", "turn_off"): if let target { set(target, "off") }
        case ("select", "select_option"):
            if let target, let option = data["option"] as? String { set(target, option) }
        case ("homeassistant", "toggle"):
            if let target { set(target, store.value(target)?.state == "on" ? "off" : "on") }
        case ("climate", "set_hvac_mode"):
            if let target, let mode = data["hvac_mode"] as? String { set(target, mode) }
        case ("climate", "set_fan_mode"):
            if let target, var entity = store.value(target), let mode = data["fan_mode"] as? String {
                entity.attributes["fan_mode"] = .string(mode)
                store.apply([entity])
            }
        case ("climate", "set_temperature"):
            let targets = (data["entity_id"] as? [String]) ?? target.map { [$0] } ?? []
            let changed: [EntityState] = targets.compactMap { id in
                guard var entity = store.value(id) else { return nil }
                for key in ["temperature", "target_temp_low", "target_temp_high"] {
                    if let value = data[key] as? Double { entity.attributes[key] = .number(value) }
                }
                return entity
            }
            store.apply(changed)
        case ("number", "set_value"):
            if let target, let value = data["value"] { set(target, "\(value)") }
        case ("media_player", "volume_set"):
            if let target, var entity = store.value(target), let level = data["volume_level"] as? Double {
                entity.attributes["volume_level"] = .number(level)
                store.apply([entity])
            }
        case ("input_button", "press"):
            // `input_button.<pc>_on` / `_off` drive `input_boolean.<pc>_power` (theater and office PCs).
            if let target, let cut = target.range(of: "_o", options: .backwards) {
                let prefix = target[target.index(target.startIndex, offsetBy: "input_button.".count)..<cut.lowerBound]
                set("input_boolean.\(prefix)_power", target.hasSuffix("_on") ? "on" : "off")
            }
        case ("remote", "send_command") where data["command"] as? String == "POWER":
            flip("media_player.demo_living_room_2", on: "playing")
        case ("script", "apple_tv_power_on_off"):
            flip("media_player.demo_bedroom_1_1", on: "paused", off: "standby")
        case ("script", "demo_room_power_toggle"):
            flip("media_player.demo_media_room_1")
        case ("input_boolean", "turn_on"), ("automation", "turn_on"): if let target { set(target, "on") }
        case ("input_boolean", "turn_off"), ("automation", "turn_off"): if let target { set(target, "off") }
        case ("input_select", "select_option"):
            if let target, let option = data["option"] as? String { set(target, option) }
        default:
            // Vacuums: the robot reacts as Valetudo would, so journeys see the next state without a real run.
            VacuumFixtures.echo(domain, service, target: target, store: store)
        }
    }
}
#endif
