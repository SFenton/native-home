#if os(iOS)
import Foundation
import HassCore

// MARK: - Data Flows of a window

/// The Data Flows (`sh.pipeline@1`) of each window: one ``ServerUIFlowSession`` per flow, and the collection it fills.
///
/// A session is kept while its flow stays in the publication and is replaced when the flow changes; the collection object is what the
/// list draws, so a republish that leaves a flow alone never blanks its rows. The validating window never starts a session.
@MainActor
final class UKServerUIFlowWindows {
    typealias D = ServerUICompositionDocument

    private struct Kept {
        let session: ServerUIFlowSession
        /// What the session's host reads besides the flow (see ``collections(for:window:start:hostKey:host:)``).
        let hostKey: [String: String]
    }

    private var windows: [UUID: [String: Kept]] = [:]
    private struct Key: Hashable { var presentation: UUID; var frame: Int; var source: String }
    private var scoped: [UUID: [Key: Kept]] = [:]

    func scoped(_ source: String, flow: ServerUIFlow, window: UUID, presentation: UUID, frame: Int, host: ServerUIFlowHost) -> ServerUIRowCollection {
        let key = Key(presentation: presentation, frame: frame, source: source)
        if let existing = scoped[window]?[key], existing.session.flow == flow { return existing.session.collection }
        scoped[window]?[key]?.session.stop()
        let session = ServerUIFlowSession(flow: flow, collection: ServerUIRowCollection(), host: host)
        scoped[window, default: [:]][key] = .init(session: session, hostKey: [:])
        session.start()
        return session.collection
    }

    func detachPresentation(_ presentation: UUID) {
        for (window, entries) in scoped {
            for (key, value) in entries where key.presentation == presentation { value.session.stop(); scoped[window]?[key] = nil }
        }
    }

    func detachPresentationFrame(_ presentation: UUID, frame: Int) {
        for (window, entries) in scoped {
            for (key, value) in entries where key.presentation == presentation && key.frame == frame { value.session.stop(); scoped[window]?[key] = nil }
        }
    }

    func setForeground(_ active: Bool, window: UUID) {
        for entry in windows[window]?.values ?? [:].values { entry.session.setForeground(active) }
        for entry in scoped[window]?.values ?? [:].values { entry.session.setForeground(active) }
    }

    /// The collections of the document's flows for `window`, keyed by source id, with their sessions started when `start`.
    ///
    /// `hostKey` stands for what the host reads besides the flow (the entities its `ha-entity` sources name): a session built for another key is
    /// replaced, so a republish that moves a source to another entity never leaves a flow reading the old one.
    func collections(for document: D, window: UUID, start: Bool, hostKey: [String: String] = [:],
                     host: () -> ServerUIFlowHost) -> [String: ServerUIRowCollection] {
        var current = windows[window] ?? [:]
        var kept: [String: Kept] = [:]
        for source in document.dataSources {
            guard case .pipeline(let id, let flow) = source else { continue }
            let existing = current.removeValue(forKey: id)
            if let existing, existing.session.flow == flow, existing.hostKey == hostKey {
                kept[id] = existing
            } else {
                // A flow that changed (or reads other entities now) ends its session before the next one begins.
                existing?.session.stop()
                kept[id] = Kept(session: ServerUIFlowSession(flow: flow, collection: ServerUIRowCollection(), host: host()), hostKey: hostKey)
            }
        }
        for stale in current.values { stale.session.stop() }
        windows[window] = kept
        if start { for (id, entry) in kept where !document.scopedSourceIds.contains(id) && !entry.session.flow.readsPresentArgs { entry.session.start() } }
        return kept.mapValues(\.session.collection)
    }

    /// The session of a flow, for a pull to refresh.
    func session(_ id: String, window: UUID) -> ServerUIFlowSession? { windows[window]?[id]?.session }

    /// Stops a window's flows.
    func detach(_ window: UUID) {
        for entry in windows.removeValue(forKey: window)?.values ?? [:].values { entry.session.stop() }
        for entry in scoped.removeValue(forKey: window)?.values ?? [:].values { entry.session.stop() }
    }

    /// Stops every flow (the session ended).
    func endSession() {
        for entry in windows.values.flatMap(\.values) { entry.session.stop() }
        for entry in scoped.values.flatMap(\.values) { entry.session.stop() }
        windows.removeAll()
        scoped.removeAll()
    }
}
#endif
