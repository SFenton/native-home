import Foundation
import Testing
@testable import HassCore

// MARK: - The capabilities the grammar ships

/// `sh.conditions@1`, `sh.app-state@1` and `sh.home-status-counts@1` are shipped, and a document declares exactly the ones it uses.
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct ServerUIOperandCapabilityTests {
    private func corpus(_ file: String) throws -> JSONValue {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent(ServerUIContractCorpusTests.corpusFile(file))
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    }

    private func decode(_ json: JSONValue) throws -> ServerUICompositionPublication {
        try ServerUICompositionPublication.decode(JSONEncoder().encode(json))
    }

    private func replacing(_ json: JSONValue, capabilities: [String]) -> JSONValue {
        guard case .object(var object) = json else { return json }
        object["capabilities"] = .array(capabilities.map(JSONValue.string))
        return .object(object)
    }

    @Test func theGrammarCapabilitiesAreShipped() {
        for id in ["sh.conditions@1", "sh.app-state@1", "sh.home-status-counts@1"] {
            #expect(ServerUIIngestedCapabilities.grammar.contains(id))
            #expect(ServerUICompositionPublication.supportedCapabilities.contains(id))
        }
    }

    @Test func aDocumentThatComparesDeclaresConditionsAndAppState() throws {
        let document = try corpus("accept/app-state-condition.json")
        let publication = try decode(document)
        #expect(publication.capabilities.contains("sh.conditions@1") && publication.capabilities.contains("sh.app-state@1"))
        guard case .array(let declared)? = document["capabilities"] else { return }
        let without = declared.compactMap(\.string).filter { $0 != "sh.conditions@1" }
        #expect(throws: ServerUICompositionError.self) { try decode(replacing(document, capabilities: without)) }
        do { _ = try decode(replacing(document, capabilities: without)) } catch let error as ServerUICompositionError {
            #expect(error.code == .capabilityManifestMismatch)
        }
    }

    @Test func anAppStateSourceNeedsItsCapabilityEvenWhenNothingReadsIt() throws {
        let document = try corpus("accept/app-state-window.json")
        guard case .array(let declared)? = document["capabilities"] else { return }
        let without = declared.compactMap(\.string).filter { $0 != "sh.app-state@1" }
        do { _ = try decode(replacing(document, capabilities: without)); Issue.record("must be refused") } catch let error as ServerUICompositionError {
            #expect(error.code == .capabilityManifestMismatch)
        }
    }

    @Test func aReadOfAHomeStatusCountNeedsItsCapabilityAndAKindOfNumber() throws {
        // The corpus case reads `count` as text: the Studio's first issue is a binding type at `/as`.
        let wrong = try corpus("reject/home-status-counts-wrong-kind.json")
        do { _ = try decode(wrong); Issue.record("must be refused") } catch let error as ServerUICompositionError {
            #expect(error.code == .bindingType && error.pointer.hasSuffix("/left/as"))
        }
    }

    @Test func currentWeatherTextRequiresItsReadCapabilityAndAClosedField() throws {
        let json = try corpus("reject/pending-weather-current-text.json")
        let publication = try decode(json)
        #expect(publication.document.forecastSourcesBySurface.isEmpty)
        let capability = "sh.weather-current-reads@1"
        #expect(publication.capabilities.contains(capability))
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
            try decode(replacing(json, capabilities: publication.capabilities.filter { $0 != capability }))
        }
        let wire = ServerUICompositionJSON.canonical(json).replacingOccurrences(of: "\"degreeText\"", with: "\"forecast\"")
        #expect(throws: ServerUICompositionError(.invalidReference, "/document/pages/2/components/0/props/value/from/path")) {
            try ServerUICompositionPublication.decode(Data(wire.utf8))
        }
    }

    @Test func forecastTextAndRulesHoldOneSurfaceLeaseAndRequireTheirOwnCapability() throws {
        let json = try corpus("reject/pending-weather-forecast-hero.json")
        let publication = try decode(json)
        #expect(publication.document.forecastSourcesBySurface == ["page-echo": ["weather-demo"]])
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
            try decode(replacing(json, capabilities: publication.capabilities.filter { $0 != "sh.weather-forecast-reads@1" }))
        }
        let wrongType = ServerUICompositionJSON.canonical(json).replacingOccurrences(of: "\"todayRangeText\"", with: "\"todayHigh\"")
        #expect(throws: ServerUICompositionError(.bindingType, "/document/pages/2/components/0/children/0/children/2/props/value/as")) {
            try ServerUICompositionPublication.decode(Data(wrongType.utf8))
        }
    }

    @Test func briefingRecordsAndReadsShareOneSurfaceLeaseAndRejectTheWrongProviderOrItem() throws {
        let json = try corpus("reject/pending-weather-briefing-repeat.json")
        let publication = try decode(json)
        let capability = "sh.weather-briefing-reads@1"
        #expect(publication.document.forecastSourcesBySurface == ["page-echo": ["weather-demo"]])
        #expect(publication.capabilities.contains(capability))
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
            try decode(replacing(json, capabilities: publication.capabilities.filter { $0 != capability }))
        }
        let repeatPath = "/document/pages/2/components/0/children/0/children/1"
        let wrongSource = try corpus("reject/weather-briefing-wrong-provider.json")
        #expect(throws: ServerUICompositionError(.bindingType, repeatPath + "/props/providerId")) { try decode(wrongSource) }
        let wrongItem = try corpus("reject/weather-briefing-unknown-item.json")
        #expect(throws: ServerUICompositionError(.invalidReference, repeatPath + "/children/0/children/1/props/value/value/path")) {
            try decode(wrongItem)
        }
    }

    @Test func aStandaloneBriefingRepeatRequestsForecastsWithoutScalarWeatherReads() throws {
        let fixture = try corpus("reject/pending-weather-briefing-repeat.json")
        guard case .object(var envelope) = fixture, case .object(var document) = envelope["document"],
              var pages = document["pages"]?.array, let index = pages.firstIndex(where: { $0["id"]?.string == "page-echo" }),
              case .object(var page) = pages[index],
              let repeatNode = page["components"]?.array?.first?["children"]?.array?.first?["children"]?.array?.last else {
            Issue.record("Expected the Weather Briefing corpus fixture")
            return
        }
        page["components"] = .array([repeatNode])
        pages[index] = .object(page)
        document["pages"] = .array(pages)
        envelope["document"] = .object(document)
        let removed = ["sh.section-title@1", "sh.symbol-part@1", "sh.visible-when@1", "sh.weather-forecast-reads@1"]
        let declared = try #require(fixture["capabilities"]?.array)
        let capabilities = declared.compactMap(\.string).filter { !removed.contains($0) }
        let publication = try decode(replacing(.object(envelope), capabilities: capabilities))
        #expect(publication.document.forecastSourcesBySurface == ["page-echo": ["weather-demo"]])
    }

    @Test func hourlyRepeatUsesOnlyItsClosedWeatherRecordSetAndRegistersSurfaceDemand() throws {
        let json = try corpus("reject/pending-weather-hourly-repeat.json")
        let publication = try decode(json)
        let capability = "sh.weather-hourly-records@1"
        #expect(publication.document.forecastSourcesBySurface == ["page-echo": ["weather-demo"]])
        #expect(publication.capabilities.filter { $0.hasPrefix("sh.weather-") } == [capability])
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
            try decode(replacing(json, capabilities: publication.capabilities.filter { $0 != capability }))
        }
        let repeatPath = "/document/pages/2/components/0"
        let wrongSource = try corpus("reject/weather-hourly-wrong-provider.json")
        #expect(throws: ServerUICompositionError(.bindingType, repeatPath + "/props/providerId")) { try decode(wrongSource) }
        let wrongItem = try corpus("reject/weather-hourly-unknown-item.json")
        #expect(throws: ServerUICompositionError(.invalidReference, repeatPath + "/children/0/children/0/props/value/value/path")) {
            try decode(wrongItem)
        }
    }

    @Test func summaryReadsAcquireForecastDemandOnlyForForecastFields() throws {
        let current = try decode(corpus("reject/pending-weather-summary-current.json"))
        let forecast = try decode(corpus("reject/pending-weather-summary-forecast.json"))
        let capability = "sh.weather-summary-reads@1"
        #expect(current.capabilities.filter { $0.hasPrefix("sh.weather-") } == [capability])
        #expect(forecast.capabilities.filter { $0.hasPrefix("sh.weather-") } == [capability])
        #expect(current.document.forecastSourcesBySurface.isEmpty)
        #expect(forecast.document.forecastSourcesBySurface == ["page-echo": ["weather-demo"]])
        let unknown = try corpus("reject/weather-summary-unknown-field.json")
        #expect(throws: ServerUICompositionError(.invalidReference, "/document/pages/2/components/0/props/value/from/path")) { try decode(unknown) }
        let undeclared = try corpus("reject/weather-summary-undeclared.json")
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) { try decode(undeclared) }
    }

    @Test func repeatPagingOptionsRequireTheDeclaredCapabilityAndEnabledButtons() throws {
        let publication = try decode(corpus("reject/pending-repeat-paging-options-window-edges.json"))
        #expect(publication.capabilities.contains("sh.repeat-paging-options@1"))
        let ordinary = try decode(corpus("accept/repeat-paging-full.json"))
        #expect(!ordinary.capabilities.contains("sh.repeat-paging-options@1"))
        let undeclared = try corpus("reject/repeat-paging-options-undeclared.json")
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) { try decode(undeclared) }
        let disabled = try corpus("reject/repeat-paging-options-buttons-off.json")
        #expect(throws: ServerUICompositionError(.invalidCombination, "/document/pages/2/components/0/props/paging/buttonPlacement")) {
            try decode(disabled)
        }
    }

    @Test func repeatPresentationDecodesOnlyWhenDeclaredAndWithinBounds() throws {
        let publication = try decode(corpus("reject/pending-repeat-presentation-states.json"))
        guard case .repeatNode(let configured)? = publication.document.pages[2].surface.components.first else {
            Issue.record("expected a Repeat"); return
        }
        #expect(configured.presentation == ServerUIRepeat.Presentation(placeholder: .decorative, cellMinHeight: 80, messageMinHeight: 72,
                                                                      messageStyle: .leadingFootnote, stale: .hidden))
        let ordinary = try decode(corpus("accept/repeat-placeholder.json"))
        #expect(!ordinary.capabilities.contains("sh.repeat-presentation@1"))
        let undeclared = try corpus("reject/repeat-presentation-undeclared.json")
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) { try decode(undeclared) }
        let tall = try corpus("reject/repeat-presentation-cell-height-over-limit.json")
        #expect(throws: ServerUICompositionError(.limitExceeded, "/document/pages/2/components/0/props/cellMinHeight")) { try decode(tall) }
    }
}
