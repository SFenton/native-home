import Foundation
import Testing
@testable import HassCore
import HassTestSupport

struct ServerUIHttpTests {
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
    }
    @Test func demoHouseHTTPPageCompiles() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/accept/http-request-valid.json")
        let base = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: fixture))
        let publication = DemoHouseHTTP.publication(base)
        let data = try JSONEncoder().encode(publication)
        let compiled = try ServerUICompositionPublication.decode(data)
        #expect(compiled.document.pages.contains { $0.id == "page-http" })
    }
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
        func add() { lock.lock(); defer { lock.unlock() }; count += 1 }
    }
}
