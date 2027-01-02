import Foundation
import XCTest
@testable import HassCore

final class ServerUIActionEvaluationTests: XCTestCase {
    private struct Evaluation: Decodable {
        let name: String
        let subject: Subject
        let events: [Event]
        let expected: Observed
    }
    private struct Subject: Decodable {
        let steps: [JSONValue]
        let undo: JSONValue?
        let sequences: [String: Sequence]?
        let calls: [JSONValue]?
        let site: String?
        let form: JSONValue?
        let refresh: String?
        let initial: Initial?
        let read: Read?
        let observeLocal: Bool?
        let observeLocals: [String]?
        let observePrompts: Bool?
        let observePending: Bool?
        let observeFailed: Bool?
        let observeSending: Bool?
        let observeProjected: Bool?
        let observeResults: Bool?
        let observeRequests: Bool?
    }
    private struct Sequence: Decodable {
        let steps: [JSONValue]
        let undo: JSONValue?
        let controlKey: String?
        let visualSite: String?
    }
    private struct Initial: Decodable {
        let initialValues: [String: JSONValue]?
        let live: [Live]?
        let rows: [JSONValue]?
        private enum CodingKeys: String, CodingKey { case initialValues = "local", live, rows }
    }
    private struct Read: Decodable { let id: String; let path: [String] }
    private struct Live: Decodable { let id: String; let path: [String]; let value: JSONValue }
    private struct Publish: Decodable { let source: String; let rows: [JSONValue] }
    private struct Local: Decodable { let id: String; let value: JSONValue }
    private struct SetDraft: Decodable { let key: String; let value: JSONValue }
    private struct Dispatch: Decodable {
        let id: String
        let controlKey: String?
        let visualSite: String?
        let policy: String?
        private enum CodingKeys: String, CodingKey { case id, controlKey, visualSite, policy }
        init(from decoder: Decoder) throws {
            if let scalar = try? decoder.singleValueContainer().decode(String.self) {
                id = scalar; controlKey = nil; visualSite = nil; policy = nil
            } else {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                id = try values.decode(String.self, forKey: .id)
                controlKey = try values.decodeIfPresent(String.self, forKey: .controlKey)
                visualSite = try values.decodeIfPresent(String.self, forKey: .visualSite)
                policy = try values.decodeIfPresent(String.self, forKey: .policy)
            }
        }
    }
    private struct Event: Decodable {
        let start: Bool?
        let sequence: String?
        let call: Dispatch?
        let settle: String?
        let response: JSONValue?
        let hasResponse: Bool
        let unwrap: Bool?
        let error: String?
        let tick: Int?
        let live: Live?
        let publish: Publish?
        let choose: String?
        let confirm: Bool?
        let undo: Bool?
        let revision: Int?
        let localValue: Local?
        let openForm: Bool?
        let closeForm: Bool?
        let press: String?
        let set: SetDraft?
        let expect: Observed?
        private enum CodingKeys: String, CodingKey {
            case start, sequence, call, settle, response, unwrap, error, tick, live, publish, choose, confirm, undo, revision, localValue = "local", openForm, closeForm, press, set, expect
        }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            start = try values.decodeIfPresent(Bool.self, forKey: .start); sequence = try values.decodeIfPresent(String.self, forKey: .sequence)
            call = try values.decodeIfPresent(Dispatch.self, forKey: .call)
            settle = try values.decodeIfPresent(String.self, forKey: .settle); response = try values.decodeIfPresent(JSONValue.self, forKey: .response)
            hasResponse = values.contains(.response); unwrap = try values.decodeIfPresent(Bool.self, forKey: .unwrap)
            error = try values.decodeIfPresent(String.self, forKey: .error); tick = try values.decodeIfPresent(Int.self, forKey: .tick)
            live = try values.decodeIfPresent(Live.self, forKey: .live); publish = try values.decodeIfPresent(Publish.self, forKey: .publish)
            choose = try values.decodeIfPresent(String.self, forKey: .choose); confirm = try values.decodeIfPresent(Bool.self, forKey: .confirm)
            undo = try values.decodeIfPresent(Bool.self, forKey: .undo); revision = try values.decodeIfPresent(Int.self, forKey: .revision)
            localValue = try values.decodeIfPresent(Local.self, forKey: .localValue); openForm = try values.decodeIfPresent(Bool.self, forKey: .openForm)
            closeForm = try values.decodeIfPresent(Bool.self, forKey: .closeForm); press = try values.decodeIfPresent(String.self, forKey: .press)
            set = try values.decodeIfPresent(SetDraft.self, forKey: .set); expect = try values.decodeIfPresent(Observed.self, forKey: .expect)
        }
    }
    private struct Request: Decodable, Equatable { let id: String; let data: JSONValue }
    private struct Observed: Decodable, Equatable {
        let state: String?
        let sent: [String]?
        let pending: Bool?
        let failed: Bool?
        let sending: Bool?
        let localValue: JSONValue?
        let locals: [String: JSONValue]?
        let projected: [JSONValue]?
        let toast: Bool?
        let failure: String?
        let prompts: [String]?
        let entity: JSONValue?
        let results: [JSONValue]?
        let requests: [Request]?
        let form: String?
        let has: Set<String>
        private enum CodingKeys: String, CodingKey { case state, sent, pending, failed, sending, localValue = "local", locals, projected, toast, failure, prompts, entity, results, requests, form }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            state = try values.decodeIfPresent(String.self, forKey: .state); sent = try values.decodeIfPresent([String].self, forKey: .sent)
            pending = try values.decodeIfPresent(Bool.self, forKey: .pending); failed = try values.decodeIfPresent(Bool.self, forKey: .failed)
            sending = try values.decodeIfPresent(Bool.self, forKey: .sending); localValue = try values.decodeIfPresent(JSONValue.self, forKey: .localValue)
            locals = try values.decodeIfPresent([String: JSONValue].self, forKey: .locals)
            projected = try values.decodeIfPresent([JSONValue].self, forKey: .projected); toast = try values.decodeIfPresent(Bool.self, forKey: .toast)
            failure = try values.decodeIfPresent(String.self, forKey: .failure); prompts = try values.decodeIfPresent([String].self, forKey: .prompts)
            entity = try values.decodeIfPresent(JSONValue.self, forKey: .entity); results = try values.decodeIfPresent([JSONValue].self, forKey: .results)
            requests = try values.decodeIfPresent([Request].self, forKey: .requests); form = try values.decodeIfPresent(String.self, forKey: .form)
            has = Set(values.allKeys.map(\.rawValue))
        }
        init(_ values: [String: Any] = [:]) {
            state = values["state"] as? String; sent = values["sent"] as? [String]; pending = values["pending"] as? Bool
            failed = values["failed"] as? Bool; sending = values["sending"] as? Bool; localValue = values["local"] as? JSONValue
            locals = values["locals"] as? [String: JSONValue]
            projected = values["projected"] as? [JSONValue]; toast = values["toast"] as? Bool; failure = values["failure"] as? String
            prompts = values["prompts"] as? [String]; entity = values["entity"] as? JSONValue; results = values["results"] as? [JSONValue]
            requests = values["requests"] as? [Request]; form = values["form"] as? String; has = Set(values.keys)
        }
        func assert(_ expected: Observed, _ name: String) {
            for key in expected.has.sorted() {
                switch key {
                case "state": XCTAssertEqual(state, expected.state, "\(name): \(key)")
                case "sent": XCTAssertEqual(sent ?? [], expected.sent ?? [], "\(name): \(key)")
                case "pending": XCTAssertEqual(pending ?? false, expected.pending ?? false, "\(name): \(key)")
                case "failed": XCTAssertEqual(failed ?? false, expected.failed ?? false, "\(name): \(key)")
                case "sending": XCTAssertEqual(sending ?? false, expected.sending ?? false, "\(name): \(key)")
                case "local": XCTAssertEqual(localValue ?? .null, expected.localValue ?? .null, "\(name): \(key)")
                case "locals": XCTAssertEqual(locals, expected.locals, "\(name): \(key)")
                case "projected": XCTAssertEqual(projected, expected.projected, "\(name): \(key)")
                case "toast": XCTAssertEqual(toast, expected.toast, "\(name): \(key)")
                case "failure": XCTAssertEqual(failure, expected.failure, "\(name): \(key)")
                case "prompts": XCTAssertEqual(prompts ?? [], expected.prompts ?? [], "\(name): \(key)")
                case "entity": XCTAssertEqual(entity ?? .null, expected.entity ?? .null, "\(name): \(key)")
                case "results": XCTAssertEqual(results ?? [], expected.results ?? [], "\(name): \(key)")
                case "requests": XCTAssertEqual(requests, expected.requests, "\(name): \(key)")
                case "form": XCTAssertEqual(form, expected.form, "\(name): \(key)")
                default: XCTFail("\(name): unknown observation \(key)")
                }
            }
        }
    }
    @MainActor
    private final class Clock: RevertScheduler {
        final class Work: ScheduledWork { var cancelled = false; func cancel() { cancelled = true } }
        var now = 0
        var tasks: [(Int, Work, @MainActor () -> Void)] = []
        func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
            let item = Work(), parts = delay.components
            let ms = Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
            tasks.append((now + ms, item, work)); return item
        }
        func advance(_ ms: Int) {
            let end = now + ms
            for (at, item, work) in tasks.sorted(by: { $0.0 < $1.0 }) where at <= end && !item.cancelled {
                now = at; work(); item.cancelled = true
            }
            now = end
        }
        func sleep(_ ms: Int) async {
            if ms <= 500 { return }
            await withCheckedContinuation { continuation in _ = schedule(after: .milliseconds(ms)) { continuation.resume() } }
        }
    }
    private struct Reading: ServerUIReading {
        let live: @MainActor (String, [String]) -> JSONValue?
        var viewer: ServerUIViewer? { nil }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult {
            MainActor.assumeIsolated { live(sourceId, path).map { .value($0) } ?? .unavailable }
        }
    }
    @MainActor
    private final class Harness: ServerUIFormFlowHost {
        private let entity = ["light", "demo"].joined(separator: ".")
        var live: [String: JSONValue] = [:]
        var values: [String: JSONValue] = ["demo": .bool(false)]
        var revision = 0
        var sent: [String] = []
        var requests: [Request] = []
        var pending: [String: [CheckedContinuation<JSONValue, any Error>]] = [:]
        var confirmation: Bool?
        var confirmations: [CheckedContinuation<Bool, Never>] = []
        var prompts: [String] = []
        var choice: String?
        var choices: [CheckedContinuation<String?, Never>] = []
        var toast: (@MainActor () async -> Void)?
        var failure: String?
        var rows: [JSONValue] = [.object(["id": .string("one"), "text": .string("old")])]
        let store: GenericOptimisticStore
        let engine: ServerUIActionEngine
        let clock = Clock()
        init(_ subject: Subject) {
            let clock = self.clock
            let store = GenericOptimisticStore(scheduler: clock, now: { Date(timeIntervalSince1970: Double(clock.now) / 1000) })
            self.store = store
            var host = ServerUIActionHost { _ in .null }
            engine = ServerUIActionEngine(host: host, store: store)
            live["\(entity)/state"] = .string("off")
            for (id, value) in subject.initial?.initialValues ?? [:] { values[id] = value }
            for item in subject.initial?.live ?? [] { live["\(item.id)/\(item.path.joined(separator: "/"))"] = item.value }
            if let rows = subject.initial?.rows { self.rows = rows }
            host.call = { [weak self] call in
                guard let self else { return .null }
                self.sent.append(call.id); self.requests.append(Request(id: call.id, data: call.data))
                return try await withCheckedThrowingContinuation { self.pending[call.id, default: []].append($0) }
            }
            host.sleep = { [weak self] ms in if let self { await self.clock.sleep(ms) } }
            host.later = { [weak self] ms, work in self?.clock.schedule(after: .milliseconds(ms), work) ?? TaskRevertScheduler().schedule(after: .milliseconds(ms), work) }
            host.uuid = { "00000000-0000-4000-8000-000000000001" }
            host.revision = { [weak self] in self?.revision ?? 0 }
            host.environment = { [weak self] in self?.reading() }
            host.liveEnvironment = host.environment
            host.localValue = { [weak self] in self?.values[$0] }
            host.setLocal = { [weak self] id, value in self?.values[id] = value; return true }
            host.target = { [weak self] in $0 == "source" ? self?.entity : $0 }
            host.confirm = { [weak self] step, _ in
                guard let self else { return false }
                if let id = step["id"]?.string ?? step["title"]?.string { self.prompts.append(id) }
                if let value = self.confirmation { return value }
                return await withCheckedContinuation { self.confirmations.append($0) }
            }
            host.choose = { [weak self] _, _ in
                guard let self else { return nil }
                if let value = self.choice { return value }
                return await withCheckedContinuation { self.choices.append($0) }
            }
            if subject.refresh == "hang" { host.refresh = { _ in try await Task.sleep(for: .seconds(3600)) } }
            host.failure = { [weak self] in self?.failure = $0 }
            engine.replaceHost(host)
            store.localValue = { [weak self] in self?.values[$0] }
            store.setLocal = { [weak self] id, value in self?.values[id] = value }
            store.rows = { [weak self] _ in self?.rows ?? [] }
        }
        func reading() -> Reading { Reading(live: { [weak self] source, path in self?.live["\(source)/\(path.joined(separator: "/"))"] }) }
        func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue {
            sent.append(request.id); requests.append(Request(id: request.id, data: request.data))
            return try await withCheckedThrowingContinuation { pending[request.id, default: []].append($0) }
        }
        func now() -> Date { Date(timeIntervalSince1970: Double(clock.now) / 1000) }
        var timeZone: TimeZone { TimeZone(secondsFromGMT: 0)! }
        func uuid() -> String { "00000000-0000-4000-8000-000000000001" }
        func refresh(_ target: ServerUIFormFlow.Refresh) async throws {}
        func sleep(_ duration: Duration) async throws {
            let parts = duration.components
            await clock.sleep(Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000))
        }
        func serviceNames() async throws -> Set<String> { [] }
    }

    @MainActor
    func testSharedActionEvaluationCorpus() async throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/evaluation")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("action-engine-") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertEqual(files.count, 60)
        for file in files {
            let fixture = try JSONDecoder().decode(Evaluation.self, from: ServerUIContractCorpusTests.data( file))
            let harness = Harness(fixture.subject)
            var task: Task<ServerUIActionOutcome, Never>?
            var outcome: ServerUIActionOutcome?
            var latest = 0
            var recorded: Int?
            var results: [JSONValue] = []
            var form: ServerUIFormFlowEngine?
            func flush() async { for _ in 0..<40 { await Task.yield() } }
            func track(_ value: Task<ServerUIActionOutcome, Never>) {
                latest += 1
                let ticket = latest
                task = value
                outcome = nil
                Task { @MainActor in
                    let result = await value.value
                    if ticket == latest { outcome = result }
                }
            }
            func start(_ name: String?) {
                let subject = fixture.subject
                let named = name.flatMap { subject.sequences?[$0] }
                if let name, named == nil { XCTFail("\(fixture.name): no sequence \(name)"); return }
                var raw: [String: JSONValue] = ["type": .string("sequence"), "steps": .array(named?.steps ?? subject.steps)]
                let undo = named != nil ? named?.undo : subject.undo
                if let undo { raw["undo"] = undo }
                let sequence = ServerUIActionSequence(evaluating: .object(raw))
                let site = named?.visualSite ?? subject.site ?? "tile"
                let key = named?.controlKey ?? subject.site ?? "tile"
                track(Task { @MainActor in
                    await harness.engine.sequence(sequence, controlKey: key, visualSite: site) { _, _, _, undo in harness.toast = undo }
                })
            }
            func observed() -> Observed {
                let site = fixture.subject.site ?? "tile"
                let projected = harness.store.project("pipeline", harness.rows)
                var values: [String: Any] = [:]
                if let form {
                    let snapshot = form.snapshot()
                    values["state"] = snapshot.done ? "succeeded" : snapshot.ops.values.contains(.running) ? "running" : snapshot.ops.values.contains(.failed) ? "failed" : "idle"
                    values["form"] = snapshot.step
                } else { values["state"] = outcome?.state.rawValue ?? "running" }
                if !harness.sent.isEmpty { values["sent"] = harness.sent }
                if harness.store.isPending(site) || fixture.subject.observePending == true { values["pending"] = harness.store.isPending(site) }
                if harness.store.isFailed(site) || fixture.subject.observeFailed == true { values["failed"] = harness.store.isFailed(site) }
                if fixture.subject.observeSending == true { values["sending"] = harness.engine.isSending(site) }
                if fixture.subject.observeLocal == true { values["local"] = harness.values["demo"] ?? .null }
                if let ids = fixture.subject.observeLocals { values["locals"] = Dictionary(uniqueKeysWithValues: ids.map { ($0, harness.values[$0] ?? .null) }) }
                if fixture.subject.observeProjected == true || projected != harness.rows { values["projected"] = projected }
                if harness.toast != nil { values["toast"] = true }
                if let failure = harness.failure { values["failure"] = failure }
                if fixture.subject.observePrompts == true { values["prompts"] = harness.prompts }
                if let read = fixture.subject.read { values["entity"] = harness.store.entity(read.id, read.path) ?? .null }
                if fixture.subject.observeResults == true { values["results"] = results }
                if fixture.subject.observeRequests == true { values["requests"] = harness.requests }
                return Observed(values)
            }
            for event in fixture.events {
                if event.start == true { start(event.sequence) }
                if let dispatch = event.call {
                    guard let raw = fixture.subject.calls?.first(where: { $0["id"]?.string == dispatch.id }) else {
                        XCTFail("\(fixture.name): no call \(dispatch.id)"); continue
                    }
                    var call = ServerUINormalizedCall(id: dispatch.id, domain: raw["domain"]?.string ?? "", service: raw["service"]?.string ?? "")
                    call.data = raw["data"] ?? .object([:]); call.response = raw["response"]?.bool ?? false
                    if let ms = raw["timeoutMs"]?.number { call.timeoutMs = Int(ms) }
                    call.retrySafe = raw["retrySafe"]?.bool ?? false; call.idempotencyKey = raw["idempotencyKey"]?.string
                    if let attempts = raw["retry"]?["attempts"]?.number { call.retry = (Int(attempts), Int(raw["retry"]?["delayMs"]?.number ?? 0)) }
                    call.optimistic = raw["optimistic"]?.array ?? []
                    let policy: ServerUIActionEngine.DuplicatePolicy
                    switch dispatch.policy { case "latest": policy = .latest; case "reuse": policy = .reuse; case "replace": policy = .replace; default: policy = .ignore }
                    track(Task { @MainActor in
                        await harness.engine.call(call, controlKey: dispatch.controlKey ?? "tile", visualSite: dispatch.visualSite ?? "tile", policy: policy)
                    })
                }
                if let id = event.settle {
                    guard !harness.pending[id, default: []].isEmpty else { XCTFail("\(fixture.name): no call \(id)"); continue }
                    let continuation = harness.pending[id]!.removeFirst()
                    if let failure = event.error { continuation.resume(throwing: ServerUIActionFailure(rawValue: failure) ?? .transport) }
                    else {
                        let value = event.hasResponse ? (event.response ?? .null) : .object([:])
                        continuation.resume(returning: event.unwrap == true ? value.extractingServicePayload() : value)
                    }
                }
                if let ms = event.tick { harness.clock.advance(ms) }
                if let value = event.live {
                    harness.live["\(value.id)/\(value.path.joined(separator: "/"))"] = value.value
                    harness.store.live(.entity(value.id, value.path), value.value)
                }
                if let value = event.publish { harness.rows = value.rows; harness.store.sourcePublished(value.source, value.rows) }
                if let value = event.choose {
                    harness.choice = value
                    for continuation in harness.choices { continuation.resume(returning: value) }; harness.choices.removeAll()
                }
                if let value = event.confirm {
                    harness.confirmation = value
                    for continuation in harness.confirmations { continuation.resume(returning: value) }; harness.confirmations.removeAll()
                }
                if let value = event.revision { harness.revision = value }
                if let value = event.localValue { harness.values[value.id] = value.value }
                if event.undo == true, let toast = harness.toast { Task { @MainActor in await toast() } }
                if event.openForm == true {
                    guard let raw = fixture.subject.form else { XCTFail("\(fixture.name): no form"); continue }
                    var compiler = ServerUICompositionCompiler()
                    let flow = try compiler.formFlow(Cursor(raw, ""), evaluationOnly: true)
                    form = ServerUIFormFlowEngine(flow: flow, reader: harness.reading(), host: harness)
                }
                if event.closeForm == true { form?.close(); form = nil }
                if let press = event.press { if let form { Task { @MainActor in await form.press(press) } } else { XCTFail("\(fixture.name): no open form") } }
                if let set = event.set { if let form { form.set(set.key, set.value) } else { XCTFail("\(fixture.name): no open form") } }
                await flush()
                if fixture.subject.observeResults == true, let outcome, recorded != latest, let result = outcome.result {
                    results.append(result); recorded = latest
                }
                if let expected = event.expect { observed().assert(expected, fixture.name) }
            }
            if outcome != nil, let task { _ = await task.value }
            await flush()
            if fixture.subject.observeResults == true, let outcome, recorded != latest, let result = outcome.result { results.append(result) }
            form?.close()
            observed().assert(fixture.expected, fixture.name)
        }
    }
}
