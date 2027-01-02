import Foundation

/// Generic activity colours. Custom colours are lifted against the card's black ground.
public enum ActivityTint: Codable, Hashable, Sendable {
    case engine, neutral, teal, cyan, blue, purple, pink, green, orange, yellow
    case custom(String)

    public static let names = ["engine", "neutral", "teal", "cyan", "blue", "purple", "pink", "green", "orange", "yellow"]
    public var rawValue: String {
        switch self {
        case .engine: "engine"; case .neutral: "neutral"; case .teal: "teal"; case .cyan: "cyan"; case .blue: "blue"
        case .purple: "purple"; case .pink: "pink"; case .green: "green"; case .orange: "orange"; case .yellow: "yellow"
        case .custom(let value): value
        }
    }
    public init?(_ raw: String) {
        switch raw {
        case "engine": self = .engine; case "neutral": self = .neutral; case "teal": self = .teal
        case "cyan": self = .cyan; case "blue": self = .blue; case "purple": self = .purple
        case "pink": self = .pink; case "green": self = .green; case "orange": self = .orange; case "yellow": self = .yellow
        default:
            guard raw.range(of: #"^#[0-9A-Fa-f]{6}$"#, options: .regularExpression) == raw.startIndex..<raw.endIndex else { return nil }
            self = .custom(raw)
        }
    }
    public init(rawValue: String) { self = Self(rawValue) ?? .neutral }
    public init(from decoder: any Decoder) throws { self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: any Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    public var rgb: (Double, Double, Double) {
        switch self {
        case .neutral, .engine: return (0x8E, 0x8E, 0x93)
        case .teal: return (0x2F, 0xD3, 0xC1); case .cyan: return (0x3F, 0xC6, 0xD2)
        case .blue: return (0x4C, 0xC9, 0xF0); case .purple: return (0xC8, 0x8C, 0xFA)
        case .pink: return (0xFF, 0x7A, 0xA8); case .green: return (0x5B, 0xD1, 0x6A)
        case .orange: return (0xFF, 0x8A, 0x4C); case .yellow: return (0xFF, 0xD6, 0x0A)
        case .custom(let raw):
            let hex = Array(raw.dropFirst()); func byte(_ i: Int) -> Int { Int(String(hex[i...i+1]), radix: 16) ?? 0 }
            let base = (byte(0), byte(2), byte(4)); var mix = 0.0
            while mix < 1 {
                let rgb = (Double(base.0) + (255 - Double(base.0)) * mix, Double(base.1) + (255 - Double(base.1)) * mix, Double(base.2) + (255 - Double(base.2)) * mix)
                if Self.contrast(rgb) >= 4.5 { return rgb }
                mix += 0.01
            }
            return (255, 255, 255)
        }
    }
    private static func contrast(_ rgb: (Double, Double, Double)) -> Double {
        func linear(_ value: Double) -> Double { let x = value / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return (0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2) + 0.05) / 0.05
    }
    public var hex: String {
        let value = rgb
        return String(format: "#%02X%02X%02X", Int(value.0.rounded()), Int(value.1.rounded()), Int(value.2.rounded()))
    }
}
