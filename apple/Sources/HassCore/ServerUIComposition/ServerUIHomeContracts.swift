import Foundation

// MARK: - Home domain contracts

public extension ServerUICompositionDocument {
    /// Explicit entity membership, never a lookup of the active house's rooms.


    /// Presentation states are authored independently of the projection's native formatting.



    enum Announcement: String, Sendable { case none, valueChange = "value-change" }
    struct StatusRail: Equatable, Sendable {
        public let node: Node
        public internal(set) var children: [Component]
    }

}
