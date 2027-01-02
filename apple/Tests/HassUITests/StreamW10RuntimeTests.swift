import Foundation
import HassCore
import HassTelemetry
import Testing
@testable import HassUI

@MainActor
struct StreamW10RuntimeTests {
    @Test func repeatedTransportKindsUseTheCurrentIndex() {
        let descriptor = StreamDescriptor(id: "stream", transports: [.hls(url: nil), .hls(url: "https://example.com/second"), .webrtc(signalling: "go2rtc", path: "/api/webrtc/ws", url: nil, stream: "one"), .webrtc(signalling: "whep", path: nil, url: "https://example.com/two", stream: nil)])
        let model = StreamLiveModel(camera: descriptor, modes: descriptor.transports.map(\.mode), upgradeDelays: [])
        #expect(model.transport() == .hls(url: nil))
        #expect(model.transport(at: 1) == .hls(url: "https://example.com/second"))
        #expect(model.transport(at: 2) == .webrtc(signalling: "go2rtc", path: "/api/webrtc/ws", url: nil, stream: "one"))
        #expect(model.transport(at: 3) == .webrtc(signalling: "whep", path: nil, url: "https://example.com/two", stream: nil))
    }
    @Test func authoredPosterOnlyNeverStartsDefaultModes() async {
        let descriptor = StreamDescriptor(sourceId: "poster", server: "server", configuration: .init(entityId: "camera.demo_poster", transports: [], aspectRatio: 1, poster: nil, snapshotRefreshSeconds: nil))
        var opens = 0
        let pool = StreamPool(modes: [.webRTC, .hls], observesApp: false, census: ResourceCensus(), opener: { _, _, _, _ in opens += 1 })
        let connection = HassConnection(server: .example, tokens: TokenManager(store: InMemoryTokenStore()), store: EntityStore())
        let model = pool.appear(descriptor, connection: connection)
        #expect(model.state.modes.isEmpty && !pool.shouldRun(descriptor) && !model.isRunning)
        pool.retry(descriptor, connection: connection)
        await Task.yield()
        #expect(opens == 0)
    }
    @Test func closingUnmutingSurfaceKeepsSoundForPiPThenMutesOnStop() {
        let model = StreamLiveModel(camera: .init(id: "stream"), modes: [], upgradeDelays: [])
        let pip = StreamPiPController()
        let surface = NSObject(), other = NSObject()
        let owner = ObjectIdentifier(surface), another = ObjectIdentifier(other)
        pip.configure(model, lease: { _ in }, stopped: { model.soundPiPStopped() })
        model.setMuted(false); model.ownSound(owner); pip.started()
        model.soundOwnerClosed(another, pipActive: pip.active)
        #expect(!model.isMuted && model.soundOwner == owner)
        model.soundOwnerClosed(owner, pipActive: pip.active)
        #expect(!model.isMuted && model.soundOwner == owner)
        pip.ended()
        #expect(model.isMuted && model.soundOwner == nil)
        model.setMuted(false); model.ownSound(owner); pip.started()
        model.soundOwnerClosed(owner, pipActive: pip.active); model.soundOwnerAppeared(owner); pip.ended()
        #expect(!model.isMuted && model.soundOwner == owner)
        model.soundOwnerClosed(owner, pipActive: pip.active)
        #expect(model.isMuted && model.soundOwner == nil)
    }
}
