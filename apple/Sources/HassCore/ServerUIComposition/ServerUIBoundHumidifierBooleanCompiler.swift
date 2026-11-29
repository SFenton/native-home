import Foundation

// MARK: - Bound humidifier boolean compilation

extension ServerUICompositionCompiler {
    /// Compiles closed boolean projections onto the existing humidifier atom.
    mutating func boundHumidifierBoolean(
        _ c: Cursor,
        node: D.Node
    ) throws -> ServerUIBoundHumidifierBoolean {
        require("bound-control")
        require("bound-humidifier-boolean")
        require("bindings")
        require("humidifier")
        let binding = try c.field("binding")
        let command: ServerUIBoundHumidifierBoolean.Command = try binding.e("command")
        if command == .scheduling {
            require("humidifier-scheduling")
            require("bound-humidifier-scheduling")
        }
        let props = try c.field("props")
        let labels = try props.field("labels")
        let faultFeedback: ServerUIRoomDeviceControl.FaultFeedback? =
            try props.value["faultFeedback"] == nil ? nil : props.e("faultFeedback")
        if faultFeedback != nil { require("humidifier-fault-notice") }
        if faultFeedback == nil {
            for field in ["tankFault", "waterFault"] where labels.value[field] == nil {
                add(.missingRequired, labels.path(field))
            }
        }
        let presentation: ServerUIRoomDeviceControl.Presentation?
        if props.value["presentation"] != nil {
            require("room-device-presentation")
            let field = try props.field("presentation")
            let value: ServerUIRoomDeviceControl.Presentation = try field.e("type")
            if command != .power || value != .capsule {
                add(.invalidCombination, field.path("type"))
            }
            presentation = value
        } else {
            presentation = nil
        }
        let control = try ServerUIBoundHumidifierBoolean(
            node: node,
            sourceId: binding.s("sourceId"),
            command: command,
            icon: presentation == .capsule
                ? .init(name: "power", rendering: .canonical, unavailable: .fallback)
                : symbol(c.field("icon")),
            labels: .init(
                loading: labels.s("loading"),
                unavailable: labels.s("unavailable"),
                failed: labels.s("failed"),
                tankFault: labels.optionalString("tankFault"),
                waterFault: labels.optionalString("waterFault"),
                on: labels.optionalString("on"),
                off: labels.optionalString("off")),
            presentation: presentation,
            faultFeedback: faultFeedback)
        addDeviceReference(control.roomDeviceControl, at: c.pointer)
        return control
    }
}
