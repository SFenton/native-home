import Foundation

// MARK: - Bed-side dial projection

/// The closed authored surface for a bed-side provider's canonical target dial.
public struct ServerUIDialBedSideTarget: Equatable, Sendable {
    public struct Stopper: Equatable, Sendable {
        public let id: String
        public let label: String
    }

    public let node: ServerUICompositionDocument.Node
    public let sourceId: String
    public let size: ServerUIDialControl.Size
    public let stoppers: [Stopper]
    public let scope: ServerUIBedroomControl.Scope
    public let unavailableText: String
    public let failureText: String
    public let accessibilityLabel: String
}
