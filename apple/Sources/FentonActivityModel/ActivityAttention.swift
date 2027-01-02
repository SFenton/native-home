import Foundation

/// Wire-authored attention; only severity has application semantics.
public struct ActivityAttention: Codable, Hashable, Sendable {
    public enum Severity: String, Codable, Hashable, Sendable {
        case critical, warning
        public init(from decoder: any Decoder) throws { self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .warning }
        public var islandLabel: String { self == .critical ? "Needs help" : "Attention" }
        public var stateLabel: String { self == .critical ? "Needs help" : "Needs attention" }
        public var spokenPhrase: String { self == .critical ? "needs help" : "needs attention" }
    }
    public static let maxTitleLength = 40
    public static let maxMessageLength = 90
    public static let maxChipLength = 20
    public static let maxChips = 1
    public var severity: Severity
    public var symbol: String
    public var title: String
    public var message: String
    public var chips: [String]
    public init(severity: Severity, symbol: String, title: String, message: String, chips: [String] = []) {
        self.severity = severity; self.symbol = symbol; self.title = title; self.message = message; self.chips = chips
    }
    private enum CodingKeys: String, CodingKey { case severity, symbol, title, message, chips }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        severity = try c.decodeIfPresent(Severity.self, forKey: .severity) ?? .warning
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ActivitySymbol.attentionFallback
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        chips = try c.decodeIfPresent([String].self, forKey: .chips) ?? []
    }
}
