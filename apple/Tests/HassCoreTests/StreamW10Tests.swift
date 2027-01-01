import Foundation
import Testing
@testable import HassCore

struct StreamW10Tests {
    @Test func sharedASCIIURLAndHACommandRules() {
        #expect(ServerUIStream.validURL("https://example.com/live"))
        #expect(ServerUIStream.validURL("rtsp://example.com/live", rtsp: true))
        for value in ["https:example.com", "https://example.com?", "https://@example.com", "https://example.com#", "https://example.com\\path", "https://example.com/path with space"] { #expect(!ServerUIStream.validURL(value)) }
        #expect(ServerUIStream.validHAPath("/api/webrtc/ws"))
        #expect(!ServerUIStream.validHAPath("/api/services/light/turn_on"))
        #expect(!ServerUIStream.validHAPath("/api/camera/../states"))
    }
    @Test func poolingIsByServerEntityAndTransportsNotPoster() {
        let a = StreamDescriptor(sourceId: "one", server: "server", configuration: .init(entityId: "camera.demo_a", transports: [.hls(url: nil)], aspectRatio: 1, poster: nil, snapshotRefreshSeconds: nil))
        let b = StreamDescriptor(sourceId: "two", server: "server", configuration: .init(entityId: "camera.demo_a", transports: [.hls(url: nil)], aspectRatio: 2, poster: .entityPicture("camera.demo_b"), snapshotRefreshSeconds: nil))
        let c = StreamDescriptor(sourceId: "three", server: "server", configuration: .init(entityId: nil, transports: [], aspectRatio: 1, poster: nil, snapshotRefreshSeconds: nil))
        #expect(a.id == b.id)
        #expect(c.id == "three")
    }
    @Test func phasePrecedenceAndSnapshot() {
        #expect(ServerUIStream.phase(pending: true, hidden: true, entity: nil, live: true, offline: false, poster: true, attempt: true, previouslyLive: true) == "unavailable")
        #expect(ServerUIStream.phase(pending: false, hidden: false, entity: nil, live: false, offline: false, poster: true, attempt: true, previouslyLive: true) == "reconnecting")
        #expect(ServerUIStream.phase(pending: false, hidden: false, entity: nil, live: false, offline: true, poster: true, attempt: false, previouslyLive: false) == "snapshot")
    }
}
