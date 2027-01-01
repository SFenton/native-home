import HassCore
import HassDesign

/// Shared status tone for a sprinkler controller.
struct SprinklerControllerSheet {
    static func tone(_ snapshot: SprinklerSnapshot) -> StatusPill.Tone {
        switch snapshot.status {
        case .unavailable: .unavailable
        case .fault: .danger
        case .watering: .active
        case .ready: snapshot.mode == "off" ? .warning : .ok
        }
    }
}
