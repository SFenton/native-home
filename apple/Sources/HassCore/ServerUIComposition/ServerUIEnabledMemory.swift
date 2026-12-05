// MARK: - `enabledWhen` keep memory

/// The last known answers owned by one rules scope.
///
/// A renderer can keep one scope for stable authored node ids. A retained control installation keeps its own scope so replacement
/// and page retirement release that installation's slots without coordination through navigation.
@MainActor
public final class ServerUIEnabledMemory {
    private var answers: [String: Bool] = [:]

    public init() {}

    /// Evaluates `rule` in `environment`, remembering an answer whenever the condition is known.
    public func isEnabled(_ rule: ServerUIEnabledRule?, id: String, in environment: some ServerUIReading) -> Bool {
        guard let rule else { return true }
        let answer = rule.isEnabled(previous: answers[id], in: environment)
        if rule.condition.evaluate(environment) != .unknown { answers[id] = answer }
        return answer
    }

    /// Removes one owned slot without changing any other answer in this scope.
    public func forget(id: String) { answers[id] = nil }

    /// The current number of known answers. Headless production-seam tests use this to prove ownership stays bounded.
    var rememberedAnswerCount: Int { answers.count }
}
