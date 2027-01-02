import Foundation

/// Closed atmospheric presets; order is the shader's public `kind` index.
public enum ServerUIScenePreset: String, CaseIterable, Sendable {
    case sunny, night, clouds, fog, rain, storm, snow, wind, exceptional, neutral

    public var kind: Int32 { Int32(Self.allCases.firstIndex(of: self)!) }

    public static func resolve(_ result: ServerUIReadResult, previous: Self? = nil) -> Self {
        switch result {
        case .loading: previous ?? .neutral
        case .unavailable: .neutral
        case .value(.string(let value)): Self(rawValue: value) ?? .neutral
        case .value: .neutral
        }
    }
}
