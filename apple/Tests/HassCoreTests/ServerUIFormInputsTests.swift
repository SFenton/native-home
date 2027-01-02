import Foundation
import Testing
@testable import HassCore

struct ServerUIFormInputsTests {
    @Test func decimalGridEmitsCanonicalValues() {
        #expect(ServerUINumberGrid.valid(min: 0, max: 1, step: 0.1))
        #expect(ServerUINumberGrid.value(min: 0, step: 0.1, index: 3) == 0.3)
        #expect(!ServerUINumberGrid.valid(min: 0, max: 1, step: 0.00001))
        #expect(!ServerUINumberGrid.valid(min: 0, max: 1, step: 0.00009))
    }
    @Test func uploadIdentityIsSHA256AndNotTheFilename() async {
        let a = await ServerUIUploadPayload.make(id: "a", data: Data([1, 2, 3]), contentType: "application/pdf", filename: "one.pdf")
        let b = await ServerUIUploadPayload.make(id: "b", data: Data([1, 2, 3]), contentType: "application/pdf", filename: "two.pdf")
        #expect(a.identity == b.identity)
        #expect(a.identity.count == 64)
    }
    @Test func schedulePreservesUnknownProperties() {
        let value = JSONValue.object(["version": .number(1), "extra": .bool(true), "entries": .array([.object(["id": .string("one"), "days": .array([.string("monday")]), "time": .string("07:00"), "extra": .string("kept"), "values": .object(["level": .number(3)])])])])
        let document = ScheduleEntriesDocument.decode(value)
        #expect(document?.json(mode: "point", names: false, enabled: false)["extra"] == .bool(true))
        #expect(document?.json(mode: "point", names: false, enabled: false)["entries"]?.array?.first?["extra"] == .string("kept"))
    }
    @MainActor @Test func scheduleJSONCopyKeepsAndReplacesAtomically() async throws {
        let publication = try ServerUICompositionPublication.decode(ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent("accept/schedule-editor-v2-json.json")))
        guard case .scheduleEditor(var definition) = publication.document.pages[2].surface.components[0] else { return }
        definition.maxEntriesPerDay = 2
        let controller = GenericScheduleController(definition: definition, store: InMemoryHassScheduleStore())
        var source = JSONValue.object(["version": .number(1), "entries": .array([.object(["id": .string("one"), "days": .array([.string("monday")]), "time": .string("07:00")])])])
        var writes = 0
        controller.useJSON(source: { .value(source) }, save: { value in writes += 1; source = value })
        await controller.load()
        try await controller.copy(controller.rules, to: [.tuesday])
        #expect(writes == 1)
        #expect(controller.rules.count == 2)
        #expect(controller.rules[1].days == [.tuesday])
    }
}
