import Foundation
import Testing
@testable import HassDesign

struct ContinuousFollowTests {
    struct Range: Decodable {
        let min: Double; let max: Double; let step: Double
        var range: ContinuousFollowRange { .init(min: min, max: max, step: step) }
    }
    struct Child: Decodable {
        let id: String; let min: Double; let max: Double; let step: Double; let start: Double
        let shown: Double?; let enabled: Bool?; let unavailable: Bool?; let dragging: Bool?
        var range: ContinuousFollowRange { .init(min: min, max: max, step: step) }
        var snapshot: ContinuousFollowChildSnapshot {
            .init(id: id, range: range, value: shown ?? start, participates: enabled != false && unavailable != true, dragging: dragging ?? false)
        }
    }
    struct Policy: Decodable {
        let mode: String; let intervalMs: Int?; let minDelta: Double?; let quietMs: Int?
        private enum CodingKeys: String, CodingKey { case mode, intervalMs, minDelta, quietMs }
        init(from decoder: Decoder) throws {
            if let scalar = try? decoder.singleValueContainer().decode(String.self) {
                mode = scalar; intervalMs = nil; minDelta = nil; quietMs = nil
            } else {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                mode = try fields.decode(String.self, forKey: .mode)
                intervalMs = try fields.decodeIfPresent(Int.self, forKey: .intervalMs)
                minDelta = try fields.decodeIfPresent(Double.self, forKey: .minDelta)
                quietMs = try fields.decodeIfPresent(Int.self, forKey: .quietMs)
            }
        }
    }
    struct Raw: Decodable {
        let from: Double?; let value: Double?; let mode: String?; let display: String?; let targets: [String]?; let policy: Policy?
    }
    struct Event: Decodable { let type: String; let value: Double?; let childId: String? }
    struct Resolved: Decodable, Equatable { let mode: String; let display: String; let targets: [String] }
    struct Expected: Decodable {
        let map: Double?; let aggregate: Double?; let resolved: Resolved?
        let frames: [[String: Double]]?; let finals: [String: Double]?; let cancelled: [String]?; let detached: [String]?
        let steps: [String: Double]?; let engine: [String: [Double]]?
    }
    struct Vector: Decodable {
        let id: String; let kind: String; let operation: String?; let parent: Range; let mode: String; let display: String; let own: Double?
        let raw: Raw; let children: [Child]; let events: [Event]; let expected: Expected
    }
    struct Corpus: Decodable { let format: Int; let vectors: [Vector] }

    @Test func sharedVectors() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/continuous-follow-vectors.json")
        let corpus = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url))
        #expect(corpus.format == 1 && corpus.vectors.count >= 45)
        for vector in corpus.vectors {
            let parent = vector.parent.range, children = vector.children.map(\.snapshot)
            let mode = ContinuousFollowMode(rawValue: vector.mode)!
            if vector.kind == "resolve" {
                let result = Resolved(mode: vector.raw.mode ?? "none", display: vector.raw.display ?? "own", targets: vector.raw.targets ?? [])
                #expect(result == vector.expected.resolved, "\(vector.id)")
            } else if vector.operation == "map" {
                let child = children[0]
                let value = ContinuousFollowMath.map(mode, parent: parent, start: vector.raw.from ?? 0, value: vector.raw.value ?? 0,
                                                       child: child.range, own: vector.children[0].start)
                #expect(value == vector.expected.map, "\(vector.id)")
            } else if vector.kind == "aggregate" {
                let display = ContinuousFollowDisplay(rawValue: vector.display)!
                #expect(ContinuousFollowMath.aggregateDisplay(display: display, own: vector.own, children: children, parent: parent) == vector.expected.aggregate, "\(vector.id)")
            } else {
                var session = ContinuousFollowSession(mode: mode, parentRange: parent, p0: 0)
                var frames: [[String: Double]] = [], finals: [String: Double] = [:], cancelled: [String] = [], detached: [String] = [], steps: [String: Double] = [:]
                var calls: [String: [Double]] = [:], states: [String: ContinuousCommit.State] = [:]
                for child in children { states[child.id] = .init(child.value ?? 0); if vector.operation == "engine" { calls[child.id] = [] } }
                func record(_ result: [ContinuousFollowSession.Dispatch], event: String, now: Double) {
                    let frame = Dictionary(result.compactMap { item in item.preview.map { (item.target, $0) } }, uniquingKeysWith: { first, _ in first })
                    if !frame.isEmpty { frames.append(frame) }
                    for item in result {
                        switch item.input {
                        case .release(let value): finals[item.target] = value
                        case .step(_, let value): steps[item.target] = value
                        case .cancel:
                            if event == "detach" { detached.append(item.target) } else { cancelled.append(item.target) }
                        default: break
                        }
                        guard let engine = vector.raw.policy, let child = children.first(where: { $0.id == item.target }) else { continue }
                        let policy: ContinuousCommit.Policy
                        switch engine.mode {
                        case "live": policy = .live(intervalMs: engine.intervalMs ?? 300, minDelta: engine.minDelta)
                        case "settle": policy = .settle(quietMs: engine.quietMs ?? 400)
                        default: policy = .release
                        }
                        let config = ContinuousCommit.Config(policy: policy, min: child.range.min, max: child.range.max, step: child.range.step, hasZeroAction: true)
                        let input: ContinuousCommit.Input
                        var from: Double?
                        switch item.input {
                        case .begin(let value): input = .begin(value, now)
                        case .move(let value): input = .move(value, now)
                        case .release(let value): input = .release(value, now)
                        case .cancel: input = .cancel(now)
                        case .step(let start, let value): input = .step(value, now); from = start
                        }
                        let output = ContinuousCommit.step(states[item.target] ?? .init(), input, config: config, from: from)
                        states[item.target] = output.state
                        for effect in output.effects { if case .startCall(_, let value, _, _, _, _) = effect { calls[item.target, default: []].append(value) } }
                        if case .release = input, let flight = states[item.target]?.inFlight {
                            let finish = ContinuousCommit.step(states[item.target]!, .finished(flight.attempt, true, now + 0.1), config: config)
                            states[item.target] = finish.state
                            for effect in finish.effects { if case .startCall(_, let value, _, _, _, _) = effect { calls[item.target, default: []].append(value) } }
                        }
                    }
                }
                for (index, event) in vector.events.enumerated() {
                    let result: [ContinuousFollowSession.Dispatch]
                    switch event.type {
                    case "begin":
                        let begun = ContinuousFollowSession.begin(mode: mode, parent: parent, start: event.value ?? 0, children: children)
                        session = begun.session; result = begun.dispatches
                    case "move": result = session.move(event.value ?? 0)
                    case "release": result = session.release(event.value ?? 0)
                    case "cancel": result = session.cancel()
                    case "detach": result = session.detach(event.childId ?? "")
                    case "step": result = session.step(.step(event.value ?? 0))
                    default: result = []
                    }
                    record(result, event: event.type, now: Double(index))
                }
                if let expected = vector.expected.frames { #expect(frames == expected, "\(vector.id)") }
                if let expected = vector.expected.finals { #expect(finals == expected, "\(vector.id)") }
                if let expected = vector.expected.cancelled { #expect(cancelled == expected, "\(vector.id)") }
                if let expected = vector.expected.detached { #expect(detached == expected, "\(vector.id)") }
                if let expected = vector.expected.steps { #expect(steps == expected, "\(vector.id)") }
                if let expected = vector.expected.engine { #expect(calls == expected, "\(vector.id)") }
            }
        }
    }

    @Test func decimalScientificNotation() {
        #expect(ContinuousFollowMath.decimalPlaces(1e-5) == 5)
        #expect(ContinuousFollowMath.decimalPlaces(2.5e-4) == 5)
        #expect(ContinuousFollowMath.quantize(0.000075, .init(min: 0, max: 1, step: 0.00001)) == 0.00008)
        #expect(abs(ContinuousFollowMath.quantize(5e-100, .init(min: 0, max: 1e-99, step: 1e-101)) - 5e-100) <= 1e-101)
        #expect(ContinuousFollowMath.quantize(0.5, .init(min: 0, max: 1, step: 1e-310)) == 0.5)
        #expect(ContinuousFollowMath.quantize(0.15, .init(min: 0, max: 0.15, step: 0.1)) == 0.15)
        #expect(ContinuousFollowMath.quantize(3.1e-11, .init(min: 0, max: 1e-10, step: 1e-12)) == 3.1e-11)
        #expect(TileSwipe(min: 0.0000001, max: 0.0000005, step: 0.0000001, detent: 0.0000001).snapped(0.0000005) == 0.0000005)
    }
}
