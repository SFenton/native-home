import Foundation

// MARK: - Closed authored controller inputs

extension ServerUICompositionShape {
    static let providerModels = ["bedroom-config@1", "sprinkler-controller@1"]

    static func deviceProviderSource(_ model: String) -> Shape {
        let inputs: Shape
        switch model {
        case "bedroom-config@1": inputs = bedroomConfiguration
        default: inputs = sprinklerConfiguration
        }
        return object(["id": id, "kind": fixed("model"), "model": fixed(model), "inputs": inputs])
    }

    static let providerEntity: Shape = .pattern("^[a-z][a-z0-9_]*\\.[a-z0-9_]+$", 160)

    // MARK: - Bedroom and sprinklers

    static let bedroomConfiguration: Shape = {
        var bed: [String: Shape] = ["id": id, "title": title, "side": .choice(["left", "right"]), "owner": id,
            "stageLevelEntityIds": object(["bedtime": providerEntity, "asleep": providerEntity, "dawn": providerEntity])]
        for key in ["climateEntityId", "targetLevelEntityId", "schedulePhaseEntityId",
                    "alarmStateEntityId", "alarmSnoozeButtonEntityId", "alarmStopButtonEntityId", "hotFlashActiveEntityId",
                    "hotFlashButtonEntityId", "hotFlashCancelButtonEntityId", "hotFlashRestoreAtEntityId", "hotFlashTimerEntityId",
                    "heartRateEntityId", "breathingRateEntityId", "hrvEntityId", "pumpClogEntityId", "pumpStallEntityId",
                    "pumpLoopTemperatureEntityId", "pumpRpmEntityId"] { bed[key] = providerEntity }
        let wake = object(["id": id, "title": title, "roomTitle": title, "statusEntityId": providerEntity,
            "sources": array(object(["id": .text(160, blank: false), "side": .choice(["left", "right"]),
                                    "alarmLabel": title, "alarmsLabel": title, "bedId": id]), 2)])
        return object([
            "wakeProviderId": id, "beds": array(object(["providerId": id, "configuration": object(bed)]), 2, minimum: 1),
            "environment": object(["scheduleEntityId": providerEntity, "householdAwayEntityId": providerEntity, "wakeLight": wake])
        ])
    }()
    static let sprinklerConfiguration: Shape = {
        var controller: [String: Shape] = ["id": id, "title": title,
            "zones": array(object(["historyEntityId": providerEntity, "programEntityId": providerEntity,
                                  "valveEntityId": providerEntity]), 32, minimum: 1)]
        for key in ["batteryEntityId", "faultEntityId", "hubConnectedEntityId", "modeEntityId", "nextWateringEntityId",
                    "rainDelayEntityId", "smartWateringEntityId", "stateEntityId"] { controller[key] = providerEntity }
        return object(["controller": object(controller), "lowBatteryPercent": .number(0, 100, integer: false),
                       "defaultStartTime": .pattern("^([01][0-9]|2[0-3]):[0-5][0-9]$", 5)])
    }()
}
