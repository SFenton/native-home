import Foundation
@preconcurrency import HAKit
@preconcurrency import HAKit_Mocks
import HassTestSupport
import Testing
@testable import HassCore

@MainActor
private final class ServerUIFormFlowManualHost: ServerUIFormFlowHost {
    struct Hold { let id: String; let continuation: CheckedContinuation<JSONValue, any Error> }

    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var timeZone = TimeZone(identifier: "UTC")!
    var names: Set<String> = []
    var requests: [ServerUIFormFlowCallRequest] = []
    var refreshes: [ServerUIFormFlow.Refresh] = []
    var uuids: [String] = []
    var callHandler: @MainActor (ServerUIFormFlowCallRequest) async throws -> JSONValue = { _ in .null }
    var refreshHandler: @MainActor (ServerUIFormFlow.Refresh) async throws -> Void = { _ in }
    private var sleepers: [(deadline: Date, continuation: CheckedContinuation<Void, Never>)] = []

    func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue {
        requests.append(request)
        return try await callHandler(request)
    }
    func now() -> Date { clock }
    func uuid() -> String {
        let value = uuids.isEmpty ? "00000000-0000-4000-8000-000000000001" : uuids.removeFirst()
        return value
    }
    func refresh(_ target: ServerUIFormFlow.Refresh) async throws {
        refreshes.append(target)
        try await refreshHandler(target)
    }
    func sleep(_ duration: Duration) async throws {
        await withCheckedContinuation { continuation in
            let components = duration.components
            let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
            sleepers.append((clock.addingTimeInterval(seconds), continuation))
        }
    }
    func serviceNames() async throws -> Set<String> { names }

    func advance(by duration: Duration) {
        let components = duration.components
        let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
        clock = clock.addingTimeInterval(seconds)
        var remaining: [(Date, CheckedContinuation<Void, Never>)] = []
        for sleeper in sleepers {
            if sleeper.deadline <= clock { sleeper.continuation.resume() }
            else { remaining.append(sleeper) }
        }
        sleepers = remaining
    }
}

private struct ServerUIFormFlowEmptyReading: ServerUIReading {
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
    var viewer: ServerUIViewer? { nil }
}

private struct ServerUIFormFlowRichReading: ServerUIReading {
    func read(sourceId: String, path: [String]) -> ServerUIReadResult {
        .value(.object(["value": .string("read")]))
    }
    func readStateText(sourceId: String, path: [String]) -> ServerUIReadResult { .value(.string("state")) }
    func readRaw(sourceId: String) -> ServerUIReadResult { .value(.string("on")) }
    func readChanged(sourceId: String) -> ServerUIReadResult { .value(.string("2026-01-01T00:00:00Z")) }
    func viewerPersonState() -> ServerUIReadResult { .value(.string("home")) }
    var viewer: ServerUIViewer? { .init(userId: "user", isAdmin: true, personEntityId: "person.demo_viewer") }
    var controlValue: JSONValue? { .string("control") }
    var controlValues: [String: JSONValue] { ["stop": .number(3)] }
    var clock: ServerUIClock? { .init(now: "2026-01-02T03:04:05", utcOffsetMinutes: 60, timeZone: "Etc/GMT-1") }
    var item: JSONValue? { .object(["name": .string("Item")]) }
    var index: Int? { 4 }
    func parameter(_ name: String) -> JSONValue? { .string("parameter") }
    var locale: Locale? { Locale(identifier: "en_GB") }
}

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ServerUIFormFlowEngineTests {
    private static let literalTitle = ServerUIOperand.literal(.string("Item"))

    private final class ChoiceReading: ServerUIReading {
        var state = "loading"
        var records: [JSONValue] = []
        var initial: ServerUIReadResult = .loading
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { sourceId == "initial" ? initial : .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        var viewer: ServerUIViewer? { nil }
        func readRecords(providerId: String) -> (state: String, records: [JSONValue]) { (state, records) }
    }

    @Test func dynamicChoicesBufferNumbersAndUserEditsWhileLoading() {
        let reader = ChoiceReading(); let host = ServerUIFormFlowManualHost()
        let dynamic = ServerUIFormFlow.OptionsFrom(from: .records("choices"), valuePath: ["id"])
        let key = ServerUIFormFlow.DraftKey(key: "choice", kind: .choice, initial: .literal(.number(3)), optionsFrom: dynamic)
        let engine = ServerUIFormFlowEngine(flow: flow(operations: [operation("op0")], draft: [key]), reader: reader, host: host)
        engine.set("choice", .number(4))
        #expect(engine.snapshot().touched.contains("choice"))
        reader.state = "ready"; reader.records = [.object(["id": .number(3)]), .object(["id": .number(4)])]
        engine.reconcile()
        #expect(engine.draft["choice"] == .string("4"))
        #expect(!engine.choiceInvalid("choice"))
        engine.clear("choice")
        #expect(engine.draft["choice"] == nil)
    }

    @Test func sourceBackedInitialBuffersUntilChoicesResolveAndMarksUnlisted() {
        let reader = ChoiceReading(); let host = ServerUIFormFlowManualHost()
        let dynamic = ServerUIFormFlow.OptionsFrom(from: .records("choices"), valuePath: ["id"])
        let key = ServerUIFormFlow.DraftKey(key: "choice", kind: .choice, optionsFrom: dynamic)
        var definition = flow(operations: [operation("op0")], draft: [key])
        definition.initialValues["choice"] = .operand(.read(sourceId: "initial", path: ["value"], as: .string))
        let engine = ServerUIFormFlowEngine(flow: definition, reader: reader, host: host)
        reader.initial = .value(.string("a")); engine.reconcile()
        #expect(engine.draft["choice"] == nil)
        reader.state = "ready"; reader.records = [.object(["id": .string("a")])]; engine.reconcile()
        #expect(engine.draft["choice"] == .string("a"))
        let missing = ChoiceReading(); missing.initial = .value(.string("missing")); missing.state = "ready"; missing.records = [.object(["id": .string("a")])]
        let invalid = ServerUIFormFlowEngine(flow: definition, reader: missing, host: host)
        #expect(invalid.choiceInvalid("choice"))
        #expect(invalid.draft["choice"] == nil)
    }

    @Test func dynamicInitialBuffersEvenWhenStaticOptionsAreVisible() {
        let reader = ChoiceReading(); let host = ServerUIFormFlowManualHost()
        let dynamic = ServerUIFormFlow.OptionsFrom(from: .records("choices"), valuePath: ["id"])
        let key = ServerUIFormFlow.DraftKey(key: "choice", kind: .choice, options: [.init(value: "s1", label: "Static")], optionsFrom: dynamic)
        var definition = flow(operations: [operation("op0")], draft: [key])
        definition.initialValues["choice"] = .operand(.read(sourceId: "initial", path: ["value"], as: .string))
        let engine = ServerUIFormFlowEngine(flow: definition, reader: reader, host: host)
        #expect(engine.options("choice").map(\.value) == ["s1"])
        reader.initial = .value(.string("d1")); engine.reconcile()
        #expect(engine.draft["choice"] == nil)
        #expect(!engine.choiceInvalid("choice"))
        reader.state = "ready"; reader.records = [.object(["id": .string("d1")])]; engine.reconcile()
        #expect(engine.draft["choice"] == .string("d1"))
        #expect(!engine.choiceInvalid("choice"))
        #expect(engine.options("choice").map(\.value) == ["d1"])
        engine.set("choice", .string("s1"))
        #expect(engine.choiceInvalid("choice"))
        engine.clear("choice")
        engine.set("choice", .string("missing"))
        #expect(engine.choiceInvalid("choice"))
    }

    @Test func resolvedEmptyChoicesRemoveStaleDraftAndBlockSubmit() async {
        let reader = ChoiceReading(); let host = ServerUIFormFlowManualHost()
        let dynamic = ServerUIFormFlow.OptionsFrom(from: .records("choices"), valuePath: ["id"])
        let key = ServerUIFormFlow.DraftKey(key: "choice", kind: .choice, options: [.init(value: "s1", label: "Static")], optionsFrom: dynamic)
        let definition = flow(operations: [operation("op0")], draft: [key], primaryActions: [.submit])
        reader.state = "ready"; reader.records = [.object(["id": .string("d1")])]
        let engine = ServerUIFormFlowEngine(flow: definition, reader: reader, host: host)
        engine.set("choice", .string("d1"))
        #expect(engine.draft["choice"] == .string("d1"))
        #expect(engine.canSubmit)
        reader.records = []; engine.reconcile()
        #expect(engine.choiceState("choice") == "empty")
        #expect(engine.options("choice").isEmpty)
        #expect(engine.draft["choice"] == nil)
        #expect(engine.choiceInvalid("choice"))
        #expect(!engine.canSubmit)
        #expect(!engine.snapshot().canSubmit)
        await engine.press("primary")
        #expect(host.requests.isEmpty)
        #expect(!engine.snapshot().done)
        #expect(engine.error == "This choice is no longer available. Choose again.")
        reader.records = [.object(["id": .string("d1")])]; engine.reconcile()
        engine.set("choice", .string("d1"))
        #expect(engine.canSubmit)
        await engine.press("primary")
        #expect(host.requests.count == 1)
        #expect(host.requests.first?.id == "op0")
        #expect(engine.snapshot().done)
    }

    @Test func uploadPathExtractsResponseAndRejectsMissing() throws {
        let op = operation("save", data: [.uploads(key: "files", field: "files", path: ["id"], when: nil)])
        let reading = UploadReading(value: .array([.object(["id": .string("one")])]))
        #expect(try ServerUIFormFlowData.operationInput(for: op, reading: reading).data["files"] == .array([.string("one")]))
        let missing = UploadReading(value: .array([.object([:])]))
        #expect(throws: ServerUIFormFlowData.EvaluationError.invalidTarget) { try ServerUIFormFlowData.operationInput(for: op, reading: missing) }
    }

    @Test func attachmentVisibilityDoesNotRecurseAndHiddenUploadsEmitEmpty() async throws {
        let host = ServerUIFormFlowManualHost()
        host.callHandler = { request in request.id == "upload" ? .object(["id": .string("file")]) : .null }
        let upload = operation("upload", service: "", mode: .blocking, http: .init(requestId: "demo-upload", upload: true))
        let save = operation("save", mode: .blocking, data: [.uploads(key: "files", field: "files", path: ["id"], when: nil)])
        let field = ServerUIFormFlow.Field(id: "files", key: nil, label: "Files", control: .attachments(.init(sources: ["files"], accept: ["application/pdf"], maxFiles: 2, maxFileBytes: 100, addLabel: "Add", operation: "upload")), placeholder: nil, required: false, visibleWhen: .not(.touched("hide")), enabledWhen: nil)
        let submit = ServerUIFormFlow.Submit(operation: "save", ensure: [], requires: nil, requiresText: nil, done: .init(mode: .confirm, title: .literal(.string("Done")), message: nil), refresh: [])
        let definition = flow(operations: [upload, save], draft: [.init(key: "hide", kind: .boolean, initial: .literal(.bool(false)))], fields: [field], primaryActions: [.submit], submit: submit)
        let visible = ServerUIFormFlowEngine(flow: definition, reader: ServerUIFormFlowEmptyReading(), host: host)
        let file = ServerUIUploadPayload(id: "one", identity: "one", data: Data([1]), contentType: "application/pdf", filename: "one.pdf")
        #expect(visible.attach("files", file))
        await visible.retry("files", id: "one")
        await visible.press("primary")
        #expect(host.requests.last?.data["files"] == .array([.string("file")]))
        let hidden = ServerUIFormFlowEngine(flow: definition, reader: ServerUIFormFlowEmptyReading(), host: host)
        #expect(hidden.attach("files", file))
        await hidden.retry("files", id: "one")
        hidden.set("hide", .bool(true))
        await hidden.press("primary")
        #expect(host.requests.last?.data["files"] == .array([]))
    }

    private struct UploadReading: ServerUIReading {
        let value: JSONValue
        var viewer: ServerUIViewer? { nil }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        var formFlow: (any ServerUIFormFlowReading)? { UploadFlow(value: value) }
    }
    private struct UploadFlow: ServerUIFormFlowReading {
        let value: JSONValue
        func draft(_ key: String) -> ServerUIReadResult { key == "$uploads:files" ? .value(value) : .unavailable }
        func result(operation: String, path: [String]) -> ServerUIReadResult { .unavailable }
        func touched(_ key: String) -> Bool { false }
        func state(_ operation: String) -> ServerUIFormFlow.Operation.State? { nil }
        var step: Int { 0 }; var stepId: String? { nil }; var stepCount: Int { 1 }; var input: JSONValue? { nil }
    }

    private func operation(_ id: String, service: String? = nil, mode: ServerUIFormFlow.Operation.Mode = .background,
                           data: [ServerUIFormFlow.DataEntry] = [], failure: String = "Failed",
                           reuse: Bool = false, idempotencyKey: String? = nil,
                           then: [String] = [], assign: [ServerUIFormFlow.Assignment] = [],
                           status: [ServerUIFormFlow.Status] = [], blocksSubmit: Bool = false,
                           timeout: Int = 1, http: ServerUIFormFlow.Operation.HTTP? = nil) -> ServerUIFormFlow.Operation {
        ServerUIFormFlow.Operation(id: id, kind: .response, service: service ?? "fixture.\(id)", target: nil,
                                   data: data, timeoutSeconds: timeout, mode: mode, busyText: .literal(.string("Busy")),
                                   when: nil, reuse: reuse, idempotencyKey: idempotencyKey, failWhen: nil,
                                   failureText: .literal(.string(failure)), blocksSubmit: blocksSubmit,
                                   assign: assign, then: then, status: status, exitWhileBusy: nil, http: http)
    }

    private func flow(operations: [ServerUIFormFlow.Operation],
                      draft: [ServerUIFormFlow.DraftKey] = [.init(key: "title", kind: .text)],
                      fields: [ServerUIFormFlow.Field]? = nil,
                      primaryActions: [ServerUIFormFlow.Action] = [.run(operation: "op0")],
                      steps: [ServerUIFormFlow.Step]? = nil,
                      submit: ServerUIFormFlow.Submit? = nil,
                      exit: ServerUIFormFlow.Exit? = nil) -> ServerUIFormFlow {
        let actionLabel = ServerUIOperand.literal(.string("Continue"))
        let primary = ServerUIFormFlow.StepAction(label: actionLabel, actions: primaryActions, enabledWhen: nil)
        let defaultFields = fields ?? [.init(id: nil, key: "title", label: "Title", control: .text,
                                             placeholder: "Name", required: false, visibleWhen: nil, enabledWhen: nil)]
        let defaultSteps = [ServerUIFormFlow.Step(id: "details", title: "Details",
                                                 instructions: [.literal(.string("Enter details."))],
                                                 groups: [.init(id: "main", title: nil, footer: nil, visibleWhen: nil,
                                                                fields: defaultFields)],
                                                 primary: primary, secondary: nil, onEnter: [])]
        let submit = submit ?? .init(operation: operations[0].id, ensure: [], requires: nil,
                                     requiresText: nil,
                                     done: .init(mode: .confirm, title: .literal(.string("Done")),
                                                 message: .literal(.string("Saved."))), refresh: [])
        return ServerUIFormFlow(title: "Test", subtitle: .literal(.string("Step 1")), draft: draft,
                                steps: steps ?? defaultSteps, operations: operations, submit: submit,
                                exit: exit, unavailableText: "Unavailable")
    }

    private func flush(_ count: Int = 100) async { for _ in 0..<count { await Task.yield() } }

    @Test func httpOperationsUseTheActionEngineWithoutAServiceAndKeepRawCapture() async {
        let host = ServerUIFormFlowManualHost()
        let http = ServerUIFormFlow.Operation.HTTP(requestId: "demo-items", body: .literal(.string("body")))
        let op = operation("op0", service: "", mode: .blocking, http: http)
        let engine = ServerUIFormFlowEngine(flow: flow(operations: [op]), reader: ServerUIFormFlowEmptyReading(), host: host)
        await engine.press("primary")
        #expect(host.requests.first?.service == "")
        #expect(host.requests.first?.http == http)
        #expect(host.requests.first?.body == .string("body"))
        #expect(engine.states["op0"] == .succeeded)
        let upload = ServerUIFormFlow.Operation.HTTP(requestId: "demo-upload", upload: true)
        let uploadOp = operation("upload", service: "", mode: .blocking, http: upload)
        let field = ServerUIFormFlow.Field(id: "photo", key: nil, label: "Photo",
            control: .camera(.photo(.init(maxSide: 640, quality: 0.8, shutterLabel: "Capture", onCapture: [.run(operation: "upload")]))),
            placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil)
        let camera = ServerUIFormFlowEngine(flow: flow(operations: [uploadOp], fields: [field], primaryActions: []),
                                            reader: ServerUIFormFlowEmptyReading(), host: host)
        let bytes = Data([1, 2, 3])
        await camera.capture(bytes)
        #expect(host.requests.last?.http == upload)
        #expect(host.requests.last?.upload?.data == bytes)
        #expect(camera.states["upload"] == .succeeded)
    }

    @Test func concurrencyIsCappedAtFourAndQueuedInFifoOrder() async throws {
        let operations = (0..<5).map { operation("op\($0)") }
        let button = ServerUIFormFlow.Field(id: "run", key: nil, label: "Run", control: .button(operations.map { .run(operation: $0.id) }, role: .default),
                                             placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil)
        let host = ServerUIFormFlowManualHost()
        var continuations: [String: CheckedContinuation<JSONValue, any Error>] = [:]
        host.callHandler = { request in
            try await withCheckedThrowingContinuation { continuation in continuations[request.id] = continuation }
        }
        let engine = ServerUIFormFlowEngine(flow: flow(operations: operations, fields: [button], primaryActions: []),
                                            reader: ServerUIFormFlowEmptyReading(), host: host)
        await engine.press("run")
        await flush()
        #expect(host.requests.map(\.id) == ["op0", "op1", "op2", "op3"])
        continuations.removeValue(forKey: "op1")?.resume(returning: .null)
        await flush()
        #expect(host.requests.map(\.id) == ["op0", "op1", "op2", "op3", "op4"])
        for id in ["op0", "op2", "op3", "op4"] { continuations.removeValue(forKey: id)?.resume(returning: .null) }
        await flush()
        engine.close()
    }

    @Test func timeoutUsesTheInjectedTimerAndStopsBlockingBusy() async throws {
        let host = ServerUIFormFlowManualHost()
        host.callHandler = { _ in
            try await Task.sleep(for: .seconds(60))
            return .null
        }
        let operation = operation("op0", mode: .blocking, timeout: 1)
        let engine = ServerUIFormFlowEngine(flow: flow(operations: [operation]), reader: ServerUIFormFlowEmptyReading(), host: host)
        Task { await engine.press("primary") }
        await flush()
        #expect(engine.isBusy)
        host.advance(by: .seconds(2))
        await flush()
        #expect(engine.states["op0"] == .failed)
        #expect(!engine.isBusy)
        #expect(engine.error == "Failed")
    }

    @Test func cancellingDuringFingerprintLeavesTheOperationIdleAndUnsent() async throws {
        var fingerprintWaiter: CheckedContinuation<String, Never>?
        let host = ServerUIFormFlowManualHost()
        let operation = operation("op0", mode: .blocking)
        let cancel = ServerUIFormFlow.Field(
            id: "cancel", key: nil, label: "Cancel",
            control: .button([.cancel(operation: "op0")], role: .default),
            placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil
        )
        let engine = ServerUIFormFlowEngine(
            flow: flow(operations: [operation], fields: [cancel]),
            reader: ServerUIFormFlowEmptyReading(), host: host,
            fingerprintInput: { _, _ in
                await withCheckedContinuation { fingerprintWaiter = $0 }
            },
            countBytes: { await ServerUIFormFlowData.byteCount($0) }
        )
        let starting = Task { @MainActor in await engine.press("primary") }
        #expect(await eventually { fingerprintWaiter != nil })
        #expect(engine.isBusy)

        await engine.press("cancel")
        #expect(engine.states["op0"] == .idle)
        #expect(!engine.isBusy)
        #expect(host.requests.isEmpty)
        fingerprintWaiter?.resume(returning: "fingerprint")
        await starting.value
        #expect(host.requests.isEmpty)
        engine.close()
    }

    @Test func cancellationDuringRequestSizingNeverUsesAConcurrencySlot() async throws {
        var sizingWaiter: CheckedContinuation<Int, Never>?
        var fastWaiters: [String: CheckedContinuation<JSONValue, any Error>] = [:]
        let host = ServerUIFormFlowManualHost()
        host.callHandler = { request in
            try await withCheckedThrowingContinuation { fastWaiters[request.id] = $0 }
        }
        let large = operation("op0", mode: .blocking, data: [
            .value(key: "payload", value: .literal(.string("sizing")), when: nil)
        ])
        let fast = (1...4).map { operation("op\($0)") }
        let cancel = ServerUIFormFlow.Field(
            id: "cancel", key: nil, label: "Cancel",
            control: .button([.cancel(operation: "op0")], role: .default),
            placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil
        )
        let runFast = ServerUIFormFlow.Field(
            id: "fast", key: nil, label: "Run fast",
            control: .button(fast.map { .run(operation: $0.id) }, role: .default),
            placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil
        )
        let engine = ServerUIFormFlowEngine(
            flow: flow(operations: [large] + fast, fields: [cancel, runFast]),
            reader: ServerUIFormFlowEmptyReading(), host: host,
            fingerprintInput: { target, data in
                await ServerUIFormFlowData.fingerprint(target: target, data: data)
            },
            countBytes: { value in
                if value == .object(["payload": .string("sizing")]) {
                    return await withCheckedContinuation { sizingWaiter = $0 }
                }
                return await ServerUIFormFlowData.byteCount(value)
            }
        )
        let starting = Task { @MainActor in await engine.press("primary") }
        #expect(await eventually { sizingWaiter != nil })

        await engine.press("cancel")
        #expect(engine.states["op0"] == .idle)
        await engine.press("fast")
        #expect(await eventually { host.requests.count == 4 })
        #expect(host.requests.map(\.id) == ["op1", "op2", "op3", "op4"])
        sizingWaiter?.resume(returning: 1)
        await starting.value
        await flush()
        #expect(host.requests.allSatisfy { $0.id != "op0" })

        for waiter in fastWaiters.values { waiter.resume(returning: .null) }
        await flush()
        engine.close()
    }

    @Test func stepZeroSynchronousSetupRunsAtInitAndBlockingWorkCanBeCancelled() async throws {
        var onEnterCall: CheckedContinuation<JSONValue, any Error>?
        let host = ServerUIFormFlowManualHost()
        host.callHandler = { _ in
            try await withCheckedThrowingContinuation { onEnterCall = $0 }
        }
        let operation = operation("op0", mode: .blocking)
        let step = ServerUIFormFlow.Step(
            id: "details", title: "Details", instructions: [],
            groups: [.init(id: "main", title: nil, footer: nil, visibleWhen: nil, fields: [])],
            primary: .init(label: .literal(.string("Continue")), actions: [], enabledWhen: nil),
            secondary: .init(label: .literal(.string("Cancel")),
                             actions: [.cancel(operation: "op0")], enabledWhen: nil),
            onEnter: [
                .set(key: "title", value: .operand(.literal(.string("Ready")))),
                .run(operation: "op0")
            ]
        )
        let engine = ServerUIFormFlowEngine(
            flow: flow(operations: [operation], primaryActions: [], steps: [step]),
            reader: ServerUIFormFlowEmptyReading(), host: host
        )
        #expect(engine.draft["title"] == .string("Ready"))
        #expect(engine.snapshot().draft["title"] == .string("Ready"))
        #expect(await eventually { onEnterCall != nil })
        #expect(engine.isBusy)

        await engine.press("secondary")
        #expect(engine.states["op0"] == .idle)
        #expect(!engine.isBusy)
        onEnterCall?.resume(returning: .null)
        await flush()
        engine.close()
    }

    @Test func doublePressingSameInputOperationJoinsDuringFingerprint() async throws {
        var fingerprintWaiter: CheckedContinuation<String, Never>?
        var callWaiter: CheckedContinuation<JSONValue, any Error>?
        let host = ServerUIFormFlowManualHost()
        host.callHandler = { _ in
            try await withCheckedThrowingContinuation { callWaiter = $0 }
        }
        let op = ServerUIFormFlow.Operation(
            id: "op0", kind: .response, service: "fixture.op0", target: nil, data: [],
            timeoutSeconds: 10, mode: .blocking, busyText: nil, when: nil,
            reuse: true, idempotencyKey: nil, failWhen: nil,
            failureText: .literal(.string("Failed")), blocksSubmit: false,
            assign: [], then: [], status: [], exitWhileBusy: nil
        )
        let steps = [
            ServerUIFormFlow.Step(
                id: "one", title: "One", instructions: [],
                groups: [.init(id: "g1", title: nil, footer: nil, visibleWhen: nil, fields: [])],
                primary: .init(label: .literal(.string("Next")), actions: [.run(operation: "op0"), .next], enabledWhen: nil),
                secondary: nil, onEnter: []
            ),
            ServerUIFormFlow.Step(
                id: "two", title: "Two", instructions: [],
                groups: [.init(id: "g2", title: nil, footer: nil, visibleWhen: nil, fields: [])],
                primary: .init(label: .literal(.string("Next")), actions: [.next], enabledWhen: nil),
                secondary: nil, onEnter: []
            ),
            ServerUIFormFlow.Step(
                id: "three", title: "Three", instructions: [],
                groups: [.init(id: "g3", title: nil, footer: nil, visibleWhen: nil, fields: [])],
                primary: .init(label: .literal(.string("Done")), actions: [.submit], enabledWhen: nil),
                secondary: nil, onEnter: []
            ),
        ]
        let engine = ServerUIFormFlowEngine(
            flow: flow(operations: [op], primaryActions: [], steps: steps),
            reader: ServerUIFormFlowEmptyReading(), host: host,
            fingerprintInput: { _, _ in
                await withCheckedContinuation { fingerprintWaiter = $0 }
            },
            countBytes: { await ServerUIFormFlowData.byteCount($0) }
        )

        let first = Task { @MainActor in await engine.press("primary") }
        #expect(await eventually { fingerprintWaiter != nil })
        let second = Task { @MainActor in await engine.press("primary") }
        await flush()

        #expect(engine.snapshot().step == "one")
        #expect(engine.states["op0"] == .running)
        fingerprintWaiter?.resume(returning: "fp-1")
        #expect(await eventually { callWaiter != nil })
        #expect(engine.snapshot().step == "one")
        #expect(host.requests.count == 1)

        callWaiter?.resume(returning: .object([:]))
        await first.value
        await second.value
        #expect(host.requests.count == 1)
        #expect(engine.states["op0"] == .succeeded)
        engine.close()
    }

    @Test func payloadCapsRejectLargeRequestsAndResponses() async throws {
        let large = String(repeating: "x", count: ServerUIFormFlowData.maximumRequestBytes)
        let host = ServerUIFormFlowManualHost()
        let requestOperation = operation("request", mode: .blocking,
                                         data: [.value(key: "payload", value: .literal(.string(large)), when: nil)])
        let requestEngine = ServerUIFormFlowEngine(flow: flow(operations: [requestOperation], primaryActions: [.run(operation: "request")]),
                                                   reader: ServerUIFormFlowEmptyReading(), host: host)
        await requestEngine.press("primary")
        #expect(host.requests.isEmpty)
        #expect(requestEngine.states["request"] == .failed)

        host.callHandler = { _ in .object(["payload": .string(String(repeating: "x", count: ServerUIFormFlowData.maximumResponseBytes))]) }
        let responseOperation = operation("response", mode: .blocking)
        let responseEngine = ServerUIFormFlowEngine(flow: flow(operations: [responseOperation], primaryActions: [.run(operation: "response")]),
                                                    reader: ServerUIFormFlowEmptyReading(), host: host)
        await responseEngine.press("primary")
        #expect(responseEngine.states["response"] == .failed)
    }

    @Test func calendarDatesClampMonthsAndCrossDays() {
        let timeZone = TimeZone(identifier: "Pacific/Auckland")!
        let date = ISO8601DateFormatter().date(from: "2026-01-30T23:30:00Z")!
        #expect(ServerUIZonedTime.calendarDate(date, timeZone: timeZone) == "2026-01-31")
        #expect(ServerUIZonedTime.addCalendarMonths("2026-01-31", 1) == "2026-02-28")
        #expect(ServerUIZonedTime.addCalendarMonths("2024-01-31", 1) == "2024-02-29")
        #expect(ServerUIZonedTime.addCalendarMonths("2024-12-31", 2) == "2025-02-28")
        #expect(ServerUIZonedTime.addCalendarMonths("1900-01-31", 1) == "1900-02-28")
        #expect(ServerUIZonedTime.addCalendarMonths("2000-01-31", 1) == "2000-02-29")
        #expect(ServerUIZonedTime.addCalendarMonths("0001-01-01", -13).isEmpty)
        #expect(ServerUIZonedTime.addCalendarMonths("bad", 1).isEmpty)
        #expect(ServerUIZonedTime.addCalendarDays("2024-02-28", 1) == "2024-02-29")
        #expect(ServerUIZonedTime.addCalendarDays("2024-02-29", 1) == "2024-03-01")
        #expect(ServerUIZonedTime.addCalendarDays("not-a-date", 1).isEmpty)
        #expect(ServerUIZonedTime.addCalendarDays("000x-01-01", 1).isEmpty)
    }

    @Test func idempotencyReusesEqualInputAndRegeneratesAfterAnEdit() async throws {
        let host = ServerUIFormFlowManualHost()
        host.uuids = ["id-1", "id-2"]
        var attempts = 0
        host.callHandler = { _ in
            attempts += 1
            if attempts == 1 { throw ServerUIFormFlowHostError.transport("first") }
            return .null
        }
        let op = operation("save", mode: .blocking,
                           data: [.value(key: "title", value: .draft(key: "title", as: .string), when: nil)],
                           idempotencyKey: "idempotency_key")
        let engine = ServerUIFormFlowEngine(flow: flow(operations: [op], primaryActions: [.submit]),
                                            reader: ServerUIFormFlowEmptyReading(), host: host)
        engine.set("title", .string("Item"))
        await engine.press("primary")
        await engine.press("primary")
        #expect(host.requests[0].data["idempotency_key"] == .string("id-1"))
        #expect(host.requests[1].data["idempotency_key"] == .string("id-1"))
        engine.set("title", .string("Changed"))
        await engine.press("primary")
        #expect(host.requests[2].data["idempotency_key"] == .string("id-2"))
    }

    @Test func cancellingAnEnsureGenerationDoesNotReviveTheCall() async throws {
        let host = ServerUIFormFlowManualHost()
        var prepare: CheckedContinuation<JSONValue, any Error>?
        host.callHandler = { request in
            if request.id == "prepare" {
                return try await withCheckedThrowingContinuation { prepare = $0 }
            }
            return .null
        }
        let prepareOp = operation("prepare", data: [])
        let saveOp = operation("save", mode: .blocking)
        let cancel = ServerUIFormFlow.Field(id: "cancel", key: nil, label: "Cancel", control: .button([.cancel(operation: "prepare")], role: .default),
                                             placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil)
        let submit = ServerUIFormFlow.Submit(operation: "save", ensure: ["prepare"], requires: nil,
                                              requiresText: nil,
                                              done: .init(mode: .confirm, title: .literal(.string("Done")), message: nil), refresh: [])
        let engine = ServerUIFormFlowEngine(flow: flow(operations: [prepareOp, saveOp], fields: [cancel],
                                                        primaryActions: [.submit], submit: submit),
                                            reader: ServerUIFormFlowEmptyReading(), host: host)
        let submitting = Task { await engine.press("primary") }
        await flush()
        await engine.press("cancel")
        prepare?.resume(returning: .null)
        await submitting.value
        #expect(engine.states["prepare"] == .idle)
        #expect(engine.done)
        #expect(host.requests.map(\.id) == ["prepare", "save"])
    }

    @Test func availabilityAndPresentationHelpersStayInHassCore() async throws {
        let op = operation("save", mode: .blocking,
                           status: [.init(when: nil, text: .literal(.string("Saved now")), severity: .info)])
        let host = ServerUIFormFlowManualHost()
        let engine = ServerUIFormFlowEngine(flow: flow(operations: [op], primaryActions: [.submit]),
                                            reader: ServerUIFormFlowEmptyReading(), host: host)
        #expect(try await engine.checkAvailability() == "Unavailable")
        host.names = ["fixture.save"]
        #expect(try await engine.checkAvailability() == nil)

        let session = ServerUIFormFlowSession(engine: engine)
        session.set("title", .string("Milk"))
        #expect(session.visibleGroups.flatMap(\.fields).first?.value == .string("Milk"))
        #expect(session.header == .init(subtitle: "Step 1", instructions: "Enter details."))
        #expect(session.progress.forwardTitle == "Continue")
        #expect(session.canSubmit)
        #expect(!session.canGoBack())
        await session.press("primary")
        #expect(session.status?.message == "Saved now")
        #expect(session.doneTitle == "Done")
        #expect(session.doneMessage == "Saved.")
        #expect(session.exit() == .close)
        session.close()
    }

    @Test func dataGapsAndInvalidTargetsAreHandledBeforeTheCall() async throws {
        let host = ServerUIFormFlowManualHost()
        let missing = operation("missing", mode: .blocking, data: [
            .value(key: "input", value: .input(as: .string), when: nil),
            .value(key: "source", value: .read(sourceId: "missing", path: [], as: .string), when: nil),
        ])
        let missingEngine = ServerUIFormFlowEngine(flow: flow(operations: [missing], primaryActions: [.run(operation: "missing")]),
                                                   reader: ServerUIFormFlowEmptyReading(), host: host)
        await missingEngine.press("primary")
        #expect(host.requests.first?.data == .object([:]))

        let invalid = operation("invalid", mode: .blocking)
        let targetInvalid = ServerUIFormFlow.Operation(id: invalid.id, kind: .response, service: invalid.service,
                                                       target: .literal(.string("bad")), data: invalid.data,
                                                       timeoutSeconds: 1, mode: .blocking, busyText: nil, when: nil,
                                                       reuse: false, idempotencyKey: nil, failWhen: nil,
                                                       failureText: invalid.failureText, blocksSubmit: false,
                                                       assign: [], then: [], status: [], exitWhileBusy: nil)
        let invalidEngine = ServerUIFormFlowEngine(flow: flow(operations: [targetInvalid], primaryActions: [.run(operation: "invalid")]),
                                                   reader: ServerUIFormFlowEmptyReading(), host: host)
        await invalidEngine.press("primary")
        #expect(host.requests.count == 1)
        #expect(invalidEngine.states["invalid"] == .failed)
    }

    @Test func richReaderValuesAndExitDecisionsRoundTrip() async throws {
        let host = ServerUIFormFlowManualHost()
        let engine = ServerUIFormFlowEngine(flow: flow(operations: [operation("save")]),
                                            reader: ServerUIFormFlowRichReading(), host: host)
        #expect(engine.evaluate(.rawState(sourceId: "source")) == .null)
        #expect(engine.evaluate(.lastChanged(sourceId: "source")) == .null)
        #expect(engine.evaluate(.control) == .string("control"))
        #expect(engine.evaluate(.controlStopper("stop")) == .number(3))
        #expect(engine.evaluate(.item(path: ["name"])) == .string("Item"))
        #expect(engine.evaluate(.index) == .number(4))
        #expect(engine.evaluate(.param(name: "name")) == .string("parameter"))
        #expect(engine.evaluate(.clock(.now)) == .string("2026-01-02T03:04:05"))
        #expect(engine.evaluate(.viewer(.isAdmin)) == .bool(true))

        let decisions: [ServerUIFormFlowExitDecision] = [
            .close, .confirm(title: "Stop", message: "Wait", confirmLabel: "Stop"), .confirmDiscard,
        ]
        for decision in decisions {
            let encoded = try JSONEncoder().encode(decision)
            #expect(try JSONDecoder().decode(ServerUIFormFlowExitDecision.self, from: encoded) == decision)
        }
        await #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(ServerUIFormFlowExitDecision.self, from: Data("{\"action\":\"unknown\"}".utf8))
        }
    }

    @Test func secondaryPresetsTodayAndSessionDispatchStayAvailable() async throws {
        let host = ServerUIFormFlowManualHost()
        let presets = [ServerUIFormFlow.Preset(label: "Next", add: .days(1))]
        let expiry = ServerUIFormFlow.Field(id: "expiryPreset", key: "expiry", label: "Expiry",
                                            control: .datePresets(presets, also: [.set(key: "active", value: .today(add: .days(2)))]),
                                            placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil)
        let detect = ServerUIFormFlow.Field(id: "camera", key: "code", label: "Camera",
                                            control: .camera(.detect(.init(formats: ["demo.format"], cooldownMilliseconds: 250, onValue: []))),
                                            placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil)
        let photo = ServerUIFormFlow.Field(id: "photo", key: nil, label: "Photo",
                                           control: .camera(.photo(.init(maxSide: 640, quality: 0.8, shutterLabel: "Read", onCapture: []))),
                                           placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil)
        let secondary = ServerUIFormFlow.StepAction(label: .literal(.string("Clear")),
                                                      actions: [.set(key: "title", value: .clear)], enabledWhen: nil)
        let step = ServerUIFormFlow.Step(id: "details", title: nil, instructions: [],
                                         groups: [.init(id: "main", title: nil, footer: nil, visibleWhen: nil,
                                                        fields: [expiry, detect, photo])],
                                         primary: .init(label: .literal(.string("Next")), actions: [], enabledWhen: nil),
                                         secondary: secondary, onEnter: [])
        let value = flow(operations: [operation("save")],
                         draft: [.init(key: "title", kind: .text), .init(key: "expiry", kind: .date),
                                 .init(key: "active", kind: .date), .init(key: "code", kind: .text)],
                         primaryActions: [], steps: [step])
        let engine = ServerUIFormFlowEngine(flow: value, reader: ServerUIFormFlowEmptyReading(), host: host)
        let session = ServerUIFormFlowSession(engine: engine)
        #expect(session.doneTitle == nil && session.doneMessage == nil && session.busyText == nil)
        session.set("title", .string("Item"))
        await session.press("secondary")
        #expect(engine.draft["title"] == nil)
        await session.press("expiryPreset")
        #expect(session.presetSelected(fieldId: "expiryPreset", presetIndex: 0))
        #expect(engine.draft["active"] == .string(ServerUIZonedTime.addCalendarDays(ServerUIZonedTime.calendarDate(host.now(), timeZone: host.timeZone), 2)))
        await session.detect("123")
        #expect(engine.draft["code"] == .string("123"))
        await session.capture("data:image/jpeg;base64,AA==")
        session.clear("code")
        _ = session.canGoBack()
        _ = try await session.checkAvailability()
        #expect(session.exit() == .close)
        session.close()
    }

    @Test func sessionReportsBusyCopyAndExitConfirmation() async throws {
        let host = ServerUIFormFlowManualHost()
        var call: CheckedContinuation<JSONValue, any Error>?
        host.callHandler = { _ in try await withCheckedThrowingContinuation { call = $0 } }
        let running = operation("save", mode: .blocking)
        let confirmation = ServerUIFormFlow.Confirmation(title: "Stop?", message: "A save is running.", confirmLabel: "Stop")
        let exit = ServerUIFormFlow.Exit(whileBusy: .confirm,
                                         confirmation: confirmation,
                                         withChanges: .confirm)
        var busyOperation = running
        busyOperation = ServerUIFormFlow.Operation(id: running.id, kind: running.kind, service: running.service,
                                                    target: running.target, data: running.data,
                                                    timeoutSeconds: running.timeoutSeconds, mode: running.mode,
                                                    busyText: .literal(.string("Saving")), when: running.when,
                                                    reuse: running.reuse, idempotencyKey: running.idempotencyKey,
                                                    failWhen: running.failWhen, failureText: running.failureText,
                                                    blocksSubmit: running.blocksSubmit, assign: running.assign,
                                                    then: running.then, status: running.status, exitWhileBusy: .confirm)
        let engine = ServerUIFormFlowEngine(flow: flow(operations: [busyOperation], primaryActions: [.run(operation: "save")], exit: exit),
                                            reader: ServerUIFormFlowEmptyReading(), host: host)
        let session = ServerUIFormFlowSession(engine: engine)
        Task { await session.press("primary") }
        #expect(await eventually { session.isBusy })
        #expect(session.busyText == "Saving")
        #expect(session.exitConfirmation == confirmation)
        #expect(session.exit() == .confirm(title: "Stop?", message: "A save is running.", confirmLabel: "Stop"))
        #expect(session.exit(confirmed: true) == .close)
        call?.resume(returning: .null)
    }

    // MARK: Production host

    private func makeConnection() -> (HassConnection, HAMockConnection) {
        let mock = HAMockConnection()
        let cache = EntitySnapshotCache(fileURL: FileManager.default.temporaryDirectory
            .appending(path: "form-flow-\(UUID()).json"))
        return (HassConnection(server: .example, store: EntityStore(), snapshotCache: cache, connection: mock), mock)
    }

    private func pending(_ mock: HAMockConnection) async throws -> HAMockConnection.PendingRequest {
        for _ in 0..<500 where mock.pendingRequests.isEmpty { await Task.yield() }
        return try #require(mock.pendingRequests.first)
    }

    @Test func productionHostFormatsResponseFireAndCatalogRequests() async throws {
        let (connection, mock) = makeConnection()
        var refreshed: [ServerUIFormFlow.Refresh] = []
        let now = Date(timeIntervalSince1970: 123)
        let host = HassConnectionFormFlowHost(connection: connection, timeZone: .init(secondsFromGMT: 3_600)!,
                                               now: { now }, uuid: { "fixed" }, refresh: { refreshed.append($0) })
        #expect(host.now() == now)
        #expect(host.timeZone.secondsFromGMT() == 3_600)
        #expect(host.uuid() == "fixed")
        try await host.refresh(.provider("inventory"))
        #expect(refreshed == [.provider("inventory")])

        let response = Task { try await host.call(.init(id: "response", service: "demo.answer",
                                                         target: .object(["entity_id": .string("light.demo_lamp")]),
                                                         data: .object(["number": .number(2)]),
                                                         timeout: .seconds(3), response: true)) }
        let responseRequest = try await pending(mock)
        #expect(responseRequest.request.shouldRetry == false)
        #expect(responseRequest.request.data["domain"] as? String == "demo")
        #expect(responseRequest.request.data["return_response"] as? Bool == true)
        #expect((responseRequest.request.data["target"] as? [String: Any])?["entity_id"] as? String == "light.demo_lamp")
        #expect((responseRequest.request.data["service_data"] as? [String: Any])?["number"] as? Int == 2)
        responseRequest.completion(.success(HAData(value: ["response": ["ok": true]])))
        #expect(try await response.value == .object(["ok": .bool(true)]))

        mock.pendingRequests.removeAll()
        let noTarget = Task { try await host.call(.init(id: "no-target", service: "demo.answer", target: nil,
                                                        data: .object([:]), timeout: .seconds(3), response: true)) }
        let noTargetRequest = try await pending(mock)
        noTargetRequest.completion(.success(HAData(value: ["response": ["bare": true]])))
        #expect(try await noTarget.value == .object(["bare": .bool(true)]))

        mock.pendingRequests.removeAll()
        let arrayResponse = Task { try await host.call(.init(id: "array-response", service: "demo.answer",
                                                              target: .array([.string("x")]), data: .object([:]),
                                                              timeout: .seconds(3), response: true)) }
        let arrayResponseRequest = try await pending(mock)
        #expect(arrayResponseRequest.request.data["return_response"] as? Bool == true)
        arrayResponseRequest.completion(.success(HAData(value: ["response": ["array": true]])))
        #expect(try await arrayResponse.value == .object(["array": .bool(true)]))

        mock.pendingRequests.removeAll()
        let fire = Task { try await host.call(.init(id: "fire", service: "demo.fire", target: .array([.string("x")]),
                                                     data: .object(["value": .bool(true)]),
                                                     timeout: .seconds(3), response: false)) }
        let fireRequest = try await pending(mock)
        #expect(fireRequest.request.data["return_response"] == nil)
        #expect(fireRequest.request.data["target"] as? [String] == ["x"])
        fireRequest.completion(.success(HAData(value: [:])))
        #expect(try await fire.value == .null)

        mock.pendingRequests.removeAll()
        let catalog = Task { try await host.serviceNames() }
        let catalogRequest = try await pending(mock)
        catalogRequest.completion(.success(HAData(value: ["demo": ["answer": [:], "fire": [:]]])))
        #expect(try await catalog.value == ["demo.answer", "demo.fire"])
    }

    @Test func productionHostSurfacesTypedFormattingAndTransportFailures() async throws {
        let (connection, mock) = makeConnection()
        let host = HassConnectionFormFlowHost(connection: connection)
        #expect(!host.uuid().isEmpty)
        _ = host.now()
        try await host.refresh(.source("refresh"))
        try await host.sleep(.zero)
        await #expect(throws: ServerUIFormFlowHostError.self) {
            _ = try await host.call(.init(id: "bad", service: "invalid", target: nil, data: .object([:]),
                                          timeout: .seconds(1), response: false))
        }
        await #expect(throws: ServerUIFormFlowHostError.self) {
            _ = try await host.call(.init(id: "bad", service: "demo.call", target: nil, data: .null,
                                          timeout: .seconds(1), response: false))
        }

        let transport = Task { try await host.call(.init(id: "transport", service: "demo.call", target: nil,
                                                          data: .object([:]), timeout: .seconds(1), response: false)) }
        let request = try await pending(mock)
        request.completion(.failure(.internal(debugDescription: "offline")))
        await #expect(throws: ServerUIFormFlowHostError.self) { try await transport.value }
        #expect(ServerUIFormFlowHostError.timeout.errorDescription == "The operation timed out.")
        #expect(ServerUIFormFlowHostError.transport("bad").errorDescription == "bad")
    }

    @Test func productionHostMapsCommandDeadlinesToTimeouts() async throws {
        let (connection, mock) = makeConnection()
        connection.commandSleeper = { _ in }
        let host = HassConnectionFormFlowHost(connection: connection)
        let task = Task { try await host.call(.init(id: "timeout", service: "demo.call", target: nil,
                                                    data: .object([:]), timeout: .seconds(1), response: false)) }
        _ = try await pending(mock)
        await #expect(throws: ServerUIFormFlowHostError.timeout) { try await task.value }
    }

}
