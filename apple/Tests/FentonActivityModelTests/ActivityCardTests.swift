import Foundation
@testable import FentonActivityModel
import Testing
struct ActivityCardTests {
    @Test func controlsAreFilteredAndSymbolsAreWireDriven() {
        let state = HomeActivityState(controls: [.init(id: "unsafe", title: "Unsafe"), .init(id: "pause", title: "Pause", symbol: "pause.fill", pendingLabel: "Pausing…"), .init(id: "return", title: "Return", symbol: "house.fill")])
        let card = ActivityCard(attributes: .init(), state: state)
        #expect(card.buttons.map(\.id) == ["pause", "return"] && card.buttons.map(\.icon) == ["pause.fill", "house.fill"])
        #expect(state.awaiting(control: "pause", now: Date()).pending?.label == "Pausing…")
        #expect(state.awaiting(control: "return", now: Date()).pending?.label == "Working…")
    }
    @Test func publicationOverridesOnlyPresentation() throws {
        let json = #"{"id":"a","jobId":"demo","type":"activity-presentation@1","title":"Authored","symbol":"fan.fill","tint":"teal","source":"activity-engine@1","privacy":"system-sensitive@1","updates":"engine@1","intents":"engine-safe@1"}"#
        let presentation = try JSONDecoder().decode(ActivityPresentation.self, from: Data(json.utf8))
        let card = ActivityCard(attributes: .init(tag: "job.demo", title: "Original", tint: "purple"), state: .init(), presentation: presentation)
        #expect(card.deviceTitle == "Authored" && card.symbol == "fan.fill" && card.tint == "teal")
        #expect(throws: (any Error).self) { try JSONDecoder().decode(ActivityPresentation.self, from: Data(json.replacingOccurrences(of: "fan.fill", with: "bad symbol").utf8)) }
    }
}
