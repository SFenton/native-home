import Foundation

extension ServerUICompositionShape {
    static let commitPolicy: Shape = .either(text: fixed("release"), object: .variant("mode", [
        "live": object([
            "mode": fixed("live"), "intervalMs": .number(100, 2000, integer: true),
            "every": .optional(.choice(["step", "detent"])),
            "minDelta": .optional(.rangedNumber(Double.leastNonzeroMagnitude, 1_000_000, integer: false))
        ]),
        "settle": object(["mode": fixed("settle"), "quietMs": .number(150, 3000, integer: true)])
    ]))

    private static func continuousSlot(_ call: Shape) -> Shape {
        let local = ["string": object(["type": fixed("string"), "value": .text(16_384, blank: true)]),
                     "boolean": object(["type": fixed("boolean"), "value": .bool]),
                     "number": object(["type": fixed("number"), "value": .number(-1_000_000, 1_000_000, integer: false)]),
                     "control": object(["type": fixed("control"), "stopper": .optional(id)])]
        let plain = ["call-service": call,
                     "set-local": object(["type": fixed("set-local"), "stateId": id, "value": .variant("type", local)])]
        let choice = Shape.variant("type", plain.merging(["none": object(["type": fixed("none")])]) { _, next in next })
        let rule = object(["type": fixed("conditional"),
                           "cases": array(object(["when": .predicate, "then": .variant("type", plain)]), 16, minimum: 1),
                           "otherwise": choice])
        return .closedVariant("type", plain.merging(["conditional": .collapsed(rule)]) { _, next in next })
    }
    static let continuousAction: Shape = continuousSlot(.callService)
    static let dialContinuousAction: Shape = continuousSlot(.dialCallService)
}
