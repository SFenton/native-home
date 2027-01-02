import Foundation
import Testing
@testable import HassCore

@MainActor
struct ServerUIContinuousFollowCompilerTests {
    private func publication(_ name: String) throws -> JSONValue {
        var parser = try ServerUICompositionJSON(ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent("accept/continuous-follow-\(name).json")))
        return try parser.parse()
    }

    private func reject(_ name: String) throws -> ServerUICompositionError? {
        let bytes = try ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent("reject/continuous-follow-\(name).json"))
        do { _ = try ServerUICompositionPublication.decode(bytes); return nil }
        catch let issue as ServerUICompositionError { return issue }
    }

    @Test func compilerRulesAndCapability() throws {
        let checks: [(String, ServerUICompositionError.Code, String)] = [
            ("target-not-found", .invalidReference, "/document/pages/2/components/0/props/swipe/follow/targets/0"),
            ("target-self", .invalidCombination, "/document/pages/2/components/0/props/swipe/follow/targets/0"),
            ("target-wrong-kind", .bindingType, "/document/pages/2/components/0/props/swipe/follow/targets/0"),
            ("target-duplicate", .duplicateID, "/document/pages/2/components/0/props/swipe/follow/targets/1"),
            ("target-has-follow", .invalidCombination, "/document/pages/2/components/0/props/swipe/follow/targets/0"),
            ("target-ambiguous", .invalidCombination, "/document/pages/2/components/1/props/swipe/follow/targets/0"),
            ("parent-repeat", .invalidCombination, "/document/pages/2/components/0/children/0/props/swipe/follow"),
            ("target-repeat", .invalidCombination, "/document/pages/2/components/0/props/swipe/follow/targets/0"),
            ("display-own-active", .invalidCombination, "/document/pages/2/components/0/props/swipe/follow/display"),
            ("library-literal", .invalidCombination, "/document/componentLibrary/0/node/props/swipe/follow"),
            ("non-slider", .invalidCombination, "/document/pages/2/components/0/props/follow"),
            ("unknown-key", .unknownField, "/document/pages/2/components/0/props/swipe/follow/extra"),
            ("empty-targets", .invalidValue, "/document/pages/2/components/0/props/swipe/follow/targets"),
            ("targets-limit", .limitExceeded, "/document/pages/2/components/0/props/swipe/follow/targets"),
            ("ref-not-found", .invalidReference, "/document/pages/2/components/0/values/swipeFollow"),
            ("ref-limit", .limitExceeded, "/document/pages/2/components/0/values/swipeFollow"),
            ("target-projected", .bindingType, "/document/pages/2/components/0/props/swipe/follow/targets/0"),
            ("projected-parent", .unknownField, "/document/pages/2/components/0/props/swipe/follow")
        ]
        for (name, code, pointer) in checks {
            let issue = try #require(try reject(name))
            #expect(issue.code == code && issue.pointer == pointer, "\(name): \(issue)")
        }
        let bytes = try ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent("accept/continuous-follow-valid-scale-mean.json"))
        let publication = try ServerUICompositionPublication.decode(bytes)
        #expect(publication.capabilities.contains(ServerUICapability.continuousFollow))
        let none = try ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent("accept/continuous-follow-valid-none-own.json"))
        let nonePub = try ServerUICompositionPublication.decode(none)
        #expect(nonePub.capabilities.contains(ServerUICapability.continuousFollow))
        #expect(nonePub.warnings.contains { $0.code == "follow_unused_mode" })
        if case .stateTile(let tile) = publication.document.pages[2].surface.components[0] {
            #expect(tile.swipe?.follow?.targets == ["child"])
        } else { Issue.record("missing tile") }
    }

    @Test func closedPolicyAndUnknownFields() throws {
        let valid = #"{"targets":["a"],"mode":"scale","display":"mean"}"#
        let policy = try JSONDecoder().decode(ServerUIFollowPolicy.self, from: Data(valid.utf8))
        #expect(policy.resolvedMode == .scale && policy.resolvedDisplay == .mean && policy.resolvedTargets == ["a"])
        for value in [#"{"targets":["a"],"mode":"scale","display":"mean","extra":1}"#, #"{"targets":[],"mode":"scale"}"#] {
            #expect(throws: (any Error).self) { try JSONDecoder().decode(ServerUIFollowPolicy.self, from: Data(value.utf8)) }
        }

        let shape = ServerUICompositionShape.followPolicy
        let empty = ServerUICompositionShape.issues(of: .object(["targets": .array([]), "mode": .string("scale"), "display": .string("mean")]), against: shape)
        #expect(empty == [.init(.invalidValue, "/targets")])
    }

    @Test func repeatParentsAndTargetsAreRefused() {
        let follow: JSONValue = .object(["targets": .array([.string("child")]), "mode": .string("scale"), "display": .string("mean")])
        let parent: JSONValue = .object(["id": .string("parent"), "type": .string("state-tile"), "props": .object(["swipe": .object(["follow": follow])])])
        let child: JSONValue = .object(["id": .string("child"), "type": .string("state-tile"), "props": .object(["swipe": .object([:])])])
        let repeatNode: JSONValue = .object(["id": .string("repeat"), "type": .string("repeat"), "children": .array([parent])])
        var compiler = ServerUICompositionCompiler()
        compiler.checkContinuousFollow(in: .object(["pages": .array([.object(["components": .array([repeatNode, child])])])]))
        #expect(compiler.issues.contains { $0.code == .invalidCombination && $0.pointer == "/document/pages/0/components/0/children/0/props/swipe/follow" })
        let repeatedChild: JSONValue = .object(["id": .string("repeat"), "type": .string("repeat"), "children": .array([child])])
        compiler = ServerUICompositionCompiler()
        compiler.checkContinuousFollow(in: .object(["pages": .array([.object(["components": .array([parent, repeatedChild])])])]))
        #expect(compiler.issues.contains { $0.code == .invalidCombination && $0.pointer == "/document/pages/0/components/0/props/swipe/follow/targets/0" })
    }

    @Test func localExpansionRemapsTargetsAndPreservesExternalIds() throws {
        let data = try ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent("accept/continuous-follow-valid-template-expanded.json"))
        var parser = try ServerUICompositionJSON(data)
        let root = try parser.parse()
        guard case .object(var envelope) = root, case .object(var document) = root["document"], case .array(var library) = document["componentLibrary"],
              case .object(var entry) = library.first, case .object(var body) = entry["node"] else { Issue.record("fixture"); return }
        body["id"] = .string("root")
        let child: JSONValue = .object(["id": .string("local"), "type": .string("text"), "title": .string("Child"), "layout": .object(["span": .number(1)]),
            "props": .object(["value": .object(["type": .string("literal"), "value": .string("x")]), "style": .string("body"), "unavailableText": .string("Unavailable")])])
        // The follow's body is a state tile; a section wrapper permits the nested child while keeping the template root as the parent.
        let tile = body
        body["type"] = .string("section"); body["props"] = .object(["header": .string(""), "footer": .string(""), "style": .string("plain"), "density": .string("thin"), "hasGlyphs": .bool(false), "spacing": .object(["type": .string("token"), "name": .string("m")])])
        body["children"] = .array([.object(tile), child])
        entry["node"] = .object(body); entry["bindings"] = .array([.object(["param": .string("swipeFollow"), "nodeId": .string("root"), "field": .string("props/swipe/follow")])])
        // Keep the parent node's own ID separate from the section so its own value field remains bound.
        var parent = tile; parent["id"] = .string("local-parent"); body["children"] = .array([.object(parent), child])
        entry["node"] = .object(body)
        if case .array(var bindings) = entry["bindings"], case .object(var binding) = bindings.first {
            binding["nodeId"] = .string("local-parent"); bindings[0] = .object(binding); entry["bindings"] = .array(bindings)
        }
        library[0] = .object(entry); document["componentLibrary"] = .array(library)
        if case .array(var pages) = document["pages"], case .object(var page) = pages[2], case .array(var nodes) = page["components"],
           case .object(var reference) = nodes.first {
            reference["values"] = .object(["swipeFollow": .object(["targets": .array([.string("local"), .string("external")]), "mode": .string("scale"), "display": .string("mean")])])
            nodes[0] = .object(reference); page["components"] = .array(nodes); pages[2] = .object(page); document["pages"] = .array(pages)
        }
        envelope["document"] = .object(document)
        let expansion = ServerUIComponentExpansion(.object(envelope))
        let target = expansion.expanded["document"]?["pages"]?.array?[2]["components"]?.array?.first?["children"]?.array?.first?["props"]?["swipe"]?["follow"]?["targets"]?.array
        #expect(target?.compactMap(\.string) == ["parent~local", "external"])
    }
}
