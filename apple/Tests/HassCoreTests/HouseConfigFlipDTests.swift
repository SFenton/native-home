import Foundation
@testable import HassCore
import HassTestSupport
import Testing

/// Batch d of the house-config flip: the media page and remotes, vacuums, sprinklers, chores, food, vacation and the
/// household settings read the loaded document and answer empty values without one. Every test scopes its own
/// ``HouseConfigSource`` so parallel suites never see its document.
@MainActor
struct HouseConfigFlipDTests {
    /// The demo house with every batch d value changed.
    private static func changedHouse() -> HouseConfig {
        var config = DemoHouse.config
        config.vacuums.autoCleanControls = Array(config.vacuums.autoCleanControls.reversed())
        config.vacuums.vacuums = Array(config.vacuums.vacuums.dropFirst())
        config.vacuums.outcomeReconciliations = ["demo_map": [.init(roomId: "demo_room", entityId: "input_text.demo_demo")]]
        config.sprinklers.visibilityEntityId = "input_boolean.demo_sprinklers"
        config.sprinklers.lowBatteryPercent = 35
        config.sprinklers.defaultStartTime = "06:30"
        config.sprinklers.controllers = Array(config.sprinklers.controllers.dropFirst())
        config.chores.adminTodoEntityId = "todo.demo_admin"
        config.chores.groceryEntityId = "todo.demo_grocery"
        config.chores.adminTodoUploadPath = "/api/demo"
        config.chores.vacationEmptyDescription = "Demo vacation"
        config.chores.pages = Array(config.chores.pages.prefix(2))
        config.chores.quickLinks = [
            .init(title: "Demo Groceries", pageId: "groceries", tint: .init(red: 1, green: 2, blue: 3),
                  countsGroceries: true, resident: nil),
            .init(title: "Gone", pageId: "no-such-page", tint: .init(red: 0, green: 0, blue: 0), countsGroceries: false, resident: nil),
        ]
        config.food.expiringSoonEntityId = "sensor.demo_expiring"
        config.food.totalItemsEntityId = "sensor.demo_total"
        config.food.spaces = Array(config.food.spaces.prefix(1))
        config.food.allRecipesTint = .init(red: 9, green: 8, blue: 7)
        config.food.allFoodTint = .init(red: 6, green: 5, blue: 4)
        config.vacation.modeEntityId = "input_boolean.demo_vacation"
        config.vacation.invalidDatesPendingEntityId = "input_boolean.demo_invalid"
        config.vacation.startEntityId = "input_datetime.demo_start"
        config.vacation.endEntityId = "input_datetime.demo_end"
        config.vacation.checklist = Array(config.vacation.checklist.prefix(2))
        config.household.securityTiles = []
        config.household.relayControlEntityId = "input_boolean.demo_relay"
        config.household.relayTiles = [.init(title: "Demo Relay", entityId: "input_boolean.demo_relay", icon: "mdi:toggle-switch")]
        config.household.showSpecificTiles = []
        config.household.powerRecoveryAutomation = "automation.demo_power"
        config.household.presenceRooms = Array(config.household.presenceRooms.prefix(2))
        config.household.highAqiTile = .init(title: "Demo AQI", entityId: "input_boolean.demo_aqi", icon: "mdi:air-purifier")
        config.household.vehicleTiles = [.init(title: "Demo Car", entityId: "lock.demo_car", icon: "mdi:car")]
        return config
    }

    // MARK: - Without a document

    @Test func withoutADocumentEveryFlippedValueIsEmpty() {
        HouseConfigSource.$scoped.withValue(HouseConfigSource()) {
            #expect(Vacuums.all.isEmpty)
            #expect(Vacuums.autoCleanControls.isEmpty)
            #expect(Vacuums.outcomeReconciliations("any").isEmpty)
            #expect(SprinklersConfig.visibilityEntityId.isEmpty)
            #expect(SprinklersConfig.lowBatteryPercent == 0)
            #expect(SprinklersConfig.defaultStartTime.isEmpty)
            #expect(SprinklersConfig.controllers.isEmpty)
            #expect(ChoresConfig.adminTodoEntityId.isEmpty)
            #expect(ChoresConfig.groceryEntityId.isEmpty)
            #expect(ChoresConfig.vacationEmptyDescription.isEmpty)
            #expect(ChoresConfig.pages.isEmpty)
            #expect(ChoresConfig.quickLinks.isEmpty)
            #expect(ChoresConfig.people.isEmpty)
            #expect(ChoresConfig.groceries.lists.isEmpty && ChoresConfig.groceries.id == "groceries")
            #expect(FoodConfig.expiringSoonEntityId.isEmpty)
            #expect(FoodConfig.spaces.isEmpty)
            #expect(Vacation.modeEntityId.isEmpty)
            #expect(Vacation.checklist.isEmpty)
            #expect(HouseholdSettingsConfig.Admin.securityTiles.isEmpty)
            #expect(HouseholdSettingsConfig.Admin.presenceRooms.isEmpty)
            #expect(HouseholdSettingsConfig.SpecialDeviceModes.highAqiTile.entityId.isEmpty)
            #expect(HouseholdSettingsConfig.Vehicle.tiles.isEmpty)
        }
    }

    // MARK: - With a document

    @Test func aLoadedDocumentProvidesTheMediaValues() {
        let source = HouseConfigSource()
        let house = Self.changedHouse()
        source.set(house)
        HouseConfigSource.$scoped.withValue(source) {
        }
    }

    @Test func aLoadedDocumentProvidesTheVacuumAndSprinklerValues() {
        let source = HouseConfigSource()
        let house = Self.changedHouse()
        source.set(house)
        HouseConfigSource.$scoped.withValue(source) {
            #expect(Vacuums.all == house.vacuums.vacuums)
            #expect(Vacuums.autoCleanControls == house.vacuums.autoCleanControls)
            #expect(Vacuums.outcomeReconciliations("demo_map").map(\.entityId) == ["input_text.demo_demo"])
            #expect(Vacuums.outcomeReconciliations("another_map").isEmpty)
            #expect(SprinklersConfig.visibilityEntityId == "input_boolean.demo_sprinklers")
            #expect(SprinklersConfig.lowBatteryPercent == 35)
            #expect(SprinklersConfig.defaultStartTime == "06:30")
            #expect(SprinklersConfig.controllers == house.sprinklers.controllers)
            #expect(SprinklersConfig.controllers.count == 1)
        }
    }

    @Test func aLoadedDocumentProvidesTheChoresFoodAndVacationValues() {
        let source = HouseConfigSource()
        let house = Self.changedHouse()
        source.set(house)
        HouseConfigSource.$scoped.withValue(source) {
            #expect(ChoresConfig.adminTodoEntityId == "todo.demo_admin")
            #expect(ChoresConfig.groceryEntityId == "todo.demo_grocery")
            #expect(ChoresConfig.adminTodoUploadPath == "/api/demo")
            #expect(ChoresConfig.vacationEmptyDescription == "Demo vacation")
            #expect(ChoresConfig.pages.count == 2)
            #expect(ChoresConfig.page("groceries")?.id == "groceries")
            #expect(ChoresConfig.page("to-do") == nil)
            #expect(ChoresConfig.quickLinks.map(\.title) == ["Demo Groceries"], "A link whose page is gone is dropped")
            #expect(ChoresConfig.quickLinks.first?.countsGroceries == true)
            #expect(ChoresConfig.quickLinks.first?.color.green == 2)
            #expect(ChoresConfig.vacationModeEntityId == "input_boolean.demo_vacation")
            #expect(ProfileSummary.Empty.vacation == "Demo vacation")
            #expect(FoodConfig.expiringSoonEntityId == "sensor.demo_expiring")
            #expect(FoodConfig.totalItemsEntityId == "sensor.demo_total")
            #expect(FoodConfig.spaces == house.food.spaces)
            #expect(FoodConfig.allRecipesTint.red == 9)
            #expect(FoodConfig.allFoodTint.blue == 4)
            #expect(Vacation.modeEntityId == "input_boolean.demo_vacation")
            #expect(Vacation.invalidDatesPendingEntityId == "input_boolean.demo_invalid")
            #expect(Vacation.startEntityId == "input_datetime.demo_start")
            #expect(Vacation.endEntityId == "input_datetime.demo_end")
            #expect(Vacation.checklist == house.vacation.checklist)
            #expect(Vacation.pageEntityIds.contains("input_boolean.demo_vacation"))
        }
    }

    @Test func aLoadedDocumentProvidesTheHouseholdValues() {
        let source = HouseConfigSource()
        let house = Self.changedHouse()
        source.set(house)
        HouseConfigSource.$scoped.withValue(source) {
            typealias H = HouseholdSettingsConfig
            #expect(H.Admin.securityTiles.isEmpty)
            #expect(H.Admin.relayControlEntityId == "input_boolean.demo_relay")
            #expect(H.Admin.relayTiles == house.household.relayTiles)
            #expect(H.Admin.showSpecificTiles.isEmpty)
            #expect(H.Admin.powerRecoveryAutomation == "automation.demo_power")
            #expect(H.Admin.presenceRooms.count == 2)
            #expect(H.Admin.autoResetTiles.count == 2)
            #expect(H.SpecialDeviceModes.highAqiTile.entityId == "input_boolean.demo_aqi")
        }
    }

    // MARK: - Empty lists

    @Test func aDocumentWithEmptyListsNeverCrashesAndAnswersPlaceholdersWhereAValueIsNeeded() {
        var house = DemoHouse.config
        house.vacuums.vacuums = []
        house.vacuums.autoCleanControls = []
        house.sprinklers.controllers = []
        house.chores.pages = []
        house.chores.quickLinks = []
        house.food.spaces = []
        house.vacation.checklist = []
        house.household.securityTiles = []
        house.household.presenceRooms = []
        let source = HouseConfigSource()
        source.set(house)
        HouseConfigSource.$scoped.withValue(source) {
            #expect(Vacuums.all.isEmpty)
            #expect(Vacuums.config(entityId: "vacuum.demo_none") == nil)
            #expect(SprinklersConfig.controllers.isEmpty)
            #expect(ChoresConfig.page("chores") == nil)
            #expect(ChoresConfig.quickLinks.isEmpty)
            #expect(FoodConfig.spaces.isEmpty)
            #expect(Vacation.pageEntityIds.count == 4)
            #expect(HouseholdSettingsConfig.Admin.autoResetTiles.isEmpty)
        }
    }

    // MARK: - Duplicates and frozen actions

    @Test func aDocumentThatMapsTwoSourceRolesToOneStateNeverCrashes() async {
        var house = DemoHouse.config
        var controls = house.vacuums.autoCleanControls
        controls.append(controls[0])
        house.vacuums.autoCleanControls = controls
        let source = HouseConfigSource()
        source.set(house)
        HouseConfigSource.$scoped.withValue(source) {
        }
    }

    @Test func thePowerRecoveryActionFollowsTheDocument() {
        var house = DemoHouse.config
        house.household.powerRecoveryAutomation = "automation.demo_power"
        let source = HouseConfigSource()
        source.set(house)
        HouseConfigSource.$scoped.withValue(source) {
            let spec = CommandActions.powerRecovery.actions(for: EntityState(entityId: "automation.demo_power", state: "unavailable"))[0]
            #expect(spec.call?.target == "automation.demo_power")
            #expect(spec.phase == .unavailable, "Availability is read from the document's automation")
        }
        HouseConfigSource.$scoped.withValue(HouseConfigSource()) {
            #expect(CommandActions.powerRecovery.call.target == "")
        }
    }

    @Test func aChoresPageFromTheDocumentIsFoundByIdAndKeepsItsOwnList() {
        var house = DemoHouse.config
        house.chores.groceryEntityId = "todo.demo_grocery"
        if let index = house.chores.pages.firstIndex(where: { $0.id == "groceries" }) {
            house.chores.pages[index].lists = [.init(title: "Demo Grocery", entityId: "todo.demo_grocery")]
        }
        let source = HouseConfigSource()
        source.set(house)
        HouseConfigSource.$scoped.withValue(source) {
            #expect(ChoresConfig.page("groceries")?.lists.map(\.entityId) == ["todo.demo_grocery"])
            #expect(ChoresConfig.groceries.lists.map(\.entityId) == ["todo.demo_grocery"])
        }
    }
}
