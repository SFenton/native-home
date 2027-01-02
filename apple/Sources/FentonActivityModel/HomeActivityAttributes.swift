import Foundation
#if os(iOS)
import ActivityKit
#endif

/// A job's static attributes (`.agents/platforms/apple/live-activities.md` §3). The Swift type name is the wire
/// `attributes-type` (`HomeActivityAttributes`), and a push-to-start token is per type, so renaming it orphans every
/// token already registered. One activity carries one job (a fan timer, the dishwasher, one vacuum room); its tag is
/// `job.<id>`.
public struct HomeActivityAttributes: Codable, Hashable, Sendable {
    /// The prefix of a per-job tag (`job.fan.demo_fan`).
    public static let jobTagPrefix = "job."
    /// The `attributes-type` the relay sends.
    public static let wireName = "HomeActivityAttributes"
    /// An activity lasts 8 hours at most (the system ends it, then keeps it on the Lock Screen for up to 4 more).
    public static let maxLifetime: TimeInterval = 8 * 3600
    /// `title` at most.
    public static let maxTitleLength = 32

    /// `job.<id>`, for example `job.vacuum.demo_vacuum_1`. It is also the `tag` Home Assistant's `mobile_app` keys the
    /// update token by.
    public var tag: String
    /// The device ("Main Floor Vacuum"). It never changes for the life of the activity.
    public var title: String
    /// A glyph id from the app's own set (``ActivitySymbol``), not an SF Symbol name.
    public var symbol: String
    /// A `ColorFamily` raw value (`air`, `cleaning`, `water`).
    public var tint: String

    /// Creates attributes.
    public init(tag: String = "job.custom", title: String? = nil,
                symbol: String = "circle.dashed", tint: String = "neutral") {
        self.tag = tag
        self.title = title ?? tag
        self.symbol = symbol
        self.tint = tint
    }

    /// Attributes decode with defaults so a Phase 1 push that sends only `tag`, `title` and `kind` still starts an activity.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let tag = try container.decodeIfPresent(String.self, forKey: .tag), tag.hasPrefix(Self.jobTagPrefix), tag.range(of: #"^job\.[A-Za-z0-9][A-Za-z0-9_.-]{0,79}$"#, options: .regularExpression) == tag.startIndex..<tag.endIndex else { throw DecodingError.keyNotFound(CodingKeys.tag, .init(codingPath: decoder.codingPath, debugDescription: "Invalid activity tag")) }; self.tag = tag
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? tag
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.utf16.count <= Self.maxTitleLength, !title.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw DecodingError.dataCorruptedError(forKey: .title, in: container, debugDescription: "Invalid activity title") }
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol) ?? ActivitySymbol.fallback
        tint = try container.decodeIfPresent(String.self, forKey: .tint) ?? "neutral"
    }

    private enum CodingKeys: String, CodingKey { case tag, title, symbol, tint }


    /// The job id the engine's control map is keyed by: the tag without `job.` (`fan.demo_fan`).
    public var jobID: String { Self.jobID(forTag: tag) }

    /// The job id for a tag: `job.fan.demo_fan` is `fan.demo_fan`; any other tag is its own id.
    public static func jobID(forTag tag: String) -> String {
        tag.hasPrefix(jobTagPrefix) ? String(tag.dropFirst(jobTagPrefix.count)) : tag
    }

    /// The attributes trimmed to the wire budget (``maxTitleLength``).
    public func fitted() -> HomeActivityAttributes {
        var copy = self
        copy.title = HomeActivityState.truncated(title, to: Self.maxTitleLength)
        return copy
    }
}

#if os(iOS)
extension HomeActivityAttributes: ActivityAttributes {
    public typealias ContentState = HomeActivityState
}
#endif
