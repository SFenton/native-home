import XCTest
@testable import HassCore

final class ServiceResponseTests: XCTestCase {
    func testHAEnvelopeNeverFallsBackToContext() {
        let context: JSONValue = .object(["context": .object([:])])
        XCTAssertEqual(context.extractingHAResponse(), .null)
        XCTAssertEqual(JSONValue.object(["context": .object([:]), "response": .null]).extractingServicePayload(), .null)
        let inner: JSONValue = .object(["id": .number(42)])
        let envelope: JSONValue = .object(["context": .object([:]), "response": .object(["service_response": inner])])
        XCTAssertEqual(envelope.extractingServicePayload(), inner)
        XCTAssertEqual(JSONValue.object(["service_response": inner]).peelingServiceResponse(), inner)
        XCTAssertEqual(JSONValue.object(["service_response": .string("invalid")]).peelingServiceResponse(), .object(["service_response": .string("invalid")]))
    }

    @MainActor func testDirectPayloadsRemainAccepted() throws {
        let direct: JSONValue = .object(["id": .number(42), "name": .string("demo")])
        XCTAssertEqual(try DonetickTask(response: direct).id, 42)
        XCTAssertEqual(RecipeParsing.payload(direct), direct)
        let envelope: JSONValue = .object(["response": .object(["service_response": direct])])
        XCTAssertEqual(try DonetickTask(response: envelope).id, 42)
        XCTAssertEqual(RecipeParsing.payload(envelope), direct)
        XCTAssertEqual(EverShelfClient.payload(.object(["service_response": direct])), direct)
        XCTAssertEqual(EverShelfClient.payload(.object(["service_response": .string("invalid")])), .object(["service_response": .string("invalid")]))
        let forecasts: JSONValue = .object(["demo_weather": .object(["forecast": .array([])])])
        XCTAssertEqual(try WeatherForecast.extract(from: .object(["service_response": forecasts]), entityId: "demo_weather", kind: .daily), [])
    }
}
