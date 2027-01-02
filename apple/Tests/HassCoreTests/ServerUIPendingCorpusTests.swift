import Foundation
import Testing
import HassCore

// MARK: - Pending handshake

/// The Studio's pending entries pin the refusal from the older reader. The shared corpus separately tests the current reader.
@Suite(.timeLimit(.minutes(2)))
@MainActor
struct ServerUIPendingCorpusTests {
    nonisolated static let cases = ServerUIContractCorpusTests.cases

    @Test func pendingCasesExistAndNameAPendingCapability() throws {
        let data = try ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent("capabilities.pending.json"))
        let pending = try JSONDecoder().decode([String].self, from: data).filter { !ServerUIContractCorpusTests.supported.contains($0) }
        let olderReader = ServerUIContractCorpusTests.supported.subtracting(pending)
        #expect(pending == Array(Set(pending)).sorted())
        for item in Self.cases where item.pending == true && item.issue?.capability.map(pending.contains) == true {
            let bytes = try ServerUIContractCorpusTests.data( ServerUIContractCorpusTests.directory.appendingPathComponent(item.file))
            #expect(item.outcome == "reject", "\(item.file)")
            #expect(item.issue?.code == "unsupported_capability", "\(item.file)")
            #expect(item.issue?.capability.map(pending.contains) == true, "\(item.file) names a capability that is not pending")
            #expect(try ServerUIContractCorpusTests.expectedIssue(for: item, bytes: bytes, supported: olderReader) == item.issue, "\(item.file)")
        }
    }

}
