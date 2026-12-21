import Foundation
import HassCore

/// A deterministic caller: completion is held until the test explicitly releases it.
@MainActor
public final class DelayedMockServiceCaller: HassServiceCalling {
    public struct Call: Equatable, Sendable {
        public let domain: String
        public let service: String
        public let data: [String: String]
    }
    public private(set) var calls: [Call] = []
    public var failNext = false
    private var pending: [CheckedContinuation<Void, Error>] = []
    public init() {}

    public func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        calls.append(.init(domain: domain, service: service, data: data.mapValues { "\($0)" }))
        try await withCheckedThrowingContinuation { pending.append($0) }
    }

    public func finish(success: Bool = true) {
        guard !pending.isEmpty else { return }
        let continuation = pending.removeFirst()
        if success && !failNext { continuation.resume() } else {
            failNext = false
            continuation.resume(throwing: Failure.rejected)
        }
    }
    public enum Failure: Error { case rejected }
}
