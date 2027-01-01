import Foundation

/// The two schedule stores share one editor; JSON never overwrites an invalid source.
@MainActor public protocol ScheduleStorage {
    func read() async throws -> ScheduleEntriesDocument
    func save(_ document: ScheduleEntriesDocument) async throws
}

@MainActor public struct JSONScheduleStorage: ScheduleStorage {
    private let source: @MainActor () -> ServerUIReadResult
    private let write: @MainActor (JSONValue) async throws -> Void
    private let mode: String
    private let names: Bool
    private let enabled: Bool
    public init(source: @escaping @MainActor () -> ServerUIReadResult, mode: String = "range", names: Bool = true, enabled: Bool = false, write: @escaping @MainActor (JSONValue) async throws -> Void) {
        self.source = source; self.write = write; self.mode = mode; self.names = names; self.enabled = enabled
    }
    public func read() async throws -> ScheduleEntriesDocument {
        switch source() {
        case .loading, .unavailable: throw GenericScheduleController.Failure.unavailable
        case .value(let value): guard let document = ScheduleEntriesDocument.decode(value) else { throw GenericScheduleController.Failure.unsupported }; return document
        }
    }
    public func save(_ document: ScheduleEntriesDocument) async throws { try await write(document.json(mode: mode, names: names, enabled: enabled)) }
}
