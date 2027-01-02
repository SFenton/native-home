import Foundation

/// The authored families a media remote device tile can draw.
public enum ServerUIRemoteFamily: String, CaseIterable, Sendable {
    case air, appliance, fan, laundry, light, media, power, vent
    case cooking = "grill", cleaning = "vacuum", scheduledLight = "wake-light"
}

public extension ServerUICompositionDocument {
    struct ViewerPersonalization: Equatable, Sendable {
        public let residentId: String
        public let ownTitle: String
        public let otherTitle: String
    }
}
