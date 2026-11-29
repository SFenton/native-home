import Foundation

// MARK: - Closed room-device grammar

extension ServerUICompositionShape {
    /// A passive inline alert over the provider's prioritized Humidifier fault.
    static let humidifierFaultAlert = object([
        "id": id, "title": title, "type": fixed("inline-alert"), "layout": layoutSpan, "icon": symbol,
        "binding": object(["projection": fixed("humidifier-fault@1"), "sourceId": id]),
        "props": object(["labels": object(["tankFault": title, "waterFault": title])])
    ])

    /// The read-only status pill over a closed humidifier field.
    static let humidifierInfoPillFields: [String: Shape] = [
        "icon": symbol,
        "binding": object([
            "projection": fixed("humidifier-info@1"), "sourceId": id,
            "info": .choice(ServerUIRoomDeviceControl.Info.allCases.map(\.rawValue))
        ]),
        "props": object([
            "labels": object([
                "loading": title, "unavailable": title,
                "tankFault": .optional(title), "waterFault": .optional(title)
            ]),
            "faultFeedback": .optional(fixed("shared"))
        ])
    ]

    /// The closed boolean controls over a typed humidifier source.
    static func boundHumidifierBooleanNode(_ base: [String: Shape], command: String, capsule: Bool) -> Shape {
        var labels: [String: Shape] = [
            "loading": title, "unavailable": title, "failed": title,
            "tankFault": .optional(title), "waterFault": .optional(title)
        ]
        if command == "power", capsule {
            labels["on"] = title
            labels["off"] = title
        }
        var fields: [String: Shape] = [
            "id": base["id"]!, "title": base["title"]!, "type": fixed("bound-control"),
            "layout": base["layout"]!,
            "binding": object([
                "projection": fixed("humidifier-boolean@1"),
                "sourceId": id,
                "command": fixed(command)
            ]),
            "props": object([
                "kind": fixed("toggle"),
                "labels": object(labels),
                "presentation": capsule
                    ? object(["type": fixed("capsule")])
                    : .optional(object(["type": fixed("capsule")])),
                "faultFeedback": .optional(.choice(ServerUIRoomDeviceControl.FaultFeedback.allCases.map(\.rawValue)))
            ])
        ]
        if command != "power", capsule {
            fields["icon"] = .optional(symbol)
        } else if command != "power" || !capsule {
            fields["icon"] = symbol
        }
        return object(fields)
    }

    /// The ordered labels of a provider-owned choice; no option can supply a service or predicate.
    static func boundHumidifierChoiceNode(_ base: [String: Shape]) -> Shape {
        object([
            "id": base["id"]!, "title": base["title"]!, "type": fixed("bound-control"), "layout": base["layout"]!,
            "binding": object([
                "projection": fixed("humidifier-choice@1"), "sourceId": id,
                "command": .choice(ServerUIRoomDeviceControl.HumidifierChoice.allCases.map(\.rawValue))
            ]),
            "props": object([
                "kind": fixed("choice"),
                "options": array(object(["value": .text(80, blank: false), "label": label]), 9, minimum: 1),
                "labels": object([
                    "loading": title, "unavailable": title, "failed": title,
                    "footnote": .optional(.text(2_000, blank: true)),
                    "tankFault": .optional(title), "waterFault": .optional(title)
                ]),
                "faultFeedback": .optional(fixed("shared"))
            ])
        ])
    }

    /// The provider owns Timer range, formatting and command dispatch; only copy is authored.
    static func boundHumidifierTimerNode(_ base: [String: Shape]) -> Shape {
        object([
            "id": base["id"]!, "title": base["title"]!, "type": fixed("bound-control"), "layout": base["layout"]!,
            "binding": object([
                "projection": fixed("humidifier-timer@1"), "sourceId": id, "command": fixed("timer")
            ]),
            "props": object([
                "kind": fixed("stepper"),
                "labels": object([
                    "loading": title, "unavailable": title, "failed": title, "off": title,
                    "tankFault": .optional(title), "waterFault": .optional(title)
                ]),
                "faultFeedback": .optional(fixed("shared"))
            ])
        ])
    }

    static func roomDeviceSource(_ model: String) -> Shape {
        var inputs = ServerUIRoomDeviceDescriptor.domains(model).mapValues { _ in Shape.text(160, blank: false) }
        switch model {
        case "air-purifier@1": inputs["roomTitle"] = title
        case "bathroom-fan@1":
            inputs.merge(["id": id, "roomTitle": title, "scriptService": .text(160, blank: false)]) { _, next in next }
        case "grill@1":
            inputs.merge(["title": title, "roomTitle": title,
                          "details": array(object(["title": title, "entityId": .text(160, blank: false),
                                                   "icon": .text(80, blank: false)]), 32, minimum: 1)]) { _, next in next }
        default:
            inputs.merge(["id": id, "title": title, "scheduleId": .text(160, blank: false),
                          "applyProfileScriptService": .text(160, blank: false),
                          "setLevelScriptService": .text(160, blank: false)]) { _, next in next }
        }
        return object(["id": id, "kind": fixed("model"), "model": fixed(model), "inputs": object(inputs)])
    }

    static let roomDeviceControl: Shape = {
        let option = object(["value": .text(80, blank: false), "label": label,
                             "actionLabel": .optional(title)])
        let labels = object([
            "loading": title, "unavailable": title, "failed": title, "on": title, "off": title,
            "action": title, "cancel": title, "footnote": .text(2_000, blank: true),
            "sleep": title, "tankFault": .optional(title), "waterFault": .optional(title),
            "invalidTarget": title, "highTarget": title
        ])
        return object([
            "id": id, "title": title, "type": fixed("room-device-control"),
            "layout": object(["span": .number(1, 4, integer: true), "foldSide": .optional(foldSide)]), "icon": symbol,
            "binding": object(["sourceId": id]),
            "props": object([
                "control": .choice(ServerUIRoomDeviceControl.Kind.allCases.map(\.rawValue)),
                "family": .choice(["neutral", "air", "security", "cooking", "water"]),
                "options": .optional(array(option, 12)), "labels": labels,
                "faultFeedback": .optional(.choice(ServerUIRoomDeviceControl.FaultFeedback.allCases.map(\.rawValue))),
                "presentation": .optional(object([
                    "type": .choice(ServerUIRoomDeviceControl.Presentation.allCases.map(\.rawValue))
                ])),
                "detailEntityId": .optional(.text(160, blank: false)),
                "info": .optional(.choice(ServerUIRoomDeviceControl.Info.allCases.map(\.rawValue))),
                "initialMinutes": .optional(.number(5, 60, integer: true)),
                "modalId": .optional(id),
                "fanRail": .optional(object([
                    "order": array(.choice(["lock", "power"]), 2, minimum: 2),
                    "powerIcon": symbol, "lockedIcon": symbol, "unlockedIcon": symbol,
                    "powerOn": title, "powerOff": title, "lock": title, "unlock": title, "locked": title
                ]))
            ])
        ])
    }()
}
