import Foundation

/// One WS command per call; uploads go to the authenticated broker as multipart POST.
public struct ServerUIHttpTransport: ServerUIHttpPerforming {
    private let command: @Sendable (String, [String: any Sendable], Duration?) async throws -> JSONValue
    private let server: HassServer
    private let tokenProvider: @Sendable () async throws -> String
    private let session: URLSession

    public init(connection: HassConnection, server: HassServer, tokenProvider: @escaping @Sendable () async throws -> String,
                session: URLSession? = nil) {
        self.init(server: server, tokenProvider: tokenProvider, session: session) { command, data, timeout in
            try await Self.send(connection, command: command, data: data, timeout: timeout)
        }
    }
    @MainActor private static func send(_ connection: HassConnection, command: String, data: [String: any Sendable], timeout: Duration?) async throws -> JSONValue {
        JSONValue(haData: try await connection.sendCommand(command, data: data, timeout: timeout))
    }
    public init(server: HassServer, tokenProvider: @escaping @Sendable () async throws -> String, session: URLSession? = nil,
                command: @escaping @Sendable (String, [String: any Sendable], Duration?) async throws -> JSONValue) {
        self.server = server
        self.tokenProvider = tokenProvider
        self.session = session ?? HassOriginRequest.session()
        self.command = command
    }
    public func run(_ request: ServerUIHttpRequest) async throws -> ServerUIHttpResponse {
        guard ServerUIHttpReference.validID(request.requestId) else { throw ServerUIHttpError.invalidRequest }
        do { return try ServerUIHttpResponse(json: await command("fenton_home/request/run", request.command, nil)) }
        catch { throw ServerUIHttpError(error: error) }
    }
    public func upload(_ request: ServerUIHttpRequest, data: Data, contentType: String, filename: String? = nil) async throws -> ServerUIHttpResponse {
        guard ServerUIHttpReference.validID(request.requestId), data.count <= 15 * 1024 * 1024,
              !contentType.contains("\r"), !contentType.contains("\n") else { throw ServerUIHttpError.invalidRequest }
        let boundary = "boundary-" + UUID().uuidString
        var body = Data()
        func append(_ value: String) { body.append(Data(value.utf8)) }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"params\"\r\nContent-Type: application/json\r\n\r\n")
        append(ServerUICompositionJSON.canonical(.object(request.params)))
        append("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"")
        if let filename {
            let safe = filename.replacingOccurrences(of: "[^A-Za-z0-9_.-]", with: "_", options: .regularExpression)
            if !safe.isEmpty { append("; filename=\"\(safe)\"") }
        }
        append("\r\nContent-Type: \(contentType)\r\n\r\n")
        body.append(data)
        append("\r\n--\(boundary)--\r\n")
        var urlRequest = URLRequest(url: server.url(ServerUIHttpImageURL.path(request.requestId)), timeoutInterval: 30)
        urlRequest.httpMethod = "POST"
        urlRequest.httpBody = body
        urlRequest.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let response = try await HassOriginRequest.send(urlRequest, origin: server.baseURL, token: tokenProvider, session: session, limit: 2 * 1024 * 1024)
        guard (200..<300).contains(response.status) else { throw ServerUIHttpError.broker("upstream_status") }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: response.data) else { throw ServerUIHttpError.invalidResponse }
        return try ServerUIHttpResponse(json: json)
    }
}
