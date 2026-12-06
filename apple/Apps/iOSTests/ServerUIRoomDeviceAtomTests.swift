import CryptoKit
import HassDesign
import UIKit
import XCTest
@testable import HassCore
@testable import HassUI

// MARK: - Family-compatible hosted regressions (no device certification claim)

@MainActor
private final class HeldHumidifierCaller: HassServiceCalling {
    var calls: [String] = []
    private var pending: CheckedContinuation<Void, Error>?

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        calls.append("\(domain).\(service)")
        try await withCheckedThrowingContinuation { pending = $0 }
    }

    func finish() {
        pending?.resume()
        pending = nil
    }
}

@MainActor
private final class HeldRoomDevicePublicationTransport: ServerUIPublicationTransport {
    private(set) var handler: (@Sendable (Result<Data, any Error>) -> Void)?

    func subscribe(capabilities: [String], handler: @escaping @Sendable (Result<Data, any Error>) -> Void) -> @Sendable () -> Void {
        self.handler = handler
        return {}
    }
}

@MainActor
private final class HostedActivityStorage: HassScheduleStoring {
    let schedule: HassSchedule
    var admin = false
    var failRead = false
    private(set) var reads = 0
    private(set) var writes = 0
    private struct Unavailable: Error {}

    init(_ schedule: HassSchedule) { self.schedule = schedule }
    func userIsAdmin() async throws -> Bool { admin }
    func listSchedules() async throws -> [HassSchedule] {
        reads += 1
        if failRead { throw Unavailable() }
        return [schedule]
    }
    func updateSchedule(_ message: [String: JSONValue]) async throws -> HassSchedule {
        writes += 1
        throw Unavailable()
    }
}

@MainActor
final class ServerUIRoomDeviceAtomTests: XCTestCase {
    func testPassiveGrillDetailSpeaksItsAuthoredOfflineTextAndRestoresTheReading() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/family-grill.json")
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: url))
        guard case .roomDevice(_, let descriptor)? = publication.document.dataSources.first,
              case .roomDeviceControl(let detail)? = publication.document.pages.first?.surface.components.first else {
            return XCTFail("Expected the configured grill detail")
        }
        let id = try XCTUnwrap(detail.detailEntityId)
        for width: CGFloat in [390, 466, 834] {
            let store = EntityStore(), caller = HostedCaller(), atom = UKServerUIRoomDeviceAtom()
            store.replaceAll([EntityState(entityId: id, state: "unknown", attributes: ["unit_of_measurement": "°F"])])
            let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
            atom.update(detail, source: source, context: UKContext(store: store, caller: caller))
            atom.frame = CGRect(x: 0, y: 0, width: width, height: atom.gridHeight(forWidth: width))
            atom.layoutIfNeeded()
            let tile = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKGlassTileView }.first)
            XCTAssertTrue(tile.model.isUnavailable, "width \(width)")
            XCTAssertEqual(tile.model.subtitle, "Device offline", "width \(width)")
            XCTAssertEqual(tile.accessibilityValue, "Device offline", "width \(width)")
            store.apply([EntityState(entityId: id, state: "83", attributes: ["unit_of_measurement": "°F"])])
            let restored = await HostedPage.settle { tile.accessibilityValue == "83 °F" && !tile.model.isUnavailable }
            XCTAssertTrue(restored, "width \(width)")
            XCTAssertEqual(tile.model.subtitle, "83 °F", "width \(width)")
            XCTAssertTrue(tile.model.actions.isEmpty, "width \(width)")
            XCTAssertTrue(caller.calls.isEmpty, "width \(width)")
        }
    }

    private func publication(roomTile: Bool = false, initialMinutes: Int = 10) throws -> ServerUICompositionPublication {
        func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        var root = try ServerUIRendererFixture.json()
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        sources.append(try json("""
            {"id":"source-device","kind":"model","model":"bathroom-fan@1","inputs":{
              "id":"synthetic-fan","roomTitle":"Synthetic Room","autoUnlockEntityId":"input_boolean.demo_auto",
              "deadlineEntityId":"input_datetime.demo_deadline","lockEntityId":"input_boolean.demo_lock",
              "pendingEntityId":"input_boolean.demo_pending","powerEntityId":"switch.demo_fan",
              "scriptService":"demo_fan_command","timerEntityId":"timer.demo_fan"}}
            """))
        var components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        components.append(try json("""
            {"id":"authored-countdown","title":"My Fan Timer","type":"room-device-control","layout":{"span":1},
              "icon":{"type":"sf-symbol","name":"timer","rendering":"canonical","unavailable":"reject"},
              "binding":{"sourceId":"source-device"},"props":{"control":"fan-timer","family":"air","initialMinutes":\(initialMinutes),
              "options":[{"value":"10","label":"Ten minutes","actionLabel":"Stop after ten minutes"},
                         {"value":"30","label":"Half an hour","actionLabel":"Stop after half an hour"}],
              "labels":{"loading":"Reading fan","unavailable":"Fan offline","failed":"No fan response",
                        "on":"Enabled","off":"Disabled","action":"Start timer","cancel":"Clear timer","footnote":"My timer help",
                        "sleep":"Sleeping","tankFault":"Replace tank","waterFault":"Refill","invalidTarget":"Choose target","highTarget":"High target"}}}
            """))
        if roomTile {
            guard case .object(var component) = components.removeLast(),
                  case .object(var props) = component["props"],
                  let modalId = root["document"]?["modals"]?.array?.first?["id"] else { throw DeviceFixtureError() }
            props["control"] = .string("fan-room")
            props["initialMinutes"] = nil
            props["options"] = .array([])
            props["modalId"] = modalId
            props["fanRail"] = try json("""
                {"order":["lock","power"],"powerIcon":{"type":"sf-symbol","name":"power","rendering":"canonical","unavailable":"reject"},
                 "lockedIcon":{"type":"sf-symbol","name":"lock.fill","rendering":"canonical","unavailable":"reject"},
                 "unlockedIcon":{"type":"sf-symbol","name":"lock.open","rendering":"canonical","unavailable":"reject"},
                 "powerOn":"Start fan","powerOff":"Stop fan","lock":"Hold fan","unlock":"Release fan","locked":"Held"}
                """)
            component["props"] = .object(props)
            components.append(.object(component))
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components))
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities",
            to: .array((ServerUICompositionPublication.firstSliceCapabilities + ["sh.bathroom-fan@1"]).sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(root)
    }

    private func humidifierPublication(_ control: String, presentation: String? = nil,
                                       on: String = "On", off: String = "Off",
                                       sharesFault: Bool = false,
                                       projected: Bool = false,
                                       booleanProjected: Bool = false,
                                       activities: Bool = false) throws -> ServerUICompositionPublication {
        try ServerUIRendererFixture.publication(humidifierFixture(control, presentation: presentation, on: on, off: off,
            sharesFault: sharesFault, projected: projected, booleanProjected: booleanProjected, activities: activities))
    }

    private func humidifierFixture(_ control: String, presentation: String? = nil,
                                   on: String = "On", off: String = "Off", sharesFault: Bool = false,
                                   projected: Bool = false, booleanProjected: Bool = false,
                                   activities: Bool = false) throws -> JSONValue {
        func json(_ text: String) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        }
        var root = try ServerUIRendererFixture.json()
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        sources.append(try json("""
            {"id":"source-humidifier","kind":"model","model":"humidifier@1","inputs":{
              "id":"synthetic-humidifier","title":"Synthetic Humidifier","applyProfileScriptService":"synthetic_apply_profile",
              "currentHumidityEntityId":"sensor.demo_humidity","currentTemperatureEntityId":"sensor.demo_temperature",
              "displayEntityId":"switch.demo_display","humidifyingEntityId":"binary_sensor.demo_humidifying",
              "mistLevelEntityId":"number.demo_mist","modeEntityId":"select.demo_mode","powerEntityId":"switch.demo_power",
              "scheduleEnabledEntityId":"input_boolean.demo_schedule_enabled","scheduleEntityId":"schedule.demo_schedule",
              "scheduleId":"synthetic_schedule","setLevelScriptService":"demo_set_level",
              "tankRemovedEntityId":"binary_sensor.demo_tank","targetHumidityEntityId":"number.demo_target",
              "timerMinutesEntityId":"number.demo_timer","timerRemainingEntityId":"sensor.demo_timer_remaining",
              "vacationModeEntityId":"input_boolean.demo_vacation","warmLevelEntityId":"number.demo_warm",
              "waterLowEntityId":"binary_sensor.demo_water"}}
            """))
        var components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        let titles = ["humidifier-mist": "Mist", "humidifier-mode": "Mode", "humidifier-target": "Target",
                      "humidifier-power": "Power", "humidifier-display": "Display", "humidifier-scheduling": "Scheduling",
                      "humidifier-fault-notice": "Output warning", "humidifier-timer": "Timer"]
        let title = try XCTUnwrap(titles[control])
        let options = control == "humidifier-mode" ? """
            [{"value":"Manual","label":"Manual"},
             {"value":"Target Humidity","label":"Auto Humidity"},
             {"value":"Sleep","label":"Sleep"}]
            """ : "[]"
        let optionsJSON = control == "humidifier-fault-notice" ? "" : "\"options\":\(options),"
        let presentationJSON = presentation.map { "\"presentation\":{\"type\":\"\($0)\"}," } ?? ""
        let faultFeedbackJSON = sharesFault ? "\"faultFeedback\":\"shared\"," : ""
        let icon = control == "humidifier-fault-notice" ? "exclamationmark.triangle.fill" : "drop"
        if booleanProjected {
            let command = control == "humidifier-power" ? "power" : control == "humidifier-scheduling" ? "scheduling" : "display"
            let actionLabels = command == "power" && presentation == "capsule"
                ? "\"on\":\"\(on)\",\"off\":\"\(off)\","
                : ""
            let iconJSON = command == "power" && presentation == "capsule" ? "" : """
                "icon":{"type":"sf-symbol","name":"\(command == "power" ? "power" : "display")",
                "rendering":"canonical","unavailable":"reject"},
                """
            components.append(try json("""
                {"id":"authored-humidifier-boolean","title":"\(title)","type":"bound-control","layout":{"span":1},
                 \(iconJSON)"binding":{"projection":"humidifier-boolean@1","sourceId":"source-humidifier","command":"\(command)"},
                 "props":{\(presentationJSON)\(faultFeedbackJSON)"kind":"toggle","labels":{
                   "loading":"Reading humidifier","unavailable":"Humidifier offline","failed":"No humidifier response",
                   \(actionLabels)"tankFault":"Reinsert the water tank to restore controls.","waterFault":"Refill water"}}}
                """))
        } else if projected {
            let command = control == "humidifier-mist" ? "mist" : "target-humidity"
            let commandLabels = command == "mist"
                ? "\"off\":\"Off\",\"sleep\":\"Sleep\","
                : "\"invalidTarget\":\"Choose target\",\"highTarget\":\"Condensation risk\","
            components.append(try json("""
                {"id":"authored-humidifier-number","title":"\(title)","type":"dial-control","layout":{"span":1},
                 "binding":{"projection":"humidifier-number@1","sourceId":"source-humidifier","command":"\(command)"},
                 "props":{\(presentationJSON)\(faultFeedbackJSON)"labels":{
                   "action":"\(command == "mist" ? "Mist Level" : "Target Humidity")",
                   "loading":"Reading humidifier","unavailable":"Humidifier offline","failed":"No humidifier response",
                   "footnote":"Authored help",\(commandLabels)
                   "tankFault":"Reinsert the water tank to restore controls.","waterFault":"Refill water"}}}
                """))
        } else {
            components.append(try json("""
                {"id":"authored-\(control)","title":"\(title)",
                  "type":"room-device-control","layout":{"span":1},
                  "icon":{"type":"sf-symbol","name":"\(icon)","rendering":"canonical","unavailable":"reject"},
                  "binding":{"sourceId":"source-humidifier"},"props":{\(presentationJSON)\(faultFeedbackJSON)\(optionsJSON)"control":"\(control)","family":"water",
                  "labels":{"loading":"Reading humidifier","unavailable":"Humidifier offline","failed":"No humidifier response",
                            "on":"\(on)","off":"\(off)","action":"\(control == "humidifier-mist" ? "Mist Level" : control == "humidifier-target" ? "Target Humidity" : "Power")",
                            "cancel":"Cancel","footnote":"Authored help","sleep":"Sleep","tankFault":"Reinsert the water tank to restore controls.",
                            "waterFault":"Refill water","invalidTarget":"Choose target","highTarget":"Condensation risk"}}}
                """))
        }
        if activities {
            components.append(try json("""
                {"id":"authored-activities","title":"Activities","type":"row-collection","layout":{"span":1},
                 "props":{"providerId":"source-humidifier","projection":"humidifier-activities@1","loadingText":"Reading",
                          "emptyText":"No activities","staleText":"Out of date","errorText":"Read failed","unavailableText":"No helper"}}
                """))
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components))
        let presentationCapabilities = presentation == nil ? [] : ["sh.room-device-presentation@1"]
        let faultCapabilities = sharesFault || control == "humidifier-fault-notice" ? ["sh.humidifier-fault-notice@1"] : []
        let projectionCapabilities = projected ? ["sh.dial-control@1", "sh.dial-humidifier-number@1"] : []
        var booleanCapabilities = booleanProjected ? ["sh.bound-control@1", "sh.bound-humidifier-boolean@1"] : []
        if control == "humidifier-scheduling" {
            booleanCapabilities.append("sh.humidifier-scheduling@1")
            if booleanProjected { booleanCapabilities.append("sh.bound-humidifier-scheduling@1") }
        }
        let activityCapabilities = activities ? ["sh.row-collection@1", "sh.row-humidifier-activities@1"] : []
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(
            (ServerUICompositionPublication.firstSliceCapabilities + ["sh.humidifier@1"]
                + presentationCapabilities + faultCapabilities + projectionCapabilities + booleanCapabilities + activityCapabilities)
                .sorted().map(JSONValue.string)))
        return root
    }

    private struct DeviceFixtureError: Error {}

    func testProjectedHumidifierInfoMatchesTheLegacyCellAcrossFamilyWidths() async throws {
        var root = try humidifierFixture("humidifier-fault-notice")
        var components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        let pills = try JSONDecoder().decode([JSONValue].self, from: Data("""
            [
              {"id":"legacy-info","title":"Current humidity","type":"room-device-control","layout":{"span":1},
               "icon":{"type":"sf-symbol","name":"humidity","rendering":"canonical","unavailable":"fallback"},
               "binding":{"sourceId":"source-humidifier"},
               "props":{"control":"humidifier-info","family":"water","info":"humidity","faultFeedback":"shared","options":[],
                        "labels":{"loading":"Reading humidity","unavailable":"No humidity","failed":"Read failed",
                                  "on":"On","off":"Off","action":"Read","cancel":"Cancel","footnote":"","sleep":"Sleep",
                                  "invalidTarget":"Invalid target","highTarget":"High target"}}},
              {"id":"projected-info","title":"Current humidity","type":"status-pill","layout":{"span":1},
               "icon":{"type":"sf-symbol","name":"humidity","rendering":"canonical","unavailable":"fallback"},
               "binding":{"sourceId":"source-humidifier","projection":"humidifier-info@1","info":"humidity"},
               "props":{"faultFeedback":"shared","labels":{"loading":"Reading humidity","unavailable":"No humidity"}}}
            ]
            """.utf8))
        components += pills
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components))
        let caps = try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string)
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities",
            to: .array((caps + ["sh.status-pill@1", "sh.status-pill-humidifier-info@1"]).sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(root)

        for width: CGFloat in [390, 466, 834] {
            let caller = HostedCaller(), store = EntityStore()
            let context = UKContext(store: store, caller: caller).with { $0.valuesPending = true }
            let host = try UKServerUIRenderer(publication: publication, context: context, backdrop: ServerUIRendererFixture.backdrop())
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 1180)))
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let ids = ["legacy-info", "projected-info"]
            let atoms = try ids.map { try XCTUnwrap(page.nodes[$0]?.view as? UKServerUIRoomDeviceAtom) }
            let cells = try atoms.map { atom in
                try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKDeviceStatusPill }.first)
            }
            XCTAssertTrue(try XCTUnwrap(atoms[0].source) === atoms[1].source)
            XCTAssertEqual(cells.map(\.accessibilityValue), ["Reading humidity", "Reading humidity"])
            store.replaceAll([.init(entityId: "sensor.demo_humidity", state: "44.5")])
            let live = await FeatureHost.settleAsync { cells.allSatisfy { $0.accessibilityValue == "45%" } }
            XCTAssertTrue(live)
            XCTAssertEqual(cells.map(\.accessibilityIdentifier), ids.map(Optional.some))
            XCTAssertEqual(cells.map(\.accessibilityLabel), ["Current humidity", "Current humidity"])
            XCTAssertTrue(cells.allSatisfy { $0.isAccessibilityElement && !$0.accessibilityTraits.contains(.button) })
            XCTAssertEqual(cells[0].gridHeight(forWidth: width - 40), cells[1].gridHeight(forWidth: width - 40))

            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            store.apply([.init(entityId: "sensor.demo_humidity", state: "unavailable")])
            let unavailable = await FeatureHost.settleAsync {
                cells.allSatisfy { $0.accessibilityValue == "No humidity" && $0.traitCollection.isAccessibilitySize }
            }
            XCTAssertTrue(unavailable)
            XCTAssertEqual(cells[0].gridHeight(forWidth: width - 40), cells[1].gridHeight(forWidth: width - 40))
            XCTAssertTrue(page.nodes["projected-info"]?.view === atoms[1])
            XCTAssertTrue(caller.calls.isEmpty)
        }
    }

    func testProjectedHumidifierTimerKeepsCanonicalButtonsAndOwnsItsRefusal() async throws {
        let change = ServerUIRendererFixture.changing
        var fixture = try humidifierFixture("humidifier-timer")
        let nodes = try XCTUnwrap(fixture["document"]?["pages"]?.array?.first?["components"]?.array)
        let projected = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"id":"projected-timer","title":"Timer","type":"bound-control","layout":{"span":1},
             "binding":{"projection":"humidifier-timer@1","sourceId":"source-humidifier","command":"timer"},
             "props":{"kind":"stepper","labels":{"off":"Off","loading":"Reading humidifier",
                      "unavailable":"Humidifier offline","failed":"No humidifier response",
                      "tankFault":"Reinsert the water tank to restore controls.","waterFault":"Refill water"}}}
            """.utf8))
        let caps = try XCTUnwrap(fixture["capabilities"]?.array).compactMap(\.string)
        fixture = try change(change(fixture, "/document/pages/0/components", .array(nodes + [projected])),
            "/capabilities", .array((caps + ["sh.bound-control@1", "sh.bound-humidifier-timer@1"]).sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(fixture)
        guard case .roomDevice(_, let descriptor)? = publication.document.dataSources.last,
              case .humidifier(let config) = descriptor else { return XCTFail("Expected a humidifier source") }
        let controls = publication.document.pages[0].surface.components.suffix(2).compactMap { component -> ServerUIRoomDeviceControl? in
            guard case .roomDeviceControl(let control) = component else { return nil }
            return control
        }
        XCTAssertEqual(controls.count, 2)
        let store = EntityStore(), caller = HostedCaller(), host = UIViewController()
        store.replaceAll([
            .init(entityId: config.powerEntityId, state: "on"), .init(entityId: config.timerMinutesEntityId, state: "90.0"),
            .init(entityId: config.tankRemovedEntityId, state: "off"), .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let context = UKContext(store: store, caller: caller)
        let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
        let atoms = controls.map { control in
            let atom = UKServerUIRoomDeviceAtom()
            atom.update(control, source: source, context: context)
            host.view.addSubview(atom)
            return atom
        }
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 834, height: 1180)))
        defer { window.isHidden = true }
        let steppers = try atoms.map { atom in
            try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKControllerStepper }.first)
        }
        let buttons = try steppers.map { stepper in
            let actions = HostedPage.descendants(of: stepper).compactMap { $0 as? UIButton }
            return try ["Decrement", "Increment"].map { id in
                try XCTUnwrap(actions.first { $0.accessibilityIdentifier == id })
            }
        }
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            host.traitOverrides.preferredContentSizeCategory = category
            await FeatureHost.settleAsync()
            for width: CGFloat in [390, 466, 834] {
                for (index, atom) in atoms.enumerated() {
                    atom.frame = CGRect(x: 0, y: 30 + 160 * CGFloat(index), width: width, height: atom.gridHeight(forWidth: width))
                    atom.layoutIfNeeded()
                    XCTAssertEqual(buttons[index].map(\.accessibilityLabel), ["Timer, Decrement", "Timer, Increment"])
                    XCTAssertEqual(buttons[index].map(\.accessibilityValue), ["1h 30m", "1h 30m"])
                    for button in buttons[index] {
                        XCTAssertGreaterThanOrEqual(button.bounds.width, 44)
                        XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
                        XCTAssertTrue(atom.bounds.contains(button.convert(button.bounds, to: atom)))
                    }
                }
                XCTAssertEqual(atoms[0].bounds.height, atoms[1].bounds.height)
            }
        }
        let legacy = try XCTUnwrap(atoms.first), next = try XCTUnwrap(atoms.last)
        let nextControl = try XCTUnwrap(controls.last)
        let staleIncrement = try XCTUnwrap(buttons.last?.last)
        let replacement = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
        next.update(nextControl, source: replacement, context: context)
        next.update(nextControl, source: source, context: context)
        staleIncrement.sendActions(for: .primaryActionTriggered)
        await FeatureHost.settleAsync()
        XCTAssertTrue(caller.calls.isEmpty)

        let increment = try XCTUnwrap(HostedPage.descendants(of: next).compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "Increment" })
        caller.fails = true
        increment.sendActions(for: .primaryActionTriggered)
        let failed = await FeatureHost.settleAsync {
            caller.calls == ["number.set_value"] && !source.hasPendingIntent
                && increment.accessibilityValue == "1h 30m"
        }
        XCTAssertTrue(failed)
        XCTAssertEqual(caller.data.first?["entity_id"] as? String, config.timerMinutesEntityId)
        XCTAssertEqual(caller.data.first?["value"] as? Int, 120)
        func feedbackIsVisible(in atom: UIView) -> Bool {
            HostedPage.descendants(of: atom).compactMap { $0 as? UILabel }.contains { !$0.isHidden && $0.text == "No humidifier response" }
        }
        XCTAssertTrue(feedbackIsVisible(in: next))
        XCTAssertFalse(feedbackIsVisible(in: legacy))
        store.apply([.init(entityId: config.tankRemovedEntityId, state: "on")])
        let blocked = await FeatureHost.settleAsync { !increment.isEnabled }
        XCTAssertTrue(blocked)
        increment.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(caller.calls.count, 1)
    }

    func testProjectedInfoCannotBeRemovedWhileItsSourceHasPendingIntent() async throws {
        let base = try humidifierFixture("humidifier-display", booleanProjected: true)
        let change = ServerUIRendererFixture.changing
        let components = try XCTUnwrap(base["document"]?["pages"]?.array?.first?["components"]?.array)
        let pill = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"id":"projected-display-info","title":"Display status","type":"status-pill","layout":{"span":1},
             "icon":{"type":"sf-symbol","name":"display","rendering":"canonical","unavailable":"fallback"},
             "binding":{"sourceId":"source-humidifier","projection":"humidifier-info@1","info":"display"},
             "props":{"labels":{"loading":"Reading","unavailable":"Unavailable","tankFault":"Replace tank","waterFault":"Refill tank"}}}
            """.utf8))
        let caps = try XCTUnwrap(base["capabilities"]?.array).compactMap(\.string)
        let withPill = try change(change(base, "/document/pages/0/components", .array(components + [pill])),
            "/capabilities", .array((caps + ["sh.status-pill@1", "sh.status-pill-humidifier-info@1"]).sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(withPill)
        let withoutPill = try ServerUIRendererFixture.publication(base)
        guard case .roomDevice(_, .humidifier(let config))? = publication.document.dataSources.last else {
            return XCTFail("Missing typed Humidifier source")
        }
        let store = EntityStore()
        store.replaceAll([
            .init(entityId: config.powerEntityId, state: "on"), .init(entityId: config.displayEntityId, state: "off"),
            .init(entityId: config.modeEntityId, state: "Manual"), .init(entityId: config.tankRemovedEntityId, state: "off"),
            .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let caller = HeldHumidifierCaller()
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: caller),
                                          backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host)
        defer { window.isHidden = true; caller.finish() }
        let page = try ServerUIRendererFixture.root(host)
        let atom = try XCTUnwrap(page.nodes["projected-display-info"]?.view as? UKServerUIRoomDeviceAtom)
        let source = try XCTUnwrap(atom.source)
        let cell = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKDeviceStatusPill }.first)
        XCTAssertEqual(cell.accessibilityValue, "Off")

        try source.perform(.humidifierDisplay, intent: .setOn(true))
        let pending = await FeatureHost.settleAsync { caller.calls == ["switch.turn_on"] && cell.accessibilityValue == "On" }
        XCTAssertTrue(pending)
        caller.finish()
        await source.commands.waitForCalls()
        XCTAssertThrowsError(try host.validateUpdate(withoutPill)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        store.apply([.init(entityId: config.displayEntityId, state: "on")])
        let settled = await FeatureHost.settleAsync { !source.hasPendingIntent }
        XCTAssertTrue(settled)
        try host.apply(publication: withoutPill, backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertNil(page.nodes["projected-display-info"])
        XCTAssertEqual(caller.calls, ["switch.turn_on"])
    }

    func testHumidifierActivitiesStayPassiveAndKeyedAcrossFamilyWidthsAndTextSizes() async throws {
        let publication = try humidifierPublication("humidifier-scheduling", booleanProjected: true, activities: true)
        guard case .roomDevice(_, .humidifier(let config))? = publication.document.dataSources.last else {
            return XCTFail("Missing typed Humidifier source")
        }
        let rule = HumidifierScheduleRule(id: "night", label: "Synthetic Night", days: [.monday],
            start: "22:00", end: "23:00", mode: .sleep, mistLevel: 4, targetHumidity: 50, warmLevel: 0, display: false)
        let schedule = HassSchedule(id: config.scheduleId, name: "Synthetic", days: HumidifierSchedule.days(from: [rule]))
        for width in [390.0, 466.0, 834.0] {
            let caller = HostedCaller(), storage = HostedActivityStorage(schedule), store = EntityStore()
            store.replaceAll([
                .init(entityId: config.scheduleEnabledEntityId, state: "off"),
                .init(entityId: config.vacationModeEntityId, state: "off"),
                .init(entityId: config.powerEntityId, state: "off"),
                .init(entityId: config.scheduleEntityId, state: "on", attributes: ["rule_id": .string(rule.id)]),
            ])
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: caller),
                                              backdrop: ServerUIRendererFixture.backdrop(),
                                              scheduleStorage: storage)
            XCTAssertEqual(storage.reads, 0)
            let window = HostedPage.show(host, size: CGSize(width: width, height: 1180))
            defer { window.isHidden = true }
            let applied = await FeatureHost.settleAsync {
                HostedPage.descendants(of: host.view).compactMap { $0 as? UKServerUIRowCollection }.first?.rows["night"] != nil
            }
            XCTAssertTrue(applied, "Missing rows at \(width) pt")
            let list = try XCTUnwrap(HostedPage.descendants(of: host.view).compactMap { $0 as? UKServerUIRowCollection }.first)
            let row = try XCTUnwrap(list.rows["night"])
            let text = try XCTUnwrap(HostedPage.descendants(of: row).first {
                $0.isAccessibilityElement && $0.accessibilityIdentifier == "authored-activities.night"
            })
            XCTAssertEqual(text.accessibilityLabel, "Synthetic Night, Mon · 10:00 PM–11:00 PM\nSleep • Active now")
            XCTAssertTrue(text.accessibilityTraits.contains(.staticText))
            XCTAssertFalse(text.accessibilityTraits.contains(.button))
            XCTAssertFalse(list.pullsToRefresh)
            XCTAssertFalse(HostedPage.descendants(of: list).contains { $0 is UKRowButton })

            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            store.apply([.init(entityId: config.scheduleEntityId, state: "off")])
            let inactive = await FeatureHost.settleAsync { text.accessibilityLabel?.hasSuffix("\nSleep") == true }
            XCTAssertTrue(inactive)
            XCTAssertTrue(list.rows["night"] === row)
            XCTAssertEqual(text.traitCollection.preferredContentSizeCategory, .accessibilityExtraExtraExtraLarge)
            XCTAssertEqual(storage.reads, 1)
            XCTAssertEqual(storage.writes, 0)
            XCTAssertTrue(caller.calls.isEmpty)
        }
    }

    func testSchedulingReadAndEditErrorsDoNotMasqueradeAsMasterRefusal() async throws {
        for projected in [false, true] {
            let publication = try humidifierPublication("humidifier-scheduling", booleanProjected: projected, activities: true)
            guard case .roomDevice(_, .humidifier(let config))? = publication.document.dataSources.last else {
                return XCTFail("Missing typed Humidifier source")
            }
            let rule = HumidifierScheduleRule.new(id: "night")
            let storage = HostedActivityStorage(.init(id: config.scheduleId, name: "Synthetic",
                                                      days: HumidifierSchedule.days(from: [rule])))
            storage.admin = true
            let caller = HostedCaller(), store = EntityStore()
            store.replaceAll([
                .init(entityId: config.scheduleEnabledEntityId, state: "off"),
                .init(entityId: config.vacationModeEntityId, state: "off"),
            ])
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: caller),
                                              backdrop: ServerUIRendererFixture.backdrop(), scheduleStorage: storage)
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
            defer { window.isHidden = true }
            let views = HostedPage.descendants(of: host.view)
            let atom = try XCTUnwrap(views.compactMap { $0 as? UKServerUIRoomDeviceAtom }.first)
            let list = try XCTUnwrap(views.compactMap { $0 as? UKServerUIRowCollection }.first)
            let toggle = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKControllerToggle }.first)
            let source = try XCTUnwrap(atom.source)
            let schedules = try XCTUnwrap(source.schedules)
            let ready = await FeatureHost.settleAsync { toggle.isEnabled && schedules.roleVerified && list.rows["night"] != nil }
            XCTAssertTrue(ready)
            let row = try XCTUnwrap(list.rows["night"])
            func shows(_ title: String, in view: UIView) -> Bool {
                HostedPage.descendants(of: view).contains { ($0 as? UILabel)?.text == title && !$0.isHidden }
            }

            var edit = rule
            edit.label = "Should stay unsaved"
            let saved = await schedules.save(edit)
            XCTAssertFalse(saved)
            await FeatureHost.settleAsync()
            XCTAssertEqual(storage.writes, 1)
            XCTAssertTrue(toggle.isEnabled)
            XCTAssertFalse(shows("No humidifier response", in: atom))
            XCTAssertTrue(list.rows["night"] === row)
            XCTAssertTrue(caller.calls.isEmpty)

            storage.failRead = true
            do {
                try await source.loadSchedules()
                XCTFail("The helper read is refused")
            } catch ServerUIRoomDeviceSource.Failure.scheduleUnavailable {}
            let unavailable = await FeatureHost.settleAsync {
                !toggle.isEnabled && shows("Humidifier offline", in: atom) && shows("Read failed", in: list)
            }
            XCTAssertTrue(unavailable)
            XCTAssertFalse(shows("No humidifier response", in: atom))
            XCTAssertTrue(list.rows["night"] === row)

            storage.failRead = false
            try await source.loadSchedules()
            let recovered = await FeatureHost.settleAsync { toggle.isEnabled && !shows("Read failed", in: list) }
            XCTAssertTrue(recovered)
            caller.fails = true
            toggle.setOn(true, animated: false)
            toggle.sendActions(for: .valueChanged)
            let refused = await FeatureHost.settleAsync { shows("No humidifier response", in: atom) && !toggle.isOn }
            XCTAssertTrue(refused)
            XCTAssertEqual(caller.calls, ["input_boolean.turn_on"])
            XCTAssertFalse(shows("Read failed", in: list))
        }
    }

    func testSharedHumidifierFaultNoticeDoesNotNeedPowerAndKeepsLocalFeedback() async throws {
        try await assertSharedHumidifierFaultNotice(humidifierPublication("humidifier-fault-notice"))
    }

    func testProjectedHumidifierFaultAlertDoesNotNeedPowerAndKeepsLocalFeedback() async throws {
        var root = try humidifierFixture("humidifier-fault-notice")
        var components = try XCTUnwrap(root["document"]?["pages"]?.array?.first?["components"]?.array)
        let alert = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"id":"projected-fault","title":"Output warning","type":"inline-alert","layout":{"span":1},
             "icon":{"type":"sf-symbol","name":"exclamationmark.triangle.fill","rendering":"canonical","unavailable":"fallback"},
             "binding":{"sourceId":"source-humidifier","projection":"humidifier-fault@1"},
             "props":{"labels":{"tankFault":"Reinsert the water tank to restore controls.","waterFault":"Refill water"}}}
            """.utf8))
        components[components.count - 1] = alert
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(components))
        let capabilities = try XCTUnwrap(root["capabilities"]?.array).compactMap(\.string)
            .filter { $0 != "sh.humidifier-fault-notice@1" } + ["sh.inline-alert-humidifier-fault@1"]
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities",
                                                    to: .array(capabilities.sorted().map(JSONValue.string)))
        try await assertSharedHumidifierFaultNotice(ServerUIRendererFixture.publication(root))
    }

    private func assertSharedHumidifierFaultNotice(_ noticePublication: ServerUICompositionPublication) async throws {
        let targetPublication = try humidifierPublication("humidifier-target", sharesFault: true)
        let mistPublication = try humidifierPublication("humidifier-mist", sharesFault: true)
        let legacyPublication = try humidifierPublication("humidifier-mist")
        let powerPublication = try humidifierPublication("humidifier-power", presentation: "capsule", sharesFault: true)
        guard case .roomDeviceControl(let noticeDefinition)? = noticePublication.document.pages[0].surface.components.last,
              case .roomDeviceControl(let targetDefinition)? = targetPublication.document.pages[0].surface.components.last,
              case .roomDeviceControl(let mistDefinition)? = mistPublication.document.pages[0].surface.components.last,
              case .roomDeviceControl(let legacyDefinition)? = legacyPublication.document.pages[0].surface.components.last,
              case .roomDeviceControl(let powerDefinition)? = powerPublication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = noticePublication.document.dataSources.last,
              case .humidifier(let config) = descriptor else { return XCTFail("Expected typed humidifier atoms") }

        let store = EntityStore(), caller = HostedCaller()
        let initial: [EntityState] = [
            .init(entityId: config.powerEntityId, state: "off"),
            .init(entityId: config.modeEntityId, state: "Target Humidity"),
            .init(entityId: config.mistLevelEntityId, state: "5"),
            .init(entityId: config.targetHumidityEntityId, state: "70"),
            .init(entityId: config.tankRemovedEntityId, state: "on"),
            .init(entityId: config.waterLowEntityId, state: "on"),
        ]
        store.replaceAll(initial, freshness: .empty)
        let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
        let ready = UKContext(store: store, caller: caller)
        let loading = ready.with { $0.valuesPending = true }
        let tank = "Reinsert the water tank to restore controls."
        let notice = UKServerUIRoomDeviceAtom(), target = UKServerUIRoomDeviceAtom(), mist = UKServerUIRoomDeviceAtom()
        let host = UIViewController()
        [notice, target, mist].forEach { host.view.addSubview($0) }
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        defer { window.isHidden = true }
        func labels(in view: UIView, matching text: String) -> [UILabel] {
            HostedPage.descendants(of: view).compactMap { $0 as? UILabel }.filter {
                $0.text == text && !sequence(first: $0 as UIView, next: { $0.superview }).contains(where: \.isHidden)
            }
        }
        notice.update(noticeDefinition, source: source, context: loading)
        target.update(targetDefinition, source: source, context: loading)
        XCTAssertTrue(notice.isHidden)
        XCTAssertEqual(notice.gridHeight(forWidth: 311), 0)
        XCTAssertEqual(labels(in: target, matching: "Reading humidifier").count, 1)

        store.replaceAll(initial)
        let arrived = await FeatureHost.settleAsync(until: { !notice.isHidden })
        XCTAssertTrue(arrived)
        mist.update(mistDefinition, source: source, context: ready)
        XCTAssertEqual(labels(in: host.view, matching: tank).count, 1)
        XCTAssertEqual(labels(in: host.view, matching: "Refill water").count, 0)
        XCTAssertEqual(labels(in: target, matching: "Condensation risk").count, 1)
        XCTAssertEqual(labels(in: mist, matching: "Humidifier offline").count, 0)
        let alert = try XCTUnwrap(FeatureHost.view(noticeDefinition.node.id, in: notice))
        XCTAssertEqual(alert.accessibilityLabel, "Warning: \(tank)")
        let message = try XCTUnwrap(labels(in: alert, matching: tank).first)
        XCTAssertTrue(message.isAccessibilityElement)
        XCTAssertFalse(notice.isUserInteractionEnabled)
        XCTAssertTrue(caller.calls.isEmpty)
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        await FeatureHost.settleAsync()
        for width: CGFloat in [311, 342, 540, 669] {
            notice.frame = CGRect(x: 0, y: 24, width: width, height: notice.gridHeight(forWidth: width))
            notice.layoutIfNeeded()
            let frame = message.convert(message.bounds, to: notice)
            let required = message.sizeThatFits(CGSize(width: frame.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThan(frame.width, 0)
            XCTAssertGreaterThanOrEqual(frame.height + 0.5, required.height, "\(width) pt")
            XCTAssertTrue(notice.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }

        let legacy = UKServerUIRoomDeviceAtom()
        host.view.addSubview(legacy)
        legacy.update(legacyDefinition, source: source, context: ready)
        XCTAssertEqual(labels(in: legacy, matching: tank).count, 1)
        legacy.removeFromSuperview()

        store.apply([
            .init(entityId: config.tankRemovedEntityId, state: "unknown"),
            .init(entityId: config.targetHumidityEntityId, state: "unavailable"),
            .init(entityId: config.mistLevelEntityId, state: "unavailable"),
        ])
        let updated = await FeatureHost.settleAsync(until: {
            labels(in: notice, matching: "Refill water").count == 1
                && labels(in: target, matching: "Choose target").count == 1
                && labels(in: mist, matching: "Humidifier offline").count == 1
        })
        XCTAssertTrue(updated)
        XCTAssertEqual(labels(in: host.view, matching: tank).count, 0)

        let power = UKServerUIRoomDeviceAtom()
        host.view.addSubview(power)
        power.update(powerDefinition, source: source, context: ready)
        let button = try XCTUnwrap(FeatureHost.view(powerDefinition.node.id, in: power) as? UKGreyCapsuleButton)
        XCTAssertFalse(button.isEnabled)
        XCTAssertEqual(labels(in: power, matching: "Refill water").count, 0)
        XCTAssertEqual(labels(in: power, matching: "Humidifier offline").count, 0)
        store.apply([.init(entityId: config.powerEntityId, state: "on")])
        let canStop = await FeatureHost.settleAsync(until: { button.isEnabled })
        XCTAssertTrue(canStop)
        caller.fails = true
        button.sendActions(for: .touchUpInside)
        await source.commands.waitForCalls()
        let refused = await FeatureHost.settleAsync(until: { labels(in: power, matching: "No humidifier response").count == 1 })
        XCTAssertTrue(refused)
        XCTAssertEqual(caller.calls, ["switch.turn_off"])
        XCTAssertEqual(labels(in: host.view, matching: "No humidifier response").count, 1)
        XCTAssertEqual(labels(in: notice, matching: "Refill water").count, 1)
        XCTAssertEqual(labels(in: target, matching: "Choose target").count, 1)

        store.apply([.init(entityId: config.waterLowEntityId, state: "off")])
        let cleared = await FeatureHost.settleAsync(until: { notice.isHidden })
        XCTAssertTrue(cleared)
        XCTAssertEqual(notice.gridHeight(forWidth: 311), 0)
        notice.update(noticeDefinition, source: nil, context: ready)
        XCTAssertTrue(notice.isHidden)
    }

    private func assertPaintedTitleFits(_ button: UKGreyCapsuleButton, title: String,
                                        category: UIContentSizeCategory, context: String,
                                        file: StaticString = #filePath, line: UInt = #line) throws {
        button.layoutIfNeeded()
        let titleLabel = try XCTUnwrap(button.titleLabel, file: file, line: line)
        let displayed = try XCTUnwrap(titleLabel.attributedText, file: file, line: line)
        XCTAssertEqual(displayed.string, title, context, file: file, line: line)
        XCTAssertEqual(button.configuration?.titleLineBreakMode, .byWordWrapping, context, file: file, line: line)
        XCTAssertEqual(titleLabel.numberOfLines, 0, context, file: file, line: line)
        XCTAssertEqual(titleLabel.lineBreakMode, .byWordWrapping, context, file: file, line: line)
        XCTAssertFalse(titleLabel.adjustsFontSizeToFitWidth, context, file: file, line: line)
        let paintedFont = try XCTUnwrap(displayed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont,
                                        file: file, line: line)
        let preferredFont = UIFont.preferredFont(forTextStyle: .body,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        XCTAssertEqual(paintedFont.pointSize, preferredFont.pointSize, accuracy: 0.5, context, file: file, line: line)
        let required = titleLabel.sizeThatFits(
            CGSize(width: max(1, titleLabel.bounds.width), height: .greatestFiniteMagnitude))
        XCTAssertGreaterThanOrEqual(titleLabel.bounds.width + 0.5, required.width, context, file: file, line: line)
        XCTAssertGreaterThanOrEqual(titleLabel.bounds.height + 0.5, required.height, context, file: file, line: line)
        let paintedFrame = titleLabel.convert(titleLabel.bounds, to: button)
        XCTAssertTrue(button.bounds.insetBy(dx: -0.5, dy: -0.5).contains(paintedFrame),
                      "Title frame \(paintedFrame) extends past the capsule: \(context)", file: file, line: line)
        let icon = try XCTUnwrap(button.imageView, file: file, line: line)
        XCTAssertNotNil(icon.image, context, file: file, line: line)
        XCTAssertTrue(button.bounds.insetBy(dx: -0.5, dy: -0.5).contains(icon.convert(icon.bounds, to: button)),
                      "Power glyph extends past the capsule: \(context)", file: file, line: line)
    }

    func testTimerAuthoringIdentityAXAndReachableControlsAcrossFamilyWidths() throws {
        let publication = try publication()
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = publication.document.dataSources.last else { return XCTFail("Expected domain contract") }
        for (family, size) in [("iPhone", CGSize(width: 390, height: 844)), ("Duo", CGSize(width: 540, height: 720)),
                               ("iPad", CGSize(width: 834, height: 1194))] {
            let store = EntityStore()
            store.replaceAll([
                EntityState(entityId: "switch.demo_fan", state: "off"),
                EntityState(entityId: "input_boolean.demo_lock", state: "off"),
                EntityState(entityId: "input_boolean.demo_pending", state: "off"),
                EntityState(entityId: "input_boolean.demo_auto", state: "off")
            ])
            let caller = HostedCaller(), context = UKContext(store: store, caller: caller)
            let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
            let atom = UKServerUIRoomDeviceAtom()
            atom.update(control, source: source, context: context)
            let controller = UIViewController()
            controller.view.addSubview(atom)
            let window = HostedPage.show(controller, size: HostedPage.inScene(size))
            defer { window.isHidden = true }
            controller.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let height = atom.gridHeight(forWidth: size.width - 32)
            atom.frame = CGRect(x: 16, y: 30, width: size.width - 32, height: height)
            atom.layoutIfNeeded()
            let ten = try XCTUnwrap(FeatureHost.view("authored-countdown.timerOption.10", in: atom) as? UIControl, family)
            XCTAssertEqual(ten.accessibilityLabel, "Ten minutes", family)
            XCTAssertTrue(ten.accessibilityTraits.contains(.selected), family)
            XCTAssertGreaterThanOrEqual(ten.bounds.height, 44, family)
            let start = try XCTUnwrap(FeatureHost.view("authored-countdown.setTimer", in: atom) as? UIControl, family)
            XCTAssertTrue(start.isEnabled, family)
            XCTAssertNotNil(FeatureHost.view("authored-countdown.timerOption.30", in: atom), family)
            atom.update(control, source: source, context: context)
            XCTAssertTrue(ten === FeatureHost.view("authored-countdown.timerOption.10", in: atom), "Compatible updates retain native focus identity: \(family)")
            guard case .roomDeviceControl(let replacement)? = try self.publication(initialMinutes: 30).document.pages[0].surface.components.last else {
                return XCTFail("Expected updated timer")
            }
            atom.update(replacement, source: source, context: context)
            let thirty = try XCTUnwrap(FeatureHost.view("authored-countdown.timerOption.30", in: atom))
            XCTAssertTrue(thirty.accessibilityTraits.contains(.selected), "An unedited default follows accepted authoring changes: \(family)")
            XCTAssertFalse(atom.hasLocalEdits, family)
        }
    }

    func testPendingSourceAndEditedTimerCannotBeRetargetedByPublication() throws {
        let publication = try publication()
        let (host, window, _) = try ServerUIRendererFixture.host(publication: publication)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let atom = try XCTUnwrap(page.nodes["authored-countdown"]?.view as? UKServerUIRoomDeviceAtom)
        let option = try XCTUnwrap(FeatureHost.view("authored-countdown.timerOption.30", in: atom) as? UIControl)
        option.sendActions(for: .touchUpInside)
        XCTAssertTrue(atom.hasLocalEdits)
        // The canonical first-slice publication would remove the edited timer and its descriptor.
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication())) { error in
            XCTAssertEqual((error as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
    }

    func testHumidifierNumberProjectionMountsTheExistingAtomAndProtectsItsAttachment() async throws {
        let target = try humidifierPublication(
            "humidifier-target", presentation: "section-heading", projected: true)
        guard case .dialHumidifierNumber(let projection)? =
                target.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = target.document.dataSources.last,
              case .humidifier(let config) = descriptor else { return XCTFail("Expected typed humidifier dial") }
        let (host, window, caller) = try ServerUIRendererFixture.host(publication: target)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let atom = try XCTUnwrap(page.nodes[projection.node.id]?.view as? UKServerUIRoomDeviceAtom)
        let source = try XCTUnwrap(atom.source)
        XCTAssertEqual(atom.definition?.control, .humidifierTarget)
        XCTAssertGreaterThan(atom.gridHeight(forWidth: 358), 0)
        let dial = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKDialControlView }.first)
        XCTAssertEqual(dial.content?.size, .compact)
        XCTAssertTrue(atom.isHidden)

        host.pageContext.store.replaceAll([
            .init(entityId: config.powerEntityId, state: "on"),
            .init(entityId: config.modeEntityId, state: "Target Humidity"),
            .init(entityId: config.mistLevelEntityId, state: "5"),
            .init(entityId: config.targetHumidityEntityId, state: "50"),
            .init(entityId: config.tankRemovedEntityId, state: "off"),
            .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let ready = await FeatureHost.settleAsync(until: { dial.handleViews["value"] != nil })
        XCTAssertTrue(ready)
        XCTAssertFalse(atom.isHidden)
        let heading = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap {
            $0 as? UKPageSectionHeaderView
        }.first)
        XCTAssertFalse(heading.isHidden)
        dial.onCommit(.init(id: "value", values: ["value": 50.5]))
        XCTAssertTrue(caller.calls.isEmpty, "The closed number projection rejects fractional releases")
        let handle = try XCTUnwrap(dial.handleViews["value"])
        let drag = HostedDialDrag()
        drag.point = handle.center
        drag.scriptedState = .began
        handle.perform(NSSelectorFromString("dragged:"), with: drag)
        XCTAssertTrue(atom.hasLocalEdits)

        let replacement = try humidifierPublication("humidifier-mist", projected: true)
        XCTAssertThrowsError(try host.validateUpdate(replacement)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        drag.scriptedState = .cancelled
        handle.perform(NSSelectorFromString("dragged:"), with: drag)
        XCTAssertNoThrow(try host.validateUpdate(replacement))
        try host.apply(publication: replacement, backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(page.nodes[projection.node.id]?.view === atom, "A compatible atom mount is retained")
        XCTAssertEqual(atom.definition?.control, .humidifierMist)
        dial.onCommit(.init(id: "value", values: ["value": 55]))
        await source.commands.waitForCalls()
        XCTAssertTrue(caller.calls.isEmpty, "A stale release cannot send after the mounted projection changes")
    }

    func testHumidifierBooleanProjectionHoldsPendingAndRejectsAStaleRebind() async throws {
        let displayPublication = try humidifierPublication("humidifier-display", booleanProjected: true)
        guard case .roomDeviceControl(let displayDefinition)? =
                displayPublication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = displayPublication.document.dataSources.last,
              case .humidifier(let config) = descriptor else { return XCTFail("Expected projected humidifier display") }
        let store = EntityStore()
        store.replaceAll([
            .init(entityId: config.powerEntityId, state: "on"),
            .init(entityId: config.displayEntityId, state: "off"),
            .init(entityId: config.modeEntityId, state: "Target Humidity"),
            .init(entityId: config.tankRemovedEntityId, state: "off"),
            .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let caller = HeldHumidifierCaller()
        let host = try UKServerUIRenderer(
            publication: displayPublication,
            context: UKContext(store: store, caller: caller),
            backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        defer { window.isHidden = true; caller.finish() }
        let page = try ServerUIRendererFixture.root(host)
        let atom = try XCTUnwrap(page.nodes[displayDefinition.node.id]?.view as? UKServerUIRoomDeviceAtom)
        let source = try XCTUnwrap(atom.source)
        let staleToggle = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap {
            $0 as? UKControllerToggle
        }.first)
        XCTAssertTrue(staleToggle.isEnabled)
        staleToggle.setOn(true, animated: false)
        staleToggle.sendActions(for: .valueChanged)
        let pending = await FeatureHost.settleAsync(until: { caller.calls == ["switch.turn_on"] })
        XCTAssertTrue(pending)

        let powerPublication = try humidifierPublication(
            "humidifier-power", presentation: "capsule", on: "Turn On", off: "Turn Off",
            booleanProjected: true)
        XCTAssertThrowsError(try host.validateUpdate(powerPublication)) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        caller.finish()
        await source.commands.waitForCalls()
        XCTAssertTrue(source.hasPendingIntent, "An ACK is not a matching entity update.")
        store.apply([.init(entityId: config.displayEntityId, state: "on")])
        let settled = await FeatureHost.settleAsync(until: { !source.hasPendingIntent })
        XCTAssertTrue(settled)
        try host.apply(publication: powerPublication, backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(page.nodes[displayDefinition.node.id]?.view === atom)
        let staleCount = caller.calls.count
        staleToggle.setOn(false, animated: false)
        staleToggle.sendActions(for: .valueChanged)
        XCTAssertFalse(source.hasPendingIntent, "A detached switch cannot register intent.")
        await HostedPage.pump(passes: 10)
        XCTAssertEqual(caller.calls.count, staleCount, "A detached switch cannot send through a new projection.")
        let button = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKGreyCapsuleButton }.first)
        XCTAssertEqual(button.accessibilityIdentifier, displayDefinition.node.id)
        XCTAssertEqual(button.accessibilityLabel, "Turn Off")
        button.sendActions(for: .touchUpInside)
        let sent = await FeatureHost.settleAsync(until: { caller.calls == ["switch.turn_on", "switch.turn_off"] })
        XCTAssertTrue(sent)
        caller.finish()
    }

    func testCachedHostRetriesADeferredRoomDeviceRebindOnNavigationWithoutRelayout() async throws {
        try await checkDeferredRoomDeviceRebind(mountSheet: false)
    }

    func testCachedHostKeepsTheOldBindingUntilTheAuthoredSheetCloses() async throws {
        try await checkDeferredRoomDeviceRebind(mountSheet: true)
    }

    private func checkDeferredRoomDeviceRebind(mountSheet: Bool) async throws {
        func reply(_ control: String, presentation: String? = nil, revision: Int) throws -> Data {
            let change = ServerUIRendererFixture.changing
            var json = try humidifierFixture(control, presentation: presentation, booleanProjected: true)
            let atom = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array?.last)
            var page = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array)
            page.removeLast()
            json = try change(json, "/document/pages/0/components", .array(page))
            let modal = try XCTUnwrap(json["document"]?["modals"]?.array?.first?["components"]?.array)
            json = try change(json, "/document/modals/0/components", .array(modal + [atom]))
            json = try change(json, "/document/assets", .array([]))
            json = try change(json, "/document/theme/background", .object(["type": .string("solid"), "token": .string("shell-base@1")]))
            let caps = try XCTUnwrap(json["capabilities"]?.array).filter { $0 != .string("sh.assets.publisher@1") }
            json = try change(json, "/capabilities", .array(caps))
            let emptyAssets = SHA256.hash(data: Data("[]".utf8)).map { String(format: "%02x", $0) }.joined()
            json = try change(json, "/assetManifestSha256", .string(emptyAssets))
            json = try change(json, "/revision", .number(Double(revision)))
            let bytes = try JSONEncoder().encode(json)
            let envelope = try JSONSerialization.jsonObject(with: bytes)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            return try JSONSerialization.data(withJSONObject: [
                "state": "published", "epoch": "room-rebind", "revision": revision, "envelopeSha256": digest, "envelope": envelope,
            ] as [String: Any])
        }
        let nextReply = try reply("humidifier-power", presentation: "capsule", revision: 2)
        let first = ServerUIPublicationEvent.judge(.success(try reply("humidifier-display", revision: 1)))
        let next = ServerUIPublicationEvent.judge(.success(nextReply))
        guard case let .published(initial) = first, case let .published(replacement) = next else {
            return XCTFail("Both fixture publications must compile: \(first), \(next)")
        }
        let directory = URL.temporaryDirectory.appendingPathComponent("room-rebind-\(UUID())")
        let session = AppSession(tokenStore: InMemoryTokenStore(),
            snapshotCache: EntitySnapshotCache(fileURL: directory.appendingPathComponent("entities")),
            houseConfigCache: HouseConfigCache(fileURL: directory.appendingPathComponent("house")),
            buildDefault: nil, launchArguments: [])
        defer { session.signOut(); try? FileManager.default.removeItem(at: directory) }
        let server = HassServer(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:1")))
        try session.didSignIn(server: server, tokens: .init(accessToken: "synthetic", expiresAt: .distantFuture, refreshToken: "synthetic"))
        guard case .signedIn(let connection, _) = session.phase else { return XCTFail("Expected synthetic session") }
        let partition = try ServerUIPublicationPartition(server: server)
        let cache = partition.storageDirectory(in: directory)
        let seed = ServerUIPublicationStore<Int>(partition: partition, cacheDirectory: cache,
            prepare: { _, _ in 1 }, discard: { _, _ in })
        await seed.bind(userID: "ha-user-1")
        await seed.apply(first)
        let transport = HeldRoomDevicePublicationTransport()
        let runtime = UKServerUIProductionRuntime(session: session, connection: connection, privateRoot: directory,
                                                  transport: transport)
        defer { runtime.endSession() }
        let publicationStore = try XCTUnwrap(runtime.store)
        XCTAssertEqual(publicationStore.current, initial.publication)
        let host = UKServerUIProductionHost(runtime: runtime, session: session, connection: connection,
                                            environment: UKShellEnvironment())
        let window: UIWindow?
        if mountSheet {
            window = HostedPage.show(host, size: HostedPage.inScene(HostedPage.phoneSize))
        } else {
            // Give the cached renderer initial geometry without a window that could perform another layout pass.
            host.view.frame = CGRect(origin: .zero, size: HostedPage.phoneSize)
            host.viewDidLayoutSubviews()
            window = nil
        }
        defer { window?.isHidden = true; host.didMove(toParent: nil) }
        let renderer = try XCTUnwrap(host.renderer)
        let modalID = initial.publication.document.modals[0].id
        let source = try XCTUnwrap(renderer.bindings.devices["source-humidifier"])
        guard case let .humidifier(config) = source.descriptor else { return XCTFail("Expected Humidifier") }
        connection.store.replaceAll([
            .init(entityId: config.displayEntityId, state: "off"),
            .init(entityId: config.powerEntityId, state: "on"),
            .init(entityId: config.modeEntityId, state: "Target Humidity"),
            .init(entityId: config.tankRemovedEntityId, state: "off"),
            .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let root = try ServerUIRendererFixture.root(renderer)
        let present = ServerUICompositionDocument.Action.present(modalId: modalID, arguments: .init(), ifPresented: .reject)
        let dismiss = ServerUICompositionDocument.Action.dismiss(scope: .currentModal)
        let page: UKServerUIPage?
        if mountSheet {
            try renderer.perform(present, from: root)
            let mounted = await FeatureHost.settleAsync(until: {
                guard let modal = renderer.modal, modal.presentingViewController != nil,
                      let page = modal.topViewController as? UKServerUIPage else { return false }
                return renderer.isEnabled(dismiss, from: page)
            })
            XCTAssertTrue(mounted)
            page = try XCTUnwrap(renderer.modal?.topViewController as? UKServerUIPage)
        } else {
            page = nil
        }
        XCTAssertNotNil(source.commands.overlay.commit(config.displayEntityId, value: "on", live: "off", revertAfter: .seconds(30)))
        if !mountSheet {
            XCTAssertThrowsError(try renderer.validateUpdate(replacement.publication)) {
                XCTAssertEqual(($0 as? UKServerUIRendererError)?.pointer, "/document/dataSources")
            }
        }
        try XCTUnwrap(transport.handler)(.success(nextReply))
        let deferred = await FeatureHost.settleAsync(until: { publicationStore.hasDeferredCandidate }, timeout: 2)
        XCTAssertTrue(deferred, "The same subscribed event reached the store and was held")
        XCTAssertEqual(publicationStore.current, initial.publication)

        connection.store.apply([.init(entityId: config.displayEntityId, state: "on")])
        let settled = await FeatureHost.settleAsync(until: { !source.hasPendingIntent })
        XCTAssertTrue(settled)
        if let page {
            let atom = try XCTUnwrap(page.nodes["authored-humidifier-boolean"]?.view as? UKServerUIRoomDeviceAtom)
            XCTAssertEqual(atom.definition?.control, .humidifierDisplay)
            XCTAssertThrowsError(try renderer.validateUpdate(replacement.publication)) {
                XCTAssertEqual(($0 as? UKServerUIRendererError)?.pointer, "/document/localState")
            }
            try renderer.perform(dismiss, from: page)
        } else {
            XCTAssertNoThrow(try renderer.validateUpdate(replacement.publication))
            XCTAssertTrue(publicationStore.hasDeferredCandidate)
            // Change the navigation model without a UIKit transition or a request to lay out the host.
            try renderer.navigation.selectTab("tab-beta")
        }
        let adopted = await FeatureHost.settleAsync(until: { publicationStore.current == replacement.publication && renderer.modal == nil }, timeout: 3)
        XCTAssertTrue(adopted, "The navigation boundary must retry without another publication")
        XCTAssertFalse(publicationStore.hasDeferredCandidate)
        XCTAssertTrue(host.renderer === renderer)
        XCTAssertTrue(try ServerUIRendererFixture.root(renderer) === root)
        if mountSheet {
            let canReopen = await FeatureHost.settleAsync(until: { renderer.isEnabled(present, from: root) })
            XCTAssertTrue(canReopen)
            try renderer.perform(present, from: root)
            let reopened = try XCTUnwrap(renderer.modal?.topViewController as? UKServerUIPage)
            let rebound = try XCTUnwrap(reopened.nodes["authored-humidifier-boolean"]?.view as? UKServerUIRoomDeviceAtom)
            XCTAssertEqual(rebound.definition?.control, .humidifierPower)
        } else {
            XCTAssertEqual(renderer.navigation.snapshot.selection, .tab("tab-beta"))
        }
    }

    func testRoomBodyAndBothNativeRailsAreIndependentAcrossFamilyWidths() async throws {
        let publication = try publication(roomTile: true)
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = publication.document.dataSources.last else { return XCTFail("Expected fan room atom") }
        for width in [390.0, 540.0, 834.0] {
            let store = EntityStore(), caller = HostedCaller()
            store.replaceAll([
                EntityState(entityId: "switch.demo_fan", state: "off"),
                EntityState(entityId: "input_boolean.demo_lock", state: "off"),
                EntityState(entityId: "input_boolean.demo_pending", state: "off")
            ])
            let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
            let atom = UKServerUIRoomDeviceAtom()
            atom.update(control, source: source, context: UKContext(store: store, caller: caller))
            atom.frame = CGRect(x: 0, y: 0, width: width, height: atom.gridHeight(forWidth: width))
            atom.layoutIfNeeded()
            let lock = try XCTUnwrap(FeatureHost.view("authored-countdown.action.lock", in: atom) as? UIControl)
            let power = try XCTUnwrap(FeatureHost.view("authored-countdown.action.power", in: atom) as? UIControl)
            XCTAssertTrue(lock.accessibilityLabel?.contains("Hold fan") == true)
            XCTAssertTrue(power.accessibilityLabel?.contains("Start fan") == true)
            var navigation: ServerUICompositionDocument.Action?
            atom.onNavigate = { action, _ in navigation = action }
            let body = try XCTUnwrap(FeatureHost.view("authored-countdown", in: atom) as? UIControl)
            body.sendActions(for: .touchUpInside)
            XCTAssertEqual(navigation, control.navigationAction)
            XCTAssertTrue(caller.calls.isEmpty, "Opening the sheet cannot toggle power")
            lock.sendActions(for: .touchUpInside)
            await source.commands.waitForCalls()
            XCTAssertEqual(caller.calls, ["script.demo_fan_command"])
            XCTAssertEqual(caller.data.last?["command"] as? String, "lock")
            XCTAssertEqual(caller.data.last?["locked"] as? Bool, true)
        }
    }

    func testHumidifierModeMenuFitsSelectedTextAcrossWidthsAndTextSizes() async throws {
        try await checkHumidifierModeMenu(humidifierPublication("humidifier-mode"))
    }

    func testProjectedHumidifierModeUsesTheSameSegmentedControlAndAccessibilityMenu() async throws {
        var fixture = try humidifierFixture("humidifier-mode")
        let change = ServerUIRendererFixture.changing
        var components = try XCTUnwrap(fixture["document"]?["pages"]?.array?.first?["components"]?.array)
        components[components.count - 1] = try JSONDecoder().decode(JSONValue.self, from: Data("""
            {"id":"authored-humidifier-mode","title":"Mode","type":"bound-control","layout":{"span":1},
             "binding":{"projection":"humidifier-choice@1","sourceId":"source-humidifier","command":"mode"},
             "props":{"kind":"choice","options":[{"value":"Manual","label":"Manual"},
                     {"value":"Target Humidity","label":"Auto Humidity"},{"value":"Sleep","label":"Sleep"}],
                     "labels":{"loading":"Reading humidifier","unavailable":"Humidifier offline","failed":"No humidifier response",
                               "footnote":"Authored help","tankFault":"Reinsert the water tank to restore controls.",
                               "waterFault":"Refill water"}}}
            """.utf8))
        let caps = try XCTUnwrap(fixture["capabilities"]?.array).compactMap(\.string)
        fixture = try change(change(fixture, "/document/pages/0/components", .array(components)),
            "/capabilities", .array((caps + ["sh.bound-control@1", "sh.bound-humidifier-choice@1"]).sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(fixture)
        try await checkHumidifierModeMenu(publication)
    }

    private func checkHumidifierModeMenu(_ publication: ServerUICompositionPublication) async throws {
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = publication.document.dataSources.last,
              case .humidifier(let config) = descriptor else { return XCTFail("Expected humidifier mode") }
        let store = EntityStore(), caller = HostedCaller()
        store.replaceAll([
            .init(entityId: config.powerEntityId, state: "on"),
            .init(entityId: config.modeEntityId, state: "Target Humidity"),
            .init(entityId: config.tankRemovedEntityId, state: "off"),
            .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
        let atom = UKServerUIRoomDeviceAtom(), host = UIViewController()
        atom.update(control, source: source, context: UKContext(store: store, caller: caller))
        host.view.addSubview(atom)
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 834, height: 1194)))
        defer { window.isHidden = true }
        let views = HostedPage.descendants(of: atom)
        let menu = try XCTUnwrap(views.compactMap { $0 as? UIButton }.first { $0.menu != nil })
        let segments = try XCTUnwrap(views.compactMap { $0 as? UISegmentedControl }.first)
        func size(_ width: CGFloat) {
            atom.frame = CGRect(x: 0, y: 24, width: width, height: atom.gridHeight(forWidth: width))
            atom.layoutIfNeeded()
        }

        host.traitOverrides.preferredContentSizeCategory = .large
        await FeatureHost.settleAsync()
        size(390)
        XCTAssertFalse(segments.isHidden)
        XCTAssertTrue(menu.isHidden)
        let regularHeight = segments.bounds.height

        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        for weight in [UILegibilityWeight.regular, .bold] {
            host.traitOverrides.legibilityWeight = weight
            await FeatureHost.settleAsync()
            for width: CGFloat in [834, 669, 466, 390, 280, 669] {
                size(width)
                let title = try XCTUnwrap(menu.titleLabel)
                let displayed = try XCTUnwrap(title.attributedText)
                let required = displayed.boundingRect(
                    with: CGSize(width: title.bounds.width, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
                XCTAssertTrue(segments.isHidden)
                XCTAssertFalse(menu.isHidden)
                XCTAssertEqual(displayed.string, "Auto Humidity")
                XCTAssertGreaterThanOrEqual(title.bounds.height + 1, required, "Title clipping at \(width) pt, \(weight)")
                XCTAssertTrue(menu.bounds.insetBy(dx: -0.5, dy: -0.5).contains(title.convert(title.bounds, to: menu)),
                              "Title frame \(title.frame) extends past \(menu.bounds) at \(width) pt, \(weight)")
                XCTAssertGreaterThanOrEqual(menu.bounds.height, 44)
                XCTAssertTrue(menu.isEnabled)
                XCTAssertTrue(menu.showsMenuAsPrimaryAction)
                XCTAssertEqual(menu.accessibilityLabel, "Mode")
                XCTAssertEqual(menu.accessibilityValue, "Auto Humidity")
                let items = try XCTUnwrap(menu.menu?.children.compactMap { $0 as? UIAction })
                XCTAssertEqual(items.map(\.title), ["Manual", "Auto Humidity", "Sleep"])
                XCTAssertEqual(items.filter { $0.state == .on }.map(\.title), ["Auto Humidity"])
            }
        }

        host.traitOverrides.preferredContentSizeCategory = .large
        await FeatureHost.settleAsync()
        size(390)
        XCTAssertTrue(menu.isHidden)
        XCTAssertEqual(segments.bounds.height, regularHeight, accuracy: 0.5)
        XCTAssertEqual(segments.selectedSegmentIndex, 1)

        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        await FeatureHost.settleAsync()
        size(280)
        let autoHeight = menu.bounds.height
        store.apply([.init(entityId: config.modeEntityId, state: "Sleep")])
        await FeatureHost.settleAsync()
        size(280)
        XCTAssertEqual(menu.accessibilityValue, "Sleep")
        XCTAssertLessThan(menu.bounds.height, autoHeight, "A shorter selected title must release the old height")
        let items = try XCTUnwrap(menu.menu?.children.compactMap { $0 as? UIAction })
        XCTAssertEqual(items.filter { $0.state == .on }.map(\.title), ["Sleep"])
        store.apply([.init(entityId: config.modeEntityId, state: "unavailable")])
        await FeatureHost.settleAsync()
        size(280)
        XCTAssertFalse(menu.isEnabled)
        XCTAssertTrue(menu.accessibilityTraits.contains(.notEnabled))
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testProminentHumidityReadoutFitsAndKeepsItsSupportingTextAtAX5() async throws {
        let publication = try humidifierPublication("humidifier-target")
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = publication.document.dataSources.last,
              case .humidifier(let config) = descriptor else { return XCTFail("Expected humidifier target") }
        let store = EntityStore(), caller = HostedCaller()
        store.replaceAll([
            .init(entityId: config.powerEntityId, state: "on"),
            .init(entityId: config.modeEntityId, state: "Target Humidity"),
            .init(entityId: config.targetHumidityEntityId, state: "55"),
            .init(entityId: config.currentHumidityEntityId, state: "44"),
            .init(entityId: config.tankRemovedEntityId, state: "off"),
            .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
        let atom = UKServerUIRoomDeviceAtom(), host = UIViewController()
        atom.update(control, source: source, context: UKContext(store: store, caller: caller))
        host.view.addSubview(atom)
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        defer { window.isHidden = true }
        let dial = try XCTUnwrap(FeatureHost.view(control.node.id, in: atom) as? UKDialControlView)
        let readout = dial.readoutView

        let widths: [CGFloat] = [280, 390, 466, 669, 834]
        let variants: [(UIContentSizeCategory, UILegibilityWeight)] = [
            (.large, .regular), (.accessibilityExtraExtraExtraLarge, .regular),
            (.accessibilityExtraExtraExtraLarge, .bold),
        ]
        for width in widths {
            for (category, legibility) in variants {
                host.traitOverrides.preferredContentSizeCategory = category
                host.traitOverrides.legibilityWeight = legibility
                await FeatureHost.settleAsync()
                atom.frame = CGRect(x: 0, y: 24, width: width, height: atom.gridHeight(forWidth: width))
                atom.layoutIfNeeded()
                let numeral = try XCTUnwrap(HostedPage.descendants(of: readout).compactMap { $0 as? UILabel }.first {
                    $0.attributedText?.string == "55%"
                })
                let text = try XCTUnwrap(numeral.attributedText)
                let font = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
                let pointSize = UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: 76,
                    compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
                XCTAssertEqual(font.pointSize, pointSize, accuracy: 0.01)
                let weights = try XCTUnwrap(font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any])
                let weight = try XCTUnwrap(weights[.weight] as? CGFloat)
                if legibility == .bold {
                    XCTAssertGreaterThanOrEqual(weight, UIFont.Weight.regular.rawValue)
                } else {
                    XCTAssertLessThan(weight, UIFont.Weight.regular.rawValue)
                }
                XCTAssertEqual(dial.dialSide, min(width - ThermostatDial.gutter * 2, 250), accuracy: 0.5)
                let budget = dial.dialSide * (category.isAccessibilityCategory ? 0.8 : 0.62)
                XCTAssertGreaterThan(numeral.bounds.width, 0)
                XCTAssertLessThanOrEqual(numeral.bounds.width, budget + 0.5)
                XCTAssertLessThanOrEqual(text.size().width * numeral.minimumScaleFactor, numeral.bounds.width + 0.5)
                let captions = HostedPage.descendants(of: dial).compactMap { $0 as? UKDialCaptionView }.filter { !$0.isHidden }
                let caption = try XCTUnwrap(captions.first)
                XCTAssertEqual(captions.count, 1)
                XCTAssertEqual(caption.isDescendant(of: readout), !category.isAccessibilityCategory)
                if category.isAccessibilityCategory {
                    let heading = try XCTUnwrap(HostedPage.descendants(of: dial).compactMap { $0 as? UILabel }.first {
                        !$0.isDescendant(of: readout) && !$0.isHidden && $0.text == "Target Humidity"
                    })
                    let headingFont = try XCTUnwrap(heading.font)
                    let requiredHeight = ("Target Humidity" as NSString).boundingRect(
                        with: CGSize(width: heading.bounds.width, height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: [.font: headingFont], context: nil).height
                    XCTAssertGreaterThan(heading.bounds.width, 0)
                    XCTAssertGreaterThanOrEqual(heading.bounds.height + 1, requiredHeight,
                                                "The full heading must fit at \(width) pt with \(legibility)")
                }
                XCTAssertEqual(dial.handleViews["value"]?.accessibilityValue, "55 percent")
            }
        }
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testAuthoredHumidifierSheetControlsStayPlacedAndReachableAtAX5OnLandscapeFamilies() async throws {
        defer {
            UKHinge.hasFold = false
            UKHinge.frame = nil
        }
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/component-example-humidifier-sheet.json")
        let authored = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        let components = try XCTUnwrap(authored["document"]?["pages"]?.array?[2]["components"]?.array)
        let body = try XCTUnwrap(components.first)
        var fixture = try ServerUIRendererFixture.changing(
            authored, path: "/document/pages/2/components", to: .array(Array(components.dropFirst()))
        )
        fixture = try ServerUIRendererFixture.changing(
            fixture, path: "/document/modals/0/components", to: .array([body])
        )
        fixture = try ServerUIRendererFixture.changing(fixture, path: "/document/modals/0/title", to: .string("Humidifier"))
        let publication = try ServerUIRendererFixture.publication(fixture)
        let config = try XCTUnwrap(publication.document.dataSources.compactMap {
            if case let .roomDevice(id, .humidifier(value)) = $0, id == "humidifier-main" { return value }
            return nil
        }.first)
        let poses: [(name: String, size: CGSize, isDuo: Bool)] = [
            ("iPad landscape", CGSize(width: 1_194, height: 834), false),
            ("Duo unfolded landscape", CGSize(width: 1_338, height: 669), true),
        ]

        for pose in poses {
            let store = EntityStore()
            store.replaceAll([
                .init(entityId: config.powerEntityId, state: "on"),
                .init(entityId: config.modeEntityId, state: "Target Humidity"),
                .init(entityId: config.targetHumidityEntityId, state: "50"),
                .init(entityId: config.currentHumidityEntityId, state: "47"),
                .init(entityId: config.currentTemperatureEntityId, state: "22"),
                .init(entityId: config.displayEntityId, state: "on"),
                .init(entityId: config.mistLevelEntityId, state: "5"),
                .init(entityId: config.timerMinutesEntityId, state: "0"),
                .init(entityId: config.timerRemainingEntityId, state: "0"),
                .init(entityId: config.humidifyingEntityId, state: "on"),
                .init(entityId: config.tankRemovedEntityId, state: "off"),
                .init(entityId: config.waterLowEntityId, state: "off"),
                .init(entityId: config.vacationModeEntityId, state: "off"),
            ])
            let caller = HostedCaller()
            let renderer = try UKServerUIRenderer(
                publication: publication,
                context: UKContext(store: store, caller: caller),
                backdrop: ServerUIRendererFixture.backdrop()
            )
            let window = HostedPage.show(renderer, size: pose.size)
            defer { window.isHidden = true }
            window.traitOverrides.horizontalSizeClass = .regular
            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            window.traitOverrides.legibilityWeight = .bold
            UKHinge.hasFold = pose.isDuo
            UKHinge.frame = nil
            renderer.view.layoutIfNeeded()
            let root = try ServerUIRendererFixture.root(renderer)
            try renderer.perform(.present(modalId: "modal-swatch", arguments: .init(), ifPresented: .reject), from: root)
            let presented = await HostedPage.settle {
                renderer.modal?.presentingViewController != nil && renderer.modal?.transitionCoordinator == nil
            }
            guard presented else { return XCTFail("\(pose.name): the sheet did not finish presenting") }
            let sheet = try XCTUnwrap(renderer.modal?.topViewController as? UKServerUIPage, pose.name)
            let tabs = try XCTUnwrap(sheet.nodes["humidifier-body"]?.view as? UKServerUILocalTabs, pose.name)
            XCTAssertTrue(tabs.window === window, "\(pose.name): the compiled component is mounted through the page")
            XCTAssertEqual(window.bounds.size, pose.size, pose.name)
            XCTAssertEqual(tabs.traitCollection.preferredContentSizeCategory, .accessibilityExtraExtraExtraLarge, pose.name)
            XCTAssertTrue(SplitPolicy.allowsSplit(
                size: window.bounds.size, isRegularWidth: true
            ), pose.name)

            func atom(_ control: ServerUIRoomDeviceControl.Kind) throws -> UKServerUIRoomDeviceAtom {
                try XCTUnwrap(
                    sheet.nodes.values.compactMap { $0.view as? UKServerUIRoomDeviceAtom }
                        .first { $0.definition?.control == control },
                    "\(pose.name): \(control)"
                )
            }
            let power = try atom(.humidifierPower)
            let mode = try atom(.humidifierMode)
            let target = try atom(.humidifierTarget)
            let powerLine = try XCTUnwrap(HostedPage.descendants(of: power).compactMap { $0 as? UKToggleLine }.first)
            let powerSwitch = powerLine.toggle
            let modeMenu = try XCTUnwrap(
                HostedPage.descendants(of: mode).compactMap { $0 as? UIButton }.first { $0.menu != nil }
            )
            let dial = try XCTUnwrap(HostedPage.descendants(of: target).compactMap { $0 as? UKDialControlView }.first)
            let handle = try XCTUnwrap(dial.handleViews["value"])

            XCTAssertTrue(powerSwitch.isOn && powerSwitch.isEnabled, pose.name)
            // Hosted tests cannot query UIKit's default accessibility element flags.
            let powerElements = try XCTUnwrap(powerLine.accessibilityElements as? [UIView])
            XCTAssertTrue(powerElements.contains { $0 === powerSwitch }, pose.name)
            XCTAssertEqual(powerSwitch.accessibilityLabel, power.definition?.node.title, pose.name)
            XCTAssertGreaterThanOrEqual(powerSwitch.bounds.width, 44, pose.name)
            XCTAssertGreaterThanOrEqual(powerLine.bounds.height, 44, pose.name)
            XCTAssertTrue(modeMenu.isEnabled && !modeMenu.isHidden && modeMenu.showsMenuAsPrimaryAction, pose.name)
            XCTAssertEqual(modeMenu.accessibilityLabel, "Mode", pose.name)
            XCTAssertEqual(modeMenu.accessibilityValue, "Target Humidity", pose.name)
            XCTAssertGreaterThanOrEqual(modeMenu.bounds.height, 44, pose.name)
            XCTAssertTrue(handle.isAccessibilityElement && handle.accessibilityTraits.contains(.adjustable), pose.name)
            XCTAssertEqual(handle.accessibilityValue, "50 percent", pose.name)
            XCTAssertGreaterThanOrEqual(handle.bounds.width, 64, pose.name)
            XCTAssertGreaterThanOrEqual(handle.bounds.height, 64, pose.name)
            XCTAssertEqual(
                dial.faceView.accessibilityElements?.map { ($0 as? UIView)?.accessibilityIdentifier },
                [dial.readoutView.accessibilityIdentifier, handle.accessibilityIdentifier],
                "\(pose.name): VoiceOver reads the readout before the adjustable handle"
            )

            let scroll = try XCTUnwrap(sheet.pageScroll, pose.name)
            func reveal(_ control: UIView) {
                let frame = control.convert(control.bounds, to: scroll)
                scroll.scrollRectToVisible(frame.insetBy(dx: -16, dy: -16), animated: false)
                scroll.layoutIfNeeded()
                let visible = control.convert(control.bounds, to: scroll)
                XCTAssertTrue(scroll.bounds.intersects(visible), "\(pose.name): \(control.accessibilityIdentifier ?? "control") is reachable")
                let centre = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: sheet.view)
                let hit = sheet.view.hitTest(centre, with: nil)
                XCTAssertTrue(hit === control || hit?.isDescendant(of: control) == true,
                              "\(pose.name): the placed control remains reachable")
            }
            reveal(powerSwitch)
            reveal(modeMenu)
            reveal(handle)

            let powerFrame = power.convert(power.bounds, to: tabs)
            let modeFrame = mode.convert(mode.bounds, to: tabs)
            let targetFrame = target.convert(target.bounds, to: tabs)
            XCTAssertEqual(powerFrame.minX, modeFrame.minX, accuracy: 0.5, pose.name)
            XCTAssertEqual(modeFrame.minX, targetFrame.minX, accuracy: 0.5, pose.name)
            XCTAssertFalse(powerFrame.intersects(modeFrame), "\(pose.name): controls stay in the authored vertical layout")
            XCTAssertFalse(modeFrame.intersects(targetFrame), "\(pose.name): controls stay in the authored vertical layout")
            XCTAssertLessThan(powerFrame.maxX, tabs.bounds.maxX + 0.5, pose.name)
            XCTAssertLessThan(modeFrame.maxX, tabs.bounds.maxX + 0.5, pose.name)
            XCTAssertLessThan(targetFrame.maxX, tabs.bounds.maxX + 0.5, pose.name)
            XCTAssertTrue(caller.calls.isEmpty, pose.name)
        }
    }

    func testTargetPresentationShowsOnlyAStandardHeadingBeforeTheDial() async throws {
        let publication = try humidifierPublication("humidifier-target", presentation: "section-heading")
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = publication.document.dataSources.last,
              case .humidifier(let config) = descriptor else { return XCTFail("Expected humidifier target") }
        let store = EntityStore()
        var context = UKContext(store: store, caller: HostedCaller())
        context.valuesPending = true
        let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: HostedCaller())
        let atom = UKServerUIRoomDeviceAtom(), host = UIViewController()
        atom.update(control, source: source, context: context)
        host.view.addSubview(atom)
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        defer { window.isHidden = true }
        let heading = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKPageSectionHeaderView }.first)
        let headingHost = try XCTUnwrap(heading.superview as? UKGridHost)
        XCTAssertTrue(headingHost.isHidden, "The section heading must not flash before a mode is known")
        XCTAssertTrue(heading.accessibilityElementsHidden)

        store.replaceAll([
            .init(entityId: config.powerEntityId, state: "on"),
            .init(entityId: config.modeEntityId, state: "Target Humidity"),
            .init(entityId: config.targetHumidityEntityId, state: "55"),
            .init(entityId: config.currentHumidityEntityId, state: "44"),
            .init(entityId: config.tankRemovedEntityId, state: "off"),
            .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let settled = await FeatureHost.settleAsync(until: { !atom.isHidden && !headingHost.isHidden })
        XCTAssertTrue(settled)
        for width: CGFloat in [311, 312, 313, 390, 669] {
            host.traitOverrides.preferredContentSizeCategory = .large
            await FeatureHost.settleAsync()
            atom.frame = CGRect(x: 0, y: 24, width: width, height: atom.gridHeight(forWidth: width))
            atom.layoutIfNeeded()
            let title = try XCTUnwrap(HostedPage.descendants(of: heading).compactMap { $0 as? UILabel }.first)
            XCTAssertEqual(title.text, "Target Humidity")
            XCTAssertFalse(headingHost.isHidden)
            XCTAssertLessThanOrEqual(headingHost.convert(headingHost.bounds, to: atom).minX, atom.bounds.minX)
            let dial = try XCTUnwrap(FeatureHost.view(control.node.id, in: atom) as? UKDialControlView)
            XCTAssertLessThan(headingHost.convert(headingHost.bounds, to: atom).maxY,
                              dial.convert(dial.bounds, to: atom).minY + 0.5)
        }

        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        await FeatureHost.settleAsync()
        atom.frame = CGRect(x: 0, y: 24, width: 390, height: atom.gridHeight(forWidth: 390))
        atom.layoutIfNeeded()
        XCTAssertTrue(headingHost.isHidden)
        let dial = try XCTUnwrap(FeatureHost.view(control.node.id, in: atom) as? UKDialControlView)
        let visibleTitles = HostedPage.descendants(of: atom).compactMap { $0 as? UILabel }.filter {
            guard $0.text == "Target Humidity", !$0.isHidden else { return false }
            return !sequence(first: $0 as UIView, next: { $0.superview }).contains(where: \.isHidden)
        }
        XCTAssertEqual(visibleTitles.count, 1)
        XCTAssertTrue(try XCTUnwrap(visibleTitles.first).isDescendant(of: dial))
        XCTAssertEqual(dial.handleViews.count, 1)

        store.apply([.init(entityId: config.modeEntityId, state: "Manual")])
        let hidden = await FeatureHost.settleAsync(until: { atom.isHidden })
        XCTAssertTrue(hidden)
        store.apply([.init(entityId: config.modeEntityId, state: "Sleep")])
        let stillHidden = await FeatureHost.settleAsync(until: { atom.isHidden })
        XCTAssertTrue(stillHidden)
    }

    func testPowerCapsuleUsesTheTypedOwnerAndActualTargetAtFamilyWidths() async throws {
        let publication = try humidifierPublication(
            "humidifier-power", presentation: "capsule", on: "Turn On", off: "Turn Off")
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
              case .roomDevice(_, let descriptor)? = publication.document.dataSources.last,
              case .humidifier(let config) = descriptor else { return XCTFail("Expected humidifier power") }
        let store = EntityStore(), caller = HostedCaller()
        store.replaceAll([
            .init(entityId: config.powerEntityId, state: "on"),
            .init(entityId: config.modeEntityId, state: "Target Humidity"),
            .init(entityId: config.tankRemovedEntityId, state: "off"),
            .init(entityId: config.waterLowEntityId, state: "off"),
        ])
        let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
        let atom = UKServerUIRoomDeviceAtom(), host = UIViewController()
        atom.update(control, source: source, context: UKContext(store: store, caller: caller))
        host.view.addSubview(atom)
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        defer { window.isHidden = true }
        let button = try XCTUnwrap(FeatureHost.view(control.node.id, in: atom) as? UKGreyCapsuleButton)
        XCTAssertEqual(button.accessibilityLabel, "Turn Off")
        XCTAssertEqual(button.accessibilityIdentifier, control.node.id)
        XCTAssertEqual(HostedPage.descendants(of: atom).filter { $0 is UKControllerToggle }.count, 0)
        let familyWidths: [(String, CGFloat)] = [
            ("iPhone", 311), ("iPhone-wide", 390), ("Duo-folded", 342), ("Duo", 540), ("iPad", 669),
        ]
        func fit(_ family: String, width: CGFloat, category: UIContentSizeCategory,
                 legibility: UILegibilityWeight, title: String) throws {
            atom.frame = CGRect(x: 0, y: 24, width: width, height: atom.gridHeight(forWidth: width))
            atom.layoutIfNeeded()
            XCTAssertGreaterThanOrEqual(button.bounds.width, 140)
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
            XCTAssertEqual(button.convert(button.bounds, to: atom).midX, atom.bounds.midX, accuracy: 0.5)
            XCTAssertLessThanOrEqual(button.convert(button.bounds, to: atom).maxX, atom.bounds.maxX + 0.5)
            for point in [
                CGPoint(x: 2, y: 2), CGPoint(x: button.bounds.midX, y: button.bounds.midY),
                CGPoint(x: button.bounds.maxX - 2, y: button.bounds.maxY - 2),
            ] {
                XCTAssertTrue(button.point(inside: point, with: nil))
                XCTAssertTrue(button.hitTest(point, with: nil) === button
                    || button.hitTest(point, with: nil)?.isDescendant(of: button) == true)
            }
            try assertPaintedTitleFits(button, title: title, category: category,
                                       context: "\(family) \(width) pt, \(category), \(legibility)")
        }

        for (category, legibility) in [(UIContentSizeCategory.large, UILegibilityWeight.regular)] {
            host.traitOverrides.preferredContentSizeCategory = category
            host.traitOverrides.legibilityWeight = legibility
            await FeatureHost.settleAsync()
            for (family, width) in familyWidths {
                try fit(family, width: width, category: category, legibility: legibility, title: "Turn Off")
                XCTAssertEqual(button.bounds.width, 140, accuracy: 0.5, "\(family) default width")
                XCTAssertEqual(button.bounds.height, 51, accuracy: 0.5, "\(family) default height")
            }
        }

        let accessibility = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
        host.traitOverrides.preferredContentSizeCategory = accessibility
        host.traitOverrides.legibilityWeight = .bold
        await FeatureHost.settleAsync()
        for (family, width) in familyWidths {
            try fit(family, width: width, category: accessibility, legibility: .bold, title: "Turn Off")
        }

        let longestAction = "Turn the Humidifier Off for This Room"
        button.setTitle(longestAction)
        await FeatureHost.settleAsync()
        XCTAssertEqual(button.accessibilityLabel, longestAction)
        for (family, width) in familyWidths {
            try fit(family, width: width, category: accessibility, legibility: .bold, title: longestAction)
        }

        button.setTitle("Turn Off")
        await FeatureHost.settleAsync()
        host.traitOverrides.preferredContentSizeCategory = .large
        host.traitOverrides.legibilityWeight = .regular
        await FeatureHost.settleAsync()
        for (family, width) in familyWidths {
            try fit(family, width: width, category: .large, legibility: .regular, title: "Turn Off")
            XCTAssertEqual(button.bounds.width, 140, accuracy: 0.5, "\(family) restored width")
            XCTAssertEqual(button.bounds.height, 51, accuracy: 0.5, "\(family) restored height")
        }

        store.apply([.init(entityId: config.powerEntityId, state: "unavailable")])
        let unavailable = await FeatureHost.settleAsync(until: {
            button.accessibilityLabel == "Humidifier offline" && !button.isEnabled
        })
        XCTAssertTrue(unavailable)
        store.apply([.init(entityId: config.powerEntityId, state: "on")])
        let restored = await FeatureHost.settleAsync(until: {
            button.accessibilityLabel == "Turn Off" && button.isEnabled
        })
        XCTAssertTrue(restored)

        button.sendActions(for: .touchUpInside)
        await source.commands.waitForCalls()
        XCTAssertEqual(caller.calls, ["switch.turn_off"])
        XCTAssertEqual(caller.data.first?["entity_id"] as? String, config.powerEntityId)
        XCTAssertEqual(button.accessibilityLabel, "Turn On")
        store.apply([.init(entityId: config.powerEntityId, state: "off")])
        let confirmedOff = await FeatureHost.settleAsync(until: { button.isEnabled })
        XCTAssertTrue(confirmedOff)

        caller.fails = true
        button.sendActions(for: .touchUpInside)
        await source.commands.waitForCalls()
        XCTAssertEqual(caller.calls, ["switch.turn_off", "switch.turn_on"])
        let refused = await FeatureHost.settleAsync(until: { button.accessibilityLabel == "Turn On" })
        XCTAssertTrue(refused)
        XCTAssertTrue(HostedPage.descendants(of: atom).contains {
            ($0 as? UILabel)?.text == "No humidifier response" && !$0.isHidden
        })
        caller.fails = false
        button.sendActions(for: .touchUpInside)
        await source.commands.waitForCalls()
        XCTAssertEqual(caller.calls, ["switch.turn_off", "switch.turn_on", "switch.turn_on"], "Retry is explicit")
        store.apply([.init(entityId: config.powerEntityId, state: "on")])
        let confirmedOn = await FeatureHost.settleAsync(until: { !source.hasPendingIntent })
        XCTAssertTrue(confirmedOn)

        store.apply([
            .init(entityId: config.powerEntityId, state: "off"),
            .init(entityId: config.tankRemovedEntityId, state: "on"),
        ])
        let denied = await FeatureHost.settleAsync(until: { !button.isEnabled })
        XCTAssertTrue(denied)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(caller.calls.count, 3, "An off, faulted unit cannot power on")
        store.apply([.init(entityId: config.powerEntityId, state: "on")])
        let canStop = await FeatureHost.settleAsync(until: { button.isEnabled })
        XCTAssertTrue(canStop)
        button.sendActions(for: .touchUpInside)
        await source.commands.waitForCalls()
        XCTAssertEqual(caller.calls.last, "switch.turn_off", "A powered-on unit can stop during a fault")
    }

    func testHumidifierDialsUseGenericValuesGatesAndOneTypedCommand() async throws {
        let cases: [(String, ThermostatDial.Size, ClosedRange<Double>, Double, String)] = [
            ("humidifier-mist", .modal, 0...9, 1, "script.demo_set_level"),
            ("humidifier-target", .compact, 40...80, 5, "number.set_value"),
        ]
        for (kind, size, range, step, expectedCall) in cases {
            let publication = try humidifierPublication(kind)
            guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last,
                  case .roomDevice(_, let descriptor)? = publication.document.dataSources.last,
                  case .humidifier(let config) = descriptor else { return XCTFail("Expected humidifier contract") }
            let store = EntityStore()
            store.replaceAll([
                EntityState(entityId: config.powerEntityId, state: "on"),
                EntityState(entityId: config.modeEntityId, state: "Target Humidity"),
                EntityState(entityId: config.mistLevelEntityId, state: "5"),
                EntityState(entityId: config.targetHumidityEntityId, state: "50"),
                EntityState(entityId: config.currentHumidityEntityId, state: "41"),
                EntityState(entityId: config.tankRemovedEntityId, state: "off"),
                EntityState(entityId: config.waterLowEntityId, state: "off"),
            ])
            let caller = HostedCaller()
            let source = ServerUIRoomDeviceSource(descriptor: descriptor, store: store, caller: caller)
            let atom = UKServerUIRoomDeviceAtom()
            atom.update(control, source: source, context: UKContext(store: store, caller: caller))
            let siblingKind = kind == "humidifier-mist" ? "humidifier-target" : "humidifier-mist"
            let siblingPublication = try humidifierPublication(siblingKind)
            guard case .roomDeviceControl(let siblingControl)? = siblingPublication.document.pages[0].surface.components.last else {
                return XCTFail("Expected sibling Humidifier control")
            }
            let sibling = UKServerUIRoomDeviceAtom()
            sibling.update(siblingControl, source: source, context: UKContext(store: store, caller: caller))
            let host = UIViewController()
            host.view.addSubview(atom)
            host.view.addSubview(sibling)
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
            defer { window.isHidden = true }
            atom.frame = CGRect(x: 16, y: 24, width: 358, height: atom.gridHeight(forWidth: 358))
            sibling.frame = CGRect(x: 16, y: atom.frame.maxY + 16, width: 358, height: sibling.gridHeight(forWidth: 358))
            atom.layoutIfNeeded()
            sibling.layoutIfNeeded()
            let dial = try XCTUnwrap(FeatureHost.view(control.node.id, in: atom) as? UKDialControlView)
            XCTAssertEqual(dial.content?.size, size)
            XCTAssertEqual(dial.source?.range.min, range.lowerBound)
            XCTAssertEqual(dial.source?.range.max, range.upperBound)
            XCTAssertEqual(dial.source?.range.step, step)
            XCTAssertEqual(dial.source?.stoppers.first?.value, kind == "humidifier-mist" ? 5 : 50)
            XCTAssertEqual(dial.content?.bands.count, kind == "humidifier-mist" ? 0 : 2)
            let siblingDial = try XCTUnwrap(FeatureHost.view(siblingControl.node.id, in: sibling) as? UKDialControlView)
            func showsError(_ atom: UIView) -> Bool {
                HostedPage.descendants(of: atom).contains {
                    guard let label = $0 as? UILabel, !label.isHidden else { return false }
                    return label.text == control.labels.failed
                }
            }
            caller.fails = true
            try XCTUnwrap(dial.handleViews["value"]).accessibilityIncrement()
            await source.commands.waitForCalls()
            let reported = await FeatureHost.settleAsync(until: { showsError(atom) })
            XCTAssertTrue(reported)
            XCTAssertFalse(showsError(sibling))
            XCTAssertEqual(dial.content?.pendingStopperIDs, [])
            XCTAssertEqual(dial.handleViews["value"]?.accessibilityValue, kind == "humidifier-mist" ? "5" : "50 percent")

            caller.fails = false
            let priorHandle = try XCTUnwrap(dial.handleViews["value"])
            priorHandle.accessibilityIncrement()
            await source.commands.waitForCalls()
            XCTAssertEqual(caller.calls, [expectedCall, expectedCall])
            XCTAssertEqual(caller.data.count, 2)
            let cleared = await FeatureHost.settleAsync(until: { !showsError(atom) })
            XCTAssertTrue(cleared)
            XCTAssertEqual(dial.content?.pendingStopperIDs, ["value"])
            XCTAssertEqual(siblingDial.content?.pendingStopperIDs, [])
            XCTAssertTrue(dial.handleViews.isEmpty)
            XCTAssertTrue(siblingDial.handleViews.isEmpty)
            atom.layoutIfNeeded()
            let isMist = kind == "humidifier-mist"
            let value: Double = isMist ? 6 : 55
            let key = isMist ? config.mistLevelEntityId : config.targetHumidityEntityId
            let angle = DialControlMath.angle(try XCTUnwrap(dial.source).range, value) * .pi / 180
            let face = dial.faceView
            let radius = dial.dialSide * ThermostatDialGeometry.ringRadiusRatio
            let marker = CGPoint(x: face.bounds.midX + cos(angle) * radius, y: face.bounds.midY + sin(angle) * radius)
            XCTAssertEqual(dial.displayed?.stoppers.first?.value, value)
            XCTAssertFalse(face.point(inside: marker, with: nil))
            XCTAssertEqual((face.accessibilityElements as? [UIView])?.map(\.accessibilityIdentifier), [dial.readoutView.accessibilityIdentifier])
            XCTAssertTrue(try isWhitePixel(in: face, at: marker), "The passive marker must paint at the requested position")
            priorHandle.accessibilityIncrement()
            await source.commands.waitForCalls()
            XCTAssertEqual(caller.calls, [expectedCall, expectedCall], "A stale adjustable handle must not send another edit")
            let interrupted: EntityState
            let restored: EntityState
            if isMist {
                XCTAssertEqual(caller.data.first?["level"] as? Int, 6)
                interrupted = EntityState(entityId: config.modeEntityId, state: "Sleep")
                restored = EntityState(entityId: config.modeEntityId, state: "Target Humidity")
            } else {
                XCTAssertEqual(caller.data.first?["entity_id"] as? String, config.targetHumidityEntityId)
                XCTAssertEqual(caller.data.first?["value"] as? Int, 55)
                interrupted = EntityState(entityId: key, state: "unavailable")
                restored = EntityState(entityId: key, state: "50")
            }
            store.apply([interrupted])
            let gated = await FeatureHost.settleAsync(until: { dial.content?.pendingStopperIDs.isEmpty == true })
            XCTAssertTrue(gated)
            XCTAssertTrue(dial.handleViews.isEmpty)
            XCTAssertFalse(try isWhitePixel(in: face, at: marker))

            store.apply([restored])
            let stillPending = await FeatureHost.settleAsync(until: { dial.content?.pendingStopperIDs == ["value"] })
            XCTAssertTrue(stillPending)
            store.apply([EntityState(entityId: key, state: String(Int(value)))])
            let confirmed = await FeatureHost.settleAsync(until: { dial.handleViews["value"] != nil })
            XCTAssertTrue(confirmed)
            XCTAssertEqual(dial.content?.pendingStopperIDs, [])
            atom.layoutIfNeeded()
            let handle = try XCTUnwrap(dial.handleViews["value"])
            XCTAssertEqual(handle.center.x, marker.x, accuracy: 0.5)
            XCTAssertEqual(handle.center.y, marker.y, accuracy: 0.5)
            XCTAssertEqual(handle.bounds.size, CGSize(width: 64, height: 64))
            XCTAssertTrue(handle.accessibilityTraits.contains(.adjustable))
        }
    }

    private func isWhitePixel(in face: UIView, at point: CGPoint) throws -> Bool {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { renderer in
            renderer.cgContext.translateBy(x: -point.x, y: -point.y)
            face.draw(face.bounds)
        }
        let data = try XCTUnwrap(image.cgImage?.dataProvider?.data) as Data
        return data.prefix(4).elementsEqual([255, 255, 255, 255])
    }
}
