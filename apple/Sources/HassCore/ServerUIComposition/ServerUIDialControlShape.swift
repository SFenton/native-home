import Foundation

// MARK: - Dial control grammar

extension ServerUICompositionShape {
    /// A literal-only text slot for provider-owned dial copy and accessibility.
    private static func dialBedSideText(_ maximum: Int = 240) -> Shape {
        .variant("type", [
            "literal": object(["type": fixed("literal"), "value": .text(maximum, blank: false)])
        ])
    }

    /// A fixed ink or one chosen by a rule.
    static let ruledInk: Shape = {
        let exactOrSystem = Shape.variant("type", [
            "solid-rgb": solidFill,
            "rgba": rgbaFill,
            "solid-appearance": inkAppearance,
            "system-ink": object(["type": fixed("system-ink"), "role": .choice(["secondary"])])
        ])
        return Shape.variant("type", [
            "solid-rgb": solidFill,
            "rgba": rgbaFill,
            "solid-appearance": inkAppearance,
            "system-ink": object(["type": fixed("system-ink"), "role": .choice(["secondary"])]),
            "conditional": .collapsed(conditional(exactOrSystem))
        ])
    }()

    /// The `sh.dial-control@1` props over the document's existing ink grammar.
    static let dialControlProps: Shape = {
        let limit = object(["min": .optional(.dialOperand), "max": .optional(.dialOperand)])
        let stopper = object([
            "id": id, "value": .dialOperand, "label": textValue(.text(240, blank: false)),
            "spokenValue": .optional(.text(240, blank: true)), "ink": ruledInk,
            "trail": .optional(.choice(["none", "from-start", "to-end"])),
            "trailInk": .optional(ruledInk), "limit": .optional(limit), "action": .optional(callService)
        ])
        let caption = Shape.variant("type", [
            "stopper-values": object([
                "type": fixed("stopper-values"), "icon": .optional(symbol),
                "context": .optional(object([
                    "current": .text(240, blank: false), "unknownCurrent": .text(240, blank: false),
                    "setpoints": .text(240, blank: false)
                ]))
            ]),
            "literal": textValue(.text(240, blank: true)),
            "read": textValue(.text(240, blank: true)),
            "expr": textValue(.text(240, blank: true))
        ])
        return object([
            "range": object([
                "min": .number(-9_007_199_254_740_991, 9_007_199_254_740_991, integer: false),
                "max": .number(-9_007_199_254_740_991, 9_007_199_254_740_991, integer: false),
                "step": .number(0.01, 9_007_199_254_740_991, integer: false)
            ]),
            "size": .choice(["page", "modal", "compact"]),
            "commit": .optional(commitPolicy),
            "stoppers": array(stopper, 2, minimum: 1),
            "temperatureCommand": .optional(object(["sourceId": id])),
            "between": .optional(object([
                "rule": .choice(["free", "stop"]), "gap": .optional(.dialOperand)
            ])),
            "reading": .optional(object(["value": .dialOperand, "ink": ruledInk])),
            "bands": .optional(array(object([
                "from": .number(-9_007_199_254_740_991, 9_007_199_254_740_991, integer: false),
                "to": .number(-9_007_199_254_740_991, 9_007_199_254_740_991, integer: false),
                "ink": inkSlot
            ]), 4)),
            "ticks": .optional(object(["every": .number(.leastNormalMagnitude, 9_007_199_254_740_991, integer: false)])),
            "center": object([
                "top": .optional(textValue(.text(240, blank: true))),
                "value": object([
                    "shows": id, "fractionDigits": .number(0, 2, integer: true), "unit": .text(8, blank: true)
                ]),
                "caption": .optional(.either(text: fixed("stoppers"), object: caption))
            ]),
            "dimmedWhen": .optional(predicate),
            "unavailableText": .text(240, blank: false),
            "failureText": .text(240, blank: false),
            "mirrors": .optional(.bool)
        ])
    }()

    static func dialControlNode(_ base: [String: Shape], title: String) -> Shape {
        let extra: [String: Shape] = [
            "type": fixed(title), "props": dialControlProps,
            "action": .optional(Shape.dialCallService), "enabledWhen": .optional(enabledWhen),
            "onDragChange": .optional(dialContinuousAction), "onRelease": .optional(dialContinuousAction),
            "a11y": object([
                "label": textValue(.text(240, blank: false)),
                "value": .optional(textValue(.text(240, blank: true)))
            ])
        ]
        return object(base.merging(extra) { _, next in next })
    }

    /// The closed projection that gives a bedroom provider the canonical bed target dial.
    static func dialBedSideTargetNode(_ base: [String: Shape]) -> Shape {
        object(base.merging([
            "type": fixed("dial-control"),
            "binding": object([
                "projection": fixed("bed-side-target@1"),
                "sourceId": id
            ]),
            "props": object([
                "size": .choice(["page", "modal", "compact"]),
                "stoppers": array(object([
                    "id": fixed("target"),
                    "label": dialBedSideText()
                ]), 1, minimum: 1),
                "scope": bedScope,
                "unavailableText": .text(240, blank: false),
                "failureText": .text(240, blank: false)
            ]),
            "a11y": object(["label": dialBedSideText()])
        ]) { _, next in next })
    }

    /// The closed humidifier projection: fixed provider commands, geometry and copy slots only.
    static func dialHumidifierNumberNode(_ base: [String: Shape], command: String) -> Shape {
        var labels: [String: Shape] = [
            "action": title, "loading": title, "unavailable": title, "failed": title,
            "footnote": .optional(.text(2_000, blank: false)),
            "tankFault": .optional(title), "waterFault": .optional(title)
        ]
        if command == "mist" {
            labels["off"] = title
            labels["sleep"] = title
        } else {
            labels["invalidTarget"] = title
            labels["highTarget"] = title
        }
        return object([
            "id": base["id"]!, "title": base["title"]!, "type": fixed("dial-control"),
            "layout": base["layout"]!,
            "binding": object([
                "projection": fixed("humidifier-number@1"),
                "sourceId": id,
                "command": fixed(command)
            ]),
            "props": object([
                "labels": object(labels),
                "faultFeedback": .optional(.choice(ServerUIRoomDeviceControl.FaultFeedback.allCases.map(\.rawValue))),
                "presentation": .optional(object([
                    "type": .choice(ServerUIRoomDeviceControl.Presentation.allCases.map(\.rawValue))
                ]))
            ])
        ])
    }
}
