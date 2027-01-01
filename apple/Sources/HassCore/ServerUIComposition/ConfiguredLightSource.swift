import Foundation
import Observation

// MARK: - Configured light intent adapter

/// Pins the actual call lifetime independently of the shorter optimistic overlay lifetime.
@MainActor
@Observable
public final class ConfiguredLightSource {
    /// The authored failure choices.
    public enum Failure: Error, Equatable { case unavailable, invalidCommand }
    public let entityId: String
    public private(set) var inFlight = 0
    public let actions: OptimisticActions
    @ObservationIgnored private let read: @MainActor () -> EntityState?
    @ObservationIgnored private var generation = 0

    /// Creates a server uihome light source.
    public init(entityId: String, caller: any HassServiceCalling,
                scheduler: any RevertScheduler = TaskRevertScheduler(), actions: OptimisticActions? = nil,
                read: @escaping @MainActor () -> EntityState?) {
        self.entityId = entityId
        self.read = read
        let ids = Set([entityId])
        self.actions = actions ?? OptimisticActions(rules: Dictionary(uniqueKeysWithValues: ids.map { ($0, .liveChange) }),
            caller: caller, scheduler: scheduler) { _ in read()?.state }
    }

    public var hasPendingIntent: Bool { inFlight > 0 || actions.isPending(entityId) }
    public var isFailed: Bool { actions.isFailed(entityId) }
    public var shown: EntityState? { read()?.showing(actions.shown(entityId)) }

    /// Validates again at the gesture boundary; callers cannot smuggle a different target/service.
    @discardableResult
    public func perform(_ command: LightControl.Command) throws -> Task<Void, Never> {
        guard let entity = read(), !entity.isUnavailable else { throw Failure.unavailable }
        guard entity.entityId == entityId, ["light", "switch", "input_boolean"].contains(entity.domain) else { throw Failure.invalidCommand }
        let expected: LightControl.Command
        if let percent = command.brightnessPercent {
            guard LightControl.isDimmable(entity), (1...100).contains(percent) else { throw Failure.invalidCommand }
            expected = LightControl.brightness(entityId, percent: Double(percent))
        } else {
            guard command.service == "turn_on" || command.service == "turn_off" else { throw Failure.invalidCommand }
            expected = LightControl.power(entityId, on: command.service == "turn_on")
        }
        guard command == expected else { throw Failure.invalidCommand }
        inFlight += 1
        generation += 1
        let generation = generation
        let call = actions.perform(command.domain, command.service, data: command.serviceData,
                                   showing: [entityId].map {
                                       OptimisticIntent($0, value: command.service == "turn_off" ? "off" : "on")
                                   },
                                   failing: entityId, onFailure: { [weak self] in
            guard let self, self.generation == generation, !actions.isFailed(entityId) else { return }
            actions.overlay.markFailed(entityId)
        })
        return Task { @MainActor [self] in
            await call.value
            inFlight -= 1
        }
    }
}
