import Foundation
import Testing
@testable import HassCore
import HassTestSupport

struct ServerUIHttpTests {
    @Test func staticArtworkIsSameOriginAndRefusesTraversalAndNewlines() throws {
        let server = HassServer(baseURL: try #require(URL(string: "https://example.com")))
        let url = try #require(ServerUIStaticArtworkURL.make(server: server, path: "/local/images/my app.png"))
        #expect(url.absoluteString == "https://example.com/local/images/my%20app.png")
        for path in ["/local/../x", "/local//x", "/local/x/.", "/local/x/", "//host/x", "/local/x\n", "/local/x\r"] {
            #expect(!ServerUIStaticArtworkURL.valid(path))
            #expect(ServerUIStaticArtworkURL.make(server: server, path: path) == nil)
        }
    }
    @Test func idsAndCanonicalImageURL() throws {
        #expect(ServerUIHttpReference.validID("demo-items"))
        #expect(!ServerUIHttpReference.validID("Bad"))
        #expect(!ServerUIHttpReference.validID("1bad"))
        let server = HassServer(baseURL: try #require(URL(string: "https://example.com")))
        let url = try #require(ServerUIHttpImageURL.make(server: server, requestId: "demo-items", params: ["z": .number(2), "a": .string("x")]))
        #expect(url.query == "p=eyJhIjoieCIsInoiOjJ9")
        #expect(ServerUIHttpImageURL.make(server: server, requestId: "Bad") == nil)
    }
    @Test func originAndBearerValidation() throws {
        let origin = try #require(URL(string: "https://example.com"))
        #expect(HassOriginRequest.sameOrigin(origin, try #require(URL(string: "https://EXAMPLE.com:443/other"))))
        #expect(!HassOriginRequest.sameOrigin(origin, try #require(URL(string: "https://example.com:444/other"))))
        #expect(HassOriginRequest.token("abc-_.==") == "abc-_.==")
        #expect(HassOriginRequest.token("bad token") == nil)
        #expect(HassOriginRequest.token("") == nil)
    }
    @Test func brokerRunIsSingleShot() async throws {
        let count = Counter()
        let server = HassServer(baseURL: try #require(URL(string: "https://example.com")))
        let transport = ServerUIHttpTransport(server: server, tokenProvider: { "token" }) { command, data, _ in
            count.add()
            #expect(command == "fenton_home/request/run")
            #expect(data["purpose"] as? String == "read")
            return .object(["status": .number(200), "body": .string("ok")])
        }
        let result = try await transport.run(.init(requestId: "demo-items", purpose: .read))
        #expect(result.body == .string("ok"))
        #expect(count.value == 1)
    }
    @Test func rejectsURLLiterals() {
        #expect(ServerUIHttpComposition.containsURL(.object(["value": .string("//example.com")])))
        #expect(ServerUIHttpComposition.containsURL(.array([.string("https://example.com")])))
        #expect(!ServerUIHttpComposition.containsURL(.string("ordinary")))
        #expect(abs(ServerUIRemoteImage.Aspect.card.ratio - 1 / 0.78) < 0.0001)
        #expect(ServerUIRemoteImage.Corner.card.radius == 22)
        let step = JSONValue.object(["type": .string("http-request"), "requestId": .string("demo-items"),
                                     "params": .object(["value": .object(["type": .string("literal"), "value": .string("https://example.com")])])])
        let sequence = JSONValue.object(["type": .string("sequence"), "steps": .array([step])])
        #expect(ServerUIHttpComposition.issues(.object(["document": .object(["action": sequence])])) == [
            .init(.invalidValue, "/document/action/steps/0/params")
        ])
    }
    @Test func demoHouseHTTPPageCompiles() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/accept/http-request-valid.json")
        let base = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: fixture))
        let publication = DemoHouseHTTP.publication(base)
        let data = try JSONEncoder().encode(publication)
        let compiled = try ServerUICompositionPublication.decode(data)
        #expect(compiled.document.pages.contains { $0.id == "page-http" })
    }
    @MainActor @Test func standaloneAndSequenceHTTPUseTheActionEngine() async {
        var requests: [ServerUIHttpRequest] = [], refreshed: [String] = [], services: [String] = []
        var host = ServerUIActionHost { call in services.append(call.service); return .null }
        host.http = { call in
            guard let request = call.http else { throw ServerUIActionFailure.transport }
            requests.append(request)
            if request.requestId == "fail" { throw ServerUIActionFailure.rejected }
            return .object(["id": .string("answer")])
        }
        host.refresh = { if let id = $0["sourceId"]?.string { refreshed.append(id) } }
        let engine = ServerUIActionEngine(host: host)
        let standalone = ServerUIHttpAction(reference: .init(requestId: "first", params: ["q": .literal(.string("value"))]),
                                            body: .literal(.string("body")), confirmation: nil, feedback: nil, refresh: [])
        let result = await engine.http(standalone, reader: Empty(), controlKey: "site")
        #expect(result.state == .succeeded)
        #expect(requests.first == .init(requestId: "first", params: ["q": .string("value")], body: .string("body")))
        let reference: JSONValue = .object(["type": .string("read"), "from": .object(["type": .string("result"), "operation": .string("request"), "path": .array([.string("id")])]), "as": .string("string"), "missing": .string("unavailable")])
        let data: JSONValue = .object(["type": .string("object"), "fields": .object(["id": reference])])
        let sequence = ServerUIActionSequence(evaluating: .object(["steps": .array([
            .object(["type": .string("http-request"), "id": .string("request"), "requestId": .string("second"), "params": .object([:]), "refresh": .array([.string("rows")])]),
            .object(["type": .string("call-service"), "domain": .string("script"), "service": .string("demo_action"), "data": data])
        ])]))
        #expect(await engine.sequence(sequence, controlKey: "sequence").state == .succeeded)
        #expect(requests.last?.requestId == "second")
        #expect(refreshed == ["rows"])
        #expect(services == ["demo_action"])
        let failed = ServerUIActionSequence(evaluating: .object(["steps": .array([
            .object(["type": .string("http-request"), "requestId": .string("fail"), "params": .object([:]), "onError": .object(["steps": .array([
                .object(["type": .string("call-service"), "domain": .string("script"), "service": .string("demo_recover")])
            ]), "then": .string("continue")])])
        ])]))
        #expect(await engine.sequence(failed, controlKey: "recover").state == .succeeded)
        #expect(services == ["demo_action", "demo_recover"])
    }
    private struct Empty: ServerUIReading {
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        var viewer: ServerUIViewer? { nil }
    }
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
        func add() { lock.lock(); defer { lock.unlock() }; count += 1 }
    }
}
