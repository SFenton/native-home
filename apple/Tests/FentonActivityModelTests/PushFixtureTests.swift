import Foundation
@testable import FentonActivityModel
import Testing

struct PushFixtureTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tools/push_fixtures")
    @Test func sharedFixturesDecodeAndFit() throws {
        let manifest = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: Self.root.appendingPathComponent("manifest.json"))) as? [String: String])
        #expect(manifest.count == 23)
        for name in manifest.keys.filter({ $0.hasSuffix(".apns") }) {
            let data = try Data(contentsOf: Self.root.appendingPathComponent(name))
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let aps = try #require(object["aps"] as? [String: Any])
            if let raw = aps["content-state"] {
                let state = try HomeActivityState.decode(JSONSerialization.data(withJSONObject: raw))
                #expect(state.version == 3, Comment(rawValue: name))
                #expect(state == state.fitted(), Comment(rawValue: name))
            }
            if let raw = aps["attributes"] {
                let attrs = try JSONDecoder().decode(HomeActivityAttributes.self, from: JSONSerialization.data(withJSONObject: raw))
                #expect(attrs.tag.hasPrefix("job."), Comment(rawValue: name))
                #expect(aps["attributes-type"] as? String == "HomeActivityAttributes")
            }
            #expect(try JSONSerialization.data(withJSONObject: object.filter { $0.key != "Simulator Target Bundle" }).count < HomeActivityState.maxPayloadBytes)
        }
    }
    @Test func allowlistMirrorsTheSharedFixture() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("lock-screen-controls.json"))
        let ids = try #require(JSONSerialization.jsonObject(with: data) as? [String])
        #expect(Set(ids) == ActivityControl.lockScreenSafeIDs)
    }
}
