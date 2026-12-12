#if os(iOS) && DEBUG
import Foundation
import HassCore

// MARK: - Fixture host

/// The exact happy evaluation corpus, with launch-environment switches for journey failure and busy states.
@MainActor
final class ServerUIFormFlowFixtureHost: ServerUIFormFlowHost {
    enum Variant: String { case happy, notFound = "not-found", barcodeUsed = "barcode-used", expiryNotFound = "expiry-not-found", timeout, addError = "add-error" }

    private struct Evaluation: Decodable {
        let env: Environment
        struct Environment: Decodable {
            let clock: String
            let timeZone: String
            let responses: [String: [Response]]
        }
        struct Response: Decodable { let after: Int; let json: JSONValue }
    }

    private let responses: [String: [JSONValue]]
    private let clockValue: Date
    private let clockStartedAt = Date()
    private let clockZone: TimeZone
    private let variant: Variant
    private let hang: String?
    private let timeoutMilliseconds: Int64
    private var calls: [String: Int] = [:]

    init(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let fixture = try JSONDecoder().decode(Evaluation.self, from: UKServerUIFormFlowFixtures.evaluation)
        responses = fixture.env.responses.mapValues { $0.map(\.json) }
        clockValue = ISO8601DateFormatter().date(from: fixture.env.clock)
            ?? Date(timeIntervalSince1970: 1_769_860_800)
        clockZone = TimeZone(identifier: fixture.env.timeZone) ?? .current
        variant = environment["FENTON_FORMFLOW_VARIANT"].flatMap(Variant.init(rawValue:)) ?? .happy
        hang = environment["FENTON_GALLERY_HANG"]
        timeoutMilliseconds = Int64(environment["FENTON_FORMFLOW_TIMEOUT_MS"].flatMap(Int.init) ?? 15_000)
    }

    func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue {
        let call = calls[request.id, default: 0]
        calls[request.id] = call + 1
        if hang == request.id {
            if timeoutMilliseconds > 0, variant == .timeout {
                try await Task.sleep(for: .milliseconds(timeoutMilliseconds))
                throw ServerUIFormFlowHostError.timeout
            }
            try await Task.sleep(for: .seconds(86_400))
        }
        if variant == .timeout, request.id == "resolve", call == 0 {
            try await Task.sleep(for: .milliseconds(timeoutMilliseconds))
            throw ServerUIFormFlowHostError.timeout
        }
        let values = responses[request.id] ?? [.null]
        let delay = delay(for: request.id, call: call)
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        let value = values[min(call, values.count - 1)]
        return switched(value, for: request.id)
    }

    func now() -> Date { clockValue.addingTimeInterval(Date().timeIntervalSince(clockStartedAt)) }
    var timeZone: TimeZone { clockZone }
    func uuid() -> String { UUID().uuidString.lowercased() }
    func refresh(_ target: ServerUIFormFlow.Refresh) async throws {}
    func sleep(_ duration: Duration) async throws { try await Task.sleep(for: duration) }
    func serviceNames() async throws -> Set<String> {
        ["evershelf.resolve_barcode", "evershelf.prepare_scanned_product", "evershelf.suggest_location",
         "evershelf.read_expiry_image", "evershelf.add_scanned_item"]
    }

    private func delay(for id: String, call: Int) -> Int64 {
        guard let fixture = try? JSONDecoder().decode(Evaluation.self, from: UKServerUIFormFlowFixtures.evaluation),
              let values = fixture.env.responses[id], !values.isEmpty else { return 0 }
        return Int64(values[min(call, values.count - 1)].after)
    }

    private func switched(_ value: JSONValue, for operation: String) -> JSONValue {
        switch (variant, operation) {
        case (.notFound, "resolve"):
            return .object(["found": .bool(false), "barcode": .string("0000000000000")])
        case (.barcodeUsed, "prepare"):
            return .object(["success": .bool(false), "message": .string("Barcode is already used.")])
        case (.expiryNotFound, "readExpiry"):
            return .object(["success": .bool(true), "found": .bool(false)])
        case (.addError, "add"):
            return .object(["success": .bool(false), "message": .string("Unable to add this item.")])
        default:
            return value
        }
    }
}
#endif
