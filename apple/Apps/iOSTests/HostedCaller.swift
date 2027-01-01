import HassCore
import Foundation

/// Service-call recorder for hosted tests.
@MainActor
final class HostedCaller: HassServiceCalling {
    var calls: [String] = []
    var data: [[String: any Sendable]] = []
    var fails = false
    /// When set, each call takes this long to answer: the call stays on the wire (`UKServerUICallRunner.isSending`) while the test
    /// observes what an in-flight call draws. Unset (the default) answers at once, as before.
    var delay: Duration?
    /// The calls that have answered (in order): when a delayed call's window has closed.
    private(set) var completed: [String] = []
    struct Failure: Error {}
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        calls.append("\(domain).\(service)")
        self.data.append(data)
        if let delay { try? await Task.sleep(for: delay) }
        completed.append("\(domain).\(service)")
        if fails { throw Failure() }
    }
}

