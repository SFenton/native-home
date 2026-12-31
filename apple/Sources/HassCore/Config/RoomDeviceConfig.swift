import Foundation

// MARK: - Bathroom fans

/// One bathroom fan: a switch with an automation lock and an off timer, all driven through one script
/// (web `BathroomFanConfig`, `ha-sfenton-react-dash@9ac2a46:src/constants/bathroomFans.ts`).
public struct BathroomFanConfig: Hashable, Sendable, Identifiable, Codable {
    public var id: String
    /// The room, used in the sheet title ("Guest Bathroom Fan").
    public var roomTitle: String
    /// `input_boolean` on while the timer's auto-unlock is set.
    public var autoUnlockEntityId: String
    /// `input_datetime` holding when the timer ends.
    public var deadlineEntityId: String
    /// `input_boolean` on while the automation lock holds the fan.
    public var lockEntityId: String
    /// `input_boolean` on while a timer is pending.
    public var pendingEntityId: String
    /// The fan's switch.
    public var powerEntityId: String
    /// The `script.<name>` every command goes through.
    public var scriptService: String
    /// The `timer` entity the script runs (read-only here).
    public var timerEntityId: String

    /// Creates a fan.
    public init(id: String, roomTitle: String, autoUnlockEntityId: String, deadlineEntityId: String, lockEntityId: String,
                pendingEntityId: String, powerEntityId: String, scriptService: String, timerEntityId: String) {
        self.id = id
        self.roomTitle = roomTitle
        self.autoUnlockEntityId = autoUnlockEntityId
        self.deadlineEntityId = deadlineEntityId
        self.lockEntityId = lockEntityId
        self.pendingEntityId = pendingEntityId
        self.powerEntityId = powerEntityId
        self.scriptService = scriptService
        self.timerEntityId = timerEntityId
    }

    /// The four entities the controls show optimistically.
    public var optimisticEntityIds: [String] { [powerEntityId, lockEntityId, pendingEntityId, autoUnlockEntityId] }
}

public extension BathroomFanConfig {


    /// Every fan: the server's document.
    static var all: [BathroomFanConfig] { HouseConfigSource.active.read { $0.roomDevices.bathroomFans } ?? [] }

    /// The fan whose switch is `entityId` (web `bathroomFanForPowerEntity`).
    static func forPowerEntity(_ entityId: String) -> BathroomFanConfig? {
        all.first { $0.powerEntityId == entityId }
    }
}

// MARK: - Grill

/// The Traeger grill sheet (web `GrillModalContent.tsx`).
public struct GrillConfig: Hashable, Sendable, Codable {
    /// One detail card.
    public struct Detail: Hashable, Sendable, Identifiable, Codable {
        public var title: String
        public var entityId: String
        public var icon: String
        public var id: String { entityId }
        /// Switches can be tapped; sensors only show their value.
        public var isSwitch: Bool { entityId.hasPrefix("switch.") }
    }

    public var title: String
    /// The room, shown before the title in the sheet ("Back Deck: Patio Grill").
    public var roomTitle: String
    public var stateEntityId: String
    public var details: [Detail]

    /// Patio Grill (`GRILL_DETAILS`): the server's first grill.
    public static var bearGrills: GrillConfig { HouseConfigSource.active.read { $0.roomDevices.grills.first }.flatMap { $0 } ?? GrillConfig(title: "", roomTitle: "", stateEntityId: "", details: []) }
}
