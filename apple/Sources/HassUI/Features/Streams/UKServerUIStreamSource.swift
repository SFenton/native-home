#if os(iOS)
import HassCore
import HassDesign
import Observation
import UIKit

@MainActor @Observable
final class UKServerUIStreamSource {
    let configuration: ServerUIStream
    let descriptor: StreamDescriptor
    let pool: StreamPool
    let model: StreamLiveModel
    let context: UKContext
    let pip = StreamPiPController()
    private(set) var snapshotState = "idle"
    private(set) var posterDrawn = false
    private var reset: Task<Void, Never>?
    private var owners = Set<ObjectIdentifier>()
    private(set) var photosDenied = false
    @ObservationIgnored private let privacy: @MainActor () -> Bool
    @ObservationIgnored private let save: @MainActor (StreamLiveModel, URL?) async -> StreamSnapshotSaver.Result
    init(configuration: ServerUIStream, sourceId: String, context: UKContext, pool: StreamPool, privacy: @escaping @MainActor () -> Bool = { ScreenshotPrivacy.isRedacting }, save: @escaping @MainActor (StreamLiveModel, URL?) async -> StreamSnapshotSaver.Result = { model, url in let frame = model.liveFrameSource(); return await StreamSnapshotSaver.save(frame: await frame?.image(), fallbackURL: url) }) {
        self.configuration = configuration; self.context = context; self.pool = pool; self.privacy = privacy; self.save = save
        descriptor = .init(sourceId: sourceId, server: context.connection?.server.baseURL.absoluteString ?? "", configuration: configuration)
        model = pool.model(for: descriptor)
    }
    var hasPendingIntent: Bool { snapshotState == "saving" }
    var isPrivate: Bool { privacy() }
    var posterURL: URL? {
        guard let server = context.connection?.server else { return nil }
        switch configuration.poster {
        case .request(let ref): let values = ref.params.mapValues { $0.evaluate(UKServerUIReader(bindings: UKServerUIBindings(sources: [], context: context), viewerSource: UKServerUIViewerSource(), runner: nil)).json }; let params = values.compactMapValues { $0 }; return params.count == values.count ? ServerUIHttpImageURL.make(server: server, requestId: ref.requestId, params: params) : nil
        case .entityPicture(let id): return ServerUIEntityPictureURL.make(server: server, entity: id, attribute: context.store.entity(id).state?.attributes["entity_picture"]?.string)
        case nil: return configuration.entityId.flatMap { ServerUIEntityPictureURL.make(server: server, entity: $0, attribute: context.store.entity($0).state?.attributes["entity_picture"]?.string) }
        }
    }
    func visible(_ owner: ObjectIdentifier, _ visible: Bool) {
        if visible { model.soundOwnerAppeared(owner); if owners.insert(owner).inserted, let connection = context.connection { pool.appear(descriptor, connection: connection) } }
        else if owners.remove(owner) != nil { pool.disappear(descriptor); closed(owner) }
    }
    func appeared(_ owner: ObjectIdentifier) { model.soundOwnerAppeared(owner) }
    func closed(_ owner: ObjectIdentifier) { model.soundOwnerClosed(owner, pipActive: pip.active) }
    func acknowledgePhotosDenied() { photosDenied = false }
    func command(_ command: String, owner: ObjectIdentifier? = nil) async -> ServerUIActionState {
        guard !isPrivate else { return .ignored }
        switch command {
        case "mute": model.setMuted(true); if let owner, model.soundOwner == owner { model.ownSound(nil) }
        case "unmute": model.setMuted(false); model.ownSound(owner)
        case "retry": if let connection = context.connection { pool.retry(descriptor, connection: connection) }
        case "start-pip": refreshPiP(); return pip.start() ? .succeeded : .ignored
        case "stop-pip": pip.stop()
        case "save-frame":
            guard snapshotState != "saving" else { return .ignored }; snapshotState = "saving"
            let result = await save(model, posterURL)
            snapshotState = result.rawValue; photosDenied = result == .denied; reset?.cancel(); reset = Task { [weak self] in try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { self?.snapshotState = "idle" } }; return result == .saved ? .succeeded : result == .denied ? .cancelled : .failed
        default: return .ignored
        }
        return .succeeded
    }
    func refreshPiP() { pip.configure(model, lease: { [weak self] active in guard let self else { return }; self.pool.setPiP(self.descriptor, active: active) }, stopped: { [weak self] in self?.model.soundPiPStopped() }) }
    func read(_ field: String) -> JSONValue? {
        if field == "pipAvailable" { refreshPiP() }
        return switch field {
        case "phase": .string(ServerUIStream.phase(pending: context.valuesPending, hidden: isPrivate, entity: configuration.entityId.flatMap { context.store.entity($0).state?.state }, live: model.state.phase == .live, offline: context.connection?.isOffline ?? false, poster: posterDrawn, attempt: model.isRunning && model.state.phase == .connecting, previouslyLive: model.lastLiveAt != nil))
        case "transport": .string(model.state.mode?.rawValue == "webRTC" ? "webrtc" : model.state.mode?.rawValue ?? "none")
        case "delayed": .bool(model.state.canUpgrade)
        case "muted": .bool(model.isMuted)
        case "pipActive": .bool(pip.active)
        case "pipAvailable": .bool(pip.available)
        case "snapshotState": .string(snapshotState)
        default: nil
        }
    }
    var canSave: Bool { !isPrivate && snapshotState != "saving" && (posterDrawn || posterURL != nil || model.liveFrameSource() != nil) }
    func drawn(_ drawn: Bool) { if posterDrawn != drawn { posterDrawn = drawn } }
}
#endif
