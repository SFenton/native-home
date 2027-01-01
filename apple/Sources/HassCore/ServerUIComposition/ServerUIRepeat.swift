import Foundation

// MARK: - Source-backed record identity

/// The source declaration behind a repeat record's `id`, when the flow provably carries an authoritative source key into that field.
///
/// A rendered `id` alone is not identity: a literal, position, display field or computed value may be unique in one answer and name a
/// different source record in the next. This descriptor is made only for the closed live feeds whose source keys the app understands.
public struct ServerUIRepeatRecordIdentity: Equatable, Sendable {
    /// The fixed source whose key the flow preserves.
    public enum Source: Equatable, Sendable {
        case todoItems(entityId: String)
        case weatherForecast(entityId: String, forecastType: ServerUIFlow.ForecastType)
    }

    /// The repeat's provider declaration.
    public let providerId: String
    /// The fixed live source and its authoritative key domain.
    public let source: Source

    /// Reads the source-qualified key projected into the record's canonical `id` field.
    ///
    /// The value is still checked at the boundary because supplied collections and live providers can be malformed independently of
    /// a document's typed shape.
    public func key(in record: JSONValue) -> ServerUIRepeatRecordKey? {
        guard case .object(let fields) = record, let value = fields["id"] else { return nil }
        switch (source, value) {
        case (.todoItems, .string(let text)):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        case (.weatherForecast, .string(let text)):
            guard ServerUIDates.parse(text, utcOffsetMinutes: nil) != nil else { return nil }
        case (.todoItems, _), (.weatherForecast, _):
            return nil
        }
        return .init(identity: self, value: value)
    }
}

/// A source-qualified repeat record key at one moment.
public struct ServerUIRepeatRecordKey: Equatable, Sendable {
    public let identity: ServerUIRepeatRecordIdentity
    public let value: JSONValue

    /// Creates one source-qualified record key.
    public init(identity: ServerUIRepeatRecordIdentity, value: JSONValue) {
        self.identity = identity
        self.value = value
    }
}

// MARK: - Repeat (`sh.repeat@1`)

/// A list drawn from a flow or typed model: one copy of its first child for every record ``providerId`` gives, up to ``limit``
/// (`sh.repeat@1`).
///
/// Inside that child `item` reads a field of the record and `index` its position, checked against the provider's shape when the document
/// compiles. The optional second child is drawn ``placeholderCount`` times while the flow has not answered; it has no record, so only `index`
/// is allowed in it. The five ``Words`` say what shows with no list. The draw is in the app (`UKRepeatView`); this type is what the document says.
public struct ServerUIRepeat: Equatable, Sendable {
    /// The direction the cells run.
    public enum Axis: String, CaseIterable, Sendable { case horizontal, vertical }

    /// A closed, typed list from a model that already owns its state.
    public enum RecordSet: String, CaseIterable, Sendable {
        /// The ordered sentences of the frozen local-day briefing from `home-weather@1`.
        case weatherBriefing = "weather-briefing"
        /// The hourly condition readings from the same forecast store.
        case weatherHourly = "weather-hourly"

        var capability: String {
            switch self {
            case .weatherBriefing: ServerUIModelReads.weatherBriefingReads
            case .weatherHourly: ServerUIModelReads.weatherHourlyRecords
            }
        }

        var itemShape: ServerUIFlowShape {
            switch self {
            case .weatherBriefing: .record(["text": .text])
            case .weatherHourly: .record(["time": .text, "symbol": .text, "temperature": .text, "spoken": .text])
            }
        }
    }

    /// Whether previous and next buttons show on a horizontal paged repeat.
    public enum Buttons: String, CaseIterable, Sendable {
        case never
        /// Only in a window of regular width (an iPad or a wide landscape window).
        case regularWidth = "regular-width"
    }

    /// Opts into the containing window's size class and UIKit's Dynamic Type categories.
    public enum PagingSizing: String, CaseIterable, Sendable { case windowClass = "window-class" }

    /// Places the buttons on the edges of the strip instead of next to the indicator.
    public enum ButtonPlacement: String, CaseIterable, Sendable { case edges }

    /// Optional presentation choices for an authored Repeat, independent of its record source.
    public struct Presentation: Equatable, Sendable {
        /// Present the loading templates as decoration, with one spoken loading label.
        public enum Placeholder: String, CaseIterable, Sendable { case decorative }
        /// A leading-aligned, wrapping footnote instead of the default centered body label.
        public enum MessageStyle: String, CaseIterable, Sendable { case leadingFootnote = "leading-footnote" }
        /// Leave retained records visible without adding an out-of-date footnote.
        public enum Stale: String, CaseIterable, Sendable { case hidden }

        /// The placeholder's presentation; `nil` shows the loading caption and exposes the list normally.
        public var placeholder: Placeholder?
        /// The minimum height in points of each cell, centering its content vertically.
        public var cellMinHeight: Int?
        /// The minimum height in points of a message in place of the list.
        public var messageMinHeight: Int?
        /// The style of a message in place of the list.
        public var messageStyle: MessageStyle?
        /// The retained-data footnote's presentation; `nil` shows the footnote.
        public var stale: Stale?

        public init(placeholder: Placeholder? = nil, cellMinHeight: Int? = nil, messageMinHeight: Int? = nil,
                    messageStyle: MessageStyle? = nil, stale: Stale? = nil) {
            self.placeholder = placeholder
            self.cellMinHeight = cellMinHeight
            self.messageMinHeight = messageMinHeight
            self.messageStyle = messageStyle
            self.stale = stale
        }
    }

    /// How a horizontal repeat is cut into pages: how many cells a page holds in a compact and in a regular-width window (at most 12), the factor
    /// the count is scaled by at each of four text sizes, down to ``minimum`` cells, whether a page indicator and previous and next buttons show,
    /// and the name VoiceOver gives the pager.
    public struct Paging: Equatable, Sendable {
        /// The cells a page holds in a compact and in a regular-width window.
        /// The cells a page holds in a compact window.
        public var compact: Int
        /// The cells a page holds in a regular-width window.
        public var regular: Int
        /// The factor of the count at the default, large, extra large and accessibility text sizes, each no larger than the one before.
        public var scaleByTextSize: [Double]?
        /// The fewest cells a page may shrink to; one when absent.
        public var minimum: Int?
        /// Whether the page indicator shows.
        public var indicator: Bool
        /// Whether previous and next buttons show.
        public var buttons: Buttons
        /// The name VoiceOver gives the pager; the node's title when absent.
        public var label: String?
        /// Absent: use the available width and the original Repeat text scale.
        public var sizing: PagingSizing?
        /// Absent: place buttons in the footer.
        public var buttonPlacement: ButtonPlacement?
        /// Authored accessibility names for the buttons; defaults name their direction.
        public var previousLabel: String?
        public var nextLabel: String?

        /// Creates a paging.
        public init(compact: Int, regular: Int, scaleByTextSize: [Double]? = nil, minimum: Int? = nil, indicator: Bool = false,
                    buttons: Buttons = .never, label: String? = nil, sizing: PagingSizing? = nil, buttonPlacement: ButtonPlacement? = nil,
                    previousLabel: String? = nil, nextLabel: String? = nil) {
            self.compact = compact
            self.regular = regular
            self.scaleByTextSize = scaleByTextSize
            self.minimum = minimum
            self.indicator = indicator
            self.buttons = buttons
            self.label = label
            self.sizing = sizing
            self.buttonPlacement = buttonPlacement
            self.previousLabel = previousLabel
            self.nextLabel = nextLabel
        }

        /// The compact or regular count times the text-size factor, rounded down by default or to the nearest cell for window-class sizing.
        /// The result stays between ``minimum`` (one when absent) and the unscaled count.
        ///
        /// - Parameters:
        ///   - isRegular: Whether the window is regular width.
        ///   - textStep: The text size's step, 0 to 3 (``ServerUIRepeat/textStep(scale:)``).
        public func pageSize(isRegular: Bool, textStep: Int) -> Int {
            let base = isRegular ? regular : compact
            let factor = scaleByTextSize.flatMap { $0.indices.contains(textStep) ? $0[textStep] : nil } ?? 1
            let value = Double(base) * factor
            let scaled = sizing == .windowClass ? Int(value.rounded()) : Int((value + 1e-9).rounded(.down))
            return max(minimum ?? 1, min(base, scaled))
        }
    }

    /// The five words that say what shows with no list: loading, nothing in it, no data, a failed first load, and a kept list that is out of date.
    public struct Words: Equatable, Sendable {
        /// What shows while the flow has not answered and there is no placeholder, and under the placeholders.
        public var loading: String
        /// What shows when the flow answered with no records.
        public var empty: String
        /// What shows when the flow has no data to give (its source is gone).
        public var unavailable: String
        /// What shows when the first run failed.
        public var error: String
        /// The footnote under a kept list that is out of date.
        public var stale: String

        /// Creates the words.
        public init(loading: String, empty: String, unavailable: String, error: String, stale: String) {
            self.loading = loading
            self.empty = empty
            self.unavailable = unavailable
            self.error = error
            self.stale = stale
        }
    }

    /// The most cells a repeat draws, and the most a placeholder draws.
    public static let maximumCells = 100, maximumPlaceholders = 24
    public static let maximumPagedCells = 200
    public struct LoadMore: Equatable, Sendable {
        public var label = "Load More"
        public var loadingLabel = "Loading…"
        public var retryLabel = "Retry"
        public var trigger = "button"
        public init(label: String = "Load More", loadingLabel: String = "Loading…", retryLabel: String = "Retry", trigger: String = "button") {
            self.label = label; self.loadingLabel = loadingLabel; self.retryLabel = retryLabel; self.trigger = trigger
        }
    }
    public var loadMore: LoadMore?
    public var truncatedText: String?
    /// The upper bound of an authored minimum height. Content may grow beyond it.
    public static let maximumMinimumHeight = 320

    /// The node's id, title and layout.
    public let node: ServerUICompositionDocument.Node
    /// The source: a records pipeline, or the model named by `recordSet`.
    public var providerId: String
    /// The model record set, or `nil` for a records pipeline.
    public var recordSet: RecordSet?
    /// The direction the cells run.
    public var axis: Axis
    /// The points between cells.
    public var spacing: ServerUICompositionDocument.Space
    /// The most cells drawn, from 1 to 100.
    public var limit: Int
    /// How a horizontal repeat is cut into pages, or `nil` for a plain row.
    public var paging: Paging?
    /// How many copies of the placeholder draw while the flow has not answered, or `nil` for none.
    public var placeholderCount: Int?
    /// The words for loading, empty, unavailable, failed and stale.
    public var words: Words
    /// Optional display settings for cells and feedback.
    public var presentation: Presentation
    /// The template (the first child) and, when ``placeholderCount`` is set, the placeholder (the second).
    public var children: [ServerUICompositionDocument.Component]
    public var collection: ServerUIRepeatCollection?

    /// The component drawn once for each record.
    public var template: ServerUICompositionDocument.Component? { children.first }
    /// The component drawn in place of a record while the flow has not answered.
    public var placeholder: ServerUICompositionDocument.Component? { placeholderCount != nil && children.count > 1 ? children[1] : nil }
    public var sectionHeader: ServerUICompositionDocument.Component? {
        guard collection?.sections?.header == true else { return nil }
        let index = placeholderCount == nil ? 1 : 2
        return children.indices.contains(index) ? children[index] : nil
    }
    public static func childRole(props: JSONValue, index: Int) -> String? {
        if index == 0 { return "cell" }
        if props["placeholder"] != nil, index == 1 { return "placeholder" }
        if props["sections"]?["header"] == .bool(true), index == (props["placeholder"] == nil ? 1 : 2) { return "header" }
        return nil
    }

    /// Creates a repeat.
    public init(node: ServerUICompositionDocument.Node, providerId: String, axis: Axis, spacing: ServerUICompositionDocument.Space, limit: Int = maximumCells,
                paging: Paging? = nil, placeholderCount: Int? = nil, words: Words, children: [ServerUICompositionDocument.Component],
                recordSet: RecordSet? = nil, presentation: Presentation = .init()) {
        self.node = node
        self.providerId = providerId
        self.recordSet = recordSet
        self.axis = axis
        self.spacing = spacing
        self.limit = limit
        self.paging = paging
        self.placeholderCount = placeholderCount
        self.words = words
        self.presentation = presentation
        self.children = children
    }

    /// The text size's step, 0 to 3, from how much larger than the default the body text is drawn (`scale` 1 is the default size): the app's
    /// default, then large, extra large and the accessibility sizes. It is the step the Studio's preview takes from its own scale.
    public static func textStep(scale: Double) -> Int { scale < 1.1 ? 0 : scale < 1.25 ? 1 : scale < 1.4 ? 2 : 3 }
}

// MARK: - Admitted identity provenance

public extension ServerUIFlow {
    /// The repeat identity this records flow proves by carrying one authoritative live-source field directly into its `id`.
    ///
    /// Only operations that preserve source records are admitted. Grouping, flattening, unsupported maps and writes to the tracked
    /// field all make the result indeterminate rather than guessing from uniqueness in the current answer.
    func repeatRecordIdentity(providerId: String) -> ServerUIRepeatRecordIdentity? {
        guard givesRecords, case .subscription(let feed) = request else { return nil }
        let listPath: [String]
        let keyPath: [String]
        let source: ServerUIRepeatRecordIdentity.Source
        switch feed {
        case .todoItems(let entityId):
            listPath = ["items"]
            keyPath = ["uid"]
            source = .todoItems(entityId: entityId)
        case .weatherForecast(let entityId, let forecastType):
            listPath = ["forecast"]
            keyPath = ["datetime"]
            source = .weatherForecast(entityId: entityId, forecastType: forecastType)
        }

        var path = ["id"]
        var selectedList: [String]?
        for step in steps.reversed() {
            switch step.operation {
            case .get(let selected):
                guard selectedList == nil else { return nil }
                selectedList = selected
            case .filter, .sort, .limit, .unique:
                break
            case .map(let fields):
                guard path.count == 1, let expression = fields[path[0]],
                      case .item(let previous) = expression, !previous.isEmpty else { return nil }
                path = previous
            case .default(let written, _):
                guard !Self.pathsIntersect(path, written) else { return nil }
            case .runningSum(_, let written, _):
                guard !Self.pathsIntersect(path, [written]) else { return nil }
            case .annotate(let fields):
                guard !fields.keys.contains(where: { Self.pathsIntersect(path, [$0]) }) else { return nil }
            case .selectKey, .group, .count, .sum, .first, .flatten, .min, .max, .average:
                return nil
            }
        }
        guard selectedList == listPath, path == keyPath else { return nil }
        return .init(providerId: providerId, source: source)
    }

    private static func pathsIntersect(_ a: [String], _ b: [String]) -> Bool {
        a.starts(with: b) || b.starts(with: a)
    }
}

// MARK: - Keyed updates

/// What changed between two answers of a records flow, with a cell keyed by its position: the cells whose record differs, the cells that are new
/// and the cells that are gone. A change to one record is one entry in ``changed``, so one cell updates in place and the rest are not touched.
public struct ServerUIRepeatDiff: Equatable, Sendable {
    /// The positions that held a record before and hold a different one now.
    public let changed: [Int]
    /// The positions that are new.
    public let added: Range<Int>
    /// The positions that are gone.
    public let removed: Range<Int>

    /// Whether nothing changed.
    public var isEmpty: Bool { changed.isEmpty && added.isEmpty && removed.isEmpty }

    /// The difference from `old` to `new`, both cut to `limit` cells first (the cells a repeat draws).
    public static func between(_ old: [JSONValue], _ new: [JSONValue], limit: Int = ServerUIRepeat.maximumCells) -> Self {
        let before = old.prefix(limit), after = new.prefix(limit)
        let shared = min(before.count, after.count)
        let changed = (0..<shared).filter { before[$0] != after[$0] }
        return Self(changed: changed, added: shared..<max(shared, after.count), removed: shared..<max(shared, before.count))
    }
}

// MARK: - What a repeat draws

/// What a repeat draws for where its flow stands: its template for each record, its placeholder while the flow has not answered, or one of
/// the five words. It is the Studio's choice case by case (`RepeatBody`), so the page and the Studio agree on what shows.
public struct ServerUIRepeatPlan: Equatable, Sendable {
    /// What fills the repeat.
    public enum Body: Equatable, Sendable {
        /// The template, once for each of this many records.
        case cells(Int)
        /// The placeholder, this many times, with the loading word under it.
        case placeholders(Int)
        /// A word alone: nothing to draw.
        case word(Word)
    }

    /// The words that stand where a list would be.
    public enum Word: String, Equatable, Sendable { case loading, empty, unavailable, error }

    /// What fills the repeat.
    public let body: Body
    /// Whether the kept list is out of date (the flow failed or lost its source after it answered), so the stale footnote shows under it.
    public let isStale: Bool

    /// Chooses what to draw.
    ///
    /// - Parameters:
    ///   - phase: Where the records flow stands; `nil` when the document names no collection for it (drawn as loading).
    ///   - recordCount: How many records it last gave.
    ///   - limit: The repeat's limit.
    ///   - placeholderCount: How many placeholders draw while loading, or `nil` for none.
    public static func make(phase: ServerUIRowCollection.Phase?, recordCount: Int, limit: Int, placeholderCount: Int?) -> Self {
        let shown = min(recordCount, max(0, limit))
        if shown > 0 { return Self(body: .cells(shown), isStale: phase == .stale || phase == .failed || phase == .unavailable) }
        switch phase {
        case .ready, .stale: return Self(body: .word(.empty), isStale: false)
        case .failed: return Self(body: .word(.error), isStale: false)
        case .unavailable: return Self(body: .word(.unavailable), isStale: false)
        case .loading, nil:
            if let count = placeholderCount, count > 0 {
                return Self(body: .placeholders(min(count, ServerUIRepeat.maximumPlaceholders)), isStale: false)
            }
            return Self(body: .word(.loading), isStale: false)
        }
    }

    /// The document's words for a state.
    public func text(_ word: Word, in words: ServerUIRepeat.Words) -> String {
        switch word {
        case .loading: words.loading
        case .empty: words.empty
        case .unavailable: words.unavailable
        case .error: words.error
        }
    }
}
