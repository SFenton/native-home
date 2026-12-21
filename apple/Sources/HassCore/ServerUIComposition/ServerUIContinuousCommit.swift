import Foundation

/// The authored pacing policy; omission at optional sites means release.
public enum ServerUICommitPolicy: Equatable, Sendable {
    case release
    case live(intervalMs: Int, every: Every, minDelta: Double?)
    case settle(quietMs: Int)
    public enum Every: String, Equatable, Sendable { case step, detent }
}

/// A single event slot. Its control value is authored here, never in the ordinary local-value grammar.
public enum ServerUIContinuousAction: Equatable, Sendable {
    public enum SetLocalValue: Equatable, Sendable {
        case literal(ServerUICompositionDocument.LocalValue)
        case control(stopper: String?)
    }
    public enum Leaf: Equatable, Sendable {
        case callService(ServerUICallService)
        case setLocal(stateId: String, value: SetLocalValue)
    }
    public struct RuleCase: Equatable, Sendable {
        public let when: ServerUIPredicate
        public let then: Leaf
        public init(when: ServerUIPredicate, then: Leaf) { self.when = when; self.then = then }
    }
    case leaf(Leaf)
    case conditional(cases: [RuleCase], otherwise: Leaf?)

    public func resolved(in reader: some ServerUIReading) -> Leaf? {
        switch self {
        case .leaf(let leaf): return leaf
        case .conditional(let cases, let otherwise):
            for item in cases where item.when.evaluate(reader) == .yes { return item.then }
            return otherwise
        }
    }

    public var hasCall: Bool {
        switch self {
        case .leaf(.callService): return true
        case .conditional(let cases, let otherwise):
            return cases.contains { if case .callService = $0.then { return true }; return false }
                || (otherwise.map { if case .callService = $0 { return true }; return false } ?? false)
        default: return false
        }
    }

    public var sourceIds: Set<String> {
        switch self {
        case .leaf(let leaf): return leaf.sourceIds
        case .conditional(let cases, let otherwise):
            var ids = otherwise?.sourceIds ?? []
            for item in cases { ids.formUnion(item.when.sourceIds); ids.formUnion(item.then.sourceIds) }
            return ids
        }
    }
}

extension ServerUIContinuousAction.Leaf {
    public var sourceIds: Set<String> {
        if case .callService(let call) = self { return call.sourceIds }
        return []
    }
}
