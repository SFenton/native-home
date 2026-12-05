// MARK: - Publication revision

/// Resolves a deferred call only while the publication that asked the question is still current.
@MainActor
struct UKServerUIDeferredCallConfirmation<Resolved> {
    private let revision: Int
    private let currentRevision: () -> Int?
    private let resolve: () -> Resolved?

    init(revision: Int, currentRevision: @escaping () -> Int?, resolve: @escaping () -> Resolved?) {
        self.revision = revision
        self.currentRevision = currentRevision
        self.resolve = resolve
    }

    func resolved() -> Resolved? {
        guard currentRevision() == revision else { return nil }
        return resolve()
    }
}

// MARK: - Bound toggle admission

/// The polarity and authored action slot a bound toggle requested before an additional confirmation.
struct UKServerUIBoundToggleConfirmation<Action: Equatable> {
    let requestedOn: Bool
    let slot: String
    let action: Action

    func admits(ownerIsCurrent: Bool, enabled: Bool, currentOn: Bool?, currentAction: Action?) -> Bool {
        guard ownerIsCurrent, enabled, slot == (requestedOn ? "on" : "off"), currentAction == action,
              let currentOn else { return false }
        return requestedOn != currentOn
    }
}

// MARK: - Bound button admission

/// Node admission and repeat ownership captured by one bound button request.
struct UKServerUIBoundButtonAdmission<Identity: Equatable> {
    let repeatItem: UKServerUIDeferredRepeatItemClaim<Identity>

    func admits(ownerIsCurrent: Bool, enabled: Bool,
                currentRepeatItem: UKServerUIDeferredRepeatItemClaim<Identity>) -> Bool {
        ownerIsCurrent && enabled && repeatItem.admits(currentRepeatItem)
    }
}

// MARK: - Repeat record ticket

/// The identity lifetime of one repeat record in one retained cell scope.
struct UKServerUIDeferredRepeatItemTicket<Identity: Equatable>: Equatable {
    fileprivate let owner: ObjectIdentifier
    fileprivate let identity: Identity
    fileprivate let generation: UInt64
}

// MARK: - Repeat record lifetime

/// Tracks source-backed record identity without treating value-only updates as a replacement.
struct UKServerUIDeferredRepeatItemLifetime<Identity: Equatable> {
    private var hasRecord = false
    private var identity: Identity?
    private(set) var generation: UInt64 = 0

    var currentIdentity: Identity? { identity }

    mutating func recordChanged(to nextIdentity: Identity?) {
        if hasRecord, identity != nextIdentity || nextIdentity == nil {
            generation &+= 1
        }
        identity = nextIdentity
        hasRecord = true
    }

    func ticket(for owner: AnyObject, isUnique: Bool) -> UKServerUIDeferredRepeatItemTicket<Identity>? {
        guard isUnique, let identity else { return nil }
        return .init(owner: ObjectIdentifier(owner), identity: identity, generation: generation)
    }
}

// MARK: - Repeat record claim

/// A repeat-item admission captured when a deferred call was requested.
enum UKServerUIDeferredRepeatItemClaim<Identity: Equatable>: Equatable {
    case outsideRepeat
    case identified(UKServerUIDeferredRepeatItemTicket<Identity>)
    case indeterminate

    func admits(_ current: Self) -> Bool {
        switch self {
        case .outsideRepeat:
            true
        case .indeterminate:
            false
        case .identified(let requested):
            if case .identified(let latest) = current { requested == latest } else { false }
        }
    }
}
