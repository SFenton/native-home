import Foundation

// MARK: - Form-flow contract

/// An authored, scalar-draft form flow served in a `form` node.
public struct ServerUIFormFlow: Equatable, Sendable {
    /// The modal title override when the host has no title of its own.
    public let title: String?
    /// The text drawn below the title.
    public let subtitle: ServerUIOperand?
    /// The scalar values the flow may edit.
    public let draft: [DraftKey]
    /// The ordered steps in the flow.
    public let steps: [Step]
    /// The Home Assistant operations the flow may run.
    public let operations: [Operation]
    /// The completion operation and resulting refreshes.
    public let submit: Submit
    /// The exit policy, when the maker overrides system behavior.
    public let exit: Exit?
    /// Copy shown when the submit service is unavailable.
    public let unavailableText: String?
    public var initialValues: [String: InitialValue] = [:]

    /// Whether any step shows the device camera.
    public var usesCamera: Bool { steps.flatMap(\.groups).flatMap(\.fields).contains(where: \.control.isCamera) }

    /// Creates an authored form flow.
    public init(title: String?, subtitle: ServerUIOperand?, draft: [DraftKey], steps: [Step], operations: [Operation],
                submit: Submit, exit: Exit?, unavailableText: String?) {
        self.title = title
        self.subtitle = subtitle
        self.draft = draft
        self.steps = steps
        self.operations = operations
        self.submit = submit
        self.exit = exit
        self.unavailableText = unavailableText
    }

    // MARK: - Limits

    /// Contract limits shared by the shape and semantic validator.
    public enum Limits {
        /// Maximum draft keys.
        public static let draft = 32
        /// Maximum steps.
        public static let steps = 8
        /// Maximum operations.
        public static let operations = 16
        /// Maximum data entries per operation.
        public static let data = 32
        /// Maximum fields across a flow.
        public static let fields = 64
        /// Maximum groups per step.
        public static let groups = 8
        /// Maximum fields per group.
        public static let groupFields = 12
        /// Maximum assignments per operation.
        public static let assigns = 16
        /// Maximum `then` edges per operation.
        public static let then = 4
        /// Maximum `then` graph depth.
        public static let thenDepth = 4
        /// Maximum instruction paragraphs per step.
        public static let instructions = 3
        /// Maximum date presets on one field.
        public static let presets = 8
        /// Maximum refresh targets after submit.
        public static let refresh = 8
        /// Maximum operations ensured before submit.
        public static let ensure = 4
        /// Maximum expression nodes in operation input and conditions.
        public static let operationOperandNodes = 128
        /// Maximum formats one camera reads.
        public static let cameraFormats = 16
        /// Maximum first-match status entries.
        public static let status = 4
    }

    // MARK: - Draft

    /// The scalar kinds a draft key can hold.
    public enum DraftKind: String, Equatable, Sendable {
        /// Text.
        case text
        /// A finite number.
        case number
        /// A boolean.
        case boolean
        /// An ISO calendar date or an empty value.
        case date
        /// One of the authored option ids.
        case choice
        case time, stringList = "string-list", weekdays, records
    }

    public enum InitialValue: Equatable, Sendable { case operand(ServerUIOperand), structured(ServerUIStructuredRead) }
    public struct OptionsFrom: Equatable, Sendable {
        public enum From: Equatable, Sendable { case records(String), source(ServerUIStructuredRead) }
        public let from: From
        public let valuePath: [String]?
        public let labelPath: [String]?
        public let labels: String?
        public let loadingText: String
        public let emptyText: String
        public let errorText: String
        public init(from: From, valuePath: [String]? = nil, labelPath: [String]? = nil, labels: String? = nil,
                    loadingText: String = "Loading", emptyText: String = "No options", errorText: String = "Unable to load options") {
            self.from = from; self.valuePath = valuePath; self.labelPath = labelPath; self.labels = labels
            self.loadingText = loadingText; self.emptyText = emptyText; self.errorText = errorText
        }
    }

    /// One authored scalar draft slot and its validation constraints.
    public struct DraftKey: Equatable, Sendable {
        /// The stable authored key.
        public let key: String
        /// The scalar kind.
        public let kind: DraftKind
        /// The open-time initial value.
        public let initial: ServerUIOperand?
        /// The maximum text length, when authored.
        public let maxLength: Int?
        /// Numeric bounds, when authored.
        public let bounds: Bounds?
        /// The closed choice options, when authored.
        public let options: [Option]?
        public var optionsFrom: OptionsFrom?
        public var minItems: Int?
        public var maxItems: Int?
        public var itemMaxLength: Int?
        public var fields: [DraftKey]?

        /// Creates a draft key.
        public init(key: String, kind: DraftKind, initial: ServerUIOperand? = nil, maxLength: Int? = nil,
                    bounds: Bounds? = nil, options: [Option]? = nil, optionsFrom: OptionsFrom? = nil, minItems: Int? = nil,
                    maxItems: Int? = nil, itemMaxLength: Int? = nil, fields: [DraftKey]? = nil) {
            self.key = key
            self.kind = kind
            self.initial = initial
            self.maxLength = maxLength
            self.bounds = bounds
            self.options = options
            self.optionsFrom = optionsFrom; self.minItems = minItems; self.maxItems = maxItems
            self.itemMaxLength = itemMaxLength; self.fields = fields
        }
    }

    /// Numeric validation for a number draft.
    public struct Bounds: Equatable, Sendable {
        /// The inclusive minimum.
        public let min: Double
        /// The inclusive maximum.
        public let max: Double
        /// The preferred input increment.
        public let step: Double?

        /// Creates numeric bounds.
        public init(min: Double, max: Double, step: Double? = nil) {
            self.min = min
            self.max = max
            self.step = step
        }
    }

    /// One stable value and label in a choice draft.
    public struct Option: Equatable, Sendable {
        /// The stable value written to the draft.
        public let value: String
        /// The displayed label.
        public let label: String

        /// Creates a choice option.
        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    // MARK: - Steps and fields

    /// One ordered form step.
    public struct Step: Equatable, Sendable {
        /// The stable navigation id.
        public let id: String
        /// The step navigation title.
        public let title: String?
        /// Header paragraphs evaluated in order.
        public let instructions: [ServerUIOperand]
        /// The step's ordered field groups.
        public let groups: [Group]
        /// The step's primary action.
        public let primary: StepAction
        /// The optional secondary action.
        public let secondary: StepAction?
        /// Actions run when this step is entered.
        public let onEnter: [Action]

        /// Creates a step.
        public init(id: String, title: String?, instructions: [ServerUIOperand], groups: [Group],
                    primary: StepAction, secondary: StepAction?, onEnter: [Action]) {
            self.id = id
            self.title = title
            self.instructions = instructions
            self.groups = groups
            self.primary = primary
            self.secondary = secondary
            self.onEnter = onEnter
        }
    }

    /// The primary or secondary action on a step.
    public struct StepAction: Equatable, Sendable {
        /// The evaluated button label.
        public let label: ServerUIOperand
        /// The ordered actions.
        public let actions: [Action]
        /// The predicate that enables the action.
        public let enabledWhen: ServerUIPredicate?

        /// Creates a step action.
        public init(label: ServerUIOperand, actions: [Action], enabledWhen: ServerUIPredicate?) {
            self.label = label
            self.actions = actions
            self.enabledWhen = enabledWhen
        }
    }

    /// A group of related fields within a step.
    public struct Group: Equatable, Sendable {
        /// The stable group id.
        public let id: String
        /// The evaluated section title.
        public let title: ServerUIOperand?
        /// The evaluated section footer.
        public let footer: ServerUIOperand?
        /// The predicate that shows the group.
        public let visibleWhen: ServerUIPredicate?
        /// The group's ordered fields.
        public let fields: [Field]

        /// Creates a group.
        public init(id: String, title: ServerUIOperand?, footer: ServerUIOperand?,
                    visibleWhen: ServerUIPredicate?, fields: [Field]) {
            self.id = id
            self.title = title
            self.footer = footer
            self.visibleWhen = visibleWhen
            self.fields = fields
        }
    }

    /// One authored field and its presentation or action-specific control.
    public struct Field: Equatable, Sendable {
        /// The authored field id; otherwise the bound key is its identity.
        public let id: String?
        /// The scalar draft key, when this field binds one.
        public let key: String?
        /// The displayed field label.
        public let label: String
        /// The field's closed control configuration.
        public let control: Control
        /// The input placeholder.
        public let placeholder: String?
        /// Whether submit requires a present value on a visited, visible step.
        public let required: Bool
        /// The predicate that shows the field.
        public let visibleWhen: ServerUIPredicate?
        /// The predicate that enables the field.
        public let enabledWhen: ServerUIPredicate?

        /// The stable identity used for field diagnostics and rendering.
        public var identity: String? { id ?? key }

        /// Creates a field.
        public init(id: String?, key: String?, label: String, control: Control, placeholder: String?,
                    required: Bool, visibleWhen: ServerUIPredicate?, enabledWhen: ServerUIPredicate?) {
            self.id = id
            self.key = key
            self.label = label
            self.control = control
            self.placeholder = placeholder
            self.required = required
            self.visibleWhen = visibleWhen
            self.enabledWhen = enabledWhen
        }
    }

    /// The closed control vocabulary for a form-flow field.
    public enum Control: Equatable, Sendable {
        /// A single-line text field.
        case text
        /// A multiline text field.
        case multiline
        /// A numeric field.
        case number
        /// A boolean switch.
        case toggle
        /// A closed choice field.
        case choice
        /// A calendar date field.
        case date
        /// A wall-clock time field.
        case time
        /// A numeric percent field.
        case percent
        /// A segmented choice field.
        case segmented
        /// Calendar presets and their optional follow-up actions.
        case datePresets([Preset], also: [Action])
        /// An authored action button.
        case button([Action], role: ButtonRole)
        /// Read-only evaluated text.
        case note(ServerUIOperand)
        /// The device camera.
        case camera(Camera)
        case stringList(ListConfig)
        case weekdaySelect
        case repeatingGroup(Repeat)
        case attachments(Attachments)

        /// Whether the control shows the device camera.
        public var isCamera: Bool { if case .camera = self { true } else { false } }
    }

    public struct ListConfig: Equatable, Sendable {
        public let addLabel: String
        public let placeholder: String?
        public let emptyText: String?
        public init(addLabel: String, placeholder: String? = nil, emptyText: String? = nil) { self.addLabel = addLabel; self.placeholder = placeholder; self.emptyText = emptyText }
    }
    public struct Repeat: Equatable, Sendable {
        public let itemTitle: String
        public let addLabel: String
        public let removeLabel: String
        public let emptyText: String?
        public let reorder: Bool
        public let fields: [RowField]
        public init(itemTitle: String, addLabel: String, removeLabel: String, emptyText: String? = nil, reorder: Bool = false, fields: [RowField]) {
            self.itemTitle = itemTitle; self.addLabel = addLabel; self.removeLabel = removeLabel; self.emptyText = emptyText; self.reorder = reorder; self.fields = fields
        }
    }
    public struct RowField: Equatable, Sendable {
        public let key: String
        public let label: String
        public let control: String
        public let placeholder: String?
        public let required: Bool
        public let visibleWhen: ServerUIPredicate?
        public let enabledWhen: ServerUIPredicate?
        public init(key: String, label: String, control: String, placeholder: String? = nil, required: Bool = false, visibleWhen: ServerUIPredicate? = nil, enabledWhen: ServerUIPredicate? = nil) {
            self.key = key; self.label = label; self.control = control; self.placeholder = placeholder; self.required = required; self.visibleWhen = visibleWhen; self.enabledWhen = enabledWhen
        }
    }
    public struct Attachments: Equatable, Sendable {
        public let sources: [String]
        public let accept: [String]
        public let maxFiles: Int
        public let maxFileBytes: Int
        public let addLabel: String
        public let operation: String
        public init(sources: [String], accept: [String], maxFiles: Int, maxFileBytes: Int, addLabel: String, operation: String) {
            self.sources = sources; self.accept = accept; self.maxFiles = maxFiles; self.maxFileBytes = maxFileBytes; self.addLabel = addLabel; self.operation = operation
        }
    }

    /// The visual emphasis of a button field.
    public enum ButtonRole: String, Equatable, Sendable {
        /// The normal accent role.
        case `default`
        /// The destructive red role.
        case destructive
    }

    /// One calendar offset offered as a date preset.
    public struct Preset: Equatable, Sendable {
        /// The displayed preset label.
        public let label: String
        /// The calendar offset applied by the preset.
        public let add: DateOffset

        /// Creates a preset.
        public init(label: String, add: DateOffset) {
            self.label = label
            self.add = add
        }
    }

    /// The configuration of a camera field: what it takes from the feed.
    public enum Camera: Equatable, Sendable {
        /// Reads a machine-readable value into the field's draft key.
        case detect(Detect)
        /// Takes one photo for an operation; it never binds a key.
        case photo(Photo)
    }

    /// A camera that reads a value from the feed.
    public struct Detect: Equatable, Sendable {
        /// The platform's own format identifiers, passed through unread.
        public let formats: [String]
        /// The minimum milliseconds between accepted values.
        public let cooldownMilliseconds: Int
        /// The text over the feed while the camera looks for a value.
        public let activityText: String?
        /// The predicate that arms the camera.
        public let armedWhen: ServerUIPredicate?
        /// Actions run after a value is accepted.
        public let onValue: [Action]

        /// Creates value-reading configuration.
        public init(formats: [String], cooldownMilliseconds: Int, activityText: String? = nil,
                    armedWhen: ServerUIPredicate? = nil, onValue: [Action]) {
            self.formats = formats
            self.cooldownMilliseconds = cooldownMilliseconds
            self.activityText = activityText
            self.armedWhen = armedWhen
            self.onValue = onValue
        }
    }

    /// A camera that takes a photo.
    public struct Photo: Equatable, Sendable {
        /// The maximum encoded image side in pixels.
        public let maxSide: Int
        /// JPEG encoding quality.
        public let quality: Double
        /// The shutter action label.
        public let shutterLabel: String
        /// Actions run after a photo is taken.
        public let onCapture: [Action]

        /// Creates photo configuration.
        public init(maxSide: Int, quality: Double, shutterLabel: String, onCapture: [Action]) {
            self.maxSide = maxSide
            self.quality = quality
            self.shutterLabel = shutterLabel
            self.onCapture = onCapture
        }
    }

    // MARK: - Actions

    /// One closed action executable by the form-flow engine.
    public enum Action: Equatable, Sendable {
        /// Set one draft key.
        case set(key: String, value: SetValue)
        /// Start an operation.
        case run(operation: String)
        /// Cancel an operation generation.
        case cancel(operation: String)
        /// Move to the next step.
        case next
        /// Move to a named step.
        case goto(step: String)
        /// Return to the previous visit.
        case back
        /// Submit the flow.
        case submit
    }

    /// A value written by a `set` action.
    public enum SetValue: Equatable, Sendable {
        /// Remove the draft value and clear touched state.
        case clear
        /// Evaluate and coerce an operand.
        case operand(ServerUIOperand)
        /// Set today's calendar date, optionally offset.
        case today(add: DateOffset?)
    }

    /// A calendar-only offset; months clamp to the destination month's last day.
    public enum DateOffset: Equatable, Sendable {
        /// Offset by calendar days.
        case days(Int)
        /// Offset by calendar months, clamped to the destination month.
        case months(Int)
    }

    // MARK: - Operations

    /// One service operation and the state copied into a flow session.
    public struct Operation: Equatable, Sendable {
        /// The stable operation id.
        public let id: String
        /// Whether the call returns a response or is fire-only.
        public let kind: Kind
        /// The `domain.service` call name.
        public let service: String
        public let http: HTTP?
        public struct HTTP: Equatable, Sendable {
            public let requestId: String
            public let body: ServerUIOperand?
            public let upload: Bool
            public init(requestId: String, body: ServerUIOperand? = nil, upload: Bool = false) {
                self.requestId = requestId; self.body = body; self.upload = upload
            }
        }
        /// The optional entity, device or area target.
        public let target: ServerUIOperand?
        /// The service data entries.
        public let data: [DataEntry]
        /// The 1–60 second timeout.
        public let timeoutSeconds: Int
        /// Whether the operation blocks fields or runs in the background.
        public let mode: Mode
        /// Copy shown while the operation runs.
        public let busyText: ServerUIOperand?
        /// The predicate that permits the call to start.
        public let when: ServerUIPredicate?
        /// Whether equal successful input can be reused.
        public let reuse: Bool
        /// The optional data key carrying the stable idempotency value.
        public let idempotencyKey: String?
        /// The predicate that turns a successful response into failure.
        public let failWhen: ServerUIPredicate?
        /// Copy shown for failure.
        public let failureText: ServerUIOperand
        /// Whether a running or failed operation blocks submit.
        public let blocksSubmit: Bool
        /// Response assignments to draft keys.
        public let assign: [Assignment]
        /// Operations started after success.
        public let then: [String]
        /// First-match status entries.
        public let status: [Status]
        /// The busy-exit override for this operation.
        public let exitWhileBusy: BusyExit?

        /// Creates an operation.
        public init(id: String, kind: Kind, service: String, target: ServerUIOperand?, data: [DataEntry],
                    timeoutSeconds: Int, mode: Mode, busyText: ServerUIOperand?, when: ServerUIPredicate?,
                    reuse: Bool, idempotencyKey: String?, failWhen: ServerUIPredicate?, failureText: ServerUIOperand,
                    blocksSubmit: Bool, assign: [Assignment], then: [String], status: [Status], exitWhileBusy: BusyExit?, http: HTTP? = nil) {
            self.id = id
            self.kind = kind
            self.service = service
            self.http = http
            self.target = target
            self.data = data
            self.timeoutSeconds = timeoutSeconds
            self.mode = mode
            self.busyText = busyText
            self.when = when
            self.reuse = reuse
            self.idempotencyKey = idempotencyKey
            self.failWhen = failWhen
            self.failureText = failureText
            self.blocksSubmit = blocksSubmit
            self.assign = assign
            self.then = then
            self.status = status
            self.exitWhileBusy = exitWhileBusy
        }

        /// Whether a call uses a response or is fire-and-forget.
        public enum Kind: String, Equatable, Sendable {
            /// Wait for a service response.
            case response
            /// Start a service call without a response.
            case fire
        }

        /// Whether a call blocks the controls or only updates status.
        public enum Mode: String, Equatable, Sendable {
            /// Disable form controls and show the busy row.
            case blocking
            /// Keep controls live and show status only.
            case background
        }

        /// The runtime state of an operation.
        public enum State: String, Equatable, Sendable, CaseIterable, Codable {
            /// The operation has not run.
            case idle
            /// A call is in flight.
            case running
            /// The latest relevant call succeeded.
            case succeeded
            /// The latest relevant call failed.
            case failed
            /// The operation was skipped by its `when` predicate.
            case skipped
        }
    }

    /// A service data entry or a copy from another operation's result.
    public enum DataEntry: Equatable, Sendable {
        /// One evaluated data key, conditionally omitted.
        case value(key: String, value: ServerUIOperand, when: ServerUIPredicate?)
        /// Present, non-null values copied from an operation result.
        case pick([String], from: ResultReference)
        case draft(key: String, source: String, encoding: String?, pluck: String?, when: ServerUIPredicate?)
        case uploads(key: String, field: String, path: [String]?, when: ServerUIPredicate?)
    }

    /// One result owned by an operation, addressed by a safe segment path.
    public struct ResultReference: Equatable, Sendable {
        /// The operation that owns the result.
        public let operation: String
        /// Safe segments into that result.
        public let path: [String]

        /// Creates a result reference.
        public init(operation: String, path: [String]) {
            self.operation = operation
            self.path = path
        }
    }

    /// A response assignment to a draft key.
    public struct Assignment: Equatable, Sendable {
        /// The draft key receiving the assignment.
        public let key: String
        /// The response-derived value.
        public let value: ServerUIOperand
        /// How the assignment treats a user-edited key.
        public let policy: AssignmentPolicy
        /// The optional assignment condition.
        public let when: ServerUIPredicate?

        /// Creates an assignment.
        public init(key: String, value: ServerUIOperand, policy: AssignmentPolicy, when: ServerUIPredicate?) {
            self.key = key
            self.value = value
            self.policy = policy
            self.when = when
        }
    }

    /// How an assignment treats an already-edited draft key.
    public enum AssignmentPolicy: String, Equatable, Sendable {
        /// Assign even after a user edit.
        case always
        /// Preserve a user-edited draft value.
        case untouched
    }

    /// One first-match status line after an operation succeeds.
    public struct Status: Equatable, Sendable {
        /// The optional first-match condition.
        public let when: ServerUIPredicate?
        /// The status text.
        public let text: ServerUIOperand
        /// The status icon and emphasis.
        public let severity: Severity

        /// Creates a status line.
        public init(when: ServerUIPredicate?, text: ServerUIOperand, severity: Severity) {
            self.when = when
            self.text = text
            self.severity = severity
        }
    }

    /// The severity drawn for an operation status.
    public enum Severity: String, Equatable, Sendable, Codable {
        /// Informational status.
        case info
        /// Warning status.
        case warning
        /// Error status.
        case error
    }

    // MARK: - Submit and exit

    /// The operation and post-submit behavior for completion.
    public struct Submit: Equatable, Sendable {
        /// The required blocking submit operation.
        public let operation: String
        /// Operations awaited, with same-input reuse, before submit.
        public let ensure: [String]
        /// The predicate required before submission.
        public let requires: ServerUIPredicate?
        /// Copy shown when `requires` fails.
        public let requiresText: ServerUIOperand?
        /// The completion presentation.
        public let done: Done
        /// Post-submit collection and Data Flow refreshes.
        public let refresh: [Refresh]

        /// Creates submit behavior.
        public init(operation: String, ensure: [String], requires: ServerUIPredicate?,
                    requiresText: ServerUIOperand?, done: Done, refresh: [Refresh]) {
            self.operation = operation
            self.ensure = ensure
            self.requires = requires
            self.requiresText = requiresText
            self.done = done
            self.refresh = refresh
        }
    }

    /// Copy and presentation used after a successful submit.
    public struct Done: Equatable, Sendable {
        /// Whether completion confirms or dismisses immediately.
        public let mode: DoneMode
        /// The completion title.
        public let title: ServerUIOperand
        /// The optional completion message.
        public let message: ServerUIOperand?

        /// Creates completion presentation.
        public init(mode: DoneMode, title: ServerUIOperand, message: ServerUIOperand?) {
            self.mode = mode
            self.title = title
            self.message = message
        }
    }

    /// Whether completion waits for a Done state or dismisses immediately.
    public enum DoneMode: String, Equatable, Sendable {
        /// Show the Done state.
        case confirm
        /// Run the form success action immediately.
        case dismiss
    }

    /// A collection provider or Data Flow to refresh after submit.
    public enum Refresh: Equatable, Sendable {
        /// Refresh a collection provider id.
        case provider(String)
        /// Refresh a `pipeline@1` source id.
        case source(String)
    }

    /// Exit behavior while busy and when the draft has changed.
    public struct Exit: Equatable, Sendable {
        /// The default busy-exit behavior.
        public let whileBusy: BusyExit
        /// Copy required by a confirming busy exit.
        public let confirmation: Confirmation?
        /// Whether changed drafts discard directly or confirm.
        public let withChanges: ChangesPolicy?

        /// Creates exit behavior.
        public init(whileBusy: BusyExit, confirmation: Confirmation?, withChanges: ChangesPolicy?) {
            self.whileBusy = whileBusy
            self.confirmation = confirmation
            self.withChanges = withChanges
        }
    }

    /// Whether a busy close cancels immediately or asks first.
    public enum BusyExit: String, Equatable, Sendable {
        /// Cancel in-flight work and close.
        case cancel
        /// Ask with `confirmation` before closing.
        case confirm
    }

    /// The copy used to confirm a busy exit.
    public struct Confirmation: Equatable, Sendable {
        /// The confirmation title.
        public let title: String
        /// The confirmation message.
        public let message: String
        /// The destructive confirmation action label.
        public let confirmLabel: String

        /// Creates confirmation copy.
        public init(title: String, message: String, confirmLabel: String) {
            self.title = title
            self.message = message
            self.confirmLabel = confirmLabel
        }
    }

    /// Whether closing a changed draft discards directly or asks first.
    public enum ChangesPolicy: String, Equatable, Sendable {
        /// Discard without a prompt.
        case discard
        /// Ask before discarding changed values.
        case confirm
    }
}
