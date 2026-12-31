import Foundation
@testable import HassCore
import HassTestSupport
import Testing

/// Room pages: config parity with the web, the room grid's ranking, state text, and what each card shows, opens
/// and sends.
@MainActor
@Suite(.demoHouse)
struct RoomsTests {
    func card(_ page: String, _ title: String) -> RoomCard {
        RoomsConfig.page(id: page)!.allCards.first { $0.title == title }!
    }

    // MARK: Tones and sides

    @Test func everyCardKindHasATone() {
        let tones = Dictionary(uniqueKeysWithValues: RoomCardKind.allCases.map { ($0, $0.tone) })
        #expect(tones[.light] == .light && tones[.wakeLight] == .light)
        #expect(tones[.air] == .air && tones[.contact] == .contact)
        #expect(tones[.vacuum] == .vacuum && tones[.media] == .media && tones[.power] == .power)
        #expect(tones[.grill] == .warning && tones[.appliance] == .neutral && tones[.laundry] == .neutral)
        #expect(tones[.vent] == .climate && tones[.fan] == .climate && tones[.humidifier] == .climate)
    }

    @Test func residentsAreFoundByTheirHomeAssistantUserId() {
        #expect(HouseholdResident.forUserId(" \(HouseholdResident.resident1.haUserId.uppercased()) ") == .resident1)
        #expect(HouseholdResident.forUserId(HouseholdResident.resident2.haUserId) == .resident2)
        #expect(HouseholdResident.forUserId(nil) == nil && HouseholdResident.forUserId("  ") == nil && HouseholdResident.forUserId("x") == nil)
    }

    @Test func aSectionTakesAnExplicitSideOrNone() {
        #expect(RoomSection("A").foldSide == nil)
        #expect(RoomSection("B", foldSide: .trailing).foldSide == .trailing)
        #expect(RoomSectionSide(rawValue: "leading") == .leading)
    }

    // MARK: Config parity

    @Test func sixteenRoomsInWebOrderMatchTheRoomGrid() {
        #expect(RoomsConfig.pages.count == 16)
        #expect(Set(RoomsConfig.pages.map(\.id)) == Set(RoomNavigation.items.map(\.path)))
        #expect(RoomsConfig.pages.first?.id == "living-room")
        #expect(RoomsConfig.pages.last?.id == "entryway")
        for page in RoomsConfig.pages {
            #expect(RoomNavigation.item(for: page.id)?.title == page.title, "\(page.id)")
            #expect(Set(page.allCards.map(\.id)).count == page.allCards.count, "\(page.id) has duplicate card ids")
        }
    }

    @Test func hiddenSectionsStayOffThePage() {
        let music = RoomsConfig.page(id: "studio")!
        #expect(music.sections.contains { $0.title == "Quick App Launch" })
        #expect(!music.visibleSections.contains { $0.title == "Quick App Launch" })
        #expect(music.optimisticRemoteId == "studio-remote")
    }

    @Test func roomsWithoutSectionsAreEmpty() {
        for id in ["hallway", "entryway"] { #expect(RoomsConfig.page(id: id)!.visibleSections.isEmpty) }
    }

    // MARK: Room grid ranking

    @Test func mostVisitedRoomsComeFirstAndTiesKeepConfigOrder() {
        let counts = ["counter.demo_kitchen_1": "12", "counter.demo_gym_1": "3.0", "counter.demo_office_1": "3"]
        let ranked = RoomNavigation.ranked { counts[$0] }.map(\.path)
        #expect(Array(ranked.prefix(3)) == ["kitchen", "gym", "office"])
        #expect(ranked[3] == "living-room")
        #expect(ranked.count == 16)
    }

    /// The grid re-ranks as Home Assistant's counters change: a visit counted by the script reaches the store through the
    /// websocket, and the next read puts that room first. Equal counts keep the configured order. The counters live in
    /// Home Assistant, so a cold launch from the disk snapshot ranks the same way.
    @Test func theGridReRanksAsVisitCountersChange() {
        let store = EntityStore()
        func counter(_ path: String, _ count: Int) -> EntityState {
            EntityState(entityId: RoomNavigation.item(for: path)!.accessCounterEntityId, state: String(count))
        }
        func ranked(_ store: EntityStore) -> [String] { RoomNavigation.ranked { store.entity($0).state?.state }.map(\.path) }
        #expect(ranked(store) == RoomNavigation.items.map(\.path), "No counters: configured order")
        store.replaceAll([counter("gym", 4), counter("office", 4), counter("kitchen", 1)])
        #expect(Array(ranked(store).prefix(3)) == ["gym", "office", "kitchen"])
        store.apply([counter("kitchen", 5)])
        #expect(Array(ranked(store).prefix(3)) == ["kitchen", "gym", "office"])
        store.apply([counter("office", 6)])
        #expect(Array(ranked(store).prefix(3)) == ["office", "kitchen", "gym"])
        let restored = EntityStore()
        restored.replaceAll(Array(store.allValues.values), freshness: .snapshot(savedAt: Date()))
        #expect(ranked(restored) == ranked(store))
    }

    @Test func unreadableCountersCountAsZero() {
        #expect(RoomNavigation.accessCount(nil) == 0)
        #expect(RoomNavigation.accessCount("unavailable") == 0)
        #expect(RoomNavigation.accessCount("-2") == 0)
        #expect(RoomNavigation.accessCount("7") == 7)
    }

    // MARK: Quick Links

    @Test func sprinklersShowOnlyWhenEnabled() {
        #expect(!QuickLinks.visible { _ in "off" }.contains { $0.id == "sprinklers" })
        #expect(QuickLinks.visible { $0 == SprinklersConfig.visibilityEntityId ? "on" : nil }.contains { $0.id == "sprinklers" })
        #expect(QuickLinks.visible { _ in nil }.count == 6)
    }

    @Test func foodSubtitleUsesTheTotalElseTheSpaces() {
        #expect(QuickLinks.allFoodSubtitle { [QuickLinks.totalItemsEntityId: "12", QuickLinks.expiringSoonEntityId: "2"][$0] }
            == "12 Items • 2 Expiring Soon")
        let spaces = Dictionary(uniqueKeysWithValues: QuickLinks.foodSpaceEntityIds.map { ($0, "1") })
        #expect(QuickLinks.allFoodSubtitle { spaces[$0] } == "\(QuickLinks.foodSpaceEntityIds.count) \(QuickLinks.foodSpaceEntityIds.count == 1 ? "Item" : "Items") • 0 Expiring Soon")
        #expect(QuickLinks.allFoodSubtitle { _ in nil } == "0 Items • 0 Expiring Soon")
    }

    @Test func securityLooksFollowTheAlarm() {
        #expect(QuickLinks.securityAppearance("armed_away").icon == "mdi:shield")
        #expect(QuickLinks.securityAppearance("disarmed").icon == "mdi:shield-off")
        #expect(QuickLinks.securityAppearance("triggered").icon == "mdi:shield-alert")
    }

    @Test func groceriesSubtitleCountsItems() {
        #expect(RoomsConfig.Groceries.subtitle(count: "0") == "No groceries listed")
        #expect(RoomsConfig.Groceries.subtitle(count: "1") == "1 item")
        #expect(RoomsConfig.Groceries.subtitle(count: "4") == "4 items")
        #expect(RoomsConfig.Groceries.subtitle(count: nil) == "No groceries listed")
    }

    // MARK: Contact card subtitle

    @Test func contactCardSubtitleYieldsToAuthoredSubtitleOrShowState() {
        let open = EntityState(entityId: "binary_sensor.contact_test_front", state: "on")
        let closed = EntityState(entityId: "binary_sensor.contact_test_front", state: "off")
        let unknown = EntityState(entityId: "binary_sensor.contact_test_front", state: "unknown")
        let gone = EntityState(entityId: "binary_sensor.contact_test_front", state: "unavailable")
        func line(_ e: EntityState, sources: Bool = false, show: Bool = false, action: Bool = false, power: Bool = false,
                  authored: String? = "Authored") -> String? {
            RoomFormat.contactCardSubtitle(authored: authored, entity: e, hasAction: action, hasPower: power,
                                           hasSubtitleSources: sources, showState: show)
        }
        // Nothing authored: native's rule applies (blank for Open and Closed, words for Unavailable and Unknown).
        #expect(line(open) == "")
        #expect(line(closed) == "")
        #expect(line(unknown) == "Unknown")
        #expect(line(gone) == "Unavailable")
        // A subtitle source, showState, an action or a power keeps the authored line.
        #expect(line(open, sources: true) == "Authored")
        #expect(line(open, show: true) == "Authored")
        #expect(line(open, action: true) == "Authored")
        #expect(line(open, power: true) == "Authored")
        #expect(line(open, authored: nil) == "")
    }

    @Test func contactCardSpokenValueFollowsWhatIsDrawn() {
        let open = EntityState(entityId: "binary_sensor.contact_test_front", state: "on")
        let gone = EntityState(entityId: "binary_sensor.contact_test_front", state: "unavailable")
        #expect(RoomFormat.contactCardSpokenValue(entity: open, drawn: "") == "Open")
        #expect(RoomFormat.contactCardSpokenValue(entity: open, drawn: nil) == "Open")
        #expect(RoomFormat.contactCardSpokenValue(entity: open, drawn: "Open") == "Open")
        #expect(RoomFormat.contactCardSpokenValue(entity: open, drawn: "80 %") == "Open, 80 %")
        #expect(RoomFormat.contactCardSpokenValue(entity: gone, drawn: "Unavailable") == "Unavailable")
    }

    // MARK: Formatting

    @Test func compactStatesMatchTheWeb() {
        #expect(RoomFormat.compact(nil) == "Unavailable")
        #expect(RoomFormat.compact(EntityState(entityId: "binary_sensor.contact_test_front", state: "on")) == "Open")
        #expect(RoomFormat.compact(EntityState(entityId: "binary_sensor.demo_motion", state: "off")) == "Clear")
        #expect(RoomFormat.compact(EntityState(entityId: "light.demo_kitchen_item_1", state: "on")) == "On")
        #expect(RoomFormat.compact(EntityState(entityId: "sensor.demo_temp", state: "71.2")) == "71.2")
        // A status word is title-cased; a time, a range and a unit are left alone.
        #expect(RoomFormat.compact(EntityState(entityId: "sensor.demo_bedroom_1_light_1", state: "scheduled")) == "Scheduled")
        #expect(RoomFormat.compact(EntityState(entityId: "sensor.demo_bedroom_1_light_1", state: "6:45 AM")) == "6:45 AM")
        #expect(RoomFormat.compact(EntityState(entityId: "input_text.demo_input_text_2", state: "21-34")) == "21-34")
        #expect(RoomFormat.compact(EntityState(entityId: "vacuum.demo_x", state: "returning")) == "Returning")
    }

    @Test func contactWords() {
        #expect(RoomFormat.contact(EntityState(entityId: "binary_sensor.demo_a", state: "on")) == "Open")
        #expect(RoomFormat.contact(EntityState(entityId: "binary_sensor.demo_a", state: "off")) == "Closed")
        #expect(RoomFormat.contact(EntityState(entityId: "binary_sensor.demo_a", state: "unknown")) == "Unknown")
    }

    @Test func cardDistinguishesUnknownFromUnavailableUnlessALabelIsAuthored() {
        let id = "sensor.fixture_reading"
        var card = RoomCard("Reading", id, icon: "mdi:gauge", kind: .appliance)
        #expect(RoomFormat.cardState(card, nil) == "Unavailable")
        for (raw, word) in [("on", "On"), ("off", "Off"), ("unknown", "Unknown"), ("unavailable", "Unavailable")] {
            #expect(RoomFormat.cardState(card, EntityState(entityId: id, state: raw)) == word)
        }
        card.stateLabels["unknown"] = "Waiting for reading"
        #expect(RoomFormat.cardState(card, EntityState(entityId: id, state: "unknown")) == "Waiting for reading")
    }

    @Test(.demoHouse) func unitsJoinTheReading() {
        let humidity = EntityState(entityId: "sensor.demo_h", state: "45", attributes: ["unit_of_measurement": .string("%")])
        #expect(RoomFormat.withUnit(humidity) == "45%")
    }

    @Test func contactSummariesNameWhatIsOpen() {
        let group = RoomGroup("Test", entityId: "binary_sensor.test", [
            RoomGroupItem("Front Door", "binary_sensor.demo_front"),
            RoomGroupItem("Back Door", "binary_sensor.demo_back"),
            RoomGroupItem("Window", "binary_sensor.demo_window"),
        ])
        func summary(_ open: Set<String>) -> String {
            RoomFormat.contactSummary(group) { EntityState(entityId: $0, state: open.contains($0) ? "on" : "off") }
        }
        #expect(summary([]) == "All Closed")
        #expect(summary(["binary_sensor.demo_front"]) == "1 Door Open")
        #expect(summary(["binary_sensor.demo_front", "binary_sensor.demo_back"]) == "All Doors Open")
        #expect(summary(["binary_sensor.demo_window", "binary_sensor.demo_front"]) == "Window Open, 1 Door Open")
    }

    // MARK: Cards

    // MARK: Residents and visits

    @Test func residentsResolveFromTheSignedInUser() {
        for resident in HouseholdResident.allCases {
            #expect(HouseholdResident.forUserId(resident.haUserId) == resident)
            #expect(HouseholdResident.forUserId(" \(resident.haUserId.uppercased()) ") == resident)
        }
        #expect(HouseholdResident.forUserId(nil) == nil)
        #expect(HouseholdResident.forUserId("  ") == nil)
        #expect(HouseholdResident.forUserId("someone-else") == nil)
    }

    @Test(.demoHouse) func cardAndItemIdsAreUnique() {
        for page in RoomsConfig.pages {
            #expect(Set(page.allCards.map(\.id)).count == page.allCards.count, "\(page.id)")
        }
        let item = RoomModalItem("Vent 1", "cover.demo_living_room_vent_1", icon: "mdi:air-filter")
        #expect(item.id == "cover.demo_living_room_vent_1Vent 1")
    }

    @Test func accessCountsParseLikeTheWeb() {
        #expect(RoomNavigation.accessCount("7") == 7)
        #expect(RoomNavigation.accessCount("7.0") == 7)
        #expect(RoomNavigation.accessCount(" 4 ") == 4)
        #expect(RoomNavigation.accessCount("7.5") == 0)
        #expect(RoomNavigation.accessCount("-1") == 0)
        #expect(RoomNavigation.accessCount("unavailable") == 0)
        #expect(RoomNavigation.accessCount("") == 0)
        #expect(RoomNavigation.accessCount(nil) == 0)
    }

    // MARK: Formatting edge cases

    @Test func compactAndLabelStatesCoverEveryBranch() {
        func e(_ id: String, _ state: String, _ attributes: [String: JSONValue] = [:]) -> EntityState {
            EntityState(entityId: id, state: state, attributes: attributes)
        }
        #expect(RoomFormat.compact(e("sensor.demo_a", "unavailable")) == "Unavailable")
        #expect(RoomFormat.compact(e("binary_sensor.contact_test_front_door", "on")) == "Open")
        #expect(RoomFormat.compact(e("binary_sensor.contact_test_front_door", "off")) == "Closed")
        #expect(RoomFormat.compact(e("binary_sensor.demo_motion", "on")) == "Active")
        #expect(RoomFormat.compact(e("binary_sensor.demo_motion", "off")) == "Clear")
        #expect(RoomFormat.contact(e("binary_sensor.demo_door", "unavailable")) == "Unavailable")
        #expect(RoomFormat.contact(e("binary_sensor.demo_door", "unknown")) == "Unknown")
        #expect(RoomFormat.contact(e("binary_sensor.demo_door", "ajar")) == "Ajar")
        #expect(RoomFormat.isActive(e("alarm_control_panel.demo_home", "armed_away")))
        #expect(!RoomFormat.isActive(e("alarm_control_panel.demo_home", "disarmed")))
    }
}
