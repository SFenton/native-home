import Foundation

// MARK: - Semantic provider checks

enum ServerUIDeviceProviderValidation {
    static func validate(_ descriptor: ServerUIDeviceProviderDescriptor, at path: String) -> [ServerUICompositionError] {
        var issues: [ServerUICompositionError] = []
        func invalid(_ field: String) { issues.append(.init(.invalidCombination, path + "/" + field)) }
        func unique(_ values: [String], _ field: String) {
            if Set(values).count != values.count { invalid(field) }
        }
        func domain(_ value: String, _ allowed: [String], _ field: String) {
            if !allowed.contains(String(value.prefix { $0 != "." })) { invalid(field) }
        }
        switch descriptor {
        case .bedroom(let room):
            unique(room.beds.map(\.providerId) + [room.wakeProviderId], "beds")
            unique(room.beds.map { $0.configuration.id }, "beds")
            unique(room.beds.map { $0.configuration.side.rawValue }, "beds")
            unique(room.environment.wakeLight.sources.map(\.id), "environment/wakeLight/sources")
            unique(room.environment.wakeLight.sources.map { $0.side.rawValue }, "environment/wakeLight/sources")
            for (index, source) in room.environment.wakeLight.sources.enumerated() {
                if !room.beds.contains(where: { $0.configuration.id == source.bedId && $0.configuration.side == source.side }) {
                    invalid("environment/wakeLight/sources/\(index)/bedId")
                }
            }
            for (index, bed) in room.beds.enumerated() {
                let c = bed.configuration
                domain(c.climateEntityId, ["climate"], "beds/\(index)/configuration/climateEntityId")
                for (phase, value) in c.stageLevelEntityIds {
                    domain(value, ["input_number"], "beds/\(index)/configuration/stageLevelEntityIds/\(phase.rawValue)")
                }
            }
            domain(room.environment.scheduleEntityId, ["sensor"], "environment/scheduleEntityId")
            domain(room.environment.wakeLight.statusEntityId, ["sensor"], "environment/wakeLight/statusEntityId")
        case .sprinkler(let value):
            let c = value.controller
            unique(c.zones.map(\.valveEntityId), "controller/zones")
            unique(c.zones.map(\.programEntityId), "controller/zones")
            for (name, id, domains) in [
                ("batteryEntityId", c.batteryEntityId, ["sensor"]), ("faultEntityId", c.faultEntityId, ["binary_sensor"]),
                ("hubConnectedEntityId", c.hubConnectedEntityId, ["binary_sensor"]), ("modeEntityId", c.modeEntityId, ["select"]),
                ("nextWateringEntityId", c.nextWateringEntityId, ["sensor"]), ("stateEntityId", c.stateEntityId, ["sensor"]),
                ("rainDelayEntityId", c.rainDelayEntityId, ["switch"]), ("smartWateringEntityId", c.smartWateringEntityId, ["switch"])
            ] { domain(id, domains, "controller/" + name) }
            for (index, zone) in c.zones.enumerated() {
                domain(zone.valveEntityId, ["valve"], "controller/zones/\(index)/valveEntityId")
                domain(zone.programEntityId, ["switch"], "controller/zones/\(index)/programEntityId")
                domain(zone.historyEntityId, ["sensor"], "controller/zones/\(index)/historyEntityId")
            }
        }
        return issues
    }
}
