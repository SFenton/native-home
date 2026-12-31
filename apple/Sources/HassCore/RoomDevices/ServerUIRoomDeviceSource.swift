import Foundation
import Observation

// MARK: - Typed source and intent adapter

/// One injected device model. It retains canonical controllers rather than approximating their calls.
@MainActor
@Observable
public final class ServerUIRoomDeviceSource {
    /// The authored controller choices.
    public enum Controller {
        case fan(BathroomFanController), grill(GrillController)
    }
    /// The authored intent choices.
    public enum Intent: Equatable, Sendable {
        case setOn(Bool), startTimer(Int), cancelTimer
    }
    /// The authored failure choices.
    public enum Failure: Error, Equatable { case unavailable, busy, invalidIntent }

    public let descriptor: ServerUIRoomDeviceDescriptor
    public let controller: Controller
    @ObservationIgnored private let store: EntityStore

    /// Creates a server uiroom device source.
    public init(descriptor: ServerUIRoomDeviceDescriptor, store: EntityStore, caller: any HassServiceCalling,
                scheduler: any RevertScheduler = TaskRevertScheduler()) {
        self.descriptor = descriptor
        self.store = store
        switch descriptor {
        case .fan(let config):
            controller = .fan(BathroomFanController(config: config, store: store, caller: caller, scheduler: scheduler))
        case .grill(let config):
            controller = .grill(GrillController(config: config, store: store, caller: caller, scheduler: scheduler))
        }
    }

    public var commands: RoomDeviceCommands {
        switch controller {
        case .fan(let model): model.commands
        case .grill(let model): model.commands
        }
    }
    public var hasPendingIntent: Bool { commands.hasPendingIntent }
    /// Domain formatting only; the owning status atom supplies its authored appearance and unavailable copy.
    public var stateText: String {
        switch controller {
        case .fan(let model): model.tileStatusText(at: Date())
        case .grill(let model): model.stateText
        }
    }
    public var isUnavailable: Bool {
        switch controller {
        case .fan(let model): !model.powerAvailable
        case .grill(let model): EntityState.isUnavailable(model.commands.entity(model.config.stateEntityId)?.state)
        }
    }

    /// Rechecks the entity boxes, capability and value at gesture time, returning the attempt when a call was sent.
    @discardableResult
    public func perform(_ kind: ServerUIRoomDeviceControl.Kind, intent: Intent, detailEntityId: String? = nil) throws -> RoomDeviceCommands.Submission? {
        guard kind.model == descriptor.model else { throw Failure.invalidIntent }
        guard !hasPendingIntent else { throw Failure.busy }
        let previous = commands.latestSubmissionID
        func available(_ id: String) throws {
            guard !EntityState.isUnavailable(store.entity(id).state?.state) else { throw Failure.unavailable }
        }
        switch (controller, kind, intent) {
        case let (.fan(model), .fanPower, .setOn(on)):
            try available(model.config.powerEntityId); model.setPower(on)
        case let (.fan(model), .fanLock, .setOn(on)):
            guard model.lockAvailable else { throw Failure.unavailable }
            model.setLocked(on)
        case let (.fan(model), .fanTimer, .startTimer(minutes)):
            guard model.canStartTimer else { throw Failure.unavailable }
            guard BathroomFanController.timerMinutes.contains(minutes) else { throw Failure.invalidIntent }
            model.selectedMinutes = minutes
            model.startTimer()
        case let (.fan(model), .fanTimer, .cancelTimer):
            guard model.timerAvailable, model.timerPending else { throw Failure.unavailable }
            model.cancelTimer()
        case let (.grill(model), .grillDetail, .setOn(on)):
            guard let detail = model.config.details.first(where: { $0.entityId == detailEntityId }), detail.isSwitch else { throw Failure.invalidIntent }
            guard model.display(detail).isActionable else { throw Failure.unavailable }
            if model.display(detail).isActive != on { model.toggle(detail) }
        default: throw Failure.invalidIntent
        }
        return commands.submission(after: previous)
    }
}
