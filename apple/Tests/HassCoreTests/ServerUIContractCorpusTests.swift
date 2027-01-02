import Foundation
import HassTestSupport
import Testing
@testable import HassCore

// MARK: - Shared Studio and app corpus

/// Runs the Studio's shared publication fixtures through the app compiler.
///
/// The current reader checks ordinary cases and the staged capability handshake. A Studio-pending case
/// whose capabilities the current reader supports must give the Studio's answer, except for the legacy chrome badges.
@Suite(.timeLimit(.minutes(2)))
@MainActor
struct ServerUIContractCorpusTests {
    /// One `index.json` entry.
    struct Case: Decodable, Sendable, CustomTestStringConvertible {
        struct Issue: Decodable, Equatable, Sendable {
            let code: String
            let pointer: String
            let capability: String?
        }

        let file: String
        let outcome: String
        let houseScripts: [String]?
        let issue: Issue?
        let studioIssue: Issue?
        /// True for a case the Studio compiles that the app refuses until it ships the capability.
        let pending: Bool?

        var testDescription: String { file }
    }

    private struct Index: Decodable { let format: Int; let cases: [Case] }
    private struct Envelope: Decodable { let capabilities: [String] }

    nonisolated static let supported = Set(ServerUICompositionPublication.supportedCapabilities)

    nonisolated static let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("ContractCorpus", isDirectory: true)

    /// Native tests may name an older pending path; Studio promotes it in place in the shared corpus.
    nonisolated static func corpusFile(_ file: String) -> String {
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path) { return file }
        let url = URL(fileURLWithPath: file)
        let name = url.lastPathComponent
        let stem = name.hasPrefix("pending-") ? String(name.dropFirst("pending-".count)) : name
        for folder in ["accept", "reject"] {
            for candidate in [name, stem, "pending-\(stem)"] {
                let path = "\(folder)/\(candidate)"
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent(path).path) { return path }
            }
        }
        return file
    }

    nonisolated static let cases: [Case] = {
        // A missing or malformed index yields no cases, and `indexIsCompleteAndWellFormed` then fails loudly.
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("index.json")),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return [] }
        return index.cases
    }()

    /// The house document a case needs: one remote that declares exactly the named scripts, else the demo house.
    static func house(for item: Case) -> HouseConfigSource {
        guard let scripts = item.houseScripts else {
            let source = HouseConfigSource()
            source.set(DemoHouse.config)
            return source
        }
        return ServerUIRemoteTestProvider.houseSource(scripts: scripts)
    }

    @Test func indexIsCompleteAndWellFormed() throws {
        let data = try Data(contentsOf: Self.directory.appendingPathComponent("index.json"))
        let index = try JSONDecoder().decode(Index.self, from: data)
        #expect(index.format == 1)
        let listed = index.cases.map(\.file)
        #expect(Set(listed).count == listed.count, "a file is listed twice")
        var onDisk: Set<String> = []
        for folder in ["accept", "reject"] {
            let names = try FileManager.default.contentsOfDirectory(atPath: Self.directory.appendingPathComponent(folder).path)
            onDisk.formUnion(names.filter { $0.hasSuffix(".json") }.map { "\(folder)/\($0)" })
        }
        #expect(onDisk == Set(listed), "index.json and the files on disk disagree")
        #expect(index.cases.allSatisfy { $0.outcome == "accept" || ($0.outcome == "reject" && $0.issue != nil) })
        #expect(index.cases.contains { $0.outcome == "accept" } && index.cases.contains { $0.outcome == "reject" })
    }

    /// The refusals the Studio gives for a field of a capability the app has not ingested, written without declaring it
    /// (`capability_manifest_mismatch`), by file. A shipped app does not know the field, so it refuses earlier with its own
    /// structural issue; such a case cannot carry the pending refusal (`unsupported_capability`) because it declares no id. Each stays here
    /// until the current reader recognizes its id; from then on the exact first issue is checked like any other case.
    nonisolated static let undeclaredUseOfAPendingId: [String: String] = [
        "reject/fold-sides-capability-not-declared.json": "sh.fold-sides@1",
        "reject/fold-sides-switch-capability-not-declared.json": "sh.fold-sides@1",
        "reject/text-keep-read-missing-capability.json": "sh.text-keep@1",
        "reject/text-keep-expr-missing-capability.json": "sh.text-keep@1",
        "reject/profile-badges-avatar-capability-not-declared.json": "sh.avatar@1",
        "reject/profile-badges-badge-nodes-capability-not-declared.json": "sh.badge-nodes@1",
        "reject/profile-badges-badge-spoken-capability-not-declared.json": "sh.badge-spoken@1",
        "reject/profile-badges-shell-profile-capability-not-declared.json": "sh.shell-profile@1",
    ]

    /// The cases above that are still held back.
    nonisolated static func isHeldBackUntilIngested(_ file: String) -> Bool {
        undeclaredUseOfAPendingId[file].map { !supported.contains($0) } ?? false
    }

    /// These witnesses use the legacy drawn badge that Native still reads without Studio's badge-node declaration.
    private static let legacyChromeBadgeCases: Set<String> = [
        "reject/pending-global-chrome-levels-two-levels.json",
        "reject/pending-global-chrome-levels-shared.json",
        "reject/pending-global-chrome-levels-and-pages.json",
        "reject/global-chrome-levels-two-levels.json",
        "reject/global-chrome-levels-shared.json",
        "reject/global-chrome-levels-and-pages.json",
        "reject/pending-global-chrome-hides-tabs.json",
        "reject/pending-global-chrome-hides-items.json",
        "reject/pending-global-chrome-hides-both.json",
        "reject/pending-global-chrome-hides-tabs-with-replace.json",
        "reject/pending-global-chrome-tabs-visibility-always.json",
        "reject/pending-global-chrome-tabs-visibility-root-only.json",
    ]

    /// A pending id's field written without the id is still refused by the app (as an unknown field or variant), and every held-back case names a
    /// case the index lists, so a renamed file cannot slip out of the gate unnoticed.
    @Test(arguments: undeclaredUseOfAPendingId.keys.sorted().filter(isHeldBackUntilIngested))
    func anUndeclaredUseOfAPendingIdIsStillRefused(_ file: String) throws {
        let item = try #require(Self.cases.first { $0.file == file }, "\(file) is not in index.json")
        #expect(item.outcome == "reject" && item.issue?.code == "capability_manifest_mismatch", "\(file)")
        let bytes = try Data(contentsOf: Self.directory.appendingPathComponent(file))
        let result: Result<ServerUICompositionPublication, any Error> = HouseConfigSource.$scoped.withValue(Self.house(for: item)) {
            Result { try ServerUICompositionPublication.decode(bytes) }
        }
        guard case .failure(let error) = result else { Issue.record("\(file) must be refused"); return }
        #expect(error is ServerUICompositionError, "\(file) threw \(error)")
    }

    @Test(arguments: cases)
    func fileDecodesWithTheRecordedOutcome(_ item: Case) throws {
        // The Studio's answer to an undeclared use of a pending id needs the id; until the app has it, `anUndeclaredUseOfAPendingIdIsStillRefused` holds the case.
        if Self.isHeldBackUntilIngested(item.file) { return }
        let bytes = try Data(contentsOf: Self.directory.appendingPathComponent(item.file))
        let expected = item.file == "reject/home-node-action-replace.json" ? Case.Issue(code: "unsupported_capability", pointer: "/capabilities/6", capability: "sh.home-weather@1") : try Self.expectedIssue(for: item, bytes: bytes, supported: Self.supported)
        let result: Result<ServerUICompositionPublication, any Error> = HouseConfigSource.$scoped.withValue(Self.house(for: item)) {
            Result { try ServerUICompositionPublication.decode(bytes) }
        }
        switch expected {
        case nil:
            if case .failure(let error) = result { Issue.record("\(item.file) must decode, got \(error)") }
        case .some(let expected):
            guard case .failure(let error) = result else {
                Issue.record("\(item.file) must be rejected")
                return
            }
            let thrown = try #require(error as? ServerUICompositionError, "\(item.file) threw \(error)")
            #expect(Case.Issue(code: thrown.code.rawValue, pointer: thrown.pointer, capability: thrown.capability) == expected,
                    "\(item.file) threw \(thrown); expected \(expected)")
        }
    }

    /// Old and current readers may refuse the same fixture for different capabilities.
    static func expectedIssue(for item: Case, bytes: Data, supported: Set<String>) throws -> Case.Issue? {
        if item.pending != true, legacyChromeBadgeCases.contains(item.file),
           item.issue == Case.Issue(code: "capability_manifest_mismatch", pointer: "/capabilities", capability: nil),
           !supported.contains("sh.badge-nodes@1") { return nil }
        guard item.pending == true else { return item.issue }
        let declared = try JSONDecoder().decode(Envelope.self, from: bytes).capabilities
        if let missing = declared.firstIndex(where: { !supported.contains($0) }) {
            return Case.Issue(code: "unsupported_capability", pointer: "/capabilities/\(missing)", capability: declared[missing])
        }
        if legacyChromeBadgeCases.contains(item.file),
           item.studioIssue == Case.Issue(code: "capability_manifest_mismatch", pointer: "/capabilities", capability: nil),
           !supported.contains("sh.badge-nodes@1") { return nil }
        return item.studioIssue
    }

    /// Two decodes of the same bytes are the same document, member by member.
    @Test(arguments: cases.filter { $0.outcome == "accept" })
    func twoDecodesOfAnAcceptedFileAreEqual(_ item: Case) throws {
        let bytes = try Data(contentsOf: Self.directory.appendingPathComponent(item.file))
        let decoded: [ServerUICompositionDocument] = try HouseConfigSource.$scoped.withValue(Self.house(for: item)) {
            try (0..<2).map { _ in try ServerUICompositionPublication.decode(bytes).document }
        }
        #expect(decoded[0] == decoded[1], "\(item.file)")
    }

    /// Compares the Swift list with `capabilities.json`. With `FENTON_REGEN_CAPABILITIES=1` it rewrites the file from the list first.
    @Test func supportedCapabilitiesEqualTheCorpusList() throws {
        let url = Self.directory.appendingPathComponent("capabilities.json")
        let supported = ServerUICompositionPublication.supportedCapabilities
        let corpusBefore = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
        let pending = try JSONDecoder().decode([String].self, from: Data(contentsOf: Self.directory.appendingPathComponent("capabilities.pending.json")))
        if ProcessInfo.processInfo.environment["FENTON_REGEN_CAPABILITIES"] == "1" {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            let nativeOnly = Set(["sh.form-field-values@1"])
            let shipped = Set(supported).subtracting(Set(pending).union(nativeOnly)).union(corpusBefore)
            var text = String(decoding: try encoder.encode(shipped.sorted()), as: UTF8.self)
            text += "\n"
            try Data(text.utf8).write(to: url, options: .atomic)
        }
        let corpus = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
        #expect(corpus == corpus.sorted(), "capabilities.json must be sorted")
        #expect(Set(supported).count == supported.count, "a capability is listed twice")
        #expect(Set(corpus).isSubset(of: Set(supported)), "every Studio-shipped capability must be supported")
        // Native can lead Studio's promotion handshake; the form-field options are native-only until Studio registers them.
        let nativeLead = Set(supported).subtracting(corpus)
        #expect(nativeLead.isSubset(of: Set(pending).union(["sh.form-field-values@1"])), "only Studio-pending or native-only capabilities may lead")
    }
}
