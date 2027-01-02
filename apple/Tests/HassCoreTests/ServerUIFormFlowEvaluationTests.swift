import Foundation
import Testing
@testable import HassCore

// MARK: - Studio evaluation corpus runner

private enum FormFlowEvaluationError: Error, CustomStringConvertible {
    case timeoutDeadline(String)
    case missingScript(String)

    var description: String {
        switch self {
        case .timeoutDeadline(let message), .missingScript(let message): message
        }
    }
}

@MainActor
private final class ServerUIFormFlowScriptedHost: ServerUIFormFlowHost {
    typealias Response = Result<JSONValue, ServerUIFormFlowHostError>

    private var instant: Date
    let timeZone: TimeZone
    private let responses: [String: [Response]]
    private var responseQueues: [String: [Response]]
    private var waiting: [String: [CheckedContinuation<JSONValue, any Error>]] = [:]
    private var deadlines: [String: [Date]] = [:]
    private var sleepers: [(deadline: Date, continuation: CheckedContinuation<Void, Never>)] = []
    private var uuidCount = 0

    init(now: Date, timeZone: TimeZone, responses: [String: [Response]]) {
        instant = now
        self.timeZone = timeZone
        self.responses = responses
        responseQueues = responses
    }

    func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue {
        deadlines[request.id, default: []].append(instant.addingTimeInterval(Self.seconds(request.timeout)))
        return try await withCheckedThrowingContinuation { continuation in
            waiting[request.id, default: []].append(continuation)
        }
    }

    func now() -> Date { instant }
    func uuid() -> String {
        uuidCount += 1
        return String(format: "00000000-0000-4000-8000-%012d", uuidCount)
    }
    func refresh(_ target: ServerUIFormFlow.Refresh) async throws {}

    func sleep(_ duration: Duration) async throws {
        await withCheckedContinuation { continuation in
            sleepers.append((instant.addingTimeInterval(Self.seconds(duration)), continuation))
        }
    }

    func serviceNames() async throws -> Set<String> { Set(responses.keys) }

    func settle(_ id: String, caseName: String) async throws {
        guard var queue = responseQueues[id], !queue.isEmpty else {
            throw FormFlowEvaluationError.missingScript("\(caseName): no scripted response for \(id)")
        }
        let response = queue.removeFirst()
        responseQueues[id] = queue
        for _ in 0..<500 where waiting[id]?.isEmpty != false {
            await Task.yield()
        }
        guard var calls = waiting[id], !calls.isEmpty else {
            throw FormFlowEvaluationError.missingScript("\(caseName): no waiting call for \(id)")
        }
        let call = calls.removeFirst()
        waiting[id] = calls
        if var dates = deadlines[id] {
            if !dates.isEmpty { dates.removeFirst() }
            if dates.isEmpty { deadlines[id] = nil } else { deadlines[id] = dates }
        }
        switch response {
        case .success(let value): call.resume(returning: value)
        case .failure(let error): call.resume(throwing: error)
        }
    }

    func tick(_ milliseconds: Int, engine: ServerUIFormFlowEngine, caseName: String) async throws {
        let target = instant.addingTimeInterval(Double(milliseconds) / 1_000)
        for (id, dates) in deadlines where engine.states[id] == .running && dates.contains(where: { $0 <= target }) {
            throw FormFlowEvaluationError.timeoutDeadline("\(caseName): tick reaches an active operation timeout")
        }
        instant = target
        var remaining: [(Date, CheckedContinuation<Void, Never>)] = []
        for sleeper in sleepers {
            if sleeper.deadline <= instant { sleeper.continuation.resume() }
            else { remaining.append(sleeper) }
        }
        sleepers = remaining
    }

    private static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

private struct ServerUIFormFlowCorpusReading: ServerUIReading {
    let parameters: [String: JSONValue]
    let reads: [String: ServerUIReadResult]
    let viewer: ServerUIViewer?
    let clock: ServerUIClock?

    func read(sourceId: String, path: [String]) -> ServerUIReadResult {
        reads[([sourceId] + path).joined(separator: "/")] ?? .unavailable
    }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
    func parameter(_ name: String) -> JSONValue? { parameters[name] }
}

@MainActor
@Suite(.timeLimit(.minutes(3)))
struct ServerUIFormFlowEvaluationTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let file: String
        let value: JSONValue
        var name: String { file }
        var testDescription: String { name }
    }

    private nonisolated static let directory = ServerUIContractCorpusTests.directory
        .appendingPathComponent("evaluation", isDirectory: true)

    private nonisolated static let cases: [Case] = {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasPrefix("form-flow-") && $0.hasSuffix(".json") }
            .sorted()
        return files.compactMap { file in
            guard let data = try? ServerUIContractCorpusTests.data( directory.appendingPathComponent(file)),
                  let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
            return Case(file: String(file.dropLast(5)), value: value)
        }
    }()

    @Test func theCorpusContainsAllNormativeCases() {
        #expect(Self.cases.count == 47)
        #expect(Self.cases.map { "\($0.file).json" } == ((try? FileManager.default.contentsOfDirectory(atPath: Self.directory.path)) ?? [])
            .filter { $0.hasPrefix("form-flow-") && $0.hasSuffix(".json") }.sorted())
    }

    @Test(arguments: cases)
    func snapshotsAndCallsMatchStudio(_ item: Case) async throws {
        let actual = try await Self.run(item)
        let expected = try #require(item.value["expected"]?["snapshots"]?.array)
        let encodedExpected = try expected.map { try JSONEncoder().encode($0) }
        let snapshots = try encodedExpected.map { try JSONDecoder().decode(ServerUIFormFlowSnapshot.self, from: $0) }
        #expect(actual == snapshots, Comment(rawValue: item.file))
    }

    @Test func aStaleSettleTickOfFiveSecondsIsRejected() async throws {
        let item = try #require(Self.cases.first { $0.file == "form-flow-stale-settle-keeps-new-deadline" })
        await #expect {
            try await Self.run(item, replaceTick: 3_999, with: 5_000)
        } throws: { error in
            guard case .timeoutDeadline = error as? FormFlowEvaluationError else { return false }
            return true
        }
    }

    private static func run(_ item: Case, replaceTick: Int? = nil, with replacement: Int? = nil) async throws -> [ServerUIFormFlowSnapshot] {
        let flowJSON = try #require(item.value["subject"]?["formflow"])
        var compiler = ServerUICompositionCompiler()
        let flow = try compiler.formFlow(Cursor(flowJSON, ""), evaluationOnly: true)
        let env = try #require(item.value["env"])
        let clockText = try #require(env["clock"]?.string)
        let now = try #require(ISO8601DateFormatter().date(from: clockText.hasSuffix("Z") ? clockText : clockText + "Z"))
        let zone = TimeZone(identifier: env["timeZone"]?.string ?? "UTC") ?? TimeZone(secondsFromGMT: 0)!
        let host = ServerUIFormFlowScriptedHost(now: now, timeZone: zone, responses: responses(env))
        let reading = try corpusReading(env)
        var engine = ServerUIFormFlowEngine(flow: flow, reader: reading, host: host)
        var snapshots: [ServerUIFormFlowSnapshot] = []
        let events = try #require(item.value["expected"]?["events"]?.array)
        await flush()
        for event in events {
            if let value = event["set"] {
                engine.set(try #require(value["key"]?.string), try #require(value["value"]))
            } else if let press = event["press"]?.string {
                Task { @MainActor [weak engine] in await engine?.press(press) }
            } else if let value = event["detect"]?.string {
                Task { @MainActor [weak engine] in await engine?.detect(value) }
            } else if let capture = event["capture"]?.string {
                Task { @MainActor [weak engine] in await engine?.capture(capture) }
            } else if let clear = event["clear"]?.string {
                engine.clear(clear)
            } else if let settle = event["settle"]?.string {
                try await host.settle(settle, caseName: item.file)
            } else if let tick = event["tick"]?.number.map(Int.init) {
                let amount = replaceTick == tick ? replacement ?? tick : tick
                try await host.tick(amount, engine: engine, caseName: item.file)
            } else if event["reopen"]?.bool == true {
                engine.close()
                engine = ServerUIFormFlowEngine(flow: flow, reader: reading, host: host)
                await flush()
            } else {
                let confirmed = event["confirmed"]?.bool == true
                let actual = engine.exit(confirmed: confirmed)
                if let expected = event["decision"] {
                    let decoded = try JSONDecoder().decode(ServerUIFormFlowExitDecision.self, from: JSONEncoder().encode(expected))
                    #expect(actual == decoded, "\(item.file): exit decision")
                }
            }
            await flush()
            snapshots.append(engine.snapshot())
        }
        engine.close()
        await flush()
        return snapshots
    }

    private static func responses(_ env: JSONValue) -> [String: [ServerUIFormFlowScriptedHost.Response]] {
        guard case let .object(responseSets)? = env["responses"] else { return [:] }
        return responseSets.mapValues { set in
            (set.array ?? []).map { entry in
                if let reason = entry["error"]?.string {
                    return .failure(reason == "timeout" ? .timeout : .transport(reason))
                }
                return .success(entry["json"] ?? .null)
            }
        }
    }

    private static func corpusReading(_ env: JSONValue) throws -> ServerUIFormFlowCorpusReading {
        var parameters: [String: JSONValue] = [:]
        var reads: [String: ServerUIReadResult] = [:]
        var viewer: ServerUIViewer?
        var clock: ServerUIClock?
        if case let .object(values)? = env["params"] { parameters = values }
        if case let .object(sources)? = env["sources"] {
            for (path, entry) in sources {
                reads[path] = entry["status"]?.string == "value" ? .value(entry["value"] ?? .null) : .unavailable
            }
        }
        if case let .object(value)? = env["viewer"] {
            viewer = ServerUIViewer(userId: value["userId"]?.string, isAdmin: value["isAdmin"]?.bool,
                                    personEntityId: value["personEntityId"]?.string)
        }
        if let now = env["clock"]?.string {
            clock = ServerUIClock(now: String(now.prefix(19)), utcOffsetMinutes: 0, timeZone: "UTC")
        }
        return ServerUIFormFlowCorpusReading(parameters: parameters, reads: reads, viewer: viewer, clock: clock)
    }

    private static func flush() async {
        for _ in 0..<100 { await Task.yield() }
    }
}
