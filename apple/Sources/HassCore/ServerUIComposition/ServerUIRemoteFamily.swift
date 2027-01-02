import Foundation

/// The authored families a media remote device tile can draw.
public enum ServerUIRemoteFamily: String, CaseIterable, Sendable {
    case air, appliance, fan, grill, laundry, light, media, power, vacuum, vent
    case wakeLight = "wake-light"
}

public extension ServerUICompositionDocument {
    struct ViewerPersonalization: Equatable, Sendable {
        public let residentId: String
        public let ownTitle: String
        public let otherTitle: String
    }
}
