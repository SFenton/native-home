import Foundation

// MARK: - Ingested capabilities

/// Capabilities the app ships while ingesting the Studio's pending set, one array per lane.
///
/// Each lane appends ids only to its own array, so lanes do not collide in one list. A capability that moves here
/// must also leave `capabilities.pending.json`, move its `pending-*` corpus cases to `accept/`, and be regenerated
/// into `capabilities.json` (`FENTON_REGEN_CAPABILITIES=1 swift test --filter ServerUIContractCorpusTests`).
public enum ServerUIIngestedCapabilities {
    public static let continuousCommit = ["sh.continuous-commit@1"]
    public static let continuousFollow = [ServerUICapability.continuousFollow]
    /// Generic grammar: conditions, operands, overlays and tile look (lane L1a), then list reads and the raw state (lane `ni-grammar2`),
    /// then the five generic parts (lane `ni-parts`): options read from an entity, tile button rules, a grid's least columns, a toggle
    /// row's parts and the check face.
    ///
    /// `sh.pipeline-operands@1` is listed with the flow lane (``flow``): the fixed-digit and title-case formats of `ni-grammar2` need it.
    public static let grammar: [String] = [
        "sh.conditions@1", "sh.app-state@1", "sh.home-status-counts@1", "sh.list-read@1", "sh.raw-state@1",
        "sh.bound-options-read@1", "sh.tile-disc-rules@1", "sh.grid-min-columns@1", "sh.bound-row-parts@1", "sh.check-face@1",
        "sh.room-device-expressions@1",
    ]
    /// Components: component references, authored form and collection presentation, and a form field's authored
    /// initial value and choice options (`sh.form-field-values@1`).
    public static let components: [String] = [
        "sh.collection-list-appearance@1", "sh.component-ref@1", "sh.component-values@1", "sh.form-presentation@1", "sh.form-field-values@1"
    ]
    /// Layout: tab blocks, fallbacks and status counts (lane L3).
    public static let layout: [String] = [
        "sh.tab-blocks@1", "sh.tab-bar@1", "sh.tab-fallback@1", "sh.overlay@1", "sh.tile-parts@1", "sh.tile-look@1", "sh.badges@1"
    ]
    /// Rules: action rules, confirm and enabled conditions (lane L1b).
    public static let rules: [String] = [
        "sh.rules@1", "sh.enabled-when@1", "sh.confirm-when@1", "sh.action-rules@1",
    ]
    /// Flow: pipelines, the operands only a flow has, and the parts of a list a flow feeds (lane L4).
    public static let flow: [String] = ["sh.pipeline@1", "sh.pipeline-operands@1", "sh.list-parts@1"]

    /// The words text case and the light and dark colour pair (lane `ni-tc4`).
    ///
    /// `words` needs only `sh.text-case-words@1`, so it decodes whether or not `sh.pipeline-operands@1` is listed; a `words` format inside a
    /// flow also needs this id, which the flow lane keeps when it takes the flow.
    public static let appearance: [String] = ["sh.text-case-words@1", "sh.solid-appearance@1"]

    /// Per-state fills and hidden words on state styles (lane L5a).
    public static let styleFills: [String] = ["sh.state-style-fills@1"]

    /// A state tile's icon and button icon colours, its fit in a taller cell, and the ink of a state line on a fill (lane `ni-tc5`).
    public static let tileInk: [String] = ["sh.tile-ink@1"]

    /// The off remainder and disabled ground of a state tile.
    public static let tileGround = ["sh.tile-ground@1"]

    /// A state tile whose body runs one of its buttons, whose button holds the in-progress look, and whose title follows the viewer.
    public static let tileBody = ["sh.tile-body@1"]

    /// A state style rule's icon colour (`glyphTint`), drawn where a tile's own `glyphTint` draws.
    public static let styleGlyphTint: [String] = ["sh.state-style-glyph-tint@1"]

    /// A picture's flip and corner buttons, and a sheet's Weather ground, forecast mode lifetime, subtitle and grouped reveal.
    public static let surface: [String] = [
        "sh.surface-orientation@1", "sh.surface-controls@1", "sh.surface-ground@1", "sh.weather-mode-scope@1",
        "sh.sheet-subtitle@1", "sh.sheet-reveal@1"
    ]

    /// The style parts (lane `ni-wgstyle`): a text's font, ink, lines, alignment and ticker with the `rgba` colour, the `stack` and `shape` nodes, the
    /// `symbol` node, and a symbol and a hint on the options of a segmented choice.
    public static let styleParts: [String] = [
        "sh.text-style@1", "sh.stack@1", "sh.symbol-part@1", "sh.choice-icons@1", "sh.ink-rules@1", "sh.symbol-disc@1",
        "sh.stack-background-action@1", "sh.text-ticker-wrap@1"
    ]

    /// The repeat and the flow extras (lane `ni-wgflow`): a flow that gives records and the `repeat` node that draws one cell for each, with `item` and
    /// `index`; the steps `min`, `max`, `running-sum` and `annotate`, the date styles `hour` and `weekday`, and the `progress` operation of a `date` operand.
    public static let flowRepeat: [String] = ["sh.repeat@1", "sh.flow-extras@1", "sh.repeat-paging-options@1", "sh.repeat-presentation@1"]

    /// The `average` step of a Data Flow (lane `native-flow-average`): the mean of the finite numbers an operand gives over a list, `null` when there is none.
    public static let flowAverage: [String] = ["sh.flow-average@1"]

    /// A text slot's `whenUnavailable` policy (lane `T-text-keep`): `keep` draws the last answered text while the value is unavailable, `fallback` (the default) the slot's fallback.
    public static let textKeep: [String] = ["sh.text-keep@1"]

    /// The chart and the linear gauge (lane `ni-wgchart`): one series as bars, a line or an area on an axis, from points written in the document or from the
    /// records of a flow or a `repeat`; and a rail with a gradient, a span and a marker.
    public static let dataParts: [String] = ["sh.chart@1", "sh.linear-gauge@1"]

    /// Swipe to adjust, the words a tile says for its states, the default tile ink and a grid grouped by state (lane `ni-tilecontract`).
    public static let tileSwipeOptions = "sh.tile-swipe-options@2"
    public static let tileLayoutOptions = "sh.tile-layout-options@2"
    public static let tileContract: [String] = ["sh.tile-swipe@1", tileLayoutOptions, tileSwipeOptions,
                                                "sh.overview-glyph-tint@1", "sh.state-words@1", ServerUITileInkDefault.capability, "sh.grid-state-groups@1"]

    /// The circular gauge and the arc with a marker (lane `ne-dial-arc`): ticks, letters, a flag and a pointer on a sweep with text in the middle, and
    /// a curve with a horizon and a marker; the weather panel's compass, barometer and sun arc draw through them.
    public static let gaugeParts: [String] = ["sh.dial@1", "sh.arc-track@1"]

    /// The authored control, provider-owned bed target, and opt-in formatting, system ink and typed command extensions.
    public static let dialControl: [String] = [
        "sh.dial-caption-context@1", "sh.dial-control@1", "sh.dial-system-ink@1",
        "sh.dial-temperature-command@1", "sh.dial-bed-side-target@1", "sh.dial-humidifier-number@1"
    ]

    /// The canonical Climate faces carried by generic, model-bound nodes.
    public static let climatePresentation = ["sh.bound-climate-toggle@1", "sh.bound-climate-menus@1", "sh.inline-alert-climate-away@1"]
    /// The canonical room face carried by an authored State Tile.
    public static let roomTileFace = ["sh.room-tile-face@1"]
    /// The canonical status overview face carried by an authored State Tile.
    public static let overviewTileFace = ["sh.overview-tile-face@1"]
    /// The existing camera preview face carried by an authored State Tile.
    public static let cameraTileFace = ["sh.camera-tile-face@1"]
    /// A Tile Grid populated by a typed navigation collection.
    public static let navigationItemsGrid = ["sh.grid-navigation-items@1"]
    /// A Video with an optional provider-owned control strip.
    public static let videoCameraSource = ["sh.video-camera-source@1"]
    public static let weatherCurrentReads = ["sh.weather-current-reads@1"]
    public static let weatherForecastReads = ["sh.weather-forecast-reads@1"]
    /// Generic reads of the frozen briefing and its ordered sentence records.
    public static let weatherBriefingReads = ["sh.weather-briefing-reads@1"]
    /// Generic repeats over the existing hourly forecast (`home-weather@1`).
    public static let weatherProjections = ["sh.weather-hourly-records@1", "sh.weather-summary-reads@1"]
    /// The existing remote app face carried by a typed Action Tile projection.
    public static let appLaunchTile = ["sh.app-launch-tile@1"]
    /// Closed humidifier booleans carried by `bound-control`; Scheduling requires a newer reader.
    public static let boundHumidifierBoolean: [String] = ["sh.bound-humidifier-boolean@1", "sh.bound-humidifier-scheduling@1"]

    /// The typed choice projection is negotiated independently of the boolean controls.
    public static let boundHumidifierChoice = ["sh.bound-humidifier-choice@1"]

    /// The provider-owned Humidifier Timer carried by a bound Stepper.
    public static let boundHumidifierTimer = ["sh.bound-humidifier-timer@1"]

    /// The existing passive fault face carried by an Inline Alert.
    public static let humidifierFaultAlert = ["sh.inline-alert-humidifier-fault@1"]

    /// The edge-logic operands (lane `ne-operands`): when an entity's state last changed (`last-changed`), the seconds between two moments and the clock to the
    /// second (`seconds-between`, `now-second`), a duration drawn as `30m`, `05:00`, `4:30` or `3 days`, and a number truncated toward zero.
    public static let edgeOperands: [String] = ["sh.entity-time@1", "sh.countdown@1", "sh.duration-format@1", "sh.math-truncate@1"]

    /// Counting many entities (lane `native-count`): the `count` operand, how many of up to 32 conditions hold, each optionally for some people only.
    public static let counting: [String] = ["sh.count@1"]

    /// Sheet levels (lane `gc-runtime-sheet-origin`): `levels[]`, surfaces a sheet's `push` reaches without leaving the sheet. A `push` to a page from a
    /// sheet in a document that declares them closes every level and lands on the section stack.
    public static let sheetLevels: [String] = ["sh.sheet-levels@1"]
    /// A sheet push may target another modal's surface without presenting another sheet.
    public static let sheetModalPush = "sh.sheet-modal-push@1"

    /// Sections on the two sides of the hinge (lane `duo-fold-reflow`): a page's `foldSides: auto` switch and a top-level component's `foldSide`, drawn by `UKFoldColumns`
    /// while the Duo is partly folded.
    public static let foldSides: [String] = ["sh.fold-sides@1"]

    /// A page's chrome hides and the tab bar's visibility (lane `gc-runtime-chrome-hide`): `pages[].hides` drops header items and the tab navigator while
    /// the page is on top, and `navigation.tabsVisibility: "root-only"` hides the navigator on a pushed page.
    public static let pageChrome: [String] = ["sh.page-chrome-hide@1", "sh.tabs-visibility@1"]

    /// Multi-step authored forms and their camera fields (lane `form-flow`).
    public static let formFlow: [String] = ["sh.form-flow@1", "sh.form-camera@1"]
    public static let actionEngine: [String] = ["sh.action-sequence@1", "sh.optimistic-targets@1", "sh.action-undo@1"]

    /// Every ingested capability, in lane order.
    public static var all: [String] { grammar + components + layout + rules + flow + styleFills + appearance + tileInk + tileGround + tileBody + styleGlyphTint + surface + styleParts + tileContract + continuousCommit + continuousFollow + flowRepeat + flowAverage + textKeep + dataParts + gaugeParts + dialControl + climatePresentation + roomTileFace + overviewTileFace + cameraTileFace + navigationItemsGrid + videoCameraSource + weatherCurrentReads + weatherForecastReads + weatherBriefingReads + weatherProjections + appLaunchTile + boundHumidifierBoolean + boundHumidifierChoice + boundHumidifierTimer + humidifierFaultAlert + edgeOperands + counting + sheetLevels + [sheetModalPush] + foldSides + pageChrome + formFlow + actionEngine }
}
