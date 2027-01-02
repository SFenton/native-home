import Foundation
import Testing
@testable import HassCore

// MARK: - Dial control corpus

/// `sh.dial-control@1` publication cases, including the shared manifest's accepted documents.
@Suite(.timeLimit(.minutes(2)))
@MainActor
struct ServerUIDialControlTests {
    private struct Envelope: Decodable { let capabilities: [String] }
    private struct FixtureError: Error {}

    nonisolated static let cases = ServerUILayoutCorpusTests.allCases { $0.hasPrefix("dialctl-") }

    @Test func theCompleteContractHasEveryDialControlCase() {
        #expect(Self.cases.count == 87)
    }

    @Test func contextualCaptionUsesTheDisplayedTupleAndLocale() throws {
        let json = try fixture("dialctl-caption-context.json")
        let publication = try decode(json)
        guard case let .dialControl(control) = try #require(publication.document.pages[2].surface.components.first),
              case let .stopperValues(caption)? = control.center.caption else { throw FixtureError() }
        let context = try #require(caption.context)
        let locale = Locale(identifier: "fr_FR")
        let single = caption.text(values: [64], unit: "°F", fractionDigits: 1, locale: locale)
        let range = caption.text(values: [68.5, 76], unit: "°F", fractionDigits: 1, locale: locale)
        #expect(caption.icon?.name == "thermometer.medium")
        #expect(single == "64,0°F")
        #expect(range == "68,5 · 76,0")
        #expect(context.value(caption: single) == "set to 64,0°F")
        #expect(context.value(caption: range) == "set to 68,5 · 76,0")
        #expect(context.value(caption: caption.text(values: [], unit: "°F", fractionDigits: 1, locale: locale)) == nil)
        let current = ServerUIDialControl.Center.StopperCaption.number(72, fractionDigits: 1, compact: true, locale: locale)
        #expect(context.label(name: "Demo dial", top: "Idle", currentText: current + "°F") == "Demo dial, Idle, currently 72°F")
        #expect(context.label(name: "Demo dial", top: nil, currentText: nil) == "Demo dial, current temperature unknown")

        let old = try removeCapabilities(["sh.dial-caption-context@1"], from: json)
        let error = #expect(throws: ServerUICompositionError.self) { try decode(old) }
        #expect(error?.code == .capabilityManifestMismatch && error?.pointer == "/capabilities")
    }

    @Test func aTypedDialCannotBePublishedWithoutItsCapability() throws {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent("accept/dialctl-typed-temperature.json")
        let json = try JSONDecoder().decode(JSONValue.self, from: ServerUIContractCorpusTests.data( url))
        guard case .object(var envelope) = json else {
            Issue.record("Expected a publication envelope")
            return
        }
        let capabilities = try #require(envelope["capabilities"]?.array)
        envelope["capabilities"] = .array(capabilities.filter { $0.string != "sh.dial-temperature-command@1" })
        let bytes = try JSONEncoder().encode(JSONValue.object(envelope))
        let error = #expect(throws: ServerUICompositionError.self) {
            try HouseConfigSource.$scoped.withValue(Self.demoHouse) { try ServerUICompositionPublication.decode(bytes) }
        }
        #expect(error?.code == .capabilityManifestMismatch && error?.pointer == "/capabilities")
    }

    @Test func systemSecondaryCompilesInAConditionalDialInk() throws {
        var json = try fixture("dialctl-ruled-ink.json")
        json = try changing(json, path: "/document/pages/2/components/0/props/stoppers/0/ink/otherwise",
                             to: .object(["type": .string("system-ink"), "role": .string("secondary")]))
        json = try addCapabilities(["sh.dial-system-ink@1"], to: json)
        let publication = try decode(json)
        let component = try #require(publication.document.pages[2].surface.components.first)
        guard case .dialControl(let control) = component else { throw FixtureError() }
        guard case .system(.secondary) = control.stoppers[0].ink.value else {
            Issue.record("Expected a secondary system ink")
            return
        }
        #expect(control.stoppers[0].ink.cases.count == 1)
    }

    @Test func systemInkNeedsItsOwnCapabilityAndRefusesAnotherRole() throws {
        var json = try fixture("dialctl-ruled-ink.json")
        json = try changing(json, path: "/document/pages/2/components/0/props/stoppers/0/ink/cases/0/then",
                             to: .object(["type": .string("system-ink"), "role": .string("secondary")]))
        json = try removeCapabilities(["sh.dial-system-ink@1"], from: json)
        let missing = #expect(throws: ServerUICompositionError.self) { try decode(json) }
        #expect(missing?.code == .capabilityManifestMismatch && missing?.pointer == "/capabilities")

        json = try addCapabilities(["sh.dial-system-ink@1"], to: json)
        json = try changing(json, path: "/document/pages/2/components/0/props/stoppers/0/ink/cases/0/then/role",
                             to: .string("primary"))
        let invalid = #expect(throws: ServerUICompositionError.self) { try decode(json) }
        #expect(invalid?.code == .unknownVariant)
        #expect(invalid?.pointer == "/document/pages/2/components/0/props/stoppers/0/ink")
    }

    @Test func systemInkIsOnlyDialRuledInkAndLiteralPayloadsAreIgnoredByTheScan() throws {
        var outside = try fixture("dialctl-ruled-ink.json")
        outside = try changing(outside, path: "/document/pages/2/components/0/props/stoppers/0/ink/otherwise",
                                to: .object(["type": .string("solid-rgb"), "red": .number(44),
                                             "green": .number(142), "blue": .number(152)]))
        outside = try changing(outside, path: "/document/pages/2/components/0/props/bands",
                                to: .array([.object([
                                    "from": .number(60), "to": .number(70),
                                    "ink": .object(["type": .string("system-ink"), "role": .string("secondary")])
                                ])]))
        outside = try addCapabilities(["sh.dial-system-ink@1"], to: outside)
        let refused = #expect(throws: ServerUICompositionError.self) { try decode(outside) }
        #expect(refused?.code == .unknownVariant)
        #expect(refused?.pointer == "/document/pages/2/components/0/props/bands/0/ink/type")

        var literal = try fixture("dialctl-ruled-ink.json")
        literal = try changing(literal, path: "/document/pages/2/components/0/props/stoppers/0/ink/otherwise",
                                to: .object(["type": .string("solid-rgb"), "red": .number(44),
                                             "green": .number(142), "blue": .number(152)]))
        literal = try removeCapabilities(["sh.dial-system-ink@1"], from: literal)
        literal = try changing(
            literal, path: "/document/pages/2/components/0/action/data/fields/metadata",
            to: .object([
                "type": .string("literal"),
                "value": .object(["type": .string("system-ink"), "role": .string("secondary")])
            ]))
        let publication = try decode(literal)
        #expect(!publication.capabilities.contains("sh.dial-system-ink@1"))
    }

    @Test(arguments: cases)
    func compilesAsTheStudioCompilesIt(_ item: ServerUILayoutCorpusTests.Case) throws {
        let bytes = try ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent(item.file))
        let declared = try JSONDecoder().decode(Envelope.self, from: bytes).capabilities
        let shipped = Set(ServerUICompositionPublication.supportedCapabilities)
        let result: Result<ServerUICompositionPublication, any Error> = HouseConfigSource.$scoped.withValue(Self.demoHouse) {
            Result { try ServerUICompositionPublication.decode(bytes) }
        }
        if let waiting = declared.first(where: { !shipped.contains($0) }) {
            guard case .failure(let error) = result, let thrown = error as? ServerUICompositionError else {
                Issue.record("\(item.file) must be refused for \(waiting)")
                return
            }
            #expect(thrown.code == .unsupportedCapability && thrown.capability == waiting, "\(item.file) threw \(thrown)")
            return
        }
        let expected = item.studioIssue ?? (item.pending == true ? nil : item.issue)
        guard let expected else {
            if case .failure(let error) = result { Issue.record("\(item.file) must decode, got \(error)") }
            return
        }
        guard case .failure(let error) = result, let thrown = error as? ServerUICompositionError else {
            Issue.record("\(item.file) must be rejected")
            return
        }
        #expect(ServerUIContractCorpusTests.Case.Issue(
            code: thrown.code.rawValue, pointer: thrown.pointer, capability: thrown.capability) == expected,
                "\(item.file) threw \(thrown)")
    }

    private static var demoHouse: HouseConfigSource {
        let source = HouseConfigSource()
        source.set(DemoHouse.config)
        return source
    }

    private func fixture(_ file: String) throws -> JSONValue {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent("accept/\(file)")
        return try JSONDecoder().decode(JSONValue.self, from: ServerUIContractCorpusTests.data( url))
    }

    private func decode(_ json: JSONValue) throws -> ServerUICompositionPublication {
        try HouseConfigSource.$scoped.withValue(Self.demoHouse) {
            try ServerUICompositionPublication.decode(JSONEncoder().encode(json))
        }
    }

    private func addCapabilities(_ additions: [String], to json: JSONValue) throws -> JSONValue {
        let names = try #require(json["capabilities"]?.array).compactMap(\.string)
        return try changing(json, path: "/capabilities",
                            to: .array(Set(names + additions).sorted().map(JSONValue.string)))
    }

    private func removeCapabilities(_ removals: [String], from json: JSONValue) throws -> JSONValue {
        let names = try #require(json["capabilities"]?.array).compactMap(\.string)
        return try changing(json, path: "/capabilities",
                            to: .array(names.filter { !removals.contains($0) }.sorted().map(JSONValue.string)))
    }

    private func changing(_ value: JSONValue, path: String, to replacement: JSONValue?) throws -> JSONValue {
        let segments = path.split(separator: "/").map(String.init)
        func replace(_ value: JSONValue, _ depth: Int) throws -> JSONValue {
            switch value {
            case .object(var object):
                let key = segments[depth]
                if depth == segments.count - 1 {
                    object[key] = replacement
                } else {
                    object[key] = try replace(try #require(object[key]), depth + 1)
                }
                return .object(object)
            case .array(var array):
                let index = try #require(Int(segments[depth]))
                if depth == segments.count - 1 {
                    if let replacement { array[index] = replacement } else { array.remove(at: index) }
                } else {
                    array[index] = try replace(array[index], depth + 1)
                }
                return .array(array)
            default:
                throw FixtureError()
            }
        }
        return try replace(value, 0)
    }
}
