import Foundation
import Testing
@testable import HassCore

struct ServerUIScheduleEditorTests {
    private typealias E = ServerUICompositionError
    private func fixture(_ name: String = "basic") throws -> JSONValue {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent("accept/schedule-editor-\(name).json")
        return try JSONDecoder().decode(JSONValue.self, from: ServerUIContractCorpusTests.data( url))
    }
    private func bytes(_ value: JSONValue) throws -> Data { try JSONEncoder().encode(value) }
    private func mutation(_ edit: (inout [String: JSONValue]) -> Void) throws -> JSONValue {
        let root = try fixture("fields"); guard case .object(var document) = root["document"], case .array(var pages) = document["pages"],
            case .object(var page) = pages[0], case .array(var nodes) = page["components"], case .object(var node) = nodes[0],
            case .object(var props) = node["props"] else { throw E(.invalidValue, "") }
        edit(&props); node["props"] = .object(props); nodes[0] = .object(node); page["components"] = .array(nodes)
        pages[0] = .object(page); document["pages"] = .array(pages)
        guard case .object(var envelope) = root else { throw E(.invalidValue, "") }
        envelope["document"] = .object(document); return .object(envelope)
    }
    private func field(_ props: inout [String: JSONValue], _ index: Int, _ edit: (inout [String: JSONValue]) -> Void) {
        guard case .array(var fields) = props["fields"], case .object(var field) = fields[index] else { return }
        edit(&field); fields[index] = .object(field); props["fields"] = .array(fields)
    }
    private func expect(_ code: E.Code, _ tail: String, _ edit: (inout [String: JSONValue]) -> Void) throws {
        #expect(throws: E(code, "/document/pages/0/components/0/props" + tail)) {
            try ServerUICompositionPublication.decode(bytes(mutation(edit)))
        }
    }
    @Test func decodesBasicAndFields() throws {
        for name in ["basic", "fields"] {
            let publication = try ServerUICompositionPublication.decode(bytes(fixture(name)))
            guard case .scheduleEditor(let editor) = publication.document.pages[0].surface.components[0] else { Issue.record("missing editor"); return }
            #expect(editor.scheduleId == "thermostat")
            #expect(editor.scheduleEntityId == "schedule.demo_thermostat")
            #expect(editor.labels.add == "Add Scheduled Activity")
            #expect(editor.defaults.days == [.monday, .tuesday, .wednesday, .thursday, .friday])
            if name == "fields" {
                #expect(editor.fields.count == 6)
                #expect(editor.fields[2].kind.isDial)
                #expect(editor.fields[0].kind.defaultValue == .string("auto"))
                #expect(editor.fields[2].kind.defaultValue == .number(20))
                #expect(editor.fields[4].kind.defaultValue == .bool(true))
                #expect(editor.fields[5].kind.defaultValue == .string(""))
                #expect(editor.summary[0].when?.matches(["mode": .string("manual")]) == true)
                #expect(editor.summary[0].when?.matches(["mode": .string("auto")]) == false)
            }
        }
    }
    @Test func strictKeysReferencesAndConditions() throws {
        try expect(.unknownField, "/extra") { $0["extra"] = .bool(true) }
        try expect(.missingRequired, "/summary") { $0["summary"] = nil }
        try expect(.invalidValue, "/scheduleId") { $0["scheduleId"] = .string("") }
        try expect(.invalidValue, "/scheduleEntityId") { $0["scheduleEntityId"] = .string("input_boolean.demo_thermostat") }
        try expect(.invalidValue, "/enabledEntityId") { $0["enabledEntityId"] = .string("bad") }
        try expect(.invalidValue, "/fields/0/key") { field(&$0, 0) { $0["key"] = .string("rule_id") } }
        try expect(.duplicateID, "/fields/1/key") { field(&$0, 1) { $0["key"] = .string("mode") } }
        try expect(.unknownReference, "/fields/0/visibleWhen/field") { field(&$0, 0) { $0["visibleWhen"] = .object(["field": .string("absent"), "equals": .bool(true)]) } }
        try expect(.invalidCombination, "/fields/0/visibleWhen/field") { field(&$0, 0) { $0["visibleWhen"] = .object(["field": .string("mode"), "equals": .bool(true)]) } }
        try expect(.invalidCombination, "/fields/0/visibleWhen") { field(&$0, 0) { $0["visibleWhen"] = .object(["field": .string("enabled")]) } }
        try expect(.invalidCombination, "/fields/0/visibleWhen") { field(&$0, 0) { $0["visibleWhen"] = .object(["field": .string("enabled"), "equals": .bool(true), "notEquals": .bool(false)]) } }
        try expect(.invalidValue, "/fields/0/valueWhenHidden") { field(&$0, 0) { $0["valueWhenHidden"] = .bool(true) } }
        try expect(.invalidValue, "/fields/2/valueWhenHidden") { field(&$0, 2) { $0["valueWhenHidden"] = .string("invalid") } }
        try expect(.invalidValue, "/fields/4/valueWhenHidden") { field(&$0, 4) { $0["valueWhenHidden"] = .number(1) } }
        try expect(.invalidValue, "/fields/5/valueWhenHidden") { field(&$0, 5) { $0["valueWhenHidden"] = .bool(true) } }
        try expect(.unknownReference, "/summary/0/when/field") { $0["summary"] = .array([.object(["template": .string("{mode}"), "when": .object(["field": .string("missing"), "equals": .bool(true)])])]) }
        try expect(.unknownReference, "/summary/0/template") { $0["summary"] = .array([.object(["template": .string("{missing:label}")])]) }
    }
    @Test func fieldLimitsOptionsAndNumbers() throws {
        try expect(.invalidValue, "/fields/0/defaultValue") { field(&$0, 0) { $0["defaultValue"] = .string("unknown") } }
        try expect(.duplicateID, "/fields/0/options/1/value") { field(&$0, 0) { $0["options"] = .array([.object(["value": .string("auto"), "label": .string("Automatic")]), .object(["value": .string("auto"), "label": .string("Again")])]) } }
        try expect(.invalidValue, "/fields/2/max") { field(&$0, 2) { $0["max"] = .number(10); $0["defaultValue"] = .number(10) } }
        try expect(.invalidValue, "/fields/2/step") { field(&$0, 2) { $0["step"] = .number(0) } }
        try expect(.invalidValue, "/fields/2/defaultValue") { field(&$0, 2) { $0["defaultValue"] = .number(31) } }
        try expect(.invalidValue, "/fields/2/trails/0") { field(&$0, 2) { $0["trails"] = .array([.object(["from": .number(20), "to": .number(10), "color": .string("#FFFFFF")])]) } }
        try expect(.limitExceeded, "/fields/5/defaultValue") { field(&$0, 5) { $0["defaultValue"] = .string(String(repeating: "x", count: 41)) } }
        try expect(.unknownVariant, "/fields/0/kind") { field(&$0, 0) { $0["kind"] = .string("other") } }
        try expect(.invalidValue, "/defaults/start") { $0["defaults"] = .object(["label": .string("New"), "days": .array([.string("monday")]), "start": .string("24:00"), "end": .string("10:00")]) }
        try expect(.duplicateID, "/defaults/days") { $0["defaults"] = .object(["label": .string("New"), "days": .array([.string("monday"), .string("monday")]), "start": .string("09:00"), "end": .string("10:00")]) }
    }
    @Test func scalarAccessorsAndCondition() {
        #expect(ServerUIScheduleEditor.ScalarValue(.null) == nil)
        #expect(ServerUIScheduleEditor.ScalarValue(.number(.infinity)) == nil)
        #expect(ServerUIScheduleEditor.ScalarValue.string("x").string == "x")
        #expect(ServerUIScheduleEditor.ScalarValue.number(2).number == 2)
        #expect(ServerUIScheduleEditor.ScalarValue.bool(true).bool == true)
        #expect(ServerUIScheduleEditor.Condition(field: "x").matches([:]) == false)
        #expect(ServerUIScheduleEditor.Condition(field: "x", notEquals: .number(2)).matches(["x": .number(3)]))
    }
}
