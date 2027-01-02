import Foundation
@testable import FentonActivityModel
import Testing

enum ActivityFixtures { static let now = Date(timeIntervalSince1970: 1_792_249_200); static var t: TimeInterval { now.timeIntervalSince1970 }; static func json(_ text: String) throws -> HomeActivityState { try HomeActivityState.decode(Data(text.utf8)) } }
struct ActivityModelTests {
    @Test func v3CamelCaseAndUnknownPhases() throws {
        let state = try ActivityFixtures.json(#"{"v":3,"phase":"future","value":{"kind":"countup","startAt":1792248440,"pausedElapsed":760},"attention":{"severity":"critical","symbol":"exclamationmark","title":"Help","message":"Check"}}"#)
        #expect(state.version == 3 && state.phase == .active)
        #expect(state.value?.startAt == 1792248440 && state.value?.pausedElapsed == 760)
        #expect(state.attention?.symbol == "exclamationmark")
        let encoded = try String(decoding: state.encoded(), as: UTF8.self)
        #expect(encoded.contains("startAt") && encoded.contains("pausedElapsed") && !encoded.contains("start_ts"))
    }
    @Test func tintAndSymbolValidation() {
        #expect(ActivitySymbol.isValid("circle.dashed") && !ActivitySymbol.isValid("bad symbol"))
        #expect(ActivityTint(rawValue: "unknown") == .neutral && ActivityTint(rawValue: "#123456").rawValue == "#123456")
        #expect(ActivityTint(rawValue: "#000000").hex == "#757575")
        #expect(ActivityTint(rawValue: "#ABCDEF").hex == "#ABCDEF")
    }
    @Test func attentionHasNoDomainRules() throws {
        let state = try ActivityFixtures.json(#"{"v":3,"phase":"attention","short":"Blocked","attention":{"severity":"critical","symbol":"questionmark","title":"Stopped","message":"Check","chips":["Error 12"]}}"#)
        #expect(state.attention?.title == "Stopped" && state.attention?.chips == ["Error 12"])
        #expect(ActivityCard(attributes: .init(), state: state).compactTrailing == .attention("Blocked"))
        #expect(ActivityCard(attributes: .init(), state: .init(phase: .attention, attention: .init(severity: .warning, symbol: "questionmark", title: "Check", message: "Now"))).compactTrailing == .attention("Check"))
    }
}
