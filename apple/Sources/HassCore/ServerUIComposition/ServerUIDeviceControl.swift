import Foundation

// MARK: - Canonical sprinkler atoms

/// Domain gestures only. Generic rows, tabs, routing and editor hosts remain shell-owned.
public struct ServerUIDeviceControl: Equatable, Sendable {
    /// The authored domain choices.
    public enum Domain: String, Sendable { case sprinkler }
    /// The authored kind choices.
    public enum Kind: String, CaseIterable, Sendable {
        case card, status, zone, program, rainDelay = "rain-delay", smartWatering = "smart-watering", stop
        case duration, presets, start, days, times, budget, apply, reload
        case programEnabled = "program-enabled", startProgram = "start-program", waterBlocker = "water-blocker"
    }
    public let node: ServerUICompositionDocument.Node
    public let domain: Domain
    public let sourceId: String
    public let kind: Kind
    public let zone: Int?
    public let action: ServerUICompositionDocument.Action?
}

extension ServerUICompositionShape {
    static func deviceControlNode(base: [String: Shape], domain: ServerUIDeviceControl.Domain) -> Shape {
        let kinds: [ServerUIDeviceControl.Kind] = [.card, .status, .zone, .program, .rainDelay, .smartWatering, .stop, .duration, .presets,
               .start, .days, .times, .budget, .apply, .reload, .programEnabled, .startProgram, .waterBlocker]
        var variants: [String: Shape] = [:]
        for kind in kinds {
            var fields: [String: Shape] = ["sourceId": id, "kind": fixed(kind.rawValue)]
            if [.zone, .program, .duration, .presets, .start, .days, .times, .budget, .apply, .reload, .programEnabled, .startProgram].contains(kind) {
                fields["zone"] = .number(0, 31, integer: true)
            }
            if [.card, .zone, .program].contains(kind) { fields["action"] = action }
            variants[kind.rawValue] = object(fields)
        }
        return object(base.merging(["type": fixed("sprinkler-control"),
                                    "props": .variant("kind", variants)]) { _, new in new })
    }
}
