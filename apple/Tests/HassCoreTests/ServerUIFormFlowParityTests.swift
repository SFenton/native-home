import Foundation
import Testing
@testable import HassCore

@MainActor
private final class ServerUIFormFlowParityHost: ServerUIFormFlowHost {
    enum Answer {
        case immediate(JSONValue)
        case held(JSONValue)
        case failure(ServerUIFormFlowHostError)
    }

    struct Call: Equatable {
        let service: String
        let data: JSONValue
    }

    var queues: [String: [Answer]] = [:]
    private(set) var calls: [Call] = []
    private var held: [String: [(JSONValue, CheckedContinuation<JSONValue, any Error>)]] = [:]
    private var uuidCount = 0
    let timeZone = TimeZone(identifier: "UTC")!
    let clock = Date(timeIntervalSince1970: 1_795_000_000)

    func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue {
        calls.append(Call(service: request.service, data: request.data))
        guard var queue = queues[request.id], !queue.isEmpty else {
            throw ServerUIFormFlowHostError.transport("No scripted answer for \(request.id)")
        }
        let answer = queue.removeFirst()
        queues[request.id] = queue
        switch answer {
        case .immediate(let value): return value
        case .failure(let error): throw error
        case .held(let value):
            return try await withCheckedThrowingContinuation { continuation in
                held[request.id, default: []].append((value, continuation))
            }
        }
    }

    func settleHeld(_ id: String) {
        guard var queue = held[id], !queue.isEmpty else { return }
        let item = queue.removeFirst()
        held[id] = queue
        item.1.resume(returning: item.0)
    }

    var hasHeld: (String) -> Bool { { [weak self] id in !(self?.held[id]?.isEmpty ?? true) } }
    func now() -> Date { clock }
    func uuid() -> String {
        uuidCount += 1
        return "flow-\(uuidCount)"
    }
    func refresh(_ target: ServerUIFormFlow.Refresh) async throws {}
    func sleep(_ duration: Duration) async throws { try await Task.sleep(for: duration) }
    func serviceNames() async throws -> Set<String> { Set(queues.keys.map { "evershelf.\($0)" }) }
}

private struct ServerUIFormFlowParityReading: ServerUIReading {
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
    var viewer: ServerUIViewer? { nil }
    var clock: ServerUIClock? { .init(now: "2026-11-21T12:00:00", utcOffsetMinutes: 0) }
}

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ServerUIFormFlowParityTests {
    private static let barcode = "12345"
    private static let image = "data:image/jpeg;base64,AAA="

    private enum Trace {
        case found
        case notFound
        case manual
        case barcodeUsed
        case expiryRead
        case retryAfterAddFailure
    }

    @Test func foundTraceMatchesTheLegacyScanner() async throws {
        try await assertParity(.found)
    }

    @Test func notFoundTraceMatchesTheLegacyScanner() async throws {
        try await assertParity(.notFound)
    }

    @Test func manualEntryTraceMatchesTheLegacyScanner() async throws {
        try await assertParity(.manual)
    }

    @Test func barcodeAlreadyUsedTraceMatchesTheLegacyScanner() async throws {
        try await assertParity(.barcodeUsed)
    }

    @Test func expiryReadTraceMatchesTheLegacyScanner() async throws {
        try await assertParity(.expiryRead)
    }

    @Test func retryAfterAddFailureMatchesKeysAndCalls() async throws {
        try await assertParity(.retryAfterAddFailure)
    }

    // MARK: Harness

    private static let addItemFlow: ServerUIFormFlow = {
        let url = ServerUIContractCorpusTests.directory.appendingPathComponent("evaluation/form-flow-add-item-happy.json")
        let file = try! JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        var compiler = ServerUICompositionCompiler()
        return try! compiler.formFlow(Cursor(file["subject"]?["formflow"] ?? .null, ""), evaluationOnly: true)
    }()

    private func assertParity(_ trace: Trace) async throws {
        let engineHost = ServerUIFormFlowParityHost()
        let caller = InventoryStubCaller()
        configure(trace, engineHost: engineHost, caller: caller)
        let engine = ServerUIFormFlowEngine(flow: Self.addItemFlow, reader: ServerUIFormFlowParityReading(), host: engineHost)
        let model = ScanItemModel(space: .allFood, client: EverShelfClient(caller: caller),
                                  calendar: InventoryFixtures.calendar(year: 2026, month: 11, day: 21))
        var keyCount = 0
        model.makeIdempotencyKey = {
            keyCount += 1
            return "legacy-\(keyCount)"
        }

        switch trace {
        case .found:
            await runFound(engine: engine, host: engineHost, model: model)
            #expect(model.expiryDate == engine.draft["expiry"]?.string)
            #expect(model.addStatus == .added && engine.done)
        case .notFound:
            await engine.scan(Self.barcode)
            await model.didDetectBarcode(Self.barcode)
            #expect(engine.status?.text == model.statusMessage)
            #expect(model.barcodeForwardDisabled)
            #expect(!model.canAdd && engine.draft["name"] == nil)
            await engine.press("primary")
            await engine.press("primary")
            await engine.press("primary")
            await model.add()
            #expect(engine.error == model.addError)
        case .manual:
            await engine.press("manualName")
            engine.set("name", .string("Loose Tomatoes"))
            model.enterNameManually()
            model.setName("Loose Tomatoes")
            await engine.press("primary")
            #expect(await eventually { engine.states["suggest"] == .succeeded })
            model.goToExpiryStep()
            #expect(await eventually { model.locationStatus != .checking && model.locationStatus != .fallback })
            #expect(engine.stepID == "expiry" && model.step == .expiry)
            #expect(engine.draft["name"]?.string == model.name)
        case .barcodeUsed:
            await engine.scan(Self.barcode)
            await model.didDetectBarcode(Self.barcode)
            #expect(await eventually { engine.states["prepare"] == .failed })
            model.goToExpiryStep()
            #expect(await eventually { caller.calls.contains { $0.name == "evershelf.prepare_scanned_product" } })
            await engine.press("primary")
            await engine.press("primary")
            let submit = Task { await engine.press("primary") }
            #expect(await eventually { engineHost.hasHeld("prepare") })
            engineHost.settleHeld("prepare")
            await submit.value
            model.goToReviewStep()
            await model.add()
            #expect(engine.error == model.addError)
            #expect(!engine.done && model.addStatus != .added)
        case .expiryRead:
            await engine.scan(Self.barcode)
            await model.didDetectBarcode(Self.barcode)
            await prepareAndEnterExpiry(engine: engine, host: engineHost, model: model)
            await engine.capture(Self.image)
            await model.readExpiry(jpeg: Data([0, 0]))
            #expect(engine.draft["expiry"]?.string == "2027-01-31")
            #expect(model.expiryDate == "2027-01-31")
            #expect(engine.status?.text == model.statusMessage)
        case .retryAfterAddFailure:
            await runFound(engine: engine, host: engineHost, model: model, add: false)
            await finishAdd(engine: engine, model: model)
            #expect(!engine.done && model.addStatus != .added)
            await finishAdd(engine: engine, model: model)
            #expect(!engine.done && model.addStatus != .added)
            engine.set("name", .string("Tomatoes Two"))
            model.setName("Tomatoes Two")
            await finishAdd(engine: engine, model: model)
            #expect(engine.done && model.addStatus == .added)
        }

        let engineCalls = Self.normalized(engineHost.calls)
        let legacyCalls = Self.normalized(caller.calls)
        #expect(engineCalls.count == legacyCalls.count, "\(trace) call count")
        for (actual, expected) in zip(engineCalls, legacyCalls) {
            #expect(actual.0 == expected.0 && actual.1 == expected.1, "\(trace) call \(actual.0)")
        }
        #expect(engine.error == model.addError, "\(trace) blocking copy")
    }

    private func runFound(engine: ServerUIFormFlowEngine, host: ServerUIFormFlowParityHost,
                          model: ScanItemModel, add: Bool = true) async {
        await engine.scan(Self.barcode)
        await model.didDetectBarcode(Self.barcode)
        await prepareAndEnterExpiry(engine: engine, host: host, model: model)
        await engine.capture(Self.image)
        await model.readExpiry(jpeg: Data([0, 0]))
        await engine.press("primary")
        model.goToReviewStep()
        if add { await finishAdd(engine: engine, model: model) }
    }

    private func prepareAndEnterExpiry(engine: ServerUIFormFlowEngine, host: ServerUIFormFlowParityHost,
                                       model: ScanItemModel) async {
        #expect(await eventually { engine.states["suggest"] == .succeeded })
        await engine.press("primary")
        model.goToExpiryStep()
        #expect(await eventually { model.locationStatus != .checking && model.locationStatus != .fallback })
    }

    private func finishAdd(engine: ServerUIFormFlowEngine, model: ScanItemModel) async {
        await engine.press("primary")
        await model.add()
    }

    private func configure(_ trace: Trace, engineHost: ServerUIFormFlowParityHost,
                           caller: InventoryStubCaller) {
        let found = JSONValue.object(["found": .bool(true), "product": .object([
            "id": .number(42), "name": .string("Tomatoes"), "brand": .string("Garden"),
            "category": .string("canned"), "barcode": .string(Self.barcode), "prepared_food": .bool(false),
        ])])
        let notFound: JSONValue = .object(["found": .bool(false)])
        let prepared: JSONValue = .object(["success": .bool(true), "id": .string("42"),
                                           "product_fingerprint": .string(String(repeating: "f", count: 64)), "prepared_food": .bool(false)])
        let suggested: JSONValue = .object(["success": .bool(true), "location": .string("dispensa"), "source": .string("history_barcode")])
        let expiry: JSONValue = .object(["success": .bool(true), "found": .bool(true), "expiry_date": .string("2027-01-31")])
        let added: JSONValue = .object(["success": .bool(true)])
        let failedAdd: JSONValue = .object(["success": .bool(false), "message": .string("Could not add item.")])
        let barcodeFailure: JSONValue = .object(["success": .bool(false), "message": .string("Barcode is already used.")])

        func set(_ id: String, service: String? = nil, _ values: [JSONValue]) {
            engineHost.queues[id] = values.map { .immediate($0) }
            caller.queued[service ?? Self.service(id)] = values.map(Result.success)
        }
        switch trace {
        case .found:
            set("resolve", service: "resolve_barcode", [found]); set("prepare", service: "prepare_scanned_product", [prepared])
            set("suggest", service: "suggest_location", [suggested]); set("readExpiry", service: "read_expiry_image", [expiry]); set("add", service: "add_scanned_item", [added])
        case .notFound:
            set("resolve", service: "resolve_barcode", [notFound])
        case .manual:
            set("prepare", service: "prepare_scanned_product", [prepared]); set("suggest", service: "suggest_location", [suggested]); set("add", service: "add_scanned_item", [added])
        case .barcodeUsed:
            set("resolve", service: "resolve_barcode", [found])
            engineHost.queues["prepare"] = [.immediate(barcodeFailure), .held(barcodeFailure)]
            caller.queued["prepare_scanned_product"] = [.success(barcodeFailure), .success(barcodeFailure)]
        case .expiryRead:
            set("resolve", service: "resolve_barcode", [found]); set("prepare", service: "prepare_scanned_product", [prepared])
            set("suggest", service: "suggest_location", [suggested]); set("readExpiry", service: "read_expiry_image", [expiry])
        case .retryAfterAddFailure:
            set("resolve", service: "resolve_barcode", [found]); set("prepare", service: "prepare_scanned_product", [prepared, prepared])
            set("suggest", service: "suggest_location", [suggested, suggested]); set("readExpiry", service: "read_expiry_image", [expiry])
            set("add", service: "add_scanned_item", [failedAdd, failedAdd, added])
        }
    }

    private static func service(_ id: String) -> String {
        switch id {
        case "resolve": "resolve_barcode"
        case "prepare": "prepare_scanned_product"
        case "suggest": "suggest_location"
        case "readExpiry": "read_expiry_image"
        case "add": "add_scanned_item"
        default: id
        }
    }

    private static func normalized(_ calls: [ServerUIFormFlowParityHost.Call]) -> [(String, String)] {
        var identifiers: [String: Int] = [:]
        return calls.map { call in (call.service, canonical(call.data, identifiers: &identifiers)) }
    }

    private static func normalized(_ calls: [(name: String, data: [String: JSONValue])]) -> [(String, String)] {
        var identifiers: [String: Int] = [:]
        return calls.map { call in (call.name, canonical(.object(call.data), identifiers: &identifiers)) }
    }

    private static func canonical(_ data: JSONValue, identifiers: inout [String: Int]) -> String {
        guard case var .object(object) = data else { return ServerUICompositionJSON.canonical(data) }
        if case let .string(value)? = object["idempotency_key"] {
            let number = identifiers[value] ?? identifiers.count + 1
            identifiers[value] = number
            object["idempotency_key"] = .string("<uuid:\(number)>")
        }
        return ServerUICompositionJSON.canonical(.object(object))
    }
}
