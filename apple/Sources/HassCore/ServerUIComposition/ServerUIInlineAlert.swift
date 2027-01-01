import Foundation

/// A condition-driven, generic inline notice.
public struct ServerUIInlineAlert: Equatable, Sendable {
    public enum Severity: String, Sendable { case info, warning, error }
    public let node: ServerUICompositionDocument.Node
    public let severity: ServerUIConditional<Severity>
    public let title: ServerUICompositionDocument.StringValue?
    public let message: ServerUICompositionDocument.StringValue
    public let icon: ServerUICompositionDocument.Symbol?
    public let action: ServerUICompositionDocument.Action?
    public let actionLabel: String?
}
