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
    private nonisolated static let accepts = files.filter { $0.outcome == "accept" || ($0.pending == true && $0.studioIssue == nil) }
    private nonisolated static let rejects = files.filter { $0.outcome != "accept" && !($0.pending == true && $0.studioIssue == nil) }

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

    @Test func viewerOnlyPredicateRequiresConditionsCapability() throws {
        let file = "reject/pending-form-flow-minimal.json"
        let fixture = try changingForm(in: file) { _, props in
            try mutateFlow(&props) { flow in
                try mutateOperation(&flow, at: 0) { operation in
                    operation["when"] = .object(["type": .string("viewer"), "isAdmin": .bool(true)])
                }
            }
        }
        #expect(throws: ServerUICompositionError(.capabilityManifestMismatch, "/capabilities")) {
            try decode(fixture, from: file)
        }

        var root = try #require(dictionary(fixture))
        addCapability("sh.conditions@1", to: &root)
        _ = try decode(.object(root), from: file)
    }

    @Test func capturePredicateReadsInputOnlyForCaptureOperations() throws {
        let file = "reject/pending-photo-capture-basic.json"
        func fixture(captureRuns: Bool) throws -> JSONValue {
            try changingForm(in: file) { root, props in
                addCapability("sh.conditions@1", to: &root)
                try mutateFlow(&props) { flow in
                    try mutateOperation(&flow, at: 0) { operation in
                        var data = try #require(operation["data"]?.array)
                        var entry = try #require(dictionary(data[0]))
                        entry["when"] = .object([
                            "type": .string("exists"),
                            "value": inputRead
                        ])
                        entry["value"] = .object(["type": .string("literal"), "value": .string("capture")])
                        data[0] = .object(entry)
                        operation["data"] = .array(data)
                    }
                    if !captureRuns {
                        var steps = try #require(flow["steps"]?.array)
                        var step = try #require(dictionary(steps[0]))
                        var groups = try #require(step["groups"]?.array)
                        var group = try #require(dictionary(groups[0]))
                        var fields = try #require(group["fields"]?.array)
                        var field = try #require(dictionary(fields[1]))
                        var capture = try #require(dictionary(field["capture"]))
                        capture["onCapture"] = .array([.object(["type": .string("submit")])])
                        field["capture"] = .object(capture)
                        fields[1] = .object(field)
                        group["fields"] = .array(fields)
                        groups[0] = .object(group)
                        step["groups"] = .array(groups)
                        steps[0] = .object(step)
                        flow["steps"] = .array(steps)
                    }
                }
            }
        }

        _ = try decode(fixture(captureRuns: true), from: file)
        #expect(throws: ServerUICompositionError(.invalidCombination,
            "/document/pages/2/components/0/props/flow/operations/0/data/0/when/value/from")) {
            try decode(fixture(captureRuns: false), from: file)
        }
    }

    @Test func noteValueReferencesAreChecked() throws {
        let file = "reject/pending-form-flow-minimal.json"
        let fixture = try changingForm(in: file) { _, props in
            try mutateFlow(&props) { flow in
                var steps = try #require(flow["steps"]?.array)
                var step = try #require(dictionary(steps[0]))
                var groups = try #require(step["groups"]?.array)
                var group = try #require(dictionary(groups[0]))
                var fields = try #require(group["fields"]?.array)
                fields.append(.object([
                    "id": .string("note"), "label": .string("Note"), "control": .string("note"),
                    "value": draftRead("missing")
                ]))
                group["fields"] = .array(fields)
                groups[0] = .object(group)
                step["groups"] = .array(groups)
                steps[0] = .object(step)
                flow["steps"] = .array(steps)
            }
        }
        #expect(throws: ServerUICompositionError(.invalidReference,
            "/document/pages/2/components/0/props/flow/steps/0/groups/0/fields/1/value/from/key")) {
            try decode(fixture, from: file)
        }
    }

    @Test func listItemReferencesUseItemsPointer() throws {
        let file = "reject/pending-form-flow-minimal.json"
        let fixture = try changingForm(in: file) { _, props in
            try mutateFlow(&props) { flow in
                try mutateOperation(&flow, at: 0) { operation in
                    var data = try #require(operation["data"]?.array)
                    var entry = try #require(dictionary(data[0]))
                    entry["value"] = .object(["type": .string("list"), "items": .array([draftRead("missing")])])
                    data[0] = .object(entry)
                    operation["data"] = .array(data)
                }
            }
        }
        #expect(throws: ServerUICompositionError(.invalidReference,
            "/document/pages/2/components/0/props/flow/operations/0/data/0/value/items/0/from/key")) {
            try decode(fixture, from: file)
        }
    }

    @Test func servicePatternMatchesStudio() throws {
        let file = "reject/pending-form-flow-minimal.json"
        let fixture = try changingForm(in: file) { _, props in
            try mutateFlow(&props) { flow in
                try mutateOperation(&flow, at: 0) { operation in
                    operation["service"] = .string(String(repeating: "1", count: 200) + ".save")
                }
            }
        }
        _ = try decode(fixture, from: file)
    }

    @Test(arguments: ["barcode-scanner", "photo-capture"])
    func providerFlowControlEmitsOnlyInvalidCombination(_ control: String) throws {
        let file = "accept/form-presentation-all.json"
        let fixture = try changingForm(in: file) { _, props in
            var fields = try #require(props["fields"]?.array)
            var field = try #require(dictionary(fields[0]))
            field["control"] = .string(control)
            fields[0] = .object(field)
            props["fields"] = .array(fields)
        }
        let pointer = "/document/pages/2/components/0/props/fields/0/control"
        let found = ServerUICompositionShape.issues(of: fixture, against: ServerUICompositionShape.publication)
            .filter { $0.pointer == pointer }
        #expect(found.count == 1)
        #expect(found.first == ServerUICompositionError(.invalidCombination, pointer))
    }

    @Test func nonFlowReadDiagnosticsKeepLegacyCodesAndOrder() {
        let makeRead: (JSONValue, JSONValue) -> JSONValue = { from, kind in
            .object([
                "type": .string("read"), "from": from, "as": kind, "missing": .string("unavailable")
            ])
        }

        var nonObject = ServerUIExpressionParser()
        _ = nonObject.operand(makeRead(.string("bad"), .string("string")), at: "/value")
        #expect(nonObject.issues == [.init(.invalidValue, "/value/from")])

        var malformed = ServerUIExpressionParser()
        let from: JSONValue = .object([
            "type": .number(1), "sourceId": .string("source-demo"), "path": .array([.string("state")])
        ])
        _ = malformed.operand(makeRead(from, .number(1)), at: "/value")
        #expect(malformed.issues == [
            .init(.unknownVariant, "/value/from/type"),
            .init(.unknownVariant, "/value/as")
        ])

        var input = ServerUIExpressionParser()
        _ = input.operand(makeRead(.object(["type": .string("input")]), .string("string")), at: "/value")
        #expect(input.issues == [.init(.invalidCombination, "/value/from")])
    }

    @Test func expressionIssuesDoNotHideEarlierSemanticIssue() throws {
        let file = "reject/pending-photo-capture-basic.json"
        let fixture = try changingForm(in: file) { root, props in
            addCapability("sh.conditions@1", to: &root)
            try mutateFlow(&props) { flow in
                var draft = try #require(flow["draft"]?.array)
                var entry = try #require(dictionary(draft[0]))
                entry["initial"] = .object([
                    "type": .string("read"),
                    "from": .object([
                        "type": .string("source"), "sourceId": .string("missing-source"),
                        "path": .array([.string("state")])
                    ]),
                    "as": .string("string"), "missing": .string("unavailable")
                ])
                draft[0] = .object(entry)
                flow["draft"] = .array(draft)
                try mutateOperation(&flow, at: 0) { operation in
                    var data = try #require(operation["data"]?.array)
                    var item = try #require(dictionary(data[0]))
                    item["when"] = .object(["type": .string("exists"), "value": inputRead])
                    data[0] = .object(item)
                    operation["data"] = .array(data)
                }
                var steps = try #require(flow["steps"]?.array)
                var step = try #require(dictionary(steps[0]))
                var groups = try #require(step["groups"]?.array)
                var group = try #require(dictionary(groups[0]))
                var fields = try #require(group["fields"]?.array)
                var field = try #require(dictionary(fields[1]))
                var capture = try #require(dictionary(field["capture"]))
                capture["onCapture"] = .array([.object(["type": .string("submit")])])
                field["capture"] = .object(capture)
                fields[1] = .object(field)
                group["fields"] = .array(fields)
                groups[0] = .object(group)
                step["groups"] = .array(groups)
                steps[0] = .object(step)
                flow["steps"] = .array(steps)
            }
        }
        #expect(throws: ServerUICompositionError(.invalidReference,
            "/document/pages/2/components/0/props/flow/draft/0/initial/from/sourceId")) {
            try decode(fixture, from: file)
        }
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

    @Test func publicationRejectsNullLiteralInFormFlow() throws {
        let file = "reject/pending-form-flow-minimal.json"
        let fixture = try changingForm(in: file) { _, props in
            try mutateFlow(&props) { flow in
                try mutateOperation(&flow, at: 0) { operation in
                    operation["failureText"] = .object([
                        "type": .string("literal"), "value": .null
                    ])
                }
            }
        }
        #expect(throws: ServerUICompositionError(
            .invalidValue,
            "/document/pages/2/components/0/props/flow/operations/0/failureText/value"
        )) {
            try decode(fixture, from: file)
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

    @Test func shapePassDefersFlowContextExpressionRejectionsToCompiler() throws {
        let base = "reject/pending-form-flow-minimal.json"
        let duplicateAndIndex = try changingForm(in: base) { root, props in
            addCapability("sh.repeat@1", to: &root)
            addCapability("sh.operands@1", to: &root)
            try mutateFlow(&props) { flow in
                var draft = try #require(flow["draft"]?.array)
                draft.append(draft[0])
                flow["draft"] = .array(draft)
                try mutateOperation(&flow, at: 0) { op in
                    op["target"] = .object(["type": .string("index")])
                }
            }
        }
        let err1 = #expect(throws: ServerUICompositionError.self) { _ = try decode(duplicateAndIndex, from: base) }
        #expect(err1?.code == .duplicateID)
        #expect(err1?.pointer == "/document/pages/2/components/0/props/flow/draft/1/key")

        let duplicateAndNowSecond = try changingForm(in: base) { root, props in
            addCapability("sh.countdown@1", to: &root)
            addCapability("sh.pipeline-operands@1", to: &root)
            addCapability("sh.operands@1", to: &root)
            try mutateFlow(&props) { flow in
                var draft = try #require(flow["draft"]?.array)
                draft.append(draft[0])
                flow["draft"] = .array(draft)
                try mutateOperation(&flow, at: 0) { op in
                    op["data"] = .array([.object([
                        "key": .string("ts"),
                        "value": .object(["type": .string("clock"), "part": .string("now-second")])
                    ])])
                }
            }
        }
        let err2 = #expect(throws: ServerUICompositionError.self) { _ = try decode(duplicateAndNowSecond, from: base) }
        #expect(err2?.code == .duplicateID)
        #expect(err2?.pointer == "/document/pages/2/components/0/props/flow/draft/1/key")

        let budgetAndIndex = try changingForm(in: base) { root, props in
            addCapability("sh.repeat@1", to: &root)
            addCapability("sh.operands@1", to: &root)
            try mutateFlow(&props) { flow in
                try mutateOperation(&flow, at: 0) { op in
                    var entries: [JSONValue] = []
                    for i in 0..<6 {
                        let items: [JSONValue] = (0..<25).map { j in
                            i == 5 && j == 3
                                ? .object(["type": .string("index")])
                                : .object(["type": .string("literal"), "value": .string("x")])
                        }
                        entries.append(.object([
                            "key": .string("k\(i)"),
                            "value": .object(["type": .string("list"), "items": .array(items)])
                        ]))
                    }
                    op["data"] = .array(entries)
                }
            }
        }
        let err3 = #expect(throws: ServerUICompositionError.self) { _ = try decode(budgetAndIndex, from: base) }
        #expect(err3?.code == .limitExceeded)
        #expect(err3?.pointer == "/document/pages/2/components/0/props/flow/operations/0")

        let duplicateAndControl = try changingForm(in: base) { root, props in
            addCapability("sh.operands@1", to: &root)
            try mutateFlow(&props) { flow in
                var draft = try #require(flow["draft"]?.array)
                draft.append(draft[0])
                flow["draft"] = .array(draft)
                try mutateOperation(&flow, at: 0) { op in
                    op["target"] = .object(["type": .string("control")])
                }
            }
        }
        let err4 = #expect(throws: ServerUICompositionError.self) { _ = try decode(duplicateAndControl, from: base) }
        #expect(err4?.code == .duplicateID)
        #expect(err4?.pointer == "/document/pages/2/components/0/props/flow/draft/1/key")
    }

    @Test func dataEntryPreservesExpressionSemanticIssues() throws {
        let base = "reject/pending-form-flow-minimal.json"
        let prefix = "/document/pages/2/components/0/props/flow/operations/0/data/0"
        let probes: [(JSONValue, [String], ServerUICompositionError.Code, String)] = [
            (.object(["key": .string("a"), "value": .object([
                "type": .string("math"), "op": .string("add"),
                "args": .array([.object(["type": .string("literal"), "value": .number(1)])])
            ])]), ["sh.operands@1", "sh.pipeline-operands@1"], .invalidCombination, "\(prefix)/value/args"),
            (.object(["key": .string("a"), "value": .object(["type": .string("literal"), "value": .string("x")]),
                      "when": .object(["type": .string("numeric"), "sourceId": .string("s"), "path": .array([.string("state")])])]),
             ["sh.conditions@1"], .invalidCombination, "\(prefix)/when"),
            (.object(["key": .string("a"), "value": .object(["type": .string("literal"), "value": .string("x")]),
                      "when": .object([
                          "type": .string("compare"), "op": .string("eq"),
                          "left": .object(["type": .string("literal"), "value": .string("a")]),
                          "right": .object(["type": .string("literal"), "value": .number(1)])
                      ])]),
             ["sh.conditions@1", "sh.operands@1"], .bindingType, "\(prefix)/when/right"),
            (.object(["key": .string("a"), "value": .object([
                "type": .string("format"), "pattern": .string("{a}"),
                "args": .object(["a": .object(["type": .string("literal"), "value": .number(1)])]),
                "formats": .object(["a": .object(["number": .object([
                    "maximumFractionDigits": .number(2), "minimumFractionDigits": .number(5)
                ])])])
            ])]), ["sh.operands@1", "sh.pipeline-operands@1"], .invalidCombination, "\(prefix)/value/formats/a/number/minimumFractionDigits"),
            (.object(["key": .string("a"), "value": .object(["type": .string("control")])]),
             ["sh.operands@1"], .invalidCombination, "\(prefix)/value"),
            (.object(["key": .string("a"), "value": .object(["type": .string("item"), "path": .array([.string("__proto__")])])]),
             ["sh.operands@1", "sh.pipeline-operands@1"], .invalidCombination, "\(prefix)/value"),
            (.object(["key": .string("a"), "value": .object([
                "type": .string("literal"),
                "value": .array((0..<65).map { .number(Double($0)) })
            ])]), [], .limitExceeded, "\(prefix)/value/value"),
            (.object(["key": .string("a"), "value": .object([
                "type": .string("literal"),
                "value": .array([.array([.array([.array([.array([.number(1)])])])])])
            ])]), [], .limitExceeded, "\(prefix)/value/value/0/0/0/0")
        ]
        for (entry, caps, expectedCode, expectedPointer) in probes {
            let doc = try changingForm(in: base) { root, props in
                for cap in caps { addCapability(cap, to: &root) }
                try mutateFlow(&props) { flow in
                    try mutateOperation(&flow, at: 0) { op in op["data"] = .array([entry]) }
                }
            }
            let err = #expect(throws: ServerUICompositionError.self) { _ = try decode(doc, from: base) }
            #expect(err?.code == expectedCode)
            #expect(err?.pointer == expectedPointer)
        }
    }

    @Test func nonDiscriminatedUnionsCollapseToUnionPointerLikeStudio() throws {
        let base = "reject/pending-form-flow-minimal.json"
        let flowPrefix = "/document/pages/2/components/0/props/flow"

        // 1. data[] union: aborting branch collapses to unknown_variant at data/0; single dirty branch keeps inner issue.
        let dataProbes: [(JSONValue, ServerUICompositionError.Code, String)] = [
            (.object(["key": .string("a"), "value": .object(["type": .string("bogus")])]),
             .unknownVariant, "\(flowPrefix)/operations/0/data/0"),
            (.object(["key": .string("a"), "value": .object(["type": .string("literal"), "value": .string("x")]),
                      "when": .object(["type": .string("bogus")])]),
             .unknownVariant, "\(flowPrefix)/operations/0/data/0"),
            (.object(["key": .string("a"), "value": .object(["type": .string("literal")])]),
             .unknownVariant, "\(flowPrefix)/operations/0/data/0"),
            (.object(["key": .string("a"), "value": .object([
                "type": .string("read"), "as": .string("string"), "missing": .string("unavailable"),
                "from": .object(["type": .string("draft")])
            ])]),
             .unknownVariant, "\(flowPrefix)/operations/0/data/0"),
            (.object(["key": .string("a"), "value": .object(["type": .string("literal"), "value": .string("x")]),
                      "pick": .array([.string("b")])]),
             .unknownField, "\(flowPrefix)/operations/0/data/0/pick"),
            (.object(["pick": .array([]), "from": .object(["operation": .string("save"), "path": .array([.string("x")])])]),
             .limitExceeded, "\(flowPrefix)/operations/0/data/0/pick"),
            (.object(["pick": .array((0..<17).map { .string("k\($0)") }),
                      "from": .object(["operation": .string("save"), "path": .array([.string("x")])])]),
             .unknownVariant, "\(flowPrefix)/operations/0/data/0"),
            (.object(["pick": .array([.string("k")]),
                      "from": .object(["operation": .string("save"), "path": .array((0..<9).map { .string("p\($0)") })])]),
             .unknownVariant, "\(flowPrefix)/operations/0/data/0")
        ]
        for (entry, expectedCode, expectedPointer) in dataProbes {
            let doc = try changingForm(in: base) { _, props in
                try mutateFlow(&props) { flow in
                    try mutateOperation(&flow, at: 0) { op in op["data"] = .array([entry]) }
                }
            }
            let err = #expect(throws: ServerUICompositionError.self) { _ = try decode(doc, from: base) }
            #expect(err?.code == expectedCode)
            #expect(err?.pointer == expectedPointer)
        }

        // 2. submit.refresh[] union: both-dirty ({providerId, sourceId}) and both-abort ({foo}) collapse to refresh/0.
        for entry in [
            JSONValue.object(["providerId": .string("a"), "sourceId": .string("b")]),
            JSONValue.object(["foo": .string("bar")])
        ] {
            let doc = try changingForm(in: base) { _, props in
                try mutateFlow(&props) { flow in
                    var submit = try #require(dictionary(flow["submit"]))
                    submit["refresh"] = .array([entry])
                    flow["submit"] = .object(submit)
                }
            }
            let err = #expect(throws: ServerUICompositionError.self) { _ = try decode(doc, from: base) }
            #expect(err?.code == .unknownVariant)
            #expect(err?.pointer == "\(flowPrefix)/submit/refresh/0")
        }

        // 3. set.today.add and preset.add unions: {days, months} collapses to unknown_variant at add.
        let presetBase = "reject/pending-form-flow-date-presets.json"
        let badPresetAdd = try changingForm(in: presetBase) { _, props in
            try mutateFlow(&props) { flow in
                var steps = try #require(flow["steps"]?.array)
                var step = try #require(dictionary(steps[0]))
                var groups = try #require(step["groups"]?.array)
                var group = try #require(dictionary(groups[0]))
                var fields = try #require(group["fields"]?.array)
                for index in fields.indices {
                    if var field = dictionary(fields[index]), var presets = field["presets"]?.array,
                       var preset = dictionary(presets[0]) {
                        preset["add"] = .object(["days": .number(1), "months": .number(1)])
                        presets[0] = .object(preset)
                        field["presets"] = .array(presets)
                        fields[index] = .object(field)
                    }
                }
                group["fields"] = .array(fields)
                groups[0] = .object(group)
                step["groups"] = .array(groups)
                steps[0] = .object(step)
                flow["steps"] = .array(steps)
            }
        }
        let presetErr = #expect(throws: ServerUICompositionError.self) { _ = try decode(badPresetAdd, from: presetBase) }
        #expect(presetErr?.code == .unknownVariant)
        #expect(presetErr?.pointer.hasSuffix("/presets/0/add") == true)

        let badTodayAdd = try changingForm(in: base) { _, props in
            try mutateFlow(&props) { flow in
                var steps = try #require(flow["steps"]?.array)
                var step = try #require(dictionary(steps[0]))
                step["onEnter"] = .array([.object([
                    "type": .string("set"), "key": .string("title"),
                    "value": .object(["type": .string("today"), "add": .object(["days": .number(1), "months": .number(1)])])
                ])])
                steps[0] = .object(step)
                flow["steps"] = .array(steps)
            }
        }
        let todayErr = #expect(throws: ServerUICompositionError.self) { _ = try decode(badTodayAdd, from: base) }
        #expect(todayErr?.code == .unknownVariant)
        #expect(todayErr?.pointer == "\(flowPrefix)/steps/0/onEnter/0/value/add")

        let floatTodayAdd = try changingForm(in: base) { _, props in
            try mutateFlow(&props) { flow in
                var steps = try #require(flow["steps"]?.array)
                var step = try #require(dictionary(steps[0]))
                step["onEnter"] = .array([.object([
                    "type": .string("set"), "key": .string("title"),
                    "value": .object(["type": .string("today"), "add": .object(["days": .number(1.5)])])
                ])])
                steps[0] = .object(step)
                flow["steps"] = .array(steps)
            }
        }
        let floatErr = #expect(throws: ServerUICompositionError.self) { _ = try decode(floatTodayAdd, from: base) }
        #expect(floatErr?.code == .unknownVariant)
        #expect(floatErr?.pointer == "\(flowPrefix)/steps/0/onEnter/0/value/add")
    }

    private func changingForm(in file: String,
                              _ change: (inout [String: JSONValue], inout [String: JSONValue]) throws -> Void) throws -> JSONValue {
        var root = try #require(dictionary(try JSONDecoder().decode(JSONValue.self, from: corpusBytes(file))))
        var document = try #require(dictionary(root["document"]))
        var pages = try #require(document["pages"]?.array)
        var page = try #require(dictionary(pages[2]))
        var components = try #require(page["components"]?.array)
        var component = try #require(dictionary(components[0]))
        var props = try #require(dictionary(component["props"]))
        try change(&root, &props)
        component["props"] = .object(props)
        components[0] = .object(component)
        page["components"] = .array(components)
        pages[2] = .object(page)
        document["pages"] = .array(pages)
        root["document"] = .object(document)
        return .object(root)
    }

    private func dictionary(_ value: JSONValue?) -> [String: JSONValue]? {
        guard case .object(let object)? = value else { return nil }
        return object
    }

    private func mutateFlow(_ props: inout [String: JSONValue],
                            _ change: (inout [String: JSONValue]) throws -> Void) throws {
        var flow = try #require(dictionary(props["flow"]))
        try change(&flow)
        props["flow"] = .object(flow)
    }

    private func mutateOperation(_ flow: inout [String: JSONValue], at index: Int,
                                 _ change: (inout [String: JSONValue]) throws -> Void) throws {
        var operations = try #require(flow["operations"]?.array)
        var operation = try #require(dictionary(operations[index]))
        try change(&operation)
        operations[index] = .object(operation)
        flow["operations"] = .array(operations)
    }

    private func addCapability(_ id: String, to root: inout [String: JSONValue]) {
        var capabilities = root["capabilities"]?.array ?? []
        if !capabilities.contains(.string(id)) { capabilities.append(.string(id)) }
        capabilities.sort { ($0.string ?? "") < ($1.string ?? "") }
        root["capabilities"] = .array(capabilities)
    }

    private func draftRead(_ key: String) -> JSONValue {
        .object([
            "type": .string("read"), "from": .object(["type": .string("draft"), "key": .string(key)]),
            "as": .string("string"), "missing": .string("unavailable")
        ])
    }

    private var inputRead: JSONValue {
        .object([
            "type": .string("read"), "from": .object(["type": .string("input")]),
            "as": .string("string"), "missing": .string("unavailable")
        ])
    }

    private func decode(_ fixture: JSONValue, from file: String) throws -> ServerUICompositionPublication {
        let item = try #require(ServerUIContractCorpusTests.cases.first { $0.file == ServerUIContractCorpusTests.corpusFile(file) })
        return try HouseConfigSource.$scoped.withValue(ServerUIContractCorpusTests.house(for: item)) {
            try ServerUICompositionCompiler.decode(JSONEncoder().encode(fixture), accepting: Self.accepting)
        }
    }

    private func corpusBytes(_ file: String) throws -> Data {
        try Data(contentsOf: ServerUIContractCorpusTests.directory.appendingPathComponent(ServerUIContractCorpusTests.corpusFile(file)))
    }
}

private struct EmptyFormFlowReading: ServerUIReading {
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
    var viewer: ServerUIViewer? { nil }
}
