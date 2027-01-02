import Foundation

// MARK: - Shared value types

public extension HouseConfig {
    /// An sRGB tint, 0...255 per channel, for the config values the code holds as bare tuples.
    struct Tint: Codable, Hashable, Sendable {
        /// Red, 0...255.
        public var red: Double
        /// Green, 0...255.
        public var green: Double
        /// Blue, 0...255.
        public var blue: Double

        /// Creates a tint.
        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }
    }

    /// A household member, keyed by a neutral id and tied to their Home Assistant user.
    struct Person: Codable, Hashable, Sendable, Identifiable {
        /// Stable neutral key (`resident_1`), the value ``Resident`` holds and the pages and beds refer to.
        public var key: String
        /// Display name.
        public var name: String
        /// Home Assistant user id.
        public var haUserId: String
        /// The person's `person.*` entity.
        public var personEntityId: String
        /// The task form's assignee value ("" is Anyone).
        public var taskAssignee: String
        /// The value Home Assistant's Solo Trip scope uses for this person.
        public var soloTripId: String
        /// Whether the admin To-Do page shows for this person.
        public var seesAdminTodo: Bool
        /// The three open-item lists the Your Summary sheet reads for this person.
        public var summaryLists: SummaryLists
        /// The person's key.
        public var id: String { key }

        /// Creates a person.
        public init(
            key: String, name: String, haUserId: String, personEntityId: String, taskAssignee: String, soloTripId: String,
            seesAdminTodo: Bool, summaryLists: SummaryLists
        ) {
            self.key = key
            self.name = name
            self.haUserId = haUserId
            self.personEntityId = personEntityId
            self.taskAssignee = taskAssignee
            self.soloTripId = soloTripId
            self.seesAdminTodo = seesAdminTodo
            self.summaryLists = summaryLists
        }
    }

    /// A person's three summary lists, as entity ids (chores past due, due today, without a due date).
    struct SummaryLists: Codable, Hashable, Sendable {
        /// Chores past their due date.
        public var overdue: String
        /// Chores due today.
        public var dueToday: String
        /// Chores without a due date.
        public var noDueDate: String

        /// Creates the three lists.
        public init(overdue: String, dueToday: String, noDueDate: String) {
            self.overdue = overdue
            self.dueToday = dueToday
            self.noDueDate = noDueDate
        }
    }
}

// MARK: - Home, Security, Climate

public extension HouseConfig {
    /// The Home page (`HomeConfig`).
    struct HomeSection: Codable, Hashable, Sendable {
        /// The weather entity.
        public var weatherEntityId: String
        /// The air-quality (US AQI) sensor the weather card reads. Optional: absent leaves it empty.
        public var airQualityEntityId: String?
        /// The sun entity (next sunrise and sunset). Optional: absent leaves it empty.
        public var sunEntityId: String?
        /// Guest-stay toggles.
        public var guestToggles: [HomeConfig.GuestToggle]
        /// Camera tiles.
        public var cameras: [HomeConfig.Camera]
    }

    /// Entities other pages read. The rest of the document's `security` keys are ignored: that page is authored in Studio.
    struct SecuritySection: Codable, Hashable, Sendable {
        /// The vehicle's door lock.
        public var vehicleLockEntityId: String
    }

    /// The Climate page (`ClimateConfig`).
    struct ClimateSection: Codable, Hashable, Sendable {
        /// The whole-home virtual thermostat.
        public var globalThermostatEntityId: String
        /// The thermostat the whole-home dial shows while the house is effectively away.
        public var ecoAwayThermostatEntityId: String
        /// The physical thermostat.
        public var hubEntityId: String
        /// Away Mode, the fallback when the effective home/away sensor is unknown.
        public var awayModeEntityId: String
        /// The effective `Home` / `Away` sensor.
        public var homeAwayEntityId: String
        /// Why the effective mode is what it is.
        public var homeAwayReasonEntityId: String
        /// The switch for Home Assistant's automatic thermostat control.
        public var integrationEntityId: String
        /// The Eco Mode switch.
        public var ecoModeEntityId: String
        /// The Eco Mode critical-tracking select.
        public var ecoCriticalEntityId: String
        /// The Eco Mode behaviour-when-away select.
        public var ecoAwayEntityId: String
        /// The Predictive Comfort switch.
        public var predictiveComfortEntityId: String
        /// The Predictive Comfort auto-adjust switch.
        public var predictiveAutoAdjustEntityId: String
        /// The Predictive Comfort HVAC-mode-change switch.
        public var predictiveHvacModeChangesEntityId: String
        /// The Predictive Comfort allow-while-away switch.
        public var predictiveAllowAwayEntityId: String
        /// The Predictive Comfort recommendation sensor.
        public var predictiveSensorEntityId: String
        /// The track-only-selected-rooms switch.
        public var trackSelectedEntityId: String
        /// The select option that enables per-room Critical Protection.
        public var trackSelectCriticalOption: String
        /// Heating tint as `0xRRGGBB`.
        public var heatColorHex: Int
        /// Cooling tint as `0xRRGGBB`.
        public var coolColorHex: Int
        /// Rooms with a virtual thermostat, in order.
        public var rooms: [ClimateConfig.Room]
    }
}

// MARK: - Food, Chores

public extension HouseConfig {
    /// The Food and Recipes hub (`FoodConfig`).
    struct FoodSection: Codable, Hashable, Sendable {
        /// The expiring-soon sensor.
        public var expiringSoonEntityId: String
        /// The total-items sensor.
        public var totalItemsEntityId: String
        /// The sensor listing expired items (the Your Summary sheet reads its `expired_list`).
        public var expiredItemsEntityId: String
        /// The storage places, in order.
        public var spaces: [FoodConfig.Space]
        /// The All Recipes tile tint.
        public var allRecipesTint: Tint
        /// The All Food tile tint.
        public var allFoodTint: Tint
    }

    /// One Chores tab quick link (`ChoresConfig.QuickLink`, whose colour is a bare tuple).
    struct ChoreQuickLink: Codable, Hashable, Sendable, Identifiable {
        /// The link's title.
        public var title: String
        /// The page it opens (`ChoresConfig.Page.id`).
        public var pageId: String
        /// The web card colour.
        public var tint: Tint
        /// Whether the subtitle counts grocery items.
        public var countsGroceries: Bool
        /// The resident whose link this is (a ``Resident`` key).
        public var resident: Resident?
        /// The page id.
        public var id: String { pageId }
    }

    /// Legacy document slots retained for decoding; presentation is authored in Studio.
    struct ChoresSection: Codable, Hashable, Sendable {
        public var people: [Person]
        public var adminTodoEntityId: String
        public var groceryEntityId: String
        public var adminTodoUploadPath: String
        public var vacationEmptyDescription: String
        public var pages: [ChoresConfig.Page] = []
        public var quickLinks: [ChoreQuickLink] = []
        private enum CodingKeys: String, CodingKey { case people, adminTodoEntityId, groceryEntityId, adminTodoUploadPath, vacationEmptyDescription, pages, quickLinks }
        public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); people = try c.decode([Person].self, forKey: .people); adminTodoEntityId = try c.decode(String.self, forKey: .adminTodoEntityId); groceryEntityId = try c.decode(String.self, forKey: .groceryEntityId); adminTodoUploadPath = try c.decode(String.self, forKey: .adminTodoUploadPath); vacationEmptyDescription = try c.decode(String.self, forKey: .vacationEmptyDescription); pages = try c.decodeIfPresent([ChoresConfig.Page].self, forKey: .pages) ?? []; quickLinks = try c.decodeIfPresent([ChoreQuickLink].self, forKey: .quickLinks) ?? [] }
        public func encode(to encoder: Encoder) throws { var c = encoder.container(keyedBy: CodingKeys.self); try c.encode(people, forKey: .people); try c.encode(adminTodoEntityId, forKey: .adminTodoEntityId); try c.encode(groceryEntityId, forKey: .groceryEntityId); try c.encode(adminTodoUploadPath, forKey: .adminTodoUploadPath); try c.encode(vacationEmptyDescription, forKey: .vacationEmptyDescription); try c.encode(pages, forKey: .pages); try c.encode(quickLinks, forKey: .quickLinks) }
    }
}

// MARK: - Household, Media, Room devices

public extension HouseConfig {
    /// The household Settings pages (`HouseholdSettingsConfig`).
    struct HouseholdSection: Codable, Hashable, Sendable {
        /// Security control tiles on the Admin page.
        public var securityTiles: [HouseholdSettingsConfig.Tile]
        /// The relay-control-mode switch.
        public var relayControlEntityId: String
        /// Relay control tiles.
        public var relayTiles: [HouseholdSettingsConfig.Tile]
        /// Tiles that show or hide optional controls.
        public var showSpecificTiles: [HouseholdSettingsConfig.Tile]
        /// The automation that restores power after an outage.
        public var powerRecoveryAutomation: String
        /// Rooms in the presence-lighting grids, in order.
        public var presenceRooms: [HouseholdSettingsConfig.PresenceRoom]
        /// The high-AQI mode tile.
        public var highAqiTile: HouseholdSettingsConfig.Tile
        /// The vehicle page's tiles.
        public var vehicleTiles: [HouseholdSettingsConfig.Tile]
    }

    /// A media source-select remote's role constants and action graphs (`MediaRemotes.MusicRoom`): the ids, option names and timings
    /// the source tiles, the power buttons and the controller read by role. Keys are role names; values are the
    /// house's entity ids, options and seconds.
    struct SourceSelectRemote: Codable, Hashable, Sendable {
        /// Entity ids by role: `control`, `console`, `remote`, `volume`, `mediaSource`, `activeMediaSource`,
        /// `consoleHdmiStatus`, `syncPower`, `syncLightSync`, `syncBrightness`, `syncHdmiInput`, `syncMode`,
        /// `syncIntensity`.
        public var entityIds: [String: String]
        /// The sync box's HDMI status sensors, in port order.
        public var syncHdmiStatusEntityIds: [String]
        /// The source-select options by role: `launcher`, `off`, `server`, `tv`, `pc`, `console`.
        public var sources: [String: String]
        /// How long each optimistic value holds before reverting, in seconds, by role: `launcher`, `server`, `tv`,
        /// `pc`, `console`, `consoleOff`, `sync`.
        public var revertSeconds: [String: Double]
        /// How long the console keeps showing active after its live state drops, in seconds.
        public var activeHoldSeconds: Double
        /// Console states that count as active.
        public var activeStates: [String]
        /// The state the console's HDMI port reports while linked.
        public var linkedState: String
        /// The id of the remote (`media.remotes[].id`) these roles belong to. Optional: absent leaves it empty.
        public var remoteId: String?
        /// The scripts that choose a source, by role: `tvOn`, `tvOff`, `consoleOn`, `consoleOff`, `serverOn`, `pcOn`, `launcher`.
        public var commands: [String: MediaRemoteCommand]
        /// The tile actions built from those scripts and the source state, by role: `tvToggle`, `consoleToggle`,
        /// `consoleSourceToggle`, `serverToggle`, `pcToggle`, `launcher`.
        public var actions: [String: MediaRemoteAction]
    }

    /// The Media page and its remotes (`MediaPageConfig`, `MediaRemotes`).
    struct MediaSection: Codable, Hashable, Sendable {
        /// The Media page's rooms.
        public var pageSections: [MediaPageConfig.Section]
        /// Every remote.
        public var remotes: [MediaRemoteConfig]
        /// Which remote each media player opens.
        public var remoteIdByMediaPlayer: [String: String]
        /// The source-select remote's role constants.
        public var sourceSelect: SourceSelectRemote
    }

    /// Room devices (`BathroomFanConfig`, `GrillConfig`).
    struct RoomDevicesSection: Codable, Hashable, Sendable {
        /// Bathroom fans.
        public var bathroomFans: [BathroomFanConfig]
        /// Grills.
        public var grills: [GrillConfig]
    }
}

// MARK: - Sprinklers, Vacation, Vacuums

public extension HouseConfig {
    /// The Sprinklers page (`SprinklersConfig`).
    struct SprinklersSection: Codable, Hashable, Sendable {
        /// The helper that shows the Sprinklers link on Home.
        public var visibilityEntityId: String
        /// At or below this battery percent a controller warns.
        public var lowBatteryPercent: Double
        /// A new start time's default (`HH:mm`).
        public var defaultStartTime: String
        /// The controllers, in order.
        public var controllers: [SprinklersConfig.Controller]
    }

    /// Vacation Mode (`Vacation`).
    struct VacationSection: Codable, Hashable, Sendable {
        /// The Vacation Mode switch.
        public var modeEntityId: String
        /// The flag raised when the saved dates are unusable.
        public var invalidDatesPendingEntityId: String
        /// The start date-time helper.
        public var startEntityId: String
        /// The end date-time helper.
        public var endEntityId: String
        /// The pre-vacation checklist, in order.
        public var checklist: [Vacation.ChecklistItem]
    }

    /// One `input_text` marker that reconciles a failed outcome room (`Vacuums.outcomeReconciliations`).
    struct VacuumReconciliation: Codable, Hashable, Sendable {
        /// The outcome room id.
        public var roomId: String
        /// The marker helper.
        public var entityId: String
    }

    /// Robot vacuums (`Vacuums`).
    struct VacuumsSection: Codable, Hashable, Sendable {
        /// Vacuums in page order.
        public var vacuums: [VacuumConfig]
        /// Auto-Clean tiles; they also order the vacuum tiles.
        public var autoCleanControls: [Vacuums.AutoCleanControl]
        /// Outcome reconciliation markers by `vacuumMapId`.
        public var outcomeReconciliations: [String: [VacuumReconciliation]]
    }
}

// MARK: - Bedroom, Rooms

public extension HouseConfig {
    /// The bedroom's wake light and beds (`MasterBedroom`).
    struct BedroomSection: Codable, Hashable, Sendable {
        /// The sensor that carries both sides' schedules.
        public var scheduleEntityId: String
        /// The MQTT topic that replaces one side's schedule.
        public var scheduleSetTopic: String
        /// The script that powers a side on or off through the hot-flash broker.
        public var hotFlashBrokerScript: String
        /// The Household Away status sensor.
        public var householdAwayEntityId: String
        /// The Household Away command script.
        public var householdAwayScript: String
        /// The wake light.
        public var wakeLight: WakeLightConfig
        /// The beds, left first.
        public var beds: [BedSideConfig]
    }

    /// The wake light's sheet and section names on a room page (`RoomsConfig.WakeLight`); its status entity is
    /// `bedroom.wakeLight.statusEntityId`.
    struct WakeLightPage: Codable, Hashable, Sendable {
        /// The sheet hash.
        public var sheet: String
        /// The card title.
        public var title: String
        /// The section title.
        public var sectionTitle: String
    }

    /// Room-page values shared between pages. Entity ids that other sections already hold (fans, garage
    /// doors, the wake light's status) are not repeated here.
    struct RoomShared: Codable, Hashable, Sendable {
        /// The sheet each bathroom fan opens, keyed by the fan's power entity id (`roomDevices.bathroomFans`).
        public var bathroomFanSheets: [String: String]
        /// The wake light's room-page names.
        public var wakeLightPage: WakeLightPage
        /// The dishwasher's program select, which marks the dishwasher card.
        public var dishwasherProgramEntityId: String
    }



    /// Shared room-page values still read by the device facades.
    struct RoomsSection: Codable, Hashable, Sendable {
        /// Values shared between pages.
        public var shared: RoomShared
    }
}

/// Chores, Groceries and To-Do pages: the web's `TODO_PAGES`, `CHORE_QUICK_LINKS` and household residents
/// (`ha-sfenton-react-dash:src/constants/portedDashboard.ts`, `householdResidents.ts`, `choreQuickLinkCounts.ts`).
public enum ChoresConfig {
    // MARK: - Residents

    /// A household member (the same type as the top-level ``HassCore/Resident``).
    public typealias Resident = HassCore.Resident

    /// The household's people, in order: the server's document.
    public static var people: [HouseConfig.Person] { HouseConfig.people }

    // MARK: - Lists and pages

    /// Which quick-link subtitle bucket a list counts toward.
    public enum CountBucket: Sendable, Codable { case overdue, upcoming, noDueDate }

    /// One Home Assistant `todo` list shown as a section.
    public struct TodoList: Hashable, Sendable, Identifiable, Codable {
        public var title: String
        public var entityId: String
        /// Script run instead of `todo.update_item` when an item is checked off (admin To-Do).
        public var completionScript: String?
        public var countBucket: CountBucket?
        /// Completed items are hidden (the web default).
        public var hideCompleted = true
        /// The list is skipped while its entity reports no open items.
        public var hideWhenNoOpenItems = false
        /// Only these Home Assistant users see the list; empty means everyone.
        public var userIds: [String] = []

        public var id: String { entityId }

        /// Whether the signed-in `userId` sees this list, given the list entity's open-item count (web `todoListVisible`).
        ///
        /// - Parameter keepsOpen: A row was just ticked and still offers Undo, so the list stays even though its open count
        ///   already reads zero.
        public func isVisible(to userId: String?, openItems: EntityState?, keepsOpen: Bool = false) -> Bool {
            if !userIds.isEmpty {
                guard let userId, userIds.contains(userId) else { return false }
            }
            guard hideWhenNoOpenItems, !keepsOpen else { return true }
            return (openItems?.numericState ?? 0) > 0
        }
    }

    /// What the page's Add button creates.
    public enum AddAction: Hashable, Sendable, Codable {
        /// A task from the household task service, preassigned to this assignee value ("" is Anyone).
        case assignedTask(defaultAssignee: String)
        /// A grocery item on this list.
        case groceryItem(entityId: String)
        /// An admin to-do (synced to GitHub; may carry images).
        case adminTodo(entityId: String)
    }

    /// A page of todo lists (web `TodoPageConfig`).
    public struct Page: Hashable, Sendable, Identifiable, Codable {
        /// Route path, e.g. `alexs-chores`.
        public var id: String
        public var title: String
        public var lists: [TodoList]
        public var emptyTitle: String
        public var emptyDescription: String
        /// Shows the vacation message instead of "nice job" while Vacation Mode is on.
        public var hiddenByVacation = false
        public var hideListHeaders = false
        /// Tasks come from the household task service: rows are editable through the task form and lay out as a grid.
        public var hasTaskForm = false
        /// The resident whose chores these are (personalized empty state).
        public var resident: Resident?
        /// The empty-state text for the page's own resident; absent keeps the compiled "no chores due" wording.
        public var ownEmptyDescription: String?
        public var addAction: AddAction

        /// Creates a page.
        public init(
            id: String, title: String, lists: [TodoList], emptyTitle: String, emptyDescription: String,
            hiddenByVacation: Bool = false, hideListHeaders: Bool = false, hasTaskForm: Bool = false,
            resident: Resident? = nil, ownEmptyDescription: String? = nil, addAction: AddAction
        ) {
            self.id = id
            self.title = title
            self.lists = lists
            self.emptyTitle = emptyTitle
            self.emptyDescription = emptyDescription
            self.hiddenByVacation = hiddenByVacation
            self.hideListHeaders = hideListHeaders
            self.hasTaskForm = hasTaskForm
            self.resident = resident
            self.ownEmptyDescription = ownEmptyDescription
            self.addAction = addAction
        }

        /// Whether rows can be deleted: DoneTick tasks and groceries (`todo.remove_item` after a confirmation). The admin
        /// To-Do is synced to GitHub issues, so it can only be renamed or completed.
        public var deletesItems: Bool {
            if hasTaskForm { return true }
            if case .groceryItem = addAction { return true }
            return false
        }

        /// The first authored list authorized to create an assigned task for the current viewer.
        public func assignedTaskList(for viewerUserId: String?) -> TodoList? {
            guard case .assignedTask = addAction else { return nil }
            return lists.first { list in
                list.userIds.isEmpty || viewerUserId.map { list.userIds.contains($0) } == true
            }
        }

        /// Whether rows can be renamed (the admin To-Do only).
        public var editsAdminTodo: Bool {
            if case .adminTodo = addAction { return true }
            return false
        }

        /// The empty-state description for `viewer`: personal when it is their own page, vacation copy when hidden.
        public func emptyDescription(viewer: Resident?, vacationModeOn: Bool) -> String {
            if hiddenByVacation && vacationModeOn { return ChoresConfig.vacationEmptyDescription }
            if let resident, resident == viewer { return ownEmptyDescription ?? "You have no chores due. Nice job!" }
            return emptyDescription
        }
    }

    // MARK: - Entities

    /// The vacation-mode helper: follows ``Vacation/modeEntityId``.
    public static var vacationModeEntityId: String { HouseConfig.vacationModeEntityId }
    /// Web `pageVacation.empty.description`: the server's document.
    public static var vacationEmptyDescription: String { HouseConfigSource.active.read { $0.chores.vacationEmptyDescription } ?? "" }
    /// The admin To-Do list (web `ADMIN_TODO_ENTITY_ID`).
    public static var adminTodoEntityId: String { HouseConfigSource.active.read { $0.chores.adminTodoEntityId } ?? "" }
    /// Grocery list.
    public static var groceryEntityId: String { InventoryConfig.groceryEntityId }
    /// Endpoint for admin to-dos with images (multipart POST, `CreateTodoItemSheet.tsx`).
    public static var adminTodoUploadPath: String { HouseConfigSource.active.read { $0.chores.adminTodoUploadPath } ?? "" }

    // MARK: - Pages

    /// The page with this route path, or an empty placeholder when the document has none (no document yet): the lists come
    /// from the document, so the placeholder holds none.
    private static func page(_ id: String, orPlaceholder title: String) -> Page {
        page(id) ?? Page(
            id: id, title: title, lists: [], emptyTitle: "Nothing To Show", emptyDescription: "",
            addAction: .assignedTask(defaultAssignee: "")
        )
    }

    /// The Chores tab's own lists: the signed-in resident's chores grouped by time of day (route `chores`).
    public static var chores: Page { page("chores", orPlaceholder: "Chores") }
    /// Groceries (route `groceries`).
    public static var groceries: Page { page("groceries", orPlaceholder: "Groceries") }
    /// Chores nobody is assigned to (route `unassigned-chores`).
    public static var unassignedChores: Page { page("unassigned-chores", orPlaceholder: "Unassigned Chores") }
    /// Home improvement tasks (route `home-improvement-chores`).
    public static var homeImprovementChores: Page { page("home-improvement-chores", orPlaceholder: "Home Improvement Tasks") }
    /// The admin To-Do page (route `to-do`).
    public static var adminTodo: Page { page("to-do", orPlaceholder: "To-Do") }

    /// Every page, keyed by route path: the server's document.
    public static var pages: [Page] { HouseConfigSource.active.read { $0.chores.pages } ?? [] }

    /// The page for a route path.
    public static func page(_ id: String) -> Page? { pages.first { $0.id == id } }

    /// Whether the admin To-Do shows for `viewer`: everyone but a person the document hides it from (web
    /// `isDashboardPathVisibleToResident`); a viewer who is not a resident sees it.
    public static func showsAdminTodo(to viewer: Resident?) -> Bool { viewer?.person.seesAdminTodo ?? true }

    // MARK: - Quick links

    /// A Chores tab quick link to a sub-page.
    public struct QuickLink: Hashable, Sendable, Identifiable {
        public var title: String
        public var page: Page
        /// sRGB 0...255, the web's card colour. Reference only: the app colours tiles by `ColorFamily` in HassDesign
        /// because these collide with device families (owner, 2026-10-16).
        public var color: (red: Double, green: Double, blue: Double)
        public var countsGroceries = false
        public var resident: Resident?

        public var id: String { page.id }

        /// "Your Tasks" on the viewer's own link, the web's personalized title.
        public func title(viewer: Resident?) -> String {
            guard let resident, let viewer else { return title }
            return resident == viewer ? "Your Chores" : "\(resident.name)'s Chores"
        }

        /// The subtitle from the page's list counts.
        public func subtitle(_ entity: (String) -> EntityState?) -> String {
            let counts = ChoresConfig.counts(for: page, entity)
            return countsGroceries ? ChoresConfig.grocerySubtitle(counts.total) : ChoresConfig.choreSubtitle(counts)
        }

        /// The navigation tile's state line (owner, 2026-10-27, item 26): the open count the numeral used to carry,
        /// "3 open · 2 overdue". See ``ChoresConfig/openSubtitle(_:)``.
        public func openSubtitle(_ entity: (String) -> EntityState?) -> String {
            ChoresConfig.openSubtitle(ChoresConfig.counts(for: page, entity))
        }

        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        public func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// The Chores tab quick links, in web order: the server's document (each link finds its page by id; a link whose page
    /// is missing is dropped).
    public static var quickLinks: [QuickLink] {
        guard let server = HouseConfigSource.active.read({ $0.chores.quickLinks }) else { return [] }
        let pages = pages
        return server.compactMap { link in
            pages.first { $0.id == link.pageId }.map {
                QuickLink(
                    title: link.title, page: $0, color: (link.tint.red, link.tint.green, link.tint.blue),
                    countsGroceries: link.countsGroceries, resident: link.resident
                )
            }
        }
    }

    // MARK: - Counts

    /// Open-item counts behind a quick-link subtitle.
    public struct Counts: Equatable, Sendable {
        public var overdue = 0
        public var upcoming = 0
        public var noDueDate = 0
        public var total = 0

        public init(overdue: Int = 0, upcoming: Int = 0, noDueDate: Int = 0, total: Int = 0) {
            self.overdue = overdue
            self.upcoming = upcoming
            self.noDueDate = noDueDate
            self.total = total
        }
    }

    /// Sums each list entity's open-item count into its bucket (web `choreQuickLinkCounts`).
    public static func counts(for page: Page, _ entity: (String) -> EntityState?) -> Counts {
        page.lists.reduce(into: Counts()) { counts, list in
            let value = entity(list.entityId)?.numericState ?? 0
            let count = value.isFinite && value > 0 ? Int(value) : 0
            switch list.countBucket {
            case .overdue: counts.overdue += count
            case .upcoming: counts.upcoming += count
            case .noDueDate: counts.noDueDate += count
            case nil: break
            }
            counts.total += count
        }
    }

    private static func pluralized(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }

    /// "2 overdue tasks · 1 task listed": overdue outranks upcoming; undated tasks are a second clause.
    public static func choreSubtitle(_ counts: Counts) -> String {
        let dated = counts.overdue > 0
            ? pluralized(counts.overdue, "overdue task", "overdue tasks")
            : counts.upcoming > 0 ? pluralized(counts.upcoming, "upcoming task", "upcoming tasks") : ""
        let undated = counts.noDueDate > 0 ? pluralized(counts.noDueDate, "task listed", "tasks listed") : ""
        if !dated.isEmpty && !undated.isEmpty { return "\(dated) · \(undated)" }
        return [dated, undated].first { !$0.isEmpty } ?? "No tasks listed"
    }

    /// A quick-link tile's state line (owner, 2026-10-27, item 26): how many are open and how many of those are overdue, in place of
    /// the numeral. "3 open · 2 overdue", "3 open" when none is overdue, "Nothing open" at zero. The same for Groceries (no list there
    /// is ever overdue).
    public static func openSubtitle(_ counts: Counts) -> String {
        guard counts.total > 0 else { return "Nothing open" }
        return counts.overdue > 0 ? "\(counts.total) open · \(counts.overdue) overdue" : "\(counts.total) open"
    }

    /// "3 items" or "No groceries listed".
    public static func grocerySubtitle(_ count: Int) -> String {
        count > 0 ? pluralized(count, "item", "items") : "No groceries listed"
    }
}
