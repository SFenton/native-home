import Foundation
import Testing
@preconcurrency import HAKit
@preconcurrency import HAKit_Mocks
@testable import HassCore

@MainActor
struct GenericScheduleTests {
    private func definition() throws -> ServerUIScheduleEditor {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent("accept/schedule-editor-fields.json")
        let publication = try ServerUICompositionPublication.decode(ServerUIContractCorpusTests.data( url))
        guard case .scheduleEditor(let editor) = publication.document.pages[0].surface.components[0] else { throw Failure.missing }
        return editor
    }
    private enum Failure: Error { case missing }
    private func schedule(_ days: [Weekday: [HassScheduleBlock]] = [:]) -> HassSchedule {
        HassSchedule(id: "thermostat", name: "Thermostat", icon: "mdi:thermostat", days: days)
    }
    private func rule(_ id: String = "rule", days: [Weekday] = [.monday], start: String = "09:00", end: String = "10:00") -> GenericScheduleRule {
        .init(id: id, label: id, days: days, start: start, end: end, values: ["mode": .string("manual"), "speed": .string("low"),
            "temperature": .number(20), "duration": .number(15), "enabled": .bool(true), "note": .string("")])
    }
    private func block(_ id: String = "rule", start: String = "09:00", end: String = "10:00") -> HassScheduleBlock {
        .init(from: start, to: end, data: ["rule_id": .string(id), "label": .string(id), "rule_days": .array([.string("monday")]),
            "start_time": .string(start), "end_time": .string(end), "mode": .string("manual"), "custom": .bool(true)])
    }
    @Test func parsingAndUnsupportedBlocks() throws {
        let json = JSONValue.object(["id": .string("thermostat"), "name": .string("Thermostat"), "icon": .string("mdi:thermostat"),
            "monday": .array([block().json]), "tuesday": .array([]), "future": .string("kept")])
        let parsed = try #require(HassSchedule(json: json))
        #expect(parsed.days[.monday]?.count == 1)
        #expect(parsed.name == "Thermostat" && parsed.icon == "mdi:thermostat")
        #expect(!parsed.hasUnsupportedBlocks)
        #expect(parsed.extra["future"] == .string("kept"))
        #expect(parsed.updateData["schedule_id"] as? String == "thermostat")
        #expect(parsed.updateData["future"] as? String == "kept")
        #expect(Weekday.allCases.allSatisfy { (parsed.updateData[$0.rawValue] as? [Any]) != nil })
        #expect((parsed.updateData["wednesday"] as? [Any])?.isEmpty == true)
        #expect(HassSchedule(json: .null) == nil)
        #expect(HassSchedule(json: .object(["id": .string("")])) == nil)
        for value: JSONValue in [.object([:]), .array([.null]), .array([.object(["from": .string("25:00"), "to": .string("10:00")])]),
            .array([.object(["from": .string("09:00"), "to": .string("10:00"), "other": .bool(true)])]),
            .array([.object(["from": .string("09:00"), "to": .string("10:00"), "data": .array([])])])] {
            let parsed = HassSchedule(json: .object(["id": .string("thermostat"), "monday": value]))
            #expect(parsed?.hasUnsupportedBlocks == true)
        }
        #expect(HassSchedule.validTime("24:00:00"))
        #expect(!HassSchedule.validTime("24:01") && !HassSchedule.validTime("24:00:01") && !HassSchedule.validTime("1:00"))
    }
    @Test func savesSplitsOvernightAndPreservesUnknownData() async throws {
        let def = try definition(), store = InMemoryHassScheduleStore(schedules: [schedule()])
        let controller = GenericScheduleController(definition: def, store: store)
        await controller.load()
        #expect(controller.ready && controller.canEdit)
        let draft = rule(days: [.monday, .sunday], start: "22:00", end: "06:00")
        try await controller.save(draft)
        let saved = try #require(store.schedules.first)
        #expect(saved.days[.monday]?.first?.to == "24:00")
        #expect(saved.days[.tuesday]?.first?.from == "00:00")
        #expect(saved.days[.sunday]?.first?.to == "24:00")
        #expect(saved.days[.monday]?.last?.data["custom"] == nil)
        #expect(saved.days[.sunday]?.first?.data["rule_days"] == .string("sunday,monday"))
        #expect(saved.days[.monday]?.first?.data["rule_days"] == .string("sunday,monday"))
        #expect(saved.days[.tuesday]?.first?.data["rule_days"] == .string("sunday,monday"))
        await controller.reload()
        #expect(controller.rules.first?.days == [.sunday, .monday])
        var edit = try #require(controller.rules.first)
        edit.end = "00:00"; try await controller.save(edit)
        #expect(store.schedules.first?.days[.tuesday]?.isEmpty == true)
        try await controller.delete(edit.id)
        #expect(controller.rules.isEmpty)
        #expect(Weekday.allCases.allSatisfy { (store.updates.last?.updateData[$0.rawValue] as? [Any])?.isEmpty == true })
        let raw = schedule([.monday: [block()]])
        store.schedules = [raw]; await controller.reload()
        #expect(controller.rules.first?.extraData["custom"] == .bool(true))
        var existing = try #require(controller.rules.first); existing.label = "Updated"
        try await controller.save(existing)
        #expect(store.schedules.first?.days[.monday]?.first?.data["custom"] == .bool(true))
    }
    @Test func readsStringAndArrayRuleDays() async throws {
        for encoded: JSONValue in [.string(" friday, monday ,invalid, "), .array([.string("friday"), .string("monday"), .string("invalid"), .number(1)])] {
            var raw = block(); raw.data["rule_days"] = encoded
            let store = InMemoryHassScheduleStore(schedules: [schedule([.monday: [raw], .friday: [raw]])])
            let controller = GenericScheduleController(definition: try definition(), store: store)
            await controller.load()
            #expect(controller.rules.count == 1)
            #expect(controller.rules.first?.days == [.friday, .monday])
        }
    }
    @Test func conflictsAndValidity() async throws {
        let def = try definition(), store = InMemoryHassScheduleStore(schedules: [schedule([.monday: [block()]])])
        let controller = GenericScheduleController(definition: def, store: store); await controller.load()
        #expect(controller.conflict(for: rule("other", start: "09:30", end: "10:30"))?.id == "rule")
        #expect(controller.conflict(for: rule("other", start: "10:00", end: "11:00")) == nil)
        #expect(controller.conflict(for: rule("other", days: [.tuesday])) == nil)
        #expect(controller.conflict(for: rule("rule")) == nil)
        #expect(controller.isValid(rule()))
        var bad = rule(); bad.label = " "; #expect(!controller.isValid(bad))
        bad = rule(); bad.days = []; #expect(!controller.isValid(bad))
        bad = rule(); bad.days = [.monday, .monday]; #expect(!controller.isValid(bad))
        bad = rule(); bad.start = "24:00"; #expect(!controller.isValid(bad))
        bad = rule(); bad.end = bad.start; #expect(!controller.isValid(bad))
        bad = rule(); bad.values["mode"] = .string("invalid"); #expect(!controller.isValid(bad))
        bad = rule(); bad.values["temperature"] = .number(99); #expect(!controller.isValid(bad))
        bad = rule(); bad.values["enabled"] = .string("true"); #expect(!controller.isValid(bad))
        bad = rule(); bad.values["note"] = .string(String(repeating: "a", count: 41)); #expect(!controller.isValid(bad))
        await #expect(throws: GenericScheduleController.Failure.conflict) { try await controller.save(rule("other")) }
        await #expect(throws: GenericScheduleController.Failure.invalid) { try await controller.save(.init()) }
    }
    @Test func staleGuardUnsupportedAndPermissions() async throws {
        let def = try definition(), store = InMemoryHassScheduleStore(schedules: [schedule()])
        let controller = GenericScheduleController(definition: def, store: store); await controller.load()
        store.schedules = [schedule([.tuesday: [block()]])]
        await #expect(throws: GenericScheduleController.Failure.stale) { try await controller.save(rule()) }
        store.schedules = [schedule()]; await controller.reload()
        store.isAdmin = false; await controller.reload()
        #expect(!controller.canEdit)
        await #expect(throws: GenericScheduleController.Failure.readOnly) { try await controller.save(rule()) }
        await #expect(throws: GenericScheduleController.Failure.readOnly) { try await controller.delete("none") }
        store.isAdmin = true; store.schedules = [HassSchedule(id: "thermostat", hasUnsupportedBlocks: true)]; await controller.reload()
        #expect(!controller.canEdit)
        await #expect(throws: GenericScheduleController.Failure.unsupported) { try await controller.save(rule()) }
        await #expect(throws: GenericScheduleController.Failure.unsupported) { try await controller.delete("none") }
        store.schedules = [schedule()]; await controller.reload()
        await #expect(throws: GenericScheduleController.Failure.notFound) { try await controller.delete("none") }
        store.updateError = Failure.missing
        await #expect(throws: Failure.missing) { try await controller.save(rule()) }
        #expect(controller.rules.isEmpty)
        store.updateError = nil; store.listError = Failure.missing; await controller.reload(); #expect(controller.error != nil)
        store.listError = nil; store.adminError = Failure.missing; await controller.reload(); #expect(controller.error != nil)
        store.adminError = nil; store.schedules = []; await controller.reload()
        await #expect(throws: GenericScheduleController.Failure.unavailable) { try await controller.save(rule()) }
    }
    @Test func hiddenFieldsSummaryDaysAndClock() async throws {
        let def = try definition(), store = InMemoryHassScheduleStore(schedules: [schedule()])
        let controller = GenericScheduleController(definition: def, store: store, now: { Date(timeIntervalSince1970: 0) })
        await controller.load()
        var draft = controller.newDraft(); draft.label = "Thermostat"
        #expect(draft.values["temperature"] == .number(20))
        let field = try #require(def.fields.first { $0.key == "enabled" })
        draft.values["mode"] = .string("auto"); draft.values["temperature"] = .number(25)
        #expect(!controller.isFieldVisible(field, in: draft.values))
        try await controller.save(draft)
        #expect(store.schedules.first?.days[.monday]?.first?.data["enabled"] == .bool(false))
        #expect(store.schedules.first?.days[.monday]?.first?.data["temperature"] == .number(25))
        #expect(controller.summaryText(for: draft) == "25°")
        draft.values["mode"] = .string("manual")
        #expect(controller.summaryText(for: draft) == "Low · 25°")
        #expect(controller.daysSummary(for: Weekday.allCases) == "Every day")
        #expect(controller.daysSummary(for: [.monday, .tuesday, .wednesday, .thursday, .friday]) == "Weekdays")
        #expect(controller.daysSummary(for: [.sunday, .saturday]) == "Weekends")
        #expect(controller.daysSummary(for: [.monday]) == "Mon")
        #expect(controller.timeRangeText(start: "21:30", end: "08:00") == "9:30 PM–8:00 AM")
        #expect(controller.timeRangeText(start: "12:00", end: "00:00") == "12:00 PM–12:00 AM")
        #expect(controller.timeRangeText(start: "bad", end: "bad") == "bad–bad")
        let date = Date(timeIntervalSince1970: 0), day = Weekday.allCases[(Calendar.current.component(.weekday, from: date) - 1) % 7]
        let minute = Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
        func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }
        #expect(controller.isRunning(rule(days: [day], start: clock(minute), end: clock((minute + 1) % 1440))))
        #expect(!controller.isRunning(rule(days: [day], start: clock((minute + 1) % 1440), end: clock((minute + 2) % 1440))))
    }
    @Test func autoToggleAndVacation() async throws {
        let def = try definition(), store = InMemoryHassScheduleStore(schedules: [schedule()])
        let caller = Caller()
        var vacation = "off"
        let controller = GenericScheduleController(definition: def, store: store, caller: caller, state: { _ in vacation })
        await controller.load(); try await controller.save(rule())
        #expect(caller.calls == ["turn_on"])
        try await controller.delete("rule"); #expect(caller.calls == ["turn_on", "turn_off"])
        vacation = "on"; try await controller.save(rule()); #expect(caller.calls == ["turn_on", "turn_off"])
        try await controller.delete("rule"); #expect(caller.calls.last == "turn_off")
    }
    @Test func activeRuleIDOverridesTimeOnlyWhileScheduleIsOn() throws {
        let def = try definition(), store = InMemoryHassScheduleStore()
        let now = Date(), day = Weekday.allCases[(Calendar.current.component(.weekday, from: now) - 1) % 7]
        let minute = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
        func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }
        let current = rule(days: [day], start: clock(minute), end: clock((minute + 1) % 1440))
        let other = rule("other", days: [day], start: clock((minute + 1) % 1440), end: clock((minute + 2) % 1440))
        var state: String? = "off", active: String? = current.id
        let controller = GenericScheduleController(definition: def, store: store, state: { $0 == def.scheduleEntityId ? state : nil },
            now: { now }, activeRuleID: { active })
        #expect(!controller.isRunning(current))
        state = "on"; active = "other"; #expect(!controller.isRunning(current))
        active = current.id; #expect(controller.isRunning(current))
        active = other.id; #expect(controller.isRunning(other))
        active = ""; #expect(controller.isRunning(current))
        #expect(!controller.isRunning(other))
        active = nil; #expect(controller.isRunning(current))
        state = nil; #expect(controller.isRunning(current))
        state = "on"; active = "other"
        #expect(!controller.isRunning(rule("different", days: [day], start: "bad", end: "bad")))
    }
    @Test func legacyBlocksSummaryBranchesAndMalformedTimes() async throws {
        let def = try definition()
        let raw = HassScheduleBlock(from: "09:00", to: "10:00", data: ["label": .string("Legacy"), "custom": .string("yes")])
        let store = InMemoryHassScheduleStore(schedules: [schedule([.monday: [raw, raw], .tuesday: [raw]])])
        let controller = GenericScheduleController(definition: def, store: store)
        await controller.load()
        #expect(controller.rules.count == 1)
        #expect(controller.rules.first?.days == [.monday, .tuesday])
        #expect(controller.rules.first?.id.hasPrefix("legacy-") == true)
        let editor = ServerUIScheduleEditor(node: def.node, scheduleId: def.scheduleId, scheduleEntityId: def.scheduleEntityId,
            labels: def.labels, defaults: def.defaults, fields: def.fields, summary: [
                .init(template: "{mode:label} {temperature} {enabled} {note}")])
        let summary = GenericScheduleController(definition: editor, store: store)
        var value = rule(); value.values["mode"] = .string("invalid"); value.values["temperature"] = .number(20.5)
        value.values["enabled"] = .bool(false); value.values["note"] = .null
        #expect(summary.summaryText(for: value) == " 20.5 false ")
        value.values["mode"] = nil
        #expect(summary.summaryText(for: value) == " 20.5 false ")
        let now = Date(), day = Weekday.allCases[(Calendar.current.component(.weekday, from: now) - 1) % 7]
        #expect(!summary.isRunning(rule(days: [day], start: "bad", end: "10:00")))
        #expect(!summary.isRunning(rule(days: [day], start: "00:00", end: "bad")))
        let sameStart = schedule([.monday: [block("b"), block("a")]])
        store.schedules = [sameStart]; await controller.reload()
        #expect(controller.rules.map(\.label) == ["a", "b"])
    }
    @Test func connectionSendsListUpdateAndAdminCommands() async throws {
        let mock = HAMockConnection()
        let connection = HassConnection(server: .example, store: EntityStore(), connection: mock)
        func pending() async throws -> HAMockConnection.PendingRequest {
            for _ in 0..<1_000 where mock.pendingRequests.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
            return try #require(mock.pendingRequests.first)
        }
        let list = Task { try await connection.listSchedules() }
        let listRequest = try await pending()
        #expect(listRequest.request.type == .webSocket("schedule/list"))
        listRequest.completion(.success(HAData(value: [["id": "thermostat", "monday": []]])))
        #expect(try await list.value.first?.id == "thermostat")
        mock.pendingRequests.removeAll()
        let wrapped = Task { try await connection.listSchedules() }
        let wrappedRequest = try await pending()
        wrappedRequest.completion(.success(HAData(value: ["schedules": [["id": "thermostat"]]])))
        #expect(try await wrapped.value.first?.id == "thermostat")
        mock.pendingRequests.removeAll()
        let empty = Task { try await connection.listSchedules() }
        let emptyRequest = try await pending()
        emptyRequest.completion(.success(HAData(value: [:])))
        #expect(try await empty.value.isEmpty)
        mock.pendingRequests.removeAll()
        let update = Task { try await connection.updateSchedule(schedule()) }
        let updateRequest = try await pending()
        #expect(updateRequest.request.type == .webSocket("schedule/update"))
        #expect(updateRequest.request.data["schedule_id"] as? String == "thermostat")
        updateRequest.completion(.success(HAData(value: [:])))
        try await update.value
        mock.pendingRequests.removeAll()
        let admin = Task { try await connection.userIsAdmin() }
        let adminRequest = try await pending()
        #expect(adminRequest.request.type == .currentUser)
        adminRequest.completion(.success(HAData(value: ["id": "x", "is_owner": false, "is_admin": true])))
        #expect(try await admin.value)
    }
    @MainActor private final class Caller: HassServiceCalling {
        var calls: [String] = []
        func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws { calls.append(service) }
    }
}
