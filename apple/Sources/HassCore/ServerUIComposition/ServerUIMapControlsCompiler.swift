import Foundation

extension ServerUICompositionCompiler {
    mutating func surfaceControls(_ props: Cursor, panZoomEnabled: Bool, zonesEnabled: Bool) throws -> [ServerUIMapControlGroup] {
        guard props.value["controls"] != nil else { return [] }
        require("surface-controls")
        var corners = Set<MapControlCorner>(), ids = Set<String>(), groups: [ServerUIMapControlGroup] = []
        for group in try props.field("controls").array() {
            let corner: MapControlCorner = try group.e("corner")
            if !corners.insert(corner).inserted { add(.duplicateID, group.path("corner")) }
            var buttons: [ServerUIMapControlButton] = []
            for item in try group.field("buttons").array() {
                let id = try item.s("id")
                if !ids.insert(id).inserted { add(.duplicateID, item.path("id")) }
                let c = try item.field("action")
                let value: ServerUIMapControlAction
                if try c.s("type") == "surface" {
                    let command: ServerUIPictureSurface.SurfaceCommand = try c.e("command")
                    if [.resetView, .zoomIn, .zoomOut].contains(command) && !panZoomEnabled || [.toggleDraw, .clearZones].contains(command) && !zonesEnabled { add(.invalidCombination, c.path("command")) }
                    value = .surface(command)
                } else {
                    let intent = try action(c)
                    if case .present(_, _, let ifPresented) = intent, ifPresented != .reject { add(.invalidCombination, c.pointer) }
                    value = .perform(intent)
                }
                let intent: ServerUICompositionDocument.Action = { if case .perform(let action) = value { return action }; return .back }()
                let look = try disc(item, id: id, action: intent)
                buttons.append(.init(id: id, hint: try item.optionalString("hint"), action: value, look: look))
            }
            groups.append(try .init(corner: corner, axis: group.e("axis"), buttons: buttons))
        }
        if groups.flatMap(\.buttons).count > 8 { add(.limitExceeded, props.path("controls")) }
        return groups
    }
}
