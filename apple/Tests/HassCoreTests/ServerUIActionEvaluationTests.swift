import Foundation
import XCTest
@testable import HassCore

final class ServerUIActionEvaluationTests: XCTestCase {
    private struct Evaluation: Decodable {
        let name: String
        let subject: Subject
        let events: [Event]
        let expected: Expected
    }
    private struct Subject: Decodable {
        let kind: String
        let steps: [JSONValue]
        let undo: JSONValue?
        let calls: [JSONValue]?
        let site: String?
    }
    private struct Event: Decodable {
        let start: Bool?
        let settle: String?
        let error: String?
        let tick: Int?
        let live: Live?
        let publish: Publish?
        let choose: String?
        let confirm: Bool?
        let undo: Bool?
        let revision: Int?
        let local: Local?
    }
    private struct Live: Decodable { let id: String; let path: [String]; let value: JSONValue }
    private struct Publish: Decodable { let source: String; let rows: [JSONValue] }
    private struct Local: Decodable { let id: String; let value: JSONValue }
    private struct Expected: Decodable, Equatable {
        let state: String
        let sent: [String]?
        let pending: Bool?
        let failed: Bool?
        let local: JSONValue?
        let projected: [JSONValue]?
        let toast: Bool?
        let failure: String?
    }
    @MainActor
    private final class Clock: RevertScheduler {
        final class Work: ScheduledWork { var cancelled = false; func cancel() { cancelled = true } }
        var now = 0
        var tasks: [(Int, Work, @MainActor () -> Void)] = []
        func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
            let item = Work()
            let parts = delay.components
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
            await withCheckedContinuation { continuation in
                _ = schedule(after: .milliseconds(ms)) { continuation.resume() }
            }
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
    private final class Harness {
        var live: [String: JSONValue] = ["light.demo/state": .string("off")]
        var local: [String: JSONValue] = ["demo": .bool(false)]
        var revision = 0
        var sent: [String] = []
        var pending: [String: [CheckedContinuation<JSONValue, any Error>]] = [:]
        var confirmation: Bool?
        var confirmations: [CheckedContinuation<Bool, Never>] = []
        var choice: String?
        var choices: [CheckedContinuation<String?, Never>] = []
        var toast: (@MainActor () async -> Void)?
        var failure: String?
        var rows: [JSONValue] = [.object(["id": .string("one"), "text": .string("old")])]
        let store: GenericOptimisticStore
        let engine: ServerUIActionEngine
        init() {
            let clock = Clock()
            self.clockValue = clock
            let store = GenericOptimisticStore(scheduler: clock, now: { Date(timeIntervalSince1970: Double(clock.now) / 1000) })
            self.store = store
            var host = ServerUIActionHost { _ in .null }
            engine = ServerUIActionEngine(host: host, store: store)
            host.call = { [weak self] call in
                guard let self else { return .null }
                self.sent.append(call.id)
                return try await withCheckedThrowingContinuation { self.pending[call.id, default: []].append($0) }
            }
            host.sleep = { [weak self] ms in if let self { await self.clock.sleep(ms) } }
            host.uuid = { "00000000-0000-4000-8000-000000000001" }
            host.revision = { [weak self] in self?.revision ?? 0 }
            host.environment = { [weak self] in self.map { harness in Reading(live: { source, path in harness.live["\(source)/\(path.joined(separator: "/"))"] }) } }
            host.liveEnvironment = host.environment
            host.localValue = { [weak self] in self?.local[$0] }
            host.setLocal = { [weak self] id, value in self?.local[id] = value; return true }
            host.target = { $0 == "source" ? "light.demo" : $0 }
            host.confirm = { [weak self] _, _ in
                guard let self else { return false }
                if let value = self.confirmation { return value }
                return await withCheckedContinuation { self.confirmations.append($0) }
            }
            host.choose = { [weak self] _, _ in
                guard let self else { return nil }
                if let value = self.choice { return value }
                return await withCheckedContinuation { self.choices.append($0) }
            }
            host.failure = { [weak self] in self?.failure = $0 }
            engine.replaceHost(host)
            store.localValue = { [weak self] in self?.local[$0] }
            store.setLocal = { [weak self] id, value in self?.local[id] = value }
        }
        private let clockValue: Clock
        var clock: Clock { clockValue }
    }

    @MainActor
    func testSharedActionEvaluationCorpus() async throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/evaluation")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("action-engine-") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            let fixture = try JSONDecoder().decode(Evaluation.self, from: Data(contentsOf: file))
            let harness = Harness()
            var task: Task<ServerUIActionOutcome, Never>?
            var outcome: ServerUIActionOutcome?
            func flush() async { for _ in 0..<16 { await Task.yield() } }
            func start() {
                var raw: [String: JSONValue] = ["type": .string("sequence"), "steps": .array(fixture.subject.steps)]
                if let undo = fixture.subject.undo { raw["undo"] = undo }
                let sequence = ServerUIActionSequence(evaluating: .object(raw))
                let site = fixture.subject.site ?? "tile"
                task = Task { @MainActor in
                    let value = await harness.engine.sequence(sequence, controlKey: site, visualSite: site) { _, _, _, undo in harness.toast = undo }
                    outcome = value; return value
                }
            }
            for event in fixture.events {
                if event.start == true { start() }
                if let id = event.settle {
                    guard !harness.pending[id, default: []].isEmpty else { XCTFail("\(fixture.name): no call \(id)"); continue }
                    let continuation = harness.pending[id]!.removeFirst()
                    if let failure = event.error { continuation.resume(throwing: ServerUIActionFailure(rawValue: failure) ?? .transport) }
                    else if id == "response" { continuation.resume(returning: .object(["id": .number(42)])) }
                    else { continuation.resume(returning: .object([:])) }
                }
                if let ms = event.tick { harness.clock.advance(ms) }
                if let value = event.live { harness.live["\(value.id)/\(value.path.joined(separator: "/"))"] = value.value; harness.store.live(.entity(value.id, value.path), value.value) }
                if let value = event.publish { harness.rows = value.rows; harness.store.sourcePublished(value.source, value.rows) }
                if let value = event.choose { harness.choice = value; for continuation in harness.choices { continuation.resume(returning: value) }; harness.choices.removeAll() }
                if let value = event.confirm { harness.confirmation = value; for continuation in harness.confirmations { continuation.resume(returning: value) }; harness.confirmations.removeAll() }
                if let value = event.revision { harness.revision = value }
                if let value = event.local { harness.local[value.id] = value.value }
                if event.undo == true, let toast = harness.toast { Task { @MainActor in await toast() } }
                await flush()
            }
            if let calls = fixture.subject.calls {
                for raw in calls {
                    let call = ServerUINormalizedCall(id: raw["id"]?.string ?? "", domain: raw["domain"]?.string ?? "", service: raw["service"]?.string ?? "")
                    if fixture.name.contains("distinct-controls") {
                        Task { @MainActor in _ = await harness.engine.call(call, controlKey: "\(call.id)/open", visualSite: "tile") }
                        Task { @MainActor in _ = await harness.engine.call(call, controlKey: "\(call.id)/stop", visualSite: "tile") }
                    } else if fixture.name.contains("double-tap") {
                        task = Task { @MainActor in await harness.engine.call(call, controlKey: "tile") }
                        await flush()
                        outcome = await harness.engine.call(call, controlKey: "tile")
                    } else if fixture.name.contains("latest-wins") {
                        let old = Task { @MainActor in await harness.engine.call(call, controlKey: "tile", policy: .latest) }
                        await flush()
                        task = Task { @MainActor in await harness.engine.call(call, controlKey: "tile", policy: .latest) }
                        await flush()
                        for _ in 0..<2 { harness.pending[call.id, default: []].removeFirst().resume(returning: .object([:])) }
                        _ = await old.value; outcome = await task?.value
                    } else {
                        task = Task { @MainActor in await harness.engine.call(call, controlKey: "tile") }
                    }
                }
            }
            await flush()
            let projected = harness.store.project("pipeline", harness.rows)
            let actual = Expected(state: outcome?.state.rawValue ?? "running", sent: harness.sent.isEmpty ? nil : harness.sent,
                                  pending: harness.store.isPending(fixture.subject.site ?? "tile") ? true : nil,
                                  failed: harness.store.isFailed(fixture.subject.site ?? "tile") ? true : nil,
                                  local: harness.local["demo"] != .bool(false) || fixture.name.contains("local-") || fixture.name.contains("undo-rollback") ? harness.local["demo"] : nil,
                                  projected: projected == harness.rows ? nil : projected, toast: harness.toast == nil ? nil : true, failure: harness.failure)
            XCTAssertEqual(actual, fixture.expected, fixture.name)
        }
        XCTAssertEqual(files.count, 41)
    }
}
