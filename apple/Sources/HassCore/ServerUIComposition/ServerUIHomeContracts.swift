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

    /// One shared forecast model can feed any number of independently authored panels.
    struct HomeWeather: Equatable, Sendable {
        public let weatherEntityId: String
        public let sunEntityId: String?
        public let airQualityEntityId: String?
    }
    struct WeatherPanel: Equatable, Sendable {
        public let node: Node
        public let sourceId: String
        public let panel: Panel
        public let modes: [Mode]
        public let initialMode: Mode
        public let highlights: [Highlight]
        public let compactHours: Int
        public let regularHours: Int
        public let labels: Labels
        public let action: Action?

        /// The authored panel choices.
        public enum Panel: String, Sendable { case summary, hero, briefing, hourly, daily, highlights }
        /// The authored mode choices.
        public enum Mode: String, Sendable { case condition, precipitation, wind }
        /// The highlight type.
        public typealias Highlight = WeatherHighlights.PanelItem
        /// The authored labels.
        public struct Labels: Equatable, Sendable {
            public let loading: String
            public let empty: String
            public let stale: String
            public let error: String
            public let open: String
        }
    }
}
