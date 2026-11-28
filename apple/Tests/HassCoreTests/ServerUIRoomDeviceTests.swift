import Foundation
import HassTestSupport
import Testing
@testable import HassCore

// MARK: - Synthetic domain contracts

enum DeviceLaneFixture {
    static var humidifierInputs: [String: String] {
        var fields = ServerUIRoomDeviceDescriptor.domains("humidifier@1").mapValues { "\($0).synthetic_\($0)" }
        // Every helper is an explicit distinct target.
        for (field, domain) in ServerUIRoomDeviceDescriptor.domains("humidifier@1") { fields[field] = "\(domain).synthetic_\(field.lowercased())" }
        fields.merge(["id": "synthetic-humidifier", "title": "Synthetic Mist", "scheduleId": "synthetic_schedule",
                      "setLevelScriptService": "synthetic_set_level", "applyProfileScriptService": "synthetic_apply_profile"]) { _, next in next }
        return fields
    }
    static func humidifier() throws -> HumidifierConfig {
        try JSONDecoder().decode(HumidifierConfig.self, from: JSONEncoder().encode(humidifierInputs))
    }
    static func activities(source: String = "source-device", extras: [String: JSONValue] = [:]) -> JSONValue {
        var props = [
            "projection": "humidifier-activities@1", "providerId": source, "loadingText": "Loading",
            "emptyText": "No activities", "unavailableText": "Activities unavailable", "errorText": "Read failed", "staleText": "Stale"
        ].mapValues(JSONValue.string)
        props.merge(extras) { _, next in next }
        return .object(["id": .string("synthetic-activities"), "type": .string("row-collection"), "title": .string("Activities"),
                        "layout": .object(["span": .number(1)]), "props": .object(props)])
    }
    static func humidifierInfo(_ info: String, source: String = "source-device",
                              faultFeedback: String? = "shared", faultLabels: Bool = false,
                              extras: [String: JSONValue] = [:]) -> JSONValue {
        var labels = ["loading": JSONValue.string("Reading"), "unavailable": .string("Not available")]
        if faultLabels {
            labels["tankFault"] = .string("Replace tank")
            labels["waterFault"] = .string("Refill water")
        }
        var props = extras
        props["labels"] = .object(labels)
        props["faultFeedback"] = faultFeedback.map(JSONValue.string)
        return .object([
            "id": .string("synthetic-info"), "title": .string("Authored Info"), "type": .string("status-pill"),
            "layout": .object(["span": .number(1)]),
            "icon": .object(["type": .string("sf-symbol"), "name": .string("drop"), "rendering": .string("canonical"),
                             "unavailable": .string("fallback")]),
            "binding": .object(["projection": .string("humidifier-info@1"), "sourceId": .string(source), "info": .string(info)]),
            "props": .object(props)
        ])
    }
    static var fan: BathroomFanConfig {
        .init(id: "synthetic-fan", roomTitle: "Synthetic Room", autoUnlockEntityId: "input_boolean.demo_auto",
              deadlineEntityId: "input_datetime.demo_deadline", lockEntityId: "input_boolean.demo_lock",
              pendingEntityId: "input_boolean.demo_pending", powerEntityId: "switch.demo_fan",
              scriptService: "synthetic_fan_command", timerEntityId: "timer.demo_fan")
    }
    static var labels: JSONValue {
        .object(["loading": "Reading", "unavailable": "Not available", "failed": "No response", "on": "Enabled", "off": "Disabled",
                 "action": "Output", "cancel": "Clear", "footnote": "Synthetic help", "sleep": "Sleeping",
                 "tankFault": "Replace tank", "waterFault": "Refill water", "invalidTarget": "Choose target", "highTarget": "Condensation risk"].mapValues(JSONValue.string))
    }
    static func atom(_ control: String, source: String = "source-device", options: [JSONValue] = [], extras: [String: JSONValue] = [:]) -> JSONValue {
        var props: [String: JSONValue] = ["control": .string(control), "family": .string("water"), "labels": labels]
        if control != "humidifier-fault-notice" { props["options"] = .array(options) }
        props.merge(extras) { _, next in next }
        return .object([
            "id": .string("synthetic-control"), "title": .string("Authored control"), "type": .string("room-device-control"),
            "layout": .object(["span": .number(1)]), "icon": .object(["type": .string("sf-symbol"), "name": .string("drop"),
                "rendering": .string("canonical"), "unavailable": .string("reject")]),
            "binding": .object(["sourceId": .string(source)]), "props": .object(props)
        ])
    }
    static func humidifierNumber(_ command: String, source: String = "source-device",
                                 extras: [String: JSONValue] = [:], labels labelsOverride: [String: JSONValue]? = nil) -> JSONValue {
        var labels: [String: JSONValue] = [
            "action": .string(command == "mist" ? "Mist level" : "Target humidity"),
            "loading": .string("Reading"), "unavailable": .string("Not available"), "failed": .string("No response"),
            "footnote": .string("Synthetic help"),
            "tankFault": .string("Replace tank"), "waterFault": .string("Refill water")
        ]
        if command == "mist" {
            labels["off"] = .string("Off")
            labels["sleep"] = .string("Sleeping")
        } else {
            labels["invalidTarget"] = .string("Choose target")
            labels["highTarget"] = .string("Condensation risk")
        }
        var props = extras
        props["labels"] = .object(labelsOverride ?? labels)
        return .object([
            "id": .string("synthetic-number"),
            "title": .string("Authored humidifier dial"),
            "type": .string("dial-control"),
            "layout": .object(["span": .number(1)]),
            "binding": .object([
                "projection": .string("humidifier-number@1"),
                "sourceId": .string(source),
                "command": .string(command)
            ]),
            "props": .object(props)
        ])
    }
    static func humidifierBoolean(
        _ command: String,
        source: String = "source-device",
        capsule: Bool = false,
        extras: [String: JSONValue] = [:],
        labels labelsOverride: [String: JSONValue]? = nil
    ) -> JSONValue {
        var labels: [String: JSONValue] = [
            "loading": .string("Reading"), "unavailable": .string("Not available"), "failed": .string("No response"),
            "tankFault": .string("Replace tank"), "waterFault": .string("Refill water")
        ]
        if command == "power", capsule {
            labels["on"] = .string("Turn On")
            labels["off"] = .string("Turn Off")
        }
        var props = extras
        props["kind"] = .string("toggle")
        props["labels"] = .object(labelsOverride ?? labels)
        if capsule { props["presentation"] = .object(["type": .string("capsule")]) }
        var component: [String: JSONValue] = [
            "id": .string("synthetic-boolean"),
            "title": .string("Authored \(command)"),
            "type": .string("bound-control"),
            "layout": .object(["span": .number(1)]),
            "binding": .object([
                "projection": .string("humidifier-boolean@1"),
                "sourceId": .string(source),
                "command": .string(command)
            ]),
            "props": .object(props)
        ]
        if command != "power" || !capsule {
            component["icon"] = .object([
                "type": .string("sf-symbol"),
                "name": .string(command == "power" ? "power" : "display"),
                "rendering": .string("canonical"),
                "unavailable": .string("reject")
            ])
        }
        return .object(component)
    }
    static func publication(atom: JSONValue, inputs: [String: String] = humidifierInputs,
                            model: String = "humidifier@1", inputValue: JSONValue? = nil) throws -> JSONValue {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ServerUICompositionFixture.json")
        guard case .object(var root) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)),
              case .object(var document) = root["document"], case .array(var pages) = document["pages"],
              case .object(var page) = pages[0], case .array(var components) = page["components"],
              case .array(var sources) = document["dataSources"] else { throw FixtureFailure() }
        var atom = atom
        if case .object(var component) = atom, case .object(var props) = component["props"],
           props["control"] == .string("fan-room"), let modalId = document["modals"]?.array?.first?["id"] {
            props["modalId"] = modalId
            component["props"] = .object(props)
            atom = .object(component)
        }
        components.append(atom)
        page["components"] = .array(components); pages[0] = .object(page); document["pages"] = .array(pages)
        sources.append(.object(["id": .string("source-device"), "kind": .string("model"), "model": .string(model),
                                "inputs": inputValue ?? .object(inputs.mapValues(JSONValue.string))]))
        document["dataSources"] = .array(sources); root["document"] = .object(document)
        var capabilities = ServerUICompositionPublication.firstSliceCapabilities + ["sh.\(model)"]
        if atom["type"] == .string("dial-control") {
            capabilities += ["sh.dial-control@1", "sh.dial-humidifier-number@1"]
        }
        if atom["type"] == .string("row-collection") {
            capabilities += ["sh.row-collection@1", "sh.row-humidifier-activities@1"]
        }
        if atom["binding"]?["projection"] == .string("humidifier-boolean@1") {
            capabilities += ["sh.bound-control@1", "sh.bound-humidifier-boolean@1"]
            if atom["binding"]?["command"] == .string("scheduling") {
                capabilities += ["sh.humidifier-scheduling@1", "sh.bound-humidifier-scheduling@1"]
            }
        }
        if atom["binding"]?["projection"] == .string("humidifier-info@1") {
            capabilities += ["sh.status-pill@1", "sh.status-pill-humidifier-info@1"]
        }
        if atom["binding"]?["projection"] == .string("humidifier-choice@1") {
            capabilities += ["sh.bound-control@1", "sh.bound-humidifier-choice@1"]
        }
        if atom["binding"]?["projection"] == .string("humidifier-timer@1") {
            capabilities += ["sh.bound-control@1", "sh.bound-humidifier-timer@1"]
        }
        if atom["props"]?["control"] == .string("humidifier-scheduling") { capabilities.append("sh.humidifier-scheduling@1") }
        if atom["props"]?["presentation"] != nil { capabilities.append("sh.room-device-presentation@1") }
        if atom["props"]?["control"] == .string("humidifier-fault-notice") || atom["props"]?["faultFeedback"] != nil {
            capabilities.append("sh.humidifier-fault-notice@1")
        }
        root["capabilities"] = .array(capabilities.sorted().map(JSONValue.string))
        return .object(root)
    }
    struct FixtureFailure: Error {}
}

@Suite struct ServerUIRoomDeviceContractTests {
    private static let componentPointer = "/document/pages/0/components/1"
    private static let timerCases = ServerUILayoutCorpusTests.allCases { $0.hasPrefix("humidifier-timer-") }
    private static let faultCases = ServerUILayoutCorpusTests.allCases { $0.hasPrefix("humidifier-fault-inline-") }

    @Test(arguments: faultCases)
    func projectedFaultAgreesWithStudioCorpus(_ item: ServerUILayoutCorpusTests.Case) throws {
        let bytes = try Data(contentsOf: ServerUIContractCorpusTests.directory.appendingPathComponent(item.file))
        let expected = item.studioIssue ?? (item.pending == true ? nil : item.issue)
        do {
            let publication = try ServerUICompositionPublication.decode(bytes)
            #expect(expected == nil, "\(item.file) must be refused")
            let component = try #require(publication.document.pages[2].surface.components.first)
            guard case .roomDeviceControl(let alert) = component else {
                Issue.record("Expected the existing passive fault atom"); return
            }
            #expect(alert.control == .humidifierFaultNotice && alert.projectedAttachment == .humidifierFault)
            #expect(alert.node.id == "typed-humidifier-fault" && alert.sourceId == "humidifier-main")
            #expect(alert.labels.message(for: .tank) == "Reseat the water tank.")
            #expect(alert.labels.message(for: .water) == "Refill the water tank.")
            #expect(component.ownActions.isEmpty)
        } catch let error as ServerUICompositionError {
            #expect(expected == .init(code: error.code.rawValue, pointer: error.pointer, capability: error.capability), "\(item.file)")
        }
    }

    @Test(arguments: timerCases)
    func projectedTimerAgreesWithStudioCorpus(_ item: ServerUILayoutCorpusTests.Case) throws {
        let bytes = try Data(contentsOf: ServerUIContractCorpusTests.directory.appendingPathComponent(item.file))
        let expected = item.studioIssue ?? (item.pending == true ? nil : item.issue)
        do {
            _ = try ServerUICompositionPublication.decode(bytes)
            #expect(expected == nil, "\(item.file) must be refused")
        } catch let error as ServerUICompositionError {
            #expect(expected == .init(code: error.code.rawValue, pointer: error.pointer, capability: error.capability), "\(item.file)")
        }
    }

    @Test func projectedTimerKeepsTheTypedAtomAndRejectsForeignFieldsAndSources() throws {
        func timer(source: String = "source-device", extra: String = "", feedback: String = #","faultFeedback":"shared""#) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: Data("""
                {"id":"synthetic-timer","title":"Timer","type":"bound-control","layout":{"span":1}\(extra),
                 "binding":{"projection":"humidifier-timer@1","sourceId":"\(source)","command":"timer"},
                 "props":{"kind":"stepper","labels":{"off":"No timer","loading":"Reading","unavailable":"Offline","failed":"Retry"}\(feedback)}}
                """.utf8))
        }
        func decode(_ node: JSONValue) throws -> ServerUICompositionPublication {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: node)))
        }
        let publication = try decode(timer())
        let component = try #require(publication.document.pages.first?.surface.components.last)
        guard case .roomDeviceControl(let control) = component else { Issue.record("Expected typed Timer"); return }
        #expect(control.control == .humidifierTimer && control.projectedAttachment == .humidifierTimer)
        #expect(control.node.id == "synthetic-timer" && control.sourceId == "source-device")
        #expect(control.labels.off == "No timer" && control.faultFeedback == .shared && component.ownActions.isEmpty)
        let at = Self.componentPointer
        #expect(throws: ServerUICompositionError(.unknownField, at + "/action")) {
            try decode(timer(extra: #","action":{}"#))
        }
        #expect(throws: ServerUICompositionError(.bindingType, at + "/binding/sourceId")) {
            try decode(timer(source: "source-entity"))
        }
        #expect(throws: ServerUICompositionError(.missingRequired, at + "/props/labels/tankFault")) {
            try decode(timer(feedback: ""))
        }
    }

    private func projectedChoice(_ command: String, _ values: [String], source: String = "source-device",
                                 optionExtra: [String: JSONValue] = [:], shared: Bool = true) -> JSONValue {
        let options = values.map { value in
            JSONValue.object(["value": .string(value), "label": .string("Choice \(value)")].merging(optionExtra) { _, extra in extra })
        }
        var props: [String: JSONValue] = [
            "kind": .string("choice"), "options": .array(options),
            "labels": .object(["loading": .string("Reading"), "unavailable": .string("Offline"),
                               "failed": .string("Try again"), "footnote": .string("Choose one.")])
        ]
        if shared { props["faultFeedback"] = .string("shared") }
        return .object([
            "id": .string("synthetic-choice"), "title": .string("Setting"), "layout": .object(["span": .number(1)]),
            "type": .string("bound-control"),
            "binding": .object(["projection": .string("humidifier-choice@1"), "sourceId": .string(source), "command": .string(command)]),
            "props": .object(props)
        ])
    }

    @Test(arguments: [
        (ServerUIRoomDeviceControl.HumidifierChoice.mode, ["Sleep", "Target Humidity"]),
        (.presets, ["8", "2", "9"]), (.warm, ["0", "3"])
    ])
    func projectedChoiceKeepsProviderCommandAndAuthoredOrder(
        _ sample: (ServerUIRoomDeviceControl.HumidifierChoice, [String])
    ) throws {
        let (command, values) = sample
        let envelope = try DeviceLaneFixture.publication(atom: projectedChoice(command.rawValue, values))
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(envelope))
        let component = try #require(publication.document.pages.first?.surface.components.last)
        guard case .roomDeviceControl(let choice) = component else {
            Issue.record("Missing canonical segmented choice"); return
        }
        #expect(choice.control == command.control)
        #expect(choice.projectedAttachment == .humidifierChoice(command))
        #expect(choice.options.map(\.value) == values)
        #expect(choice.options.map(\.label) == values.map { "Choice \($0)" })
        #expect(choice.sourceId == "source-device" && choice.labels.footnote == "Choose one.")
        #expect(choice.faultFeedback == .shared && component.ownActions.isEmpty)
    }

    @Test func projectedChoiceRejectsForeignOptionsAndRawActions() throws {
        func decode(_ atom: JSONValue) throws {
            _ = try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: atom)))
        }
        let at = Self.componentPointer
        #expect(throws: ServerUICompositionError(.invalidCombination, at + "/props/options/1/value")) {
            try decode(projectedChoice("warm", ["1", "1"]))
        }
        #expect(throws: ServerUICompositionError(.invalidCombination, at + "/props/options/0/value")) {
            try decode(projectedChoice("presets", ["0"]))
        }
        #expect(throws: ServerUICompositionError(.unknownField, at + "/props/options/0/action")) {
            try decode(projectedChoice("mode", ["Manual"], optionExtra: ["action": .object([:])]))
        }
        #expect(throws: ServerUICompositionError(.bindingType, at + "/binding/sourceId")) {
            try decode(projectedChoice("mode", ["Manual"], source: "source-entity"))
        }
        #expect(throws: ServerUICompositionError(.missingRequired, at + "/props/labels/tankFault")) {
            try decode(projectedChoice("mode", ["Manual"], shared: false))
        }
    }

    @Test func projectedChoiceReportsMissingBindingWithoutFallingBackToGenericProps() throws {
        guard case .object(var fields) = projectedChoice("mode", ["Manual"]) else {
            throw DeviceLaneFixture.FixtureFailure()
        }
        fields["binding"] = nil
        let malformed = try DeviceLaneFixture.publication(atom: .object(fields))
        #expect(throws: ServerUICompositionError(.missingRequired, Self.componentPointer + "/binding")) {
            _ = try ServerUICompositionPublication.decode(JSONEncoder().encode(malformed))
        }
    }

    @Test(arguments: ServerUIRoomDeviceControl.Info.allCases)
    func projectedInfoUsesTheLegacyReadOnlyDeviceCell(_ info: ServerUIRoomDeviceControl.Info) throws {
        let root = try DeviceLaneFixture.publication(atom: DeviceLaneFixture.humidifierInfo(info.rawValue))
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
        let component = try #require(publication.document.pages.first?.surface.components.last)
        guard case .roomDeviceControl(let control) = component else {
            Issue.record("Missing projected Info device cell"); return
        }
        #expect(control.control == .humidifierInfo && control.info == info && control.sourceId == "source-device")
        #expect(control.projectedAttachment == .humidifierInfo && control.faultFeedback == .shared)
        #expect(control.node.id == "synthetic-info" && control.icon.name == "drop")
        #expect(control.labels.loading == "Reading" && control.labels.unavailable == "Not available")
        #expect(control.labels.tankFault == nil && control.labels.waterFault == nil)
        #expect(component.ownActions.isEmpty)
        guard case .object(var envelope) = root else { throw DeviceLaneFixture.FixtureFailure() }
        let capabilities = try #require(root["capabilities"]?.array)
        envelope["capabilities"] = .array(capabilities.filter { $0 != .string("sh.status-pill-humidifier-info@1") })
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(JSONValue.object(envelope)))
        }
    }

    @Test func projectedInfoChecksTheClosedBindingAndFaultCopy() throws {
        func decode(_ atom: JSONValue) throws -> ServerUICompositionPublication {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: atom)))
        }
        let inline = try decode(DeviceLaneFixture.humidifierInfo("output", faultFeedback: nil, faultLabels: true))
        guard case .roomDeviceControl(let output)? = inline.document.pages.first?.surface.components.last else {
            Issue.record("Missing projected Info device cell"); return
        }
        #expect(output.faultFeedback == nil && output.labels.message(for: .tank) == "Replace tank")
        #expect(output.labels.message(for: .water) == "Refill water")
        #expect(!inline.capabilities.contains("sh.humidifier-fault-notice@1"))

        let at = Self.componentPointer
        #expect(throws: ServerUICompositionError(.invalidReference, at + "/binding/sourceId")) {
            try decode(DeviceLaneFixture.humidifierInfo("output", source: "missing"))
        }
        #expect(throws: ServerUICompositionError(.bindingType, at + "/binding/sourceId")) {
            try decode(DeviceLaneFixture.humidifierInfo("output", source: "source-entity"))
        }
        #expect(throws: ServerUICompositionError(.unknownVariant, at + "/binding/info")) {
            try decode(DeviceLaneFixture.humidifierInfo("unknown"))
        }
        #expect(throws: ServerUICompositionError(.missingRequired, at + "/props/labels/tankFault")) {
            try decode(DeviceLaneFixture.humidifierInfo("output", faultFeedback: nil))
        }
        #expect(throws: ServerUICompositionError(.unknownField, at + "/props/value")) {
            try decode(DeviceLaneFixture.humidifierInfo("output", extras: ["value": .string("Override")]))
        }
    }

    @Test func authoredInfoWithoutItsBindingDoesNotFallBackToGenericStatus() throws {
        let fixture = DeviceLaneFixture.humidifierInfo("output")
        guard case .object(var atom) = fixture else { throw DeviceLaneFixture.FixtureFailure() }
        atom.removeValue(forKey: "binding")
        let root = try DeviceLaneFixture.publication(atom: .object(atom))
        #expect(throws: ServerUICompositionError(.missingRequired, Self.componentPointer + "/binding")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
        }
    }

    @Test func humidifierActivitiesRequireAClosedPassiveProjection() throws {
        func decode(_ atom: JSONValue) throws -> ServerUICompositionPublication {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: atom)))
        }
        let publication = try decode(DeviceLaneFixture.activities())
        guard case .rowCollection(let list)? = publication.document.pages.first?.surface.components.last else {
            Issue.record("Missing projected activities"); return
        }
        #expect(list.projection == .humidifierActivities && list.providerId == "source-device")
        #expect(list.rowAction == nil && !list.refreshable)
        #expect(publication.capabilities.contains("sh.row-humidifier-activities@1"))
        #expect(!publication.capabilities.contains("sh.list-parts@1"))

        let at = Self.componentPointer + "/props/"
        #expect(throws: ServerUICompositionError(.invalidReference, at + "providerId")) {
            try decode(DeviceLaneFixture.activities(source: "missing"))
        }
        #expect(throws: ServerUICompositionError(.bindingType, at + "providerId")) {
            try decode(DeviceLaneFixture.activities(source: "source-entity"))
        }
        let push: JSONValue = .object(["type": .string("push"), "pageId": .string("page-echo"),
            "arguments": .object([:]), "origin": .string("sender"), "duplicate": .string("reuse-nearest")])
        for (field, value) in [("refreshable", JSONValue.bool(false)), ("rowAction", push)] {
            #expect(throws: ServerUICompositionError(.invalidCombination, at + field)) {
                try decode(DeviceLaneFixture.activities(extras: [field: value]))
            }
        }
    }

    @Test func projectedSchedulingKeepsTheLegacyCommandAndRequiresItsOwnCapability() throws {
        let atom = DeviceLaneFixture.humidifierBoolean("scheduling")
        let root = try DeviceLaneFixture.publication(atom: atom)
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
        let component = try #require(publication.document.pages[0].surface.components.last)
        guard case .roomDeviceControl(let control) = component else {
            Issue.record("Missing projected Scheduling switch"); return
        }
        #expect(control.control == .humidifierScheduling)
        #expect(control.projectedAttachment == .humidifierBoolean(.scheduling))
        #expect(control.sourceId == "source-device")
        #expect(control.presentation == nil)
        #expect(!publication.capabilities.contains("sh.call-service@1"))

        let legacy = try ServerUICompositionPublication.decode(JSONEncoder().encode(
            DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom("humidifier-scheduling"))))
        #expect(Set(publication.capabilities).subtracting(legacy.capabilities) == [
            "sh.bound-control@1", "sh.bound-humidifier-boolean@1", "sh.bound-humidifier-scheduling@1"
        ])
        guard case .object(var envelope) = root else { throw DeviceLaneFixture.FixtureFailure() }
        let capabilities = try #require(envelope["capabilities"]?.array)
        for missing in ["sh.humidifier-scheduling@1", "sh.bound-humidifier-scheduling@1"] {
            envelope["capabilities"] = .array(capabilities.filter { $0 != .string(missing) })
            #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(JSONValue.object(envelope)))
            }
        }
        let capsule = DeviceLaneFixture.humidifierBoolean("scheduling", capsule: true)
        #expect(throws: ServerUICompositionError(.invalidCombination, Self.componentPointer + "/props/presentation/type")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: capsule)))
        }
    }

    @Test func humidifierBooleanProjectionLowersToTheCanonicalTypedAtom() throws {
        for (command, capsule) in [("power", false), ("power", true), ("display", false)] {
            let atom = DeviceLaneFixture.humidifierBoolean(command, capsule: capsule)
            let root = try DeviceLaneFixture.publication(atom: atom)
            let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
            guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last else {
                Issue.record("Missing projected humidifier atom"); return
            }
            #expect(control.sourceId == "source-device")
            #expect(control.control.rawValue == "humidifier-\(command)")
            #expect(control.projectedAttachment == .humidifierBoolean(
                command == "power" ? .power : .display))
            #expect(control.presentation == (capsule ? .capsule : nil))
            #expect(control.icon.name == (capsule ? "power" : command == "power" ? "power" : "display"))
            var expected = ServerUICompositionPublication.firstSliceCapabilities + [
                "sh.humidifier@1", "sh.bound-control@1", "sh.bound-humidifier-boolean@1"
            ]
            if capsule { expected.append("sh.room-device-presentation@1") }
            #expect(publication.capabilities == expected.sorted())
        }

        let projected = try DeviceLaneFixture.publication(atom: DeviceLaneFixture.humidifierBoolean("power"))
        guard case .object(var envelope) = projected else { throw DeviceLaneFixture.FixtureFailure() }
        let capabilities = try #require(envelope["capabilities"]?.array)
        for missing in ["sh.bound-humidifier-boolean@1", "sh.bound-control@1", "sh.bindings@1", "sh.humidifier@1"] {
            envelope["capabilities"] = .array(capabilities.filter { $0 != .string(missing) })
            #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(JSONValue.object(envelope)))
            }
        }

        let legacy = try DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom("humidifier-power"))
        let legacyPublication = try ServerUICompositionPublication.decode(JSONEncoder().encode(legacy))
        guard case .roomDeviceControl(let control)? = legacyPublication.document.pages[0].surface.components.last else {
            Issue.record("Missing legacy humidifier atom"); return
        }
        #expect(control.projectedAttachment == nil)
        #expect(!legacyPublication.capabilities.contains("sh.bound-humidifier-boolean@1"))
    }

    @Test func humidifierBooleanProjectionReportsExactClosedWireDiagnostics() throws {
        let canonical = DeviceLaneFixture.humidifierBoolean("power")
        for (field, value, code) in [
            ("projection", nil, ServerUICompositionError.Code.missingRequired),
            ("sourceId", nil, .missingRequired),
            ("command", nil, .missingRequired),
            ("projection", .string("humidifier-value@1"), .unknownVariant),
            ("command", .string("timer"), .unknownVariant),
            ("projection", .number(1), .invalidValue),
            ("sourceId", .number(1), .invalidValue),
            ("command", .number(1), .invalidValue),
        ] as [(String, JSONValue?, ServerUICompositionError.Code)] {
            guard case .object(var component) = canonical, case .object(var binding) = component["binding"] else {
                throw DeviceLaneFixture.FixtureFailure()
            }
            binding[field] = value
            component["binding"] = .object(binding)
            #expect(throws: ServerUICompositionError(code, Self.componentPointer + "/binding/" + field)) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: .object(component))))
            }
        }

        guard case .object(var malformedBinding) = canonical else { throw DeviceLaneFixture.FixtureFailure() }
        malformedBinding["binding"] = .null
        #expect(throws: ServerUICompositionError(.invalidValue, Self.componentPointer + "/binding")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: .object(malformedBinding))))
        }

        for (value, code) in [
            (nil, ServerUICompositionError.Code.missingRequired),
            (.number(1), .invalidValue),
            (.string("button"), .unknownVariant)
        ] as [(JSONValue?, ServerUICompositionError.Code)] {
            guard case .object(var component) = canonical, case .object(var props) = component["props"] else {
                throw DeviceLaneFixture.FixtureFailure()
            }
            props["kind"] = value
            component["props"] = .object(props)
            #expect(throws: ServerUICompositionError(code, Self.componentPointer + "/props/kind")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: .object(component))))
            }
        }

        for (field, value, inProps) in [
            ("action", JSONValue.object([:]), false),
            ("onAction", .object([:]), false),
            ("offAction", .object([:]), false),
            ("enabledWhen", .object([:]), false),
            ("visibleWhen", .object([:]), false),
            ("whenUnknown", .string("keep"), false),
            ("family", .string("water"), true),
            ("options", .array([]), true),
            ("isOn", .object([:]), true),
            ("value", .object([:]), true),
            ("range", .object([:]), true),
            ("surface", .string("row"), true),
            ("check", .string("checkmark"), true),
            ("glyph", .string("power"), true),
        ] as [(String, JSONValue, Bool)] {
            guard case .object(var component) = canonical, case .object(var props) = component["props"] else {
                throw DeviceLaneFixture.FixtureFailure()
            }
            if inProps { props[field] = value; component["props"] = .object(props) }
            else { component[field] = value }
            let path = Self.componentPointer + (inProps ? "/props/" : "/") + field
            #expect(throws: ServerUICompositionError(.unknownField, path)) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: .object(component))))
            }
        }
    }

    @Test func humidifierBooleanProjectionChecksCopyPresentationIconAndReferences() throws {
        for field in ["loading", "unavailable", "failed"] {
            guard case .object(var component) = DeviceLaneFixture.humidifierBoolean("display"),
                  case .object(var props) = component["props"],
                  case .object(var labels) = props["labels"] else { throw DeviceLaneFixture.FixtureFailure() }
            labels[field] = nil
            props["labels"] = .object(labels)
            component["props"] = .object(props)
            #expect(throws: ServerUICompositionError(.missingRequired,
                                                     Self.componentPointer + "/props/labels/" + field)) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: .object(component))))
            }
        }
        for (value, code) in [
            (JSONValue.number(1), ServerUICompositionError.Code.invalidValue),
            (.string("   "), .invalidValue)
        ] {
            guard case .object(var component) = DeviceLaneFixture.humidifierBoolean("display"),
                  case .object(var props) = component["props"],
                  case .object(var labels) = props["labels"] else { throw DeviceLaneFixture.FixtureFailure() }
            labels["loading"] = value
            props["labels"] = .object(labels)
            component["props"] = .object(props)
            #expect(throws: ServerUICompositionError(code, Self.componentPointer + "/props/labels/loading")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: .object(component))))
            }
        }

        for capsule in [false, true] {
            let atom = DeviceLaneFixture.humidifierBoolean("power", capsule: capsule)
            guard case .object(var component) = atom else { throw DeviceLaneFixture.FixtureFailure() }
            if capsule {
                guard case .object(var props) = component["props"], case .object(var labels) = props["labels"] else {
                    throw DeviceLaneFixture.FixtureFailure()
                }
                for field in ["on", "off"] {
                    var reduced = labels
                    reduced[field] = nil
                    props["labels"] = .object(reduced)
                    component["props"] = .object(props)
                    #expect(throws: ServerUICompositionError(.missingRequired,
                                                             Self.componentPointer + "/props/labels/" + field)) {
                        try ServerUICompositionPublication.decode(JSONEncoder().encode(
                            DeviceLaneFixture.publication(atom: .object(component))))
                    }
                    component["props"] = .object(props)
                }
            } else {
                component["icon"] = nil
                #expect(throws: ServerUICompositionError(.missingRequired, Self.componentPointer + "/icon")) {
                    try ServerUICompositionPublication.decode(JSONEncoder().encode(
                        DeviceLaneFixture.publication(atom: .object(component))))
                }
            }
        }

        for command in ["power", "display"] {
            let atom = DeviceLaneFixture.humidifierBoolean(command)
            guard case .object(var component) = atom, case .object(var props) = component["props"],
                  case .object(var labels) = props["labels"] else { throw DeviceLaneFixture.FixtureFailure() }
            labels["on"] = .string("Unused on")
            labels["off"] = .string("Unused off")
            props["labels"] = .object(labels)
            component["props"] = .object(props)
            #expect(throws: ServerUICompositionError(.unknownField, Self.componentPointer + "/props/labels/off")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: .object(component))))
            }
        }

        guard case .object(var powerCapsuleComponent) = DeviceLaneFixture.humidifierBoolean("power", capsule: true) else {
            throw DeviceLaneFixture.FixtureFailure()
        }
        powerCapsuleComponent["icon"] = .object(["type": .string("sf-symbol"), "name": .string("power")])
        #expect(throws: ServerUICompositionError(.unknownField, Self.componentPointer + "/icon")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: .object(powerCapsuleComponent))))
        }

        let displayCapsule = DeviceLaneFixture.humidifierBoolean("display", capsule: true)
        #expect(throws: ServerUICompositionError(.invalidCombination,
                                                 Self.componentPointer + "/props/presentation/type")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: displayCapsule)))
        }
        guard case .object(var displayCapsuleWithoutIcon) = displayCapsule else {
            throw DeviceLaneFixture.FixtureFailure()
        }
        displayCapsuleWithoutIcon["icon"] = nil
        #expect(throws: ServerUICompositionError(.invalidCombination,
                                                 Self.componentPointer + "/props/presentation/type")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: .object(displayCapsuleWithoutIcon))))
        }

        guard case .object(var unknownPresentation) = DeviceLaneFixture.humidifierBoolean("power"),
              case .object(var unknownProps) = unknownPresentation["props"] else {
            throw DeviceLaneFixture.FixtureFailure()
        }
        unknownProps["presentation"] = .object(["type": .string("tile")])
        unknownPresentation["props"] = .object(unknownProps)
        #expect(throws: ServerUICompositionError(.unknownVariant,
                                                 Self.componentPointer + "/props/presentation/type")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: .object(unknownPresentation))))
        }

        let missingSource = DeviceLaneFixture.humidifierBoolean("display", source: "missing-source")
        #expect(throws: ServerUICompositionError(.invalidReference, Self.componentPointer + "/binding/sourceId")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: missingSource)))
        }

        let fan = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(DeviceLaneFixture.fan))
        #expect(throws: ServerUICompositionError(.bindingType, Self.componentPointer + "/binding/sourceId")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: DeviceLaneFixture.humidifierBoolean("power"),
                                              model: "bathroom-fan@1", inputValue: fan)))
        }

        guard case let .object(defaultLabels) = DeviceLaneFixture.humidifierBoolean("display")["props"]?["labels"] else {
            throw DeviceLaneFixture.FixtureFailure()
        }
        for field in ["tankFault", "waterFault"] {
            var labels = defaultLabels
            labels[field] = nil
            #expect(throws: ServerUICompositionError(.missingRequired,
                                                     Self.componentPointer + "/props/labels/" + field)) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(
                        atom: DeviceLaneFixture.humidifierBoolean("display", labels: labels))))
            }
        }
        var sharedLabels = defaultLabels
        sharedLabels["tankFault"] = nil
        sharedLabels["waterFault"] = nil
        let shared = DeviceLaneFixture.humidifierBoolean(
            "display", extras: ["faultFeedback": .string("shared")], labels: sharedLabels)
        let sharedPublication = try ServerUICompositionPublication.decode(JSONEncoder().encode(
            DeviceLaneFixture.publication(atom: shared)))
        guard case .roomDeviceControl(let sharedControl)? = sharedPublication.document.pages[0].surface.components.last else {
            Issue.record("Missing shared-feedback projection"); return
        }
        #expect(sharedControl.faultFeedback == .shared)
        #expect(sharedControl.labels.tankFault == nil && sharedControl.labels.waterFault == nil)
        #expect(sharedPublication.capabilities.contains("sh.humidifier-fault-notice@1"))
    }

    @Test func humidifierNumberProjectionUsesAClosedTypedCapabilityBoundary() throws {
        for command in ["mist", "target-humidity"] {
            let root = try DeviceLaneFixture.publication(atom: DeviceLaneFixture.humidifierNumber(command))
            let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
            guard case .dialHumidifierNumber(let projection)? = publication.document.pages[0].surface.components.last else {
                Issue.record("Missing typed humidifier dial"); return
            }
            #expect(projection.sourceId == "source-device")
            #expect(projection.command.rawValue == command)
            #expect(projection.roomDeviceControl.control.rawValue ==
                    (command == "mist" ? "humidifier-mist" : "humidifier-target"))
            #expect(projection.labels.tankFault == "Replace tank")
            #expect(publication.capabilities == (ServerUICompositionPublication.firstSliceCapabilities
                + ["sh.humidifier@1", "sh.dial-control@1", "sh.dial-humidifier-number@1"]).sorted())

            guard case .object(var envelope) = root else { throw DeviceLaneFixture.FixtureFailure() }
            let capabilities = try #require(envelope["capabilities"]?.array)
            for missing in ["sh.dial-humidifier-number@1", "sh.dial-control@1", "sh.bindings@1", "sh.humidifier@1"] {
                envelope["capabilities"] = .array(capabilities.filter { $0 != .string(missing) })
                #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
                    try ServerUICompositionPublication.decode(JSONEncoder().encode(JSONValue.object(envelope)))
                }
            }
        }

        let legacy = try DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom("humidifier-mist"))
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(legacy))
        #expect(!publication.capabilities.contains("sh.dial-humidifier-number@1"))
    }

    @Test func humidifierNumberProjectionReportsTheClosedWireDiagnostics() throws {
        let target = DeviceLaneFixture.humidifierNumber("target-humidity")
        for (field, value, code) in [
            ("projection", nil, ServerUICompositionError.Code.missingRequired),
            ("sourceId", nil, .missingRequired),
            ("command", nil, .missingRequired),
            ("projection", .string("other-number@1"), .unknownVariant),
            ("command", .string("temperature"), .unknownVariant),
            ("projection", .number(1), .invalidValue),
            ("command", .number(1), .invalidValue),
        ] as [(String, JSONValue?, ServerUICompositionError.Code)] {
            guard case .object(var component) = target, case .object(var binding) = component["binding"] else {
                throw DeviceLaneFixture.FixtureFailure()
            }
            binding[field] = value
            component["binding"] = .object(binding)
            #expect(throws: ServerUICompositionError(code, "/document/pages/0/components/1/binding/" + field)) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: .object(component))))
            }
        }

        let canonical = DeviceLaneFixture.humidifierNumber("mist")
        guard case .object(var component) = canonical else { throw DeviceLaneFixture.FixtureFailure() }
        component["binding"] = .null
        #expect(throws: ServerUICompositionError(.invalidValue, "/document/pages/0/components/1/binding")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: .object(component))))
        }

        for (field, value, inProps) in [
            ("action", JSONValue.object([:]), false),
            ("a11y", .object([:]), false),
            ("icon", .string("drop"), false),
            ("options", .array([]), true),
            ("range", .object([:]), true),
            ("family", .string("water"), true),
            ("enabledWhen", .object([:]), false),
            ("entityId", .string("number.demo_mist"), true),
        ] as [(String, JSONValue, Bool)] {
            guard case .object(var component) = canonical, case .object(var props) = component["props"] else {
                throw DeviceLaneFixture.FixtureFailure()
            }
            if inProps { props[field] = value; component["props"] = .object(props) }
            else { component[field] = value }
            let pointer = "/document/pages/0/components/1" + (inProps ? "/props/" : "/") + field
            #expect(throws: ServerUICompositionError(.unknownField, pointer)) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: .object(component))))
            }
        }
    }

    @Test func humidifierNumberProjectionValidatesReferencesAndLegacyCompatibleCopy() throws {
        let missingSource = DeviceLaneFixture.humidifierNumber("mist", source: "missing-source")
        #expect(throws: ServerUICompositionError(.invalidReference,
                                                 "/document/pages/0/components/1/binding/sourceId")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: missingSource)))
        }

        let fan = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(DeviceLaneFixture.fan))
        #expect(throws: ServerUICompositionError(.bindingType,
                                                 "/document/pages/0/components/1/binding/sourceId")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(atom: DeviceLaneFixture.humidifierNumber("mist"),
                                              model: "bathroom-fan@1", inputValue: fan)))
        }

        guard case let .object(defaultLabels) = DeviceLaneFixture.humidifierNumber("mist")["props"]?["labels"] else {
            throw DeviceLaneFixture.FixtureFailure()
        }
        for field in ["tankFault", "waterFault"] {
            var labels = defaultLabels
            labels.removeValue(forKey: field)
            let atom = DeviceLaneFixture.humidifierNumber("mist", labels: labels)
            #expect(throws: ServerUICompositionError(.missingRequired,
                                                     "/document/pages/0/components/1/props/labels/\(field)")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: atom)))
            }
        }
        var labels = defaultLabels
        labels["tankEmpty"] = .string("Replace tank")
        #expect(throws: ServerUICompositionError(.unknownField,
                                                 "/document/pages/0/components/1/props/labels/tankEmpty")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(
                DeviceLaneFixture.publication(
                    atom: DeviceLaneFixture.humidifierNumber("mist", labels: labels))))
        }

        let sharedLabels: [String: JSONValue] = [
            "action": .string("Mist level"), "loading": .string("Reading"),
            "unavailable": .string("Offline"), "failed": .string("No response"),
            "off": .string("Off"), "sleep": .string("Sleeping")
        ]
        let shared = DeviceLaneFixture.humidifierNumber(
            "mist", extras: ["faultFeedback": .string("shared")], labels: sharedLabels)
        let root = try DeviceLaneFixture.publication(atom: shared)
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
        guard case .dialHumidifierNumber(let projection)? = publication.document.pages[0].surface.components.last else {
            Issue.record("Missing shared-feedback projection"); return
        }
        #expect(projection.faultFeedback == .shared)
        #expect(projection.roomDeviceControl.labels.tankFault == nil)
        #expect(projection.roomDeviceControl.labels.waterFault == nil)

        for (command, style) in [("mist", "section-heading"), ("target-humidity", "capsule")] {
            let atom = DeviceLaneFixture.humidifierNumber(
                command, extras: ["presentation": .object(["type": .string(style)])])
            #expect(throws: ServerUICompositionError(.invalidCombination,
                                                     "/document/pages/0/components/1/props/presentation/type")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: atom)))
            }
        }
    }

    @Test(arguments: ServerUIRoomDeviceControl.Kind.allCases)
    func everyOwnedAtomHasAClosedModelAndCapabilityContract(_ kind: ServerUIRoomDeviceControl.Kind) throws {
        let inputs: JSONValue
        switch kind.model {
        case "air-purifier@1":
            inputs = .object(["roomTitle": "Synthetic Room", "pm25EntityId": "sensor.demo_pm25", "aqiEntityId": "sensor.demo_aqi",
                              "autoModeEntityId": "select.demo_auto", "fanEntityId": "fan.demo_purifier",
                              "modeEntityId": "select.demo_mode"].mapValues(JSONValue.string))
        case "bathroom-fan@1": inputs = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(DeviceLaneFixture.fan))
        case "grill@1":
            inputs = .object(["title": .string("Synthetic Grill"), "roomTitle": .string("Synthetic Room"),
                              "stateEntityId": .string("sensor.demo_grill"), "details": .array([
                                .object(["title": .string("Probe"), "entityId": .string("sensor.demo_probe"), "icon": .string("thermometer")])
                              ])])
        default: inputs = .object(DeviceLaneFixture.humidifierInputs.mapValues(JSONValue.string))
        }
        let values: [String]
        switch kind {
        case .purifierMode: values = ["Auto", "Manual"]
        case .purifierAuto: values = ["Quiet"]
        case .purifierSpeed: values = ["66"]
        case .fanTimer: values = ["10"]
        case .humidifierMode: values = ["Sleep", "Manual"]
        case .humidifierPresets: values = ["8"]
        case .humidifierWarm: values = ["3", "0"]
        default: values = []
        }
        let options: [JSONValue] = values.map {
            var value: [String: JSONValue] = ["value": .string($0), "label": .string("Authored \($0)")]
            if kind == .fanTimer { value["actionLabel"] = .string("Stop after ten minutes") }
            return .object(value)
        }
        var extras: [String: JSONValue] = [:]
        if kind == .fanTimer { extras["initialMinutes"] = .number(10) }
        if kind == .grillDetail { extras["detailEntityId"] = .string("sensor.demo_probe") }
        if kind == .humidifierInfo { extras["info"] = .string("water") }
        if kind == .fanRoom {
            let icon = JSONValue.object(["type": .string("sf-symbol"), "name": .string("power"), "rendering": .string("canonical"), "unavailable": .string("reject")])
            extras["fanRail"] = .object(["order": .array([.string("lock"), .string("power")]),
                                        "powerIcon": icon, "lockedIcon": icon, "unlockedIcon": icon, "powerOn": .string("Start"),
                                        "powerOff": .string("Stop"), "lock": .string("Hold"), "unlock": .string("Release"), "locked": .string("Held")])
        }
        let root = try DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom(kind.rawValue, options: options, extras: extras),
                                                     model: kind.model, inputValue: inputs)
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last else {
            Issue.record("Missing domain atom"); return
        }
        #expect(control.control == kind)
        #expect(control.options.map(\.value) == values)
        let extra: [String] = switch kind {
        case .humidifierScheduling: ["sh.humidifier-scheduling@1"]
        case .humidifierFaultNotice: ["sh.humidifier-fault-notice@1"]
        default: []
        }
        #expect(publication.capabilities == (ServerUICompositionPublication.firstSliceCapabilities
            + ["sh.\(kind.model)"] + extra).sorted())
    }

    @Test func authoredOrderLabelsAndExactCapabilitiesSurviveCompilation() throws {
        let atom = DeviceLaneFixture.atom("humidifier-mode", options: [
            .object(["value": .string("Sleep"), "label": .string("Quiet hours")]),
            .object(["value": .string("Manual"), "label": .string("My output")])
        ])
        let root = try DeviceLaneFixture.publication(atom: atom)
        let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
        guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last else {
            Issue.record("Missing domain atom"); return
        }
        #expect(control.options.map(\.label) == ["Quiet hours", "My output"])
        #expect(control.labels.failed == "No response")
        #expect(publication.capabilities.contains("sh.humidifier@1"))
        #expect(!publication.capabilities.contains("sh.humidifier-scheduling@1"))
    }

    @Test func acceptsOnlyTheMatchingPresentationStyles() throws {
        for (kind, style, expected) in [
            ("humidifier-target", "section-heading", ServerUIRoomDeviceControl.Presentation.sectionHeading),
            ("humidifier-power", "capsule", .capsule),
        ] {
            let atom = DeviceLaneFixture.atom(kind, extras: [
                "presentation": .object(["type": .string(style)])
            ])
            let publication = try ServerUICompositionPublication.decode(
                JSONEncoder().encode(DeviceLaneFixture.publication(atom: atom)))
            guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last else {
                Issue.record("Missing domain atom"); return
            }
            #expect(control.presentation == expected)
            #expect(publication.capabilities.contains("sh.room-device-presentation@1"))
        }
    }

    @Test func rejectsWrongStylesMissingCapabilityAndPresentationEscapes() throws {
        for (kind, style) in [("humidifier-power", "section-heading"), ("humidifier-target", "capsule")] {
            let root = try DeviceLaneFixture.publication(
                atom: DeviceLaneFixture.atom(kind, extras: ["presentation": .object(["type": .string(style)])]))
            #expect(throws: ServerUICompositionError(.invalidCombination,
                                                     "/document/pages/0/components/1/props/presentation/type")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
            }
        }
        let valid = try DeviceLaneFixture.publication(
            atom: DeviceLaneFixture.atom("humidifier-power", extras: ["presentation": .object(["type": .string("capsule")])]))
        var missingCapability = valid
        if case .object(var root) = missingCapability, case .array(let capabilities) = root["capabilities"] {
            root["capabilities"] = .array(capabilities.filter { $0 != .string("sh.room-device-presentation@1") })
            missingCapability = .object(root)
        }
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(missingCapability))
        }

        for (extra, pointer, code) in [
            (.object(["type": .string("wrong")]), "/props/presentation/type", ServerUICompositionError.Code.unknownVariant),
            (.object(["type": .string("capsule"), "minWidth": .number(140)]),
             "/props/presentation/minWidth", ServerUICompositionError.Code.unknownField),
            (.object(["type": .string("capsule"), "action": .object(["type": .string("set-local")])]),
             "/props/presentation/action", ServerUICompositionError.Code.unknownField),
        ] as [(JSONValue, String, ServerUICompositionError.Code)] {
            let root = try DeviceLaneFixture.publication(
                atom: DeviceLaneFixture.atom("humidifier-power", extras: ["presentation": extra]))
            #expect(throws: ServerUICompositionError(code, "/document/pages/0/components/1" + pointer)) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
            }
        }
    }

    @Test func sharedHumidifierFaultFeedbackIsExplicitAndNegotiated() throws {
        guard case .object(var labels) = DeviceLaneFixture.labels else { throw DeviceLaneFixture.FixtureFailure() }
        labels.removeValue(forKey: "tankFault")
        labels.removeValue(forKey: "waterFault")
        let shared = DeviceLaneFixture.atom("humidifier-power", extras: ["faultFeedback": .string("shared"), "labels": .object(labels)])
        let notice = DeviceLaneFixture.atom("humidifier-fault-notice")
        let capability = JSONValue.string("sh.humidifier-fault-notice@1")
        for atom in [notice, shared] {
            guard case .object(var root) = try DeviceLaneFixture.publication(atom: atom) else { throw DeviceLaneFixture.FixtureFailure() }
            let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
            guard case .roomDeviceControl(let control)? = publication.document.pages[0].surface.components.last else {
                Issue.record("Missing domain atom"); return
            }
            if atom == notice {
                #expect(control.labels.message(for: .tank) == "Replace tank")
                #expect(control.options.isEmpty)
                #expect(control.navigationAction == nil)
            } else {
                #expect(control.faultFeedback == .shared)
                #expect(control.labels.tankFault == nil && control.labels.waterFault == nil)
            }
            let advertised = try #require(root["capabilities"]?.array)
            root["capabilities"] = .array(advertised.filter { $0 != capability })
            #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
            }
        }
        for kind in ["humidifier-power", "humidifier-fault-notice"] {
            let missingLabels = DeviceLaneFixture.atom(kind, extras: ["labels": .object(labels)])
            #expect(throws: ServerUICompositionError(.missingRequired, "/document/pages/0/components/1/props/labels/tankFault")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: missingLabels)))
            }
            let noticeWithOptions = DeviceLaneFixture.atom("humidifier-fault-notice", extras: ["options": .array([])])
            #expect(throws: ServerUICompositionError(.invalidCombination, "/document/pages/0/components/1/props/options")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: noticeWithOptions)))
            }
        }
        let fanInputs = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(DeviceLaneFixture.fan))
        for (kind, model, inputs) in [
            ("humidifier-fault-notice", "humidifier@1", JSONValue.object(DeviceLaneFixture.humidifierInputs.mapValues(JSONValue.string))),
            ("fan-power", "bathroom-fan@1", fanInputs),
        ] {
            let invalid = DeviceLaneFixture.atom(kind, extras: ["faultFeedback": .string("shared")])
            #expect(throws: ServerUICompositionError(.invalidCombination, "/document/pages/0/components/1/props/faultFeedback")) {
                try ServerUICompositionPublication.decode(JSONEncoder().encode(
                    DeviceLaneFixture.publication(atom: invalid, model: model, inputValue: inputs)))
            }
        }
    }

    @Test func rejectsWrongDomainMissingExplicitTargetAndWrongSourceModel() throws {
        var inputs = DeviceLaneFixture.humidifierInputs
        inputs["modeEntityId"] = "switch.demo_mode"
        #expect(throws: ServerUICompositionError(.invalidCombination, "/document/dataSources/2/inputs/modeEntityId")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom("humidifier-power"), inputs: inputs)))
        }
        inputs["modeEntityId"] = nil
        #expect(throws: ServerUICompositionError(.missingRequired, "/document/dataSources/2/inputs/modeEntityId")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom("humidifier-power"), inputs: inputs)))
        }
        #expect(throws: ServerUICompositionError(.bindingType, "/document/pages/0/components/1/binding/sourceId")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom("fan-power"))))
        }
    }

    @Test func rejectsDuplicateUnsupportedAndUnconfiguredChoices() throws {
        let option = JSONValue.object(["value": .string("Manual"), "label": .string("Manual")])
        let root = try DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom("humidifier-mode", options: [option, option]))
        #expect(throws: ServerUICompositionError(.invalidCombination, "/document/pages/0/components/1/props/options/1/value")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(root))
        }
        let empty = try DeviceLaneFixture.publication(atom: DeviceLaneFixture.atom("humidifier-mode"))
        #expect(throws: ServerUICompositionError(.invalidCombination, "/document/pages/0/components/1/props/options")) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(empty))
        }
    }
}

// MARK: - Command and draft lifetimes

@MainActor
private final class DeviceHeldCaller: HassServiceCalling {
    private var continuation: CheckedContinuation<Void, Error>?
    private var started: CheckedContinuation<Void, Never>?
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        try await withCheckedThrowingContinuation {
            continuation = $0; started?.resume(); started = nil
        }
    }
    func waitForStart() async {
        if continuation != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func finish() { continuation?.resume(); continuation = nil }
}

@MainActor @Suite
struct ServerUIRoomDeviceSourceTests {
    private func humidifierStore(_ config: HumidifierConfig, tank: String = "off", mode: String = "Manual") -> EntityStore {
        makeStore([
            config.powerEntityId: "on", config.modeEntityId: mode, config.mistLevelEntityId: "5", config.targetHumidityEntityId: "50",
            config.warmLevelEntityId: "0", config.timerMinutesEntityId: "0", config.displayEntityId: "on",
            config.tankRemovedEntityId: tank, config.waterLowEntityId: "off", config.scheduleEnabledEntityId: "off",
            config.scheduleEntityId: "off", config.vacationModeEntityId: "off"
        ])
    }

    @Test func timerUsesTheFanScriptAndMandatoryAutoUnlock() async throws {
        let fan = DeviceLaneFixture.fan, caller = RecordingCaller(), scheduler = ManualScheduler()
        let store = makeStore([fan.powerEntityId: "off", fan.lockEntityId: "on", fan.pendingEntityId: "off", fan.autoUnlockEntityId: "off"])
        let source = ServerUIRoomDeviceSource(descriptor: .fan(fan), store: store, caller: caller, scheduler: scheduler)
        try source.perform(.fanTimer, intent: .startTimer(10))
        guard case .fan(let model) = source.controller else { Issue.record("Wrong controller"); return }
        #expect(model.powerOn && model.timerPending)
        await source.commands.waitForCalls()
        #expect(caller.calls == [.init(domain: "script", service: fan.scriptService,
                                      data: ["command": "timer_start", "minutes": "10", "auto_unlock": "true"])])
        scheduler.fireAll()
        #expect(!model.powerOn && !model.timerPending)
        #expect(throws: ServerUIRoomDeviceSource.Failure.invalidIntent) { try source.perform(.fanTimer, intent: .startTimer(11)) }
    }

    @Test func transportRemainsPinnedAfterOptimisticExpiry() async throws {
        let fan = DeviceLaneFixture.fan, caller = DeviceHeldCaller(), scheduler = ManualScheduler()
        let source = ServerUIRoomDeviceSource(descriptor: .fan(fan),
            store: makeStore([fan.powerEntityId: "off", fan.lockEntityId: "off", fan.pendingEntityId: "off"]), caller: caller, scheduler: scheduler)
        try source.perform(.fanPower, intent: .setOn(true))
        await caller.waitForStart()
        scheduler.fireAll()
        #expect(source.commands.overlay.pending.isEmpty)
        #expect(source.hasPendingIntent)
        #expect(throws: ServerUIRoomDeviceSource.Failure.busy) { try source.perform(.fanPower, intent: .setOn(true)) }
        caller.finish()
        await source.commands.waitForCalls()
        #expect(!source.hasPendingIntent)
    }

    @Test func humidifierTimerUsesTheTypedCommandForStartAndCancel() async throws {
        let config = try DeviceLaneFixture.humidifier(), store = humidifierStore(config), caller = RecordingCaller()
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: store, caller: caller)
        guard case .humidifier(let model) = source.controller else { Issue.record("Expected Timer provider"); return }
        try source.perform(.humidifierTimer, intent: .number(30))
        #expect(model.timerMinutes == 30)
        await source.commands.waitForCalls()
        #expect(source.hasPendingIntent)
        store.apply([.init(entityId: config.timerMinutesEntityId, state: "30.0")])
        await Task.yield()
        try #require(!source.hasPendingIntent)
        try source.perform(.humidifierTimer, intent: .number(0))
        await source.commands.waitForCalls()
        #expect(caller.calls == ["30", "0"].map {
            .init(domain: "number", service: "set_value", data: ["entity_id": config.timerMinutesEntityId, "value": $0])
        })
        store.apply([
            .init(entityId: config.timerMinutesEntityId, state: "0"),
            .init(entityId: config.tankRemovedEntityId, state: "on"),
        ])
        await Task.yield()
        #expect(throws: ServerUIRoomDeviceSource.Failure.unavailable) {
            try source.perform(.humidifierTimer, intent: .number(60))
        }
        #expect(caller.calls.count == 2)
    }

    @Test func humidifierDialsSendOneTypedCommandAndRevalidateTheirModes() async throws {
        let config = try DeviceLaneFixture.humidifier(), caller = RecordingCaller(), scheduler = ManualScheduler()
        let source = ServerUIRoomDeviceSource(
            descriptor: .humidifier(config),
            store: humidifierStore(config, mode: "Target Humidity"),
            caller: caller,
            scheduler: scheduler)

        try source.perform(.humidifierMist, intent: .number(6))
        await source.commands.waitForCalls()
        #expect(caller.calls == [
            .init(domain: "script", service: config.setLevelScriptService, data: ["level": "6"])
        ])
        scheduler.fireAll()

        try source.perform(.humidifierTarget, intent: .number(55))
        await source.commands.waitForCalls()
        #expect(caller.calls == [
            .init(domain: "script", service: config.setLevelScriptService, data: ["level": "6"]),
            .init(domain: "number", service: "set_value",
                  data: ["entity_id": config.targetHumidityEntityId, "value": "55"]),
        ])

        let manualCaller = RecordingCaller()
        let manual = ServerUIRoomDeviceSource(
            descriptor: .humidifier(config), store: humidifierStore(config), caller: manualCaller)
        #expect(throws: ServerUIRoomDeviceSource.Failure.unavailable) {
            try manual.perform(.humidifierTarget, intent: .number(55))
        }
        let sleepingCaller = RecordingCaller()
        let sleeping = ServerUIRoomDeviceSource(
            descriptor: .humidifier(config), store: humidifierStore(config, mode: "Sleep"), caller: sleepingCaller)
        #expect(throws: ServerUIRoomDeviceSource.Failure.unavailable) {
            try sleeping.perform(.humidifierMist, intent: .number(6))
        }
        #expect(manualCaller.calls.isEmpty && sleepingCaller.calls.isEmpty)
    }

    @Test func dialFeedbackTracksItsOwnOptimismSeparatelyFromTransport() async throws {
        let config = try DeviceLaneFixture.humidifier(), caller = DeviceHeldCaller(), scheduler = ManualScheduler()
        let store = humidifierStore(config, mode: "Target Humidity")
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: store, caller: caller, scheduler: scheduler)
        let key = config.targetHumidityEntityId
        let first = try #require(try source.perform(.humidifierTarget, intent: .number(55)))
        await caller.waitForStart()
        caller.finish()
        await source.commands.waitForCalls()
        #expect(first.isPending(key))
        #expect(!first.isPending(config.mistLevelEntityId))
        source.commands.overlay.liveChanged(key, to: "60")
        #expect(first.isPending(key))
        source.commands.overlay.liveChanged(key, to: "55")
        #expect(!first.isPending(key))

        let second = try #require(try source.perform(.humidifierTarget, intent: .number(60)))
        await caller.waitForStart()
        #expect(!first.isPending(key))
        #expect(second.isPending(key))
        #expect(scheduler.pending.map(\.delay) == [.seconds(8)])
        scheduler.fireAll()
        #expect(!second.isPending(key) && !second.isFailed)
        #expect(source.hasPendingIntent)
        #expect(throws: ServerUIRoomDeviceSource.Failure.busy) {
            try source.perform(.humidifierTarget, intent: .number(65))
        }
        caller.finish()
        await source.commands.waitForCalls()
        #expect(!source.hasPendingIntent)
    }

    @Test func faultAndMissingCapabilitiesRejectCommandsAndFailuresRollBack() async throws {
        let config = try DeviceLaneFixture.humidifier(), caller = RecordingCaller()
        let faulted = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: humidifierStore(config, tank: "on"), caller: caller)
        #expect(throws: ServerUIRoomDeviceSource.Failure.unavailable) { try faulted.perform(.humidifierMist, intent: .number(8)) }
        #expect(caller.calls.isEmpty)
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: humidifierStore(config), caller: caller, scheduler: ManualScheduler())
        caller.failNext = true
        let refusal = try #require(try source.perform(.humidifierWarm, intent: .choose("3")))
        #expect(refusal.isPending(config.warmLevelEntityId))
        await source.commands.waitForCalls()
        guard case .humidifier(let model) = source.controller else { Issue.record("Wrong controller"); return }
        #expect(model.warmLevel == 0)
        #expect(source.commands.isFailed(config.warmLevelEntityId))
        #expect(refusal.isFailed && !refusal.isPending(config.warmLevelEntityId))
        #expect(throws: ServerUIRoomDeviceSource.Failure.invalidIntent) { try source.perform(.humidifierMist, intent: .number(.infinity)) }
        #expect(refusal.isFailed)
        let next = try #require(try source.perform(.humidifierMist, intent: .number(6)))
        await source.commands.waitForCalls()
        #expect(source.commands.isFailed(config.warmLevelEntityId))
        #expect(!refusal.isFailed && !next.isFailed)
    }

    @Test func faultNoticeReadsCanonicalSensorPriorityWithoutPowerOrAnIntent() throws {
        let config = try DeviceLaneFixture.humidifier(), caller = RecordingCaller()
        let store = makeStore([config.tankRemovedEntityId: "on", config.waterLowEntityId: "on"])
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: store, caller: caller)
        #expect(source.isUnavailable)
        #expect(source.humidifierFault == .tank)
        store.apply([.init(entityId: config.tankRemovedEntityId, state: "unavailable")])
        #expect(source.humidifierFault == .water)
        store.apply([.init(entityId: config.waterLowEntityId, state: "off")])
        #expect(source.humidifierFault == nil)
        #expect(throws: ServerUIRoomDeviceSource.Failure.invalidIntent) {
            try source.perform(.humidifierFaultNotice, intent: .setOn(true))
        }
        #expect(caller.calls.isEmpty)
    }

    @Test func infoRequiresItsIndividualSensorsAndModesRevalidateLiveOptions() throws {
        let config = try DeviceLaneFixture.humidifier(), store = humidifierStore(config), caller = RecordingCaller()
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: store, caller: caller)
        #expect(source.infoItem(.water)?.value == "OK")
        #expect(source.infoItem(.timer) == nil)
        #expect(source.infoItem(.temperature) == nil)
        store.replaceAll([
            EntityState(entityId: config.powerEntityId, state: "on"),
            EntityState(entityId: config.timerRemainingEntityId, state: "not-a-number"),
            EntityState(entityId: config.modeEntityId, state: "Manual", attributes: ["options": .array([.string("Manual")])])
        ])
        #expect(source.infoItem(.water) == nil)
        #expect(source.infoItem(.timer) == nil)
        #expect(throws: ServerUIRoomDeviceSource.Failure.unavailable) {
            try source.perform(.humidifierMode, intent: .choose("Sleep"))
        }
        #expect(caller.calls.isEmpty)
    }

    @Test func passiveActivitiesShareOneReadAndKeepLastGoodRowsWithoutSending() async throws {
        let config = try DeviceLaneFixture.humidifier()
        let caller = RecordingCaller(), store = humidifierStore(config)
        let rule = HumidifierScheduleRule(id: "night", label: "Synthetic Night", days: [.monday],
            start: "22:00", end: "23:00", mode: .sleep, mistLevel: 4, targetHumidity: 50, warmLevel: 0, display: false)
        let storage = MemoryScheduleStore([HassSchedule(id: config.scheduleId, name: "Synthetic",
                                                         days: HumidifierSchedule.days(from: [rule]))])
        storage.admin = false
        store.apply([
            .init(entityId: config.scheduleEnabledEntityId, state: "unavailable"),
            .init(entityId: config.vacationModeEntityId, state: "on"),
            .init(entityId: config.powerEntityId, state: "off"),
            .init(entityId: config.scheduleEntityId, state: "on", attributes: ["rule_id": .string(rule.id)]),
        ])
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: store, caller: caller, storage: storage)
        #expect(source.scheduleActivities.phase == .loading)
        #expect(storage.listCalls == 0)
        async let list: Void = source.loadSchedulesIfNeeded()
        async let toggle: Void = source.loadSchedulesIfNeeded()
        _ = try await (list, toggle)
        #expect(storage.listCalls == 1)
        #expect(source.schedules?.roleVerified == true && source.schedules?.canEdit == false)
        #expect(source.schedules?.toggleDisabled == true)

        let model = source.scheduleActivityRows
        func project() throws {
            let snapshot = source.scheduleActivities
            try model.apply(snapshot.items, phase: snapshot.phase)
        }
        try project()
        #expect(model.phase == .ready)
        #expect(model.rows == [.init(id: "night", title: "Synthetic Night", subtitle: "Mon · 10:00 PM–11:00 PM\nSleep • Active now")])
        store.apply([.init(entityId: config.scheduleEntityId, state: "off")])
        try project()
        #expect(model.rows == [.init(id: "night", title: "Synthetic Night", subtitle: "Mon · 10:00 PM–11:00 PM\nSleep")])
        let lastGood = model.rows

        storage.failList = true
        await #expect(throws: ServerUIRoomDeviceSource.Failure.scheduleUnavailable) { try await source.loadSchedules() }
        source.schedules?.clearError()
        try project()
        #expect(model.phase == .failed && model.rows == lastGood)
        storage.failList = false
        storage.schedules = []
        await #expect(throws: ServerUIRoomDeviceSource.Failure.scheduleUnavailable) { try await source.loadSchedules() }
        try project()
        #expect(model.phase == .unavailable && model.rows == lastGood)

        let rebound = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: store, caller: caller)
        #expect(rebound.scheduleActivities.phase == .unavailable && rebound.scheduleActivityRows.rows.isEmpty)
        storage.schedules = [HassSchedule(id: config.scheduleId, name: "Empty")]
        try await source.loadSchedules()
        try project()
        #expect(model.phase == .ready && model.rows.isEmpty)
        #expect(caller.calls.isEmpty && storage.updates.isEmpty)
    }

    @Test func schedulingMasterRequiresAFreshHelperEvenWithLastGoodRows() async throws {
        let config = try DeviceLaneFixture.humidifier(), caller = RecordingCaller()
        let rule = HumidifierScheduleRule.new(id: "night")
        let schedule = HassSchedule(id: config.scheduleId, name: "Synthetic", days: HumidifierSchedule.days(from: [rule]))
        let storage = MemoryScheduleStore([schedule])
        storage.admin = false
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: humidifierStore(config), caller: caller, storage: storage)
        let controller = try #require(source.schedules)
        try await source.loadSchedules()
        #expect(!controller.toggleDisabled)

        storage.failList = true
        await #expect(throws: ServerUIRoomDeviceSource.Failure.scheduleUnavailable) { try await source.loadSchedules() }
        #expect(source.scheduleActivities.phase == .failed)
        storage.failList = false
        storage.schedules = []
        await #expect(throws: ServerUIRoomDeviceSource.Failure.scheduleUnavailable) { try await source.loadSchedules() }
        #expect(source.scheduleActivities.phase == .unavailable)
        #expect(controller.rules == [rule])
        #expect(controller.toggleDisabled)
        #expect(throws: ServerUIRoomDeviceSource.Failure.scheduleUnavailable) {
            try source.perform(.humidifierScheduling, intent: .setOn(true))
        }
        controller.toggleEnabled()
        await controller.waitForCalls()
        #expect(caller.calls.isEmpty)

        storage.schedules = [schedule]
        try await source.loadSchedules()
        #expect(!controller.toggleDisabled)
    }

    @Test func anUnansweredSaveRetainsTheDraftAndRequiresAFreshRead() async throws {
        let config = try DeviceLaneFixture.humidifier(), caller = RecordingCaller()
        let storage = MemoryScheduleStore([HassSchedule(id: config.scheduleId, name: "Synthetic")])
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: humidifierStore(config), caller: caller, storage: storage)
        try await source.loadSchedules()
        let draft = try source.activityDraft()
        draft.value.label = "Saved but not acknowledged"
        storage.updateReply = { _ in throw CommandTimeout(command: "schedule/update") }
        #expect(await !draft.save())
        #expect(draft.isDirty && !draft.isBusy && !draft.canSave)
        #expect(draft.error?.contains("Could not confirm") == true)
        #expect(source.scheduleActivities.phase == .stale && source.scheduleActivities.items == nil)
        #expect(source.schedules?.rules.isEmpty == true)
        #expect(caller.calls.isEmpty)
        #expect(await !draft.save())
        #expect(storage.updates.count == 1)

        try await source.loadSchedules()
        #expect(source.scheduleActivities.phase == .ready)
        #expect(source.scheduleActivities.items?.map(\.title) == [draft.value.label])
        #expect(await !draft.save(), "An already stored rule must not be added again")
        #expect(storage.updates.count == 1)
    }

    @Test func purifierAndGrillKeepTheirDistinctNativeCommandsAndReadOnlySensors() async throws {
        let caller = RecordingCaller(), scheduler = ManualScheduler()
        let config = AirPurifierConfig(roomTitle: "Synthetic Room", pm25EntityId: "sensor.demo_pm25",
            aqiEntityId: "sensor.demo_aqi", autoModeEntityId: "select.demo_auto",
            fanEntityId: "fan.demo_purifier", modeEntityId: "select.demo_mode")
        let purifier = ServerUIRoomDeviceSource(descriptor: .purifier(config), store: makeStore([
            config.modeEntityId: "Manual", config.autoModeEntityId: "Default", config.fanEntityId: "on"
        ]), caller: caller, scheduler: scheduler)
        try purifier.perform(.purifierSpeed, intent: .choose("66"))
        await purifier.commands.waitForCalls()
        #expect(caller.calls.last == .init(domain: "fan", service: "set_percentage",
                                           data: ["entity_id": config.fanEntityId, "percentage": "66"]))
        scheduler.fireAll()
        #expect(throws: ServerUIRoomDeviceSource.Failure.invalidIntent) { try purifier.perform(.purifierAuto, intent: .choose("Quiet")) }
        let grill = try JSONDecoder().decode(GrillConfig.self, from: Data("""
            {"title":"Synthetic Grill","roomTitle":"Synthetic Room","stateEntityId":"sensor.demo_grill",
             "details":[{"title":"Probe","entityId":"sensor.demo_probe","icon":"thermometer"},
                        {"title":"Warm","entityId":"switch.demo_warm","icon":"flame"}]}
            """.utf8))
        let source = ServerUIRoomDeviceSource(descriptor: .grill(grill), store: makeStore([
            grill.stateEntityId: "cooking", "sensor.demo_probe": "165", "switch.demo_warm": "off"
        ]), caller: caller, scheduler: scheduler)
        #expect(throws: ServerUIRoomDeviceSource.Failure.invalidIntent) {
            try source.perform(.grillDetail, intent: .setOn(true), detailEntityId: "sensor.demo_probe")
        }
        try source.perform(.grillDetail, intent: .setOn(true), detailEntityId: "switch.demo_warm")
        await source.commands.waitForCalls()
        #expect(caller.calls.last == .init(domain: "switch", service: "turn_on", data: ["entity_id": "switch.demo_warm"]))
    }

    @Test func draftsPreserveFailuresAndDeletionRevalidatesTheExactRule() async throws {
        let config = try DeviceLaneFixture.humidifier(), scheduler = ManualScheduler()
        let storage = MemoryScheduleStore([HassSchedule(id: config.scheduleId, name: "Synthetic")])
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: humidifierStore(config), caller: RecordingCaller(), storage: storage, scheduler: scheduler)
        try await source.loadSchedules()
        let rule = HumidifierScheduleRule.new(id: "synthetic-night", mode: .manual)
        let draft = ServerUIHumidifierActivityDraft(source: source, rule: rule, isNew: true)
        draft.value.label = "My activity"
        storage.failUpdate = true
        #expect(await !draft.save())
        #expect(draft.isDirty && source.schedules?.rules.isEmpty == true)
        storage.failUpdate = false
        #expect(await draft.save())
        #expect(!draft.isDirty && !draft.isBusy)
        #expect(source.schedules?.commands.hasPendingIntent == true)
        await source.schedules?.waitForCalls()
        scheduler.fireAll()
        let ticket = try source.deletion(for: rule.id)
        var edited = ticket.rule; edited.label = "Changed elsewhere"
        #expect(await source.schedules?.save(edited) == true)
        await #expect(throws: ServerUIRoomDeviceSource.Failure.staleConfirmation) { try await source.delete(ticket) }
        storage.admin = false
        try await source.loadSchedules()
        #expect(throws: ServerUIRoomDeviceSource.Failure.notAdministrator) { try source.deletion(for: rule.id) }
    }

    @Test func editingRebasesOnTheCurrentHelperWithoutDroppingUnrelatedBlocks() async throws {
        let config = try DeviceLaneFixture.humidifier()
        let night = HumidifierScheduleRule.new(id: "night")
        let days = HumidifierSchedule.days(from: [night])
        let storage = MemoryScheduleStore([HassSchedule(id: config.scheduleId, name: "Synthetic", days: days)])
        let caller = RecordingCaller()
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: humidifierStore(config),
                                              caller: caller, storage: storage, scheduler: ManualScheduler())
        try await source.loadSchedules()
        let draft = try source.activityDraft(for: night.id)
        draft.value.label = "Quieter night"

        let otherBlock = HassScheduleBlock(from: "12:00:15", to: "13:45:30", data: ["automation_value": .number(2)])
        var current = days
        current[.sunday, default: []].append(otherBlock)
        storage.schedules = [HassSchedule(id: config.scheduleId, name: "Renamed elsewhere", icon: "mdi:clock-check", days: current)]
        #expect(await draft.save())
        #expect(!draft.isDirty && !draft.isBusy)
        #expect(storage.schedules.first?.name == "Renamed elsewhere")
        #expect(storage.schedules.first?.icon == "mdi:clock-check")
        #expect(storage.schedules.first?.days[.sunday] == [otherBlock])
        #expect(source.schedules?.rules.map(\.label) == ["Quieter night"])

        try await source.delete(source.deletion(for: night.id))
        #expect(storage.schedules.first?.days[.sunday] == [otherBlock])
        #expect(storage.updates.count == 2 && caller.calls.isEmpty)
    }

    @Test func confirmationRejectsAReplacementSourceAndChangedPhysicalBlocks() async throws {
        let config = try DeviceLaneFixture.humidifier()
        let night = HumidifierScheduleRule.new(id: "night")
        let schedule = HassSchedule(id: config.scheduleId, name: "Synthetic", days: HumidifierSchedule.days(from: [night]))
        let storage = MemoryScheduleStore([schedule])
        func source() -> ServerUIRoomDeviceSource {
            ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: humidifierStore(config), caller: RecordingCaller(),
                                     storage: storage, scheduler: ManualScheduler())
        }
        let first = source(), replacement = source()
        try await first.loadSchedules()
        try await replacement.loadSchedules()
        let ticket = try first.deletion(for: night.id)
        await #expect(throws: ServerUIRoomDeviceSource.Failure.staleConfirmation) { try await replacement.delete(ticket) }
        storage.admin = false
        await #expect(throws: ServerUIRoomDeviceSource.Failure.notAdministrator) { try await first.delete(ticket) }
        storage.admin = true
        try await first.loadSchedules()

        var changed = schedule
        changed.days[.saturday]?[0].to = "06:00"
        #expect(HumidifierSchedule.rules(from: changed) == [night], "The first block's decoded metadata is unchanged")
        storage.schedules = [changed]
        await #expect(throws: ServerUIRoomDeviceSource.Failure.staleConfirmation) { try await first.delete(ticket) }
        #expect(storage.updates.isEmpty)
    }

    @Test func pendingDraftRechecksRoleAndRefusesNewOvernightCollision() async throws {
        let config = try DeviceLaneFixture.humidifier()
        let storage = MemoryScheduleStore([HassSchedule(id: config.scheduleId, name: "Synthetic")])
        let store = humidifierStore(config, mode: "Sleep")
        store.apply([.init(entityId: config.targetHumidityEntityId, state: "57")])
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: store,
                                              caller: RecordingCaller(), storage: storage, scheduler: ManualScheduler())
        try await source.loadSchedules()
        let draft = try source.activityDraft()
        #expect(draft.isNew && draft.value.mode == .sleep && draft.value.targetHumidity == 55 && !draft.value.display)
        store.apply([.init(entityId: config.targetHumidityEntityId, state: "65")])
        #expect(draft.value.targetHumidity == 55)
        draft.value.label = "Draft night"
        storage.admin = nil
        #expect(await !draft.save())
        #expect(draft.isDirty && draft.error != nil)
        storage.admin = false
        try await source.loadSchedules()
        #expect(throws: ServerUIRoomDeviceSource.Failure.notAdministrator) { try source.activityDraft() }
        #expect(!draft.canSave)
        storage.admin = true
        try await source.loadSchedules()

        let overlapping = HassScheduleBlock(from: "06:59:59", to: "08:00:00")
        storage.schedules = [HassSchedule(id: config.scheduleId, name: "Synthetic", days: [.tuesday: [overlapping]])]
        #expect(await !draft.save())
        #expect(draft.error == "This activity overlaps another activity on Tuesday.")
        #expect(draft.isDirty && storage.updates.isEmpty)
    }

    @Test func aLossyHelperReadIsStillPassiveButCannotBeWritten() async throws {
        let config = try DeviceLaneFixture.humidifier()
        let night = HumidifierScheduleRule.new(id: "night")
        let original = HassSchedule(id: config.scheduleId, name: "Synthetic", days: HumidifierSchedule.days(from: [night]))
        let storage = MemoryScheduleStore([original])
        let source = ServerUIRoomDeviceSource(descriptor: .humidifier(config), store: humidifierStore(config),
                                              caller: RecordingCaller(), storage: storage, scheduler: ManualScheduler())
        try await source.loadSchedules()
        let draft = try source.activityDraft(for: night.id)
        draft.value.label = "Unsaved"

        var wire = HumidifierSchedule.updateMessage(original, rules: [night])
        wire["id"] = .string(original.id)
        wire["sunday"] = .array([.object(["opaque": .bool(true)])])
        storage.schedules = [try #require(HassSchedule(json: .object(wire)))]
        #expect(await !draft.save())
        #expect(draft.error == "This schedule contains blocks the app cannot safely edit.")
        #expect(draft.isDirty && storage.updates.isEmpty)
        #expect(source.scheduleActivities.items?.map(\.title) == ["Night"])
        #expect(source.scheduleActivities.phase == .ready)
    }
}
