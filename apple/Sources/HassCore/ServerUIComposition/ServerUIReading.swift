import Foundation

// MARK: - Evaluation environment

/// What an authored operand or predicate reads: a value, "not yet" or "not available".
///
/// Evaluation is total. A missing entity, a path that is not there, a value of the wrong kind and a division by zero all
/// become ``unavailable`` (or ``loading`` while the first states are still arriving); nothing throws.
public enum ServerUIReadResult: Equatable, Sendable {
    case value(JSONValue)
    case loading
    case unavailable

    /// The value, if there is one.
    public var json: JSONValue? { if case .value(let value) = self { value } else { nil } }

    /// Combines the results of several parts of one expression: `loading` outranks `unavailable`, so a node waits instead of
    /// giving up. `nil` when every part has a value.
    static func combine(_ parts: [Self]) -> Self? {
        var sawLoading = false, sawUnavailable = false
        for part in parts {
            switch part {
            case .value: break
            case .loading: sawLoading = true
            case .unavailable: sawUnavailable = true
            }
        }
        if sawLoading { return .loading }
        return sawUnavailable ? .unavailable : nil
    }
}

public struct ServerUISectionScope: Equatable, Sendable {
    public var key: JSONValue
    public var count: Int
    public var index: Int
    public init(key: JSONValue, count: Int, index: Int) { self.key = key; self.count = count; self.index = index }
}

/// The signed-in person an authored expression can ask about.
public struct ServerUIViewer: Equatable, Sendable {
    /// Home Assistant's user id.
    public var userId: String?
    /// Whether the user is an administrator; `nil` until the connection has said.
    public var isAdmin: Bool?
    /// The `person.*` entity whose `user_id` is ``userId``, when one is known.
    public var personEntityId: String?

    /// The signed-in display name; nil when unavailable or redacted.
    public var name: String? = nil

    /// Creates a viewer.
    public init(userId: String? = nil, isAdmin: Bool? = nil, personEntityId: String? = nil, name: String? = nil) {
        self.userId = userId
        self.isAdmin = isAdmin
        self.personEntityId = personEntityId
        self.name = name
    }
}

/// The live values available only while a form flow is evaluated.
public protocol ServerUIFormFlowReading: Sendable {
    /// Reads the current value of a draft key.
    func draft(_ key: String) -> ServerUIReadResult
    /// Reads the value of a successful operation result at `path`.
    func result(operation: String, path: [String]) -> ServerUIReadResult
    /// Whether the user edited `key` since open or its last clear.
    func touched(_ key: String) -> Bool
    /// The current state of an operation.
    func state(_ operation: String) -> ServerUIFormFlow.Operation.State?
    /// The zero-based active step index.
    var step: Int { get }
    /// The stable id of the active step.
    var stepId: String? { get }
    /// The number of steps in the flow.
    var stepCount: Int { get }
    /// The JPEG data URL supplied by a capture action, or `nil` outside capture evaluation.
    var input: JSONValue? { get }
}

/// The values an operand or predicate is evaluated against. The app implements it over `EntityStore` boxes, so the entities an
/// evaluation reads are exactly the ones an observation tracks.
public protocol ServerUIReading {
    /// The value at `path` of a declared source (`["state"]` or `["attributes", ...]` for a Home Assistant entity).
    func read(sourceId: String, path: [String]) -> ServerUIReadResult
    func read(sourceId: String, path: [String], key: String?) -> ServerUIReadResult
    func readRecords(providerId: String) -> (state: String, records: [JSONValue])
    /// As ``read(sourceId:path:)``, but a Home Assistant entity whose state is `unavailable` reads as that text, as `unknown` does (`sh.count@1`: a
    /// `state` test over an entry may ask for the words `unavailable` and `unknown`). Only the entries of a count read this way; every other rule
    /// keeps ``read(sourceId:path:)``, which calls such an entity unavailable. The default is ``read(sourceId:path:)``.
    func readStateText(sourceId: String, path: [String]) -> ServerUIReadResult
    /// The signed-in person; `nil` before the connection knows them.
    var viewer: ServerUIViewer? { get }
    /// The state text of an `ha-entity` source exactly as Home Assistant reports it: `unknown` and `unavailable` are values
    /// (`raw-state`, `sh.raw-state@1`). `.unavailable` only when the source has no entity; `.loading` before the first states arrive.
    func readRaw(sourceId: String) -> ServerUIReadResult
    /// When the state of an `ha-entity` source last changed, as `YYYY-MM-DDTHH:MM:SS.sssZ` (`last-changed`, `sh.entity-time@1`). `.unavailable` when the
    /// source has no entity or no time, `.loading` before the first states arrive. Reading it is reading the entity's box, so a change re-runs the reader.
    func readChanged(sourceId: String) -> ServerUIReadResult
    /// The state of the viewer's person entity.
    func viewerPersonState() -> ServerUIReadResult
    /// The new value of the control that sent the action being resolved; `nil` outside an action.
    var controlValue: JSONValue? { get }
    /// The values of a dial control's stoppers, keyed by authored id; empty outside a dial action.
    var controlValues: [String: JSONValue] { get }
    /// The clock the `clock` and `date` operands and the relative date styles use; `nil` makes them unavailable.
    var clock: ServerUIClock? { get }
    /// The clock `now-second` reads (`sh.countdown@1`): the wall time to the second. The app publishes it once a second, and only from the first read until one
    /// tick after the last; the default is ``clock``, so a reader with one pinned clock gives both.
    var secondClock: ServerUIClock? { get }
    /// The item a flow step is looking at (`item` operands); `nil` outside a flow step.
    var item: JSONValue? { get }
    /// The 0-based position of that item (`index` operands, `sh.repeat@1`); `nil` outside a flow step and a repeat cell.
    var index: Int? { get }
    var section: ServerUISectionScope? { get }
    /// The evaluated value of the flow parameter `name` (`param` operands); `nil` when the flow has no such parameter.
    func parameter(_ name: String) -> JSONValue?
    func presentArg(_ name: String) -> JSONValue?
    func localState(_ stateId: String) -> JSONValue?
    func scoped(item: JSONValue, index: Int) -> any ServerUIReading
    func collectionVisit() -> Bool
    /// Form-flow-only draft, result, operation and capture values; `nil` outside a form flow.
    var formFlow: (any ServerUIFormFlowReading)? { get }
    /// Flow mode: there is no `loading` or `unavailable`, a gap is `null` and a condition is yes or no.
    var isFlow: Bool { get }
    /// The language and region date styles are drawn in; `nil` draws United States English (``ServerUIDateFormat``).
    var locale: Locale? { get }
    /// Whether the app draws an SF Symbol of this name (`UIImage(systemName:)`); the default draws every name.
    func drawsSymbol(_ name: String) -> Bool
    /// Called once for every operand and condition node evaluated, so a flow can meter its work. The default does nothing.
    func spend()
}

public extension ServerUIReading {
    func read(sourceId: String, path: [String], key: String?) -> ServerUIReadResult {
        key == nil ? read(sourceId: sourceId, path: path) : .unavailable
    }
    func readRecords(providerId: String) -> (state: String, records: [JSONValue]) { ("unavailable", []) }
    func readStateText(sourceId: String, path: [String]) -> ServerUIReadResult { read(sourceId: sourceId, path: path) }
    func readRaw(sourceId: String) -> ServerUIReadResult { .unavailable }
    func readChanged(sourceId: String) -> ServerUIReadResult { .unavailable }
    var controlValue: JSONValue? { nil }
    var controlValues: [String: JSONValue] { [:] }
    var clock: ServerUIClock? { nil }
    var secondClock: ServerUIClock? { clock }
    var item: JSONValue? { nil }
    var index: Int? { nil }
    var section: ServerUISectionScope? { nil }
    func parameter(_ name: String) -> JSONValue? { nil }
    func presentArg(_ name: String) -> JSONValue? { nil }
    func localState(_ stateId: String) -> JSONValue? { nil }
    func scoped(item: JSONValue, index: Int) -> any ServerUIReading { ServerUIScopedReading(base: self, item: item, index: index) }
    func collectionVisit() -> Bool { true }
    var formFlow: (any ServerUIFormFlowReading)? { nil }
    var isFlow: Bool { false }
    var locale: Locale? { nil }
    func drawsSymbol(_ name: String) -> Bool { true }
    func spend() {}
}

struct ServerUIScopedReading: ServerUIReading {
    let base: any ServerUIReading
    let item: JSONValue?
    let index: Int?
    var section: ServerUISectionScope? { base.section }
    var viewer: ServerUIViewer? { base.viewer }
    var clock: ServerUIClock? { base.clock }
    var secondClock: ServerUIClock? { base.secondClock }
    var locale: Locale? { base.locale }
    var isFlow: Bool { base.isFlow }
    var controlValue: JSONValue? { base.controlValue }
    var controlValues: [String: JSONValue] { base.controlValues }
    var formFlow: (any ServerUIFormFlowReading)? { base.formFlow }
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { base.read(sourceId: sourceId, path: path) }
    func read(sourceId: String, path: [String], key: String?) -> ServerUIReadResult { base.read(sourceId: sourceId, path: path, key: key) }
    func readStateText(sourceId: String, path: [String]) -> ServerUIReadResult { base.readStateText(sourceId: sourceId, path: path) }
    func readRaw(sourceId: String) -> ServerUIReadResult { base.readRaw(sourceId: sourceId) }
    func readChanged(sourceId: String) -> ServerUIReadResult { base.readChanged(sourceId: sourceId) }
    func viewerPersonState() -> ServerUIReadResult { base.viewerPersonState() }
    func parameter(_ name: String) -> JSONValue? { base.parameter(name) }
    func presentArg(_ name: String) -> JSONValue? { base.presentArg(name) }
    func localState(_ stateId: String) -> JSONValue? { base.localState(stateId) }
    func collectionVisit() -> Bool { base.collectionVisit() }
    func spend() { base.spend() }
}

// MARK: - Three-valued truth

/// The outcome of a predicate: it holds, it does not, or the data to say is not there.
public enum ServerUITri: Equatable, Sendable {
    case yes, no, unknown

    /// Kleene conjunction: one `no` settles it, otherwise any `unknown` keeps it unknown.
    static func all(_ values: [Self]) -> Self {
        if values.contains(.no) { return .no }
        return values.contains(.unknown) ? .unknown : .yes
    }
    /// Kleene disjunction: one `yes` settles it, otherwise any `unknown` keeps it unknown.
    static func any(_ values: [Self]) -> Self {
        if values.contains(.yes) { return .yes }
        return values.contains(.unknown) ? .unknown : .no
    }
    var negated: Self {
        switch self {
        case .yes: .no
        case .no: .yes
        case .unknown: .unknown
        }
    }
}
