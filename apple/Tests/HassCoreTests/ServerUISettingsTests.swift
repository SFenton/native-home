import Foundation
import Testing
@testable import HassCore

// MARK: - Closed settings composition

@Suite struct ServerUISettingsContractTests {
    private typealias P = ServerUICompositionPublication
    private typealias E = ServerUICompositionError

    private func publication(kind: String = "background-blur", domain: String = "preferences",
                             item: String = "", subtitle: String = "", destination: JSONValue? = nil,
                             capabilities: [String] = [], target: Set<String>? = nil,
                             edit: (inout [String: JSONValue]) -> Void = { _ in }) throws -> P {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ServerUICompositionFixture.json")
        var root = try JSONSerialization.jsonObject(with: ServerUIContractCorpusTests.data( url)) as! [String: Any]
        var document = root["document"] as! [String: Any]
        var pages = document["pages"] as! [[String: Any]]
        let symbol: JSONValue = .object(["type": .string("sf-symbol"), "name": .string("gearshape"),
                                        "rendering": .string("canonical"), "unavailable": .string("reject")])
        var props: [String: JSONValue] = ["sourceId": .string("settings-source"), "kind": .string(kind),
                                          "item": .string(item), "subtitle": .string(subtitle)]
        props["destination"] = destination
        var node: [String: JSONValue] = ["id": .string("settings-control"), "title": .string("Settings"),
            "type": .string("settings-control"), "layout": .object(["span": .number(1)]),
            "icon": symbol, "props": .object(props)]
        edit(&node)
        pages[2]["components"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([JSONValue.object(node)]))
        document["pages"] = pages
        var sources = document["dataSources"] as! [[String: Any]]
        sources.append(["id": "settings-source", "kind": "model", "model": "settings-provider@1",
                        "inputs": ["providerId": "isolated-settings", "domain": domain]])
        document["dataSources"] = sources
        root["document"] = document
        root["capabilities"] = (P.firstSliceCapabilities + ["sh.settings-controls@1"] + capabilities).sorted()
        let bytes = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        if let target { return try P.decode(bytes, targetCapabilities: target) }
        return try P.decode(bytes)
    }

    private func fieldSection(header: String = "Entry", detail: JSONValue? = "Visible guidance",
                              item: String = "description", hint: String = "Editor hint", provider: String? = nil,
                              declared: [String] = [P.sectionHeaderDetailCapability], target: Set<String>? = nil) throws -> P {
        let caps = ["sh.section@1"] + declared + (provider == nil ? [] : ["sh.presentation-providers@1"])
        return try publication(kind: "feedback-field", domain: "feedback", item: item, subtitle: hint,
                               capabilities: caps, target: target) { field in
            var props: [String: JSONValue] = ["header": .string(header), "footer": "", "style": "plain",
                "density": "thin", "hasGlyphs": false, "spacing": .object(["type": "token", "name": "m"])]
            props["headerDetail"] = detail
            props["presentationProviderId"] = provider.map(JSONValue.string)
            field = ["id": "sample-section", "title": "Section", "type": "section", "layout": .object(["span": .number(1)]),
                     "props": .object(props), "children": .array([.object(field)])]
        }
    }

    @Test func sectionGuidanceAndEachEditorHintAreIndependent() throws {
        let future = Set(P.supportedCapabilities + [P.sectionHeaderDetailCapability])
        let limit = String(repeating: "\u{1F600}", count: 1_000)
        let fields = [
            ("title", limit, "Name the report."),
            ("description", "Describe the issue.", "Describe the important detail."),
            ("repro", "Steps to reproduce.", "Explain what to do."),
            ("expected", "Expected result.", "Describe the expected outcome."),
            ("title", "Feature title guidance.", "Name the request."),
            ("description", "Feature detail guidance.", "Describe the proposed change."),
        ]
        for (item, detail, hint) in fields {
            let plan = try fieldSection(detail: .string(detail), item: item, hint: hint, target: future)
            guard case .section(let section) = plan.document.pages[2].surface.components[0],
                  case .settingsControl(let editor)? = section.children.first else {
                Issue.record("Expected a section containing the original editor"); return
            }
            #expect(section.header == "Entry" && section.headerDetail == detail)
            #expect(editor.item == item && editor.subtitle == hint)
        }

        let oldTargets: [Set<String>?] = [nil, Set(P.supportedCapabilities)]
        for target in oldTargets {
            let old = try fieldSection(detail: nil, hint: "Hint only", declared: [], target: target)
            guard case .section(let section) = old.document.pages[2].surface.components[0],
                  case .settingsControl(let editor)? = section.children.first else {
                Issue.record("Expected the old unhinted section wire"); return
            }
            #expect(section.headerDetail == nil && editor.subtitle == "Hint only")
        }
    }

    @Test func sectionDetailRequiresBothUseAndTargetSupport() throws {
        let id = P.sectionHeaderDetailCapability
        #expect(!P.supportedCapabilities.contains(id) && !P.acceptedCapabilities.contains(id))
        let installed = Set(P.supportedCapabilities)
        let future = installed.union([id])
        let declared = (P.firstSliceCapabilities + ["sh.settings-controls@1", "sh.section@1", id]).sorted()
        let index = try #require(declared.firstIndex(of: id))
        let unsupported = E(.unsupportedCapability, "/capabilities/\(index)", capability: id)
        #expect(throws: unsupported) { try fieldSection() }
        #expect(throws: unsupported) { try fieldSection(target: installed) }
        let mismatch = E(.capabilityManifestMismatch, "/capabilities")
        #expect(throws: mismatch) { try fieldSection(declared: [], target: future) }
        #expect(throws: mismatch) { try fieldSection(detail: nil, target: future) }
        let unknown = "sh.unimplemented@1"
        #expect(throws: E(.unsupportedCapability, "/capabilities/\(declared.count)", capability: unknown)) {
            try fieldSection(declared: [id, unknown], target: future.union([unknown]))
        }
    }

    @Test func refusesInvalidStaticSectionGuidance() throws {
        let target = Set(P.supportedCapabilities + [P.sectionHeaderDetailCapability])
        let path = "/document/pages/2/components/0/props/headerDetail"
        for detail: JSONValue in ["", " \n", .null, .object(["value": "Not static text"])] {
            #expect(throws: E(.invalidValue, path)) { try fieldSection(detail: detail, target: target) }
        }
        let overflow = String(repeating: "\u{1F600}", count: 1_000) + "x"
        #expect(throws: E(.limitExceeded, path)) { try fieldSection(detail: .string(overflow), target: target) }
        for header in ["", " \n"] {
            #expect(throws: E(.invalidCombination, path)) { try fieldSection(header: header, target: target) }
        }
        #expect(throws: E(.invalidCombination, path)) { try fieldSection(provider: "counts", target: target) }
    }

    @Test func compilesTypedDomainAndRejectsCrossDomainSubstitution() throws {
        let plan = try publication()
        guard case .settingsControl(let control) = plan.document.pages[2].surface.components[0] else {
            Issue.record("Expected a domain control"); return
        }
        #expect(control.kind == .blur)
        #expect(control.kind.domain == .preferences)
        #expect(throws: E(.bindingType, "/document/pages/2/components/0/props/sourceId")) {
            try publication(domain: "feedback")
        }
    }

    @Test func rejectsUnknownFieldsAndMissingImmutableTargetKeys() throws {
        #expect(throws: E.self) { try publication { $0["controller"] = .string("settings") } }
        #expect(throws: E(.invalidCombination, "/document/pages/2/components/0/props/item")) {
            try publication(kind: "vacation-check", domain: "away")
        }
        #expect(throws: E(.invalidCombination, "/document/pages/2/components/0/props/item")) {
            try publication(item: "unexpected-target")
        }
        #expect(throws: E(.invalidCombination, "/document/pages/2/components/0/props/item")) {
            try publication(kind: "performance-action", domain: "performance", item: "run-service")
        }
    }

    @Test func requiresNavigationAttachmentAndTraversesIt() throws {
        #expect(throws: E(.invalidCombination, "/document/pages/2/components/0/props/destination")) {
            try publication(kind: "presence-room", domain: "household", item: "sample-room")
        }
        let destination = JSONValue.object(["type": .string("push"), "pageId": .string("missing-page"),
            "arguments": .object([:]), "origin": .string("sender"), "duplicate": .string("reuse-nearest")])
        #expect(throws: E(.invalidReference, "/document/pages/2/components/0/props/destination/pageId")) {
            try publication(kind: "presence-room", domain: "household", item: "sample-room", destination: destination)
        }
    }

    @Test func moduleListsAcceptSettingsRowsButNotTiles() throws {
        let wrap: (inout [String: JSONValue]) -> Void = { node in
            let child = JSONValue.object(node)
            node = ["id": .string("settings-list"), "title": .string("Preferences"), "type": .string("section"),
                    "layout": .object(["span": .number(1)]),
                    "props": .object(["header": .string("Preferences"), "footer": .string(""),
                        "style": .string("module-list"), "density": .string("thin"), "hasGlyphs": .bool(false),
                        "spacing": .object(["type": .string("token"), "name": .string("m")])]),
                    "children": .array([child])]
        }
        let capabilities = ["sh.section@1", "sh.module-settings-rows@1"]
        let result = try publication(capabilities: capabilities, edit: wrap)
        #expect(result.capabilities.contains("sh.module-settings-rows@1"))
        #expect(throws: E(.invalidCombination, "/document/pages/2/components/0/children/0/type")) {
            try publication(kind: "household-toggle", domain: "household", item: "sample-switch",
                            capabilities: capabilities, edit: wrap)
        }
    }

    @Test func pinnedFormsAcceptNativeSubmitButNotTextFields() throws {
        let wrap: (inout [String: JSONValue]) -> Void = { node in
            let child = JSONValue.object(node)
            node = ["id": .string("submit-bar"), "title": .string("Submit"), "type": .string("pinned-actions"),
                    "layout": .object(["span": .number(1)]),
                    "props": .object(["style": .string("form"), "searchPrompt": .string("Search"), "items": .array([])]),
                    "children": .array([child])]
        }
        let capabilities = ["sh.pinned-actions@1", "sh.pinned-form-actions@1"]
        let result = try publication(kind: "feedback-submit", domain: "feedback", capabilities: capabilities, edit: wrap)
        #expect(result.capabilities.contains("sh.pinned-form-actions@1"))
        #expect(throws: E(.invalidCombination, "/document/pages/2/components/0/children/0/type")) {
            try publication(kind: "feedback-field", domain: "feedback", item: "description",
                            capabilities: capabilities, edit: wrap)
        }
    }
}
