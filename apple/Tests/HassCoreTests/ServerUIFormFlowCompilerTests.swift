import Foundation
import HassTestSupport
import Testing
@testable import HassCore

// MARK: - Form-flow contract corpus

@Suite(.timeLimit(.minutes(2)))
@MainActor
struct ServerUIFormFlowCompilerTests {
    private nonisolated static let accepting = Set(ServerUICompositionPublication.supportedCapabilities)
        .union(["sh.form-flow@1", "sh.barcode-scanner@1", "sh.photo-capture@1"])
    private nonisolated static let files = ServerUIContractCorpusTests.cases.filter {
        let name = URL(fileURLWithPath: $0.file).lastPathComponent
        return name.hasPrefix("pending-form-flow-") || name.hasPrefix("pending-barcode-scanner-")
            || name.hasPrefix("pending-photo-capture-") || name.hasPrefix("form-flow-")
            || name.hasPrefix("barcode-scanner-") || name.hasPrefix("photo-capture-")
    }
    private nonisolated static let accepts = files.filter { $0.pending == true && $0.studioIssue == nil }
    private nonisolated static let rejects = files.filter { !($0.pending == true && $0.studioIssue == nil) }

    @Test(arguments: accepts)
    func pendingFlowDocumentCompiles(_ item: ServerUIContractCorpusTests.Case) throws {
        let bytes = try corpusBytes(item.file)
        let publication = try HouseConfigSource.$scoped.withValue(ServerUIContractCorpusTests.house(for: item)) {
            try ServerUICompositionCompiler.decode(bytes, accepting: Self.accepting)
        }
        let surfaces = publication.document.pages.map(\.surface)
            + publication.document.modals.map(\.surface)
            + publication.document.levels.map(\.surface)
        let forms = surfaces.flatMap(\.components)
            .compactMap { component -> ServerUICompositionDocument.Form? in
                if case .form(let form) = component { form } else { nil }
            }
        guard let form = forms.first(where: { $0.flow != nil }) else {
            Issue.record("\(item.file) has no compiled form flow")
            return
        }
        #expect(form.providerId == "form-flow:\(form.node.id)")
        #expect(form.saveLabel.isEmpty)
        #expect(form.selectionOnly == false)
    }

    @Test(arguments: rejects)
    func refusalMatchesStudio(_ item: ServerUIContractCorpusTests.Case) throws {
        guard let expected = item.studioIssue ?? item.issue else {
            Issue.record("\(item.file) has no expected Studio issue")
            return
        }
        let bytes = try corpusBytes(item.file)
        let result: Result<ServerUICompositionPublication, any Error> = HouseConfigSource.$scoped.withValue(
            ServerUIContractCorpusTests.house(for: item)
        ) {
            Result { try ServerUICompositionCompiler.decode(bytes, accepting: Self.accepting) }
        }
        guard case .failure(let error) = result else {
            Issue.record("\(item.file) must be rejected")
            return
        }
        let thrown = try #require(error as? ServerUICompositionError, "\(item.file) threw \(error)")
        #expect(ServerUIContractCorpusTests.Case.Issue(
            code: thrown.code.rawValue, pointer: thrown.pointer, capability: thrown.capability
        ) == expected, "\(item.file) threw \(thrown); expected \(expected)")
    }

    @Test func valueModelIsEquatable() {
        let label = ServerUIOperand.literal(.string("Next"))
        let action = ServerUIFormFlow.StepAction(label: label, actions: [.submit], enabledWhen: nil)
        let flow = ServerUIFormFlow(
            title: nil,
            subtitle: nil,
            draft: [.init(key: "name", kind: .text)],
            steps: [.init(id: "one", title: nil, instructions: [], groups: [
                .init(id: "main", title: nil, footer: nil, visibleWhen: nil, fields: [
                    .init(id: "name", key: "name", label: "Name", control: .text,
                          placeholder: nil, required: true, visibleWhen: nil, enabledWhen: nil)
                ])
            ], primary: action, secondary: nil, onEnter: [])],
            operations: [],
            submit: .init(operation: "submit", ensure: [], requires: nil, requiresText: nil,
                          done: .init(mode: .dismiss, title: label, message: nil), refresh: []),
            exit: nil,
            unavailableText: nil
        )
        #expect(flow == flow)
        #expect(flow.draft.first?.kind == .text)
    }

    @Test func parserScopesFlowExpressions() {
        let draft: JSONValue = .object([
            "type": .string("read"),
            "from": .object(["type": .string("draft"), "key": .string("name")]),
            "as": .string("string"),
            "missing": .string("unavailable")
        ])
        var outside = ServerUIExpressionParser()
        _ = outside.operand(draft, at: "/value")
        #expect(outside.issues.contains(.init(.invalidCombination, "/value/from")))

        var flow = ServerUIExpressionParser(formFlow: true, formFlowCapture: true)
        #expect(flow.operand(draft, at: "/value") == .draft(key: "name", as: .string))
        #expect(flow.issues.isEmpty)

        var initial = ServerUIExpressionParser(formFlow: true, formFlowInitial: true)
        _ = initial.operand(draft, at: "/initial")
        #expect(initial.issues.contains(.init(.invalidCombination, "/initial")))

        for (json, pointer) in [
            (.object(["type": .string("item"), "path": .array([])]), "/item"),
            (.object(["type": .string("index")]), "/index"),
            (.object(["type": .string("control")]), "/control"),
            (.object(["type": .string("clock"), "part": .string("now-second")]), "/clock")
        ] as [(JSONValue, String)] {
            var parser = ServerUIExpressionParser(formFlow: true)
            _ = parser.operand(json, at: pointer)
            #expect(parser.issues.contains(.init(.invalidCombination, pointer)))
        }
    }

    @Test func flowOperandsAndPredicatesReturnUnavailableWithoutFlow() {
        let reading = EmptyFormFlowReading()
        #expect(ServerUIOperand.draft(key: "name", as: .string).evaluate(reading) == .unavailable)
        #expect(ServerUIOperand.result(operation: "save", path: ["id"], as: .string).evaluate(reading) == .unavailable)
        #expect(ServerUIOperand.input(as: .string).evaluate(reading) == .unavailable)
        #expect(ServerUIOperand.step(.number).evaluate(reading) == .unavailable)
        #expect(ServerUIPredicate.touched("name").evaluate(reading) == .unknown)
        #expect(ServerUIPredicate.operation("save", [.running]).evaluate(reading) == .unknown)
    }

    @Test func dataFlowTypingRejectsFormExpressions() {
        let scope = ServerUIFlowTyping.Scope(item: nil, parameters: [:], allowsRead: false, allowsViewer: false)
        var facts = ServerUIFlowTyping.Facts()
        var operandBudget = ServerUIFlowTyping.Budget()
        _ = ServerUIFlowTyping.type(.draft(key: "name", as: .string), scope, at: "/operand", &facts, budget: &operandBudget)
        var counter = ServerUIFlowTyping.Counter()
        ServerUIFlowTyping.typeWhere(.touched("name"), scope, at: "/predicate", &facts, counter: &counter)
        #expect(facts.issues.map(\.code).allSatisfy { $0 == .invalidCombination })
        #expect(facts.issues.map(\.pointer).contains("/operand"))
        #expect(facts.issues.map(\.pointer).contains("/predicate"))
    }

    private func corpusBytes(_ file: String) throws -> Data {
        try Data(contentsOf: ServerUIContractCorpusTests.directory.appendingPathComponent(file))
    }
}

private struct EmptyFormFlowReading: ServerUIReading {
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
    var viewer: ServerUIViewer? { nil }
}
