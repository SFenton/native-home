#if os(iOS)
import HassCore
import UIKit

// MARK: - Forecast driver

/// The shared forecast store's wiring for the Home card (`WeatherSummaryCard`): it starts fetching when the card appears, refetches
/// when the weather entity updates, pauses in the background, tells the store when the websocket is ready, and keeps the day's
/// briefing current.
@MainActor
final class UKWeatherForecastDriver {
    struct Inputs {
        let weather: String
        let sun: String?
        let airQuality: String?
        static var legacy: Inputs { Inputs(weather: WeatherEntities.weather, sun: WeatherEntities.sun, airQuality: WeatherEntities.airQuality) }
    }
    let forecasts: WeatherForecastStore
    private let configuredInputs: Inputs?
    var inputs: Inputs { configuredInputs ?? .legacy }
    private let context: UKContext
    private let caller: (any WeatherForecastCalling)?
    private var lastRevision: String??
    private var lastEntityId: String?
    private var lastConnected: Bool?
    private var briefingKey: [Date?] = []
    private var briefingTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var isActive = false

    /// - Parameters:
    ///   - store: A fixture store (the gallery); nil creates the card's own from the connection.
    ///   - caller: Overrides the connection that answers `weather.get_forecasts` (the gallery's fixture service).
    init(context: UKContext, store: WeatherForecastStore?, caller: (any WeatherForecastCalling)?, inputs: Inputs? = nil,
         connected: (@MainActor () -> Bool)? = nil) {
        self.context = context
        self.caller = caller
        configuredInputs = inputs
        self.connected = connected
        let server = context.connection?.server
        forecasts = store ?? WeatherForecastStore(entityId: inputs?.weather ?? WeatherEntities.weather,
                                                  server: server, cache: server == nil ? nil : WeatherForecastDiskCache())
    }

    /// Whether the websocket is ready. Without a connection (the gallery) forecasts come from the injected service.
    private var isConnected: Bool {
        if let connected { return connected() }
        guard let connection = context.connection else { return true }
        if case .connected = connection.status { return true }
        return false
    }
    private let connected: (@MainActor () -> Bool)?

    /// The card appeared.
    func activate() {
        guard !isActive else { return }
        isActive = true
        let revision = WeatherForecastStore.revision(of: context.store.entity(inputs.weather).state)
        lastRevision = .some(revision)
        lastEntityId = inputs.weather
        lastConnected = isConnected
        if let target: any WeatherForecastCalling = caller ?? context.connection {
            forecasts.activate(caller: target, revision: revision, connected: isConnected)
        }
        observers = [
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.forecasts.setForeground(true) }
            },
            NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.forecasts.setForeground(false) }
            },
        ]
        restartBriefing()
    }

    /// The card left the screen.
    func deactivate() {
        guard isActive else { return }
        isActive = false
        forecasts.deactivate()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        briefingTask?.cancel()
        briefingTask = nil
        briefingKey = []
    }

    /// Reads what the store depends on; call it inside an observation so a change reaches it.
    func refresh() {
        let entityId = inputs.weather
        let revision = WeatherForecastStore.revision(of: context.store.entity(entityId).state)
        let connected = isConnected
        let key = [forecasts.daily.updatedAt, forecasts.hourly.updatedAt]
        guard isActive else { return }
        // The id is read here, inside the observation, so the house document arriving re-runs this. A first sign-in builds
        // the card with no document; the store holds still until the id is known, and this is what starts its first fetch.
        if lastRevision != .some(revision) || lastEntityId != entityId {
            lastRevision = .some(revision)
            lastEntityId = entityId
            forecasts.update(revision: revision)
        }
        if lastConnected != connected {
            lastConnected = connected
            forecasts.setConnected(connected)
        }
        if key != briefingKey { restartBriefing() }
    }

    private func restartBriefing() {
        briefingKey = [forecasts.daily.updatedAt, forecasts.hourly.updatedAt]
        briefingTask?.cancel()
        let store = context.store
        let forecasts = forecasts
        let inputs = inputs
        briefingTask = Task { @MainActor in
            await forecasts.keepBriefingCurrent {
                WeatherBriefingContext(
                    current: WeatherCurrent(entity: store.entity(inputs.weather).state),
                    aqiState: inputs.airQuality.flatMap { store.entity($0).state?.state },
                    sun: WeatherSunInput(entity: inputs.sun.flatMap { store.entity($0).state })
                )
            }
        }
    }
}

#endif
