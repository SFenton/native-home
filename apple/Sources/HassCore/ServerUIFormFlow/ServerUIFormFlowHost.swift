import Foundation

// MARK: - Host boundary

/// One operation request issued by a form-flow engine.
public struct ServerUIFormFlowCallRequest: Equatable, Sendable {
    public let http: ServerUIFormFlow.Operation.HTTP?
    public let uploadData: Data?
    public let body: JSONValue?
    /// The stable authored operation id.
    public let id: String
    /// The fully qualified Home Assistant service name.
    public let service: String
    /// The optional service target.
    public let target: JSONValue?
    /// The evaluated service data object.
    public let data: JSONValue
    /// The operation's deadline.
    public let timeout: Duration
    /// Whether the service response is needed.
    public let response: Bool

    /// Creates a request.
    public init(id: String, service: String, target: JSONValue?, data: JSONValue, timeout: Duration, response: Bool,
                http: ServerUIFormFlow.Operation.HTTP? = nil, uploadData: Data? = nil, body: JSONValue? = nil) {
        self.id = id
        self.service = service
        self.target = target
        self.data = data
        self.timeout = timeout
        self.response = response
        self.http = http
        self.uploadData = uploadData
        self.body = body
    }
}

/// A transport failure exposed by a form-flow host.
public enum ServerUIFormFlowHostError: Error, Equatable, Sendable, LocalizedError {
    /// The operation's deadline elapsed.
    case timeout
    /// The transport rejected or lost the call.
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .timeout: "The operation timed out."
        case .transport(let message): message
        }
    }
}

/// The app-owned clock, catalog, timer and transport used by a form flow.
@MainActor
public protocol ServerUIFormFlowHost: AnyObject {
    /// Calls one Home Assistant service operation.
    func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue
    /// The wall date and time used by calendar actions and camera cooldowns.
    func now() -> Date
    /// The wall-clock time zone used by calendar actions.
    var timeZone: TimeZone { get }
    /// A fresh idempotency value.
    func uuid() -> String
    /// Refreshes one authored collection or Data Flow target.
    func refresh(_ target: ServerUIFormFlow.Refresh) async throws
    /// Waits for an injected clock interval.
    func sleep(_ duration: Duration) async throws
    /// Every service currently installed in Home Assistant.
    func serviceNames() async throws -> Set<String>
}

/// A production form-flow host over the app's one Home Assistant connection.
@MainActor
public final class HassConnectionFormFlowHost: ServerUIFormFlowHost {
    private let connection: HassConnection
    private let catalog: any HassServiceCatalog
    private let refresher: @MainActor (ServerUIFormFlow.Refresh) async throws -> Void
    private let makeUUID: @MainActor () -> String
    private let wallClockZone: TimeZone
    private let wallClock: @MainActor () -> Date
    private let http: (any ServerUIHttpPerforming)?

    /// Creates a production host.
    public init(connection: HassConnection, catalog: (any HassServiceCatalog)? = nil,
                timeZone: TimeZone = .current, now: @escaping @MainActor () -> Date = Date.init,
                uuid: @escaping @MainActor () -> String = { UUID().uuidString.lowercased() },
                refresh: @escaping @MainActor (ServerUIFormFlow.Refresh) async throws -> Void = { _ in },
                http: (any ServerUIHttpPerforming)? = nil) {
        self.connection = connection
        self.catalog = catalog ?? connection
        self.refresher = refresh
        self.makeUUID = uuid
        self.wallClockZone = timeZone
        self.wallClock = now
        self.http = http
    }

    public func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue {
        if let operation = request.http {
            guard let http else { throw ServerUIFormFlowHostError.transport("HTTP unavailable") }
            guard case .object(let params) = request.data else { throw ServerUIFormFlowHostError.transport("Invalid parameters") }
            if operation.upload {
                let input = params["input"]?.string ?? params.values.compactMap(\.string).first(where: { $0.hasPrefix("data:") })
                let data: Data
                if let raw = request.uploadData { data = raw }
                else if let input, let comma = input.firstIndex(of: ","),
                        let decoded = Data(base64Encoded: String(input[input.index(after: comma)...])) { data = decoded }
                else { throw ServerUIFormFlowHostError.transport("Invalid capture") }
                let type = "image/jpeg"
                let response = try await http.upload(.init(requestId: operation.requestId, params: params.filter { $0.value.string != input }), data: data,
                                                     contentType: type, filename: "upload.jpg")
                guard (200..<300).contains(response.status) else { throw ServerUIHttpError.broker("upstream_status") }
                return response.body
            }
            let response = try await http.run(.init(requestId: operation.requestId, params: params, body: request.body))
            guard (200..<300).contains(response.status) else { throw ServerUIHttpError.broker("upstream_status") }
            return response.body
        }
        let parts = request.service.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw ServerUIFormFlowHostError.transport("Invalid service name: \(request.service)") }
        guard case let .object(data) = request.data else {
            throw ServerUIFormFlowHostError.transport("Service data must be an object.")
        }
        do {
            let targetObject = request.target.flatMap { value -> [String: any Sendable]? in
                guard case let .object(object) = value else { return nil }
                return object.mapValues(\.foundationValue)
            }
            if request.response, targetObject != nil || request.target == nil {
                let result = try await connection.callServiceReturningResult(
                    parts[0], parts[1], target: targetObject ?? [:], data: data.mapValues(\.foundationValue), timeout: request.timeout
                )
                return result.extractingServicePayload()
            }

            var fields: [String: any Sendable] = [
                "domain": parts[0], "service": parts[1], "service_data": data.mapValues(\.foundationValue),
            ]
            if let target = request.target { fields["target"] = target.foundationValue }
            if request.response { fields["return_response"] = true }
            let result = JSONValue(haData: try await connection.sendCommand("call_service", data: fields, timeout: request.timeout))
            return request.response ? result.extractingServicePayload() : .null
        } catch is CommandTimeout {
            throw ServerUIFormFlowHostError.timeout
        } catch {
            throw ServerUIFormFlowHostError.transport(String(describing: error))
        }
    }

    public func now() -> Date { wallClock() }
    public var timeZone: TimeZone { wallClockZone }
    public func uuid() -> String { makeUUID() }
    public func refresh(_ target: ServerUIFormFlow.Refresh) async throws { try await refresher(target) }
    public func sleep(_ duration: Duration) async throws { try await Task.sleep(for: duration) }
    public func serviceNames() async throws -> Set<String> { try await catalog.serviceNames() }
}
