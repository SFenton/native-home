#if os(iOS)
import HassCore
import Observation
import UIKit

// MARK: - Forecast mode ownership

/// The hourly selection shared by the hourly and daily panels for one source in one scope.
@MainActor
@Observable
final class UKServerUIWeatherModeSelection {
    var mode: WeatherHourlyMode?
}

/// Retained by the root and pushed levels of one logical sheet, independent of the sheet's current UIKit host.
@MainActor
final class UKServerUIWeatherModeScope {
    private var selections: [String: UKServerUIWeatherModeSelection] = [:]

    func selection(for sourceID: String) -> UKServerUIWeatherModeSelection {
        if let selection = selections[sourceID] { return selection }
        let selection = UKServerUIWeatherModeSelection()
        selections[sourceID] = selection
        return selection
    }
}

// MARK: - Injected forecast adapter

/// Shares the canonical forecast store/connection across composed panels, with balanced visible consumers.
@MainActor
@Observable
final class UKServerUIWeatherSource {
    let configuration: ServerUICompositionDocument.HomeWeather
    let driver: UKWeatherForecastDriver
    let modeSelection = UKServerUIWeatherModeSelection()
    @ObservationIgnored private let context: UKContext
    @ObservationIgnored private let hasCaller: Bool
    @ObservationIgnored private let reader: ServerUIWeatherReader?
    @ObservationIgnored private var consumers: Set<UUID> = []

    init(configuration: ServerUICompositionDocument.HomeWeather, context: UKContext,
         forecasts: WeatherForecastStore? = nil, caller: (any WeatherForecastCalling)? = nil,
         reader: ServerUIWeatherReader? = nil) {
        self.configuration = configuration
        self.context = context
        self.reader = reader
        hasCaller = reader != nil || caller != nil || context.connection != nil
        let adapter: (any WeatherForecastCalling)?
        let connected: (@MainActor () -> Bool)?
        if let reader {
            adapter = ForecastCaller(reader: reader, entityId: configuration.weatherEntityId)
            connected = { reader.isConnected }
        } else {
            adapter = caller
            connected = nil
        }
        let inputs = UKWeatherForecastDriver.Inputs(weather: configuration.weatherEntityId,
            sun: configuration.sunEntityId, airQuality: configuration.airQualityEntityId)
        driver = UKWeatherForecastDriver(context: context, store: forecasts, caller: adapter,
                                         inputs: inputs, connected: connected)
    }

    var current: WeatherCurrent { WeatherCurrent(entity: context.store.entity(configuration.weatherEntityId).state) }
    var sun: WeatherSunInput? { WeatherSunInput(entity: configuration.sunEntityId.flatMap { context.store.entity($0).state }) }
    /// Reads the current condition and sun without starting a forecast consumer.
    var scene: WeatherScene {
        let condition = context.store.entity(configuration.weatherEntityId).state?.state
        return WeatherScene(condition: condition, isNight: sun?.isNight == true)
    }
    var airQuality: EntityState? { configuration.airQualityEntityId.flatMap { context.store.entity($0).state } }
    var hourly: WeatherForecastFeed { available(driver.forecasts.hourly) }
    var daily: WeatherForecastFeed { available(driver.forecasts.daily) }
    var briefing: WeatherDayBriefing? { driver.forecasts.briefing }
    var offline: Bool {
        if let reader { return !reader.isConnected }
        guard let connection = context.connection else { return false }
        if case .connected = connection.status { return false }
        return true
    }

    /// The canonical store still speaks its existing service protocol; this bridge accepts only its exact forecast request.
    private final class ForecastCaller: WeatherForecastCalling {
        let reader: ServerUIWeatherReader
        let entityId: String

        init(reader: ServerUIWeatherReader, entityId: String) {
            self.reader = reader
            self.entityId = entityId
        }

        func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue {
            guard domain == "weather", service == "get_forecasts", Set(data.keys) == ["entity_id", "type"],
                  data["entity_id"] as? String == entityId,
                  let raw = data["type"] as? String, let kind = WeatherForecastKind(rawValue: raw) else {
                throw ServerUIWeatherReader.Failure.unapprovedEntity
            }
            return try await reader.forecast(entityId: entityId, kind: kind)
        }
    }

    func isStale(_ feed: WeatherForecastFeed, now: Date = Date()) -> Bool {
        !feed.forecasts.isEmpty && (offline || feed.updatedAt.map { now.timeIntervalSince($0) >= WeatherForecastStore.timeToLive } == true)
    }

    private func available(_ feed: WeatherForecastFeed) -> WeatherForecastFeed {
        guard !hasCaller, feed.forecasts.isEmpty, feed.isPending else { return feed }
        return WeatherForecastFeed(error: "unavailable_source", phase: .error)
    }

    /// Reads the inputs that back the named projection; the page owns forecast demand separately.
    func projectedValue(_ path: [String]) -> UKServerUIValue<JSONValue>? {
        switch path {
        case ["summaryCurrentSymbol"]:
            return .ready(.string(WeatherSymbols.condition(current.drawnCondition, night: sun?.isNight == true)))
        case ["summaryTemperatureText"]:
            return .ready(.string(current.temperatureText))
        case ["summaryTodayRange"]:
            return .ready(.string(WeatherFormat.compactHighLow(daily.forecasts.first)))
        case ["summaryTodaySpoken"]:
            guard let today = daily.forecasts.first else { return .unavailable }
            return .ready(.string(WeatherCardContent.todayLabel(today)))
        case ["summaryBriefingLine"]:
            guard let line = UKWeatherCardLogic.briefingLine(briefing) else { return .unavailable }
            return .ready(.string(line))
        case ["briefingHeadline"]:
            let headline = briefing.map(WeatherBriefingRenderer.headline)
                ?? WeatherCopy.text("headline.weather", ["condition": current.conditionLabel])
            return .ready(.string(headline))
        case ["briefingSymbol"]:
            let briefing = briefing
            let symbol = briefing?.hazard.map(WeatherSymbols.hazard)
                ?? WeatherSymbols.condition(briefing?.condition ?? current.drawnCondition, night: sun?.isNight ?? false)
            return .ready(.string(symbol))
        case ["briefingSymbolRole"]:
            let briefing = briefing
            return .ready(.string(briefing?.hazard == nil ? "condition" : (briefing?.severity.rawValue ?? "calm")))
        case ["forecastStatus"]:
            let status = WeatherForecastFeed.PresentationStatus([hourly, daily]) { self.isStale($0) }
            return .ready(.string(status.rawValue))
        case ["todayRangeText"]:
            return .ready(.string(WeatherFormat.modalHighLow(daily.forecasts.first)))
        case ["todayHigh"], ["todayLow"]:
            let feed = daily
            let number = path == ["todayHigh"] ? feed.forecasts.first?.temperature : feed.forecasts.first?.templow
            if let number, number.isFinite { return .ready(.number(number)) }
            return feed.showsPlaceholders ? .loading : .unavailable
        default: return nil
        }
    }

    /// Read-only records for Repeat, from the same store the legacy panels use.
    func records(_ set: ServerUIRepeat.RecordSet, limit: Int) -> (ServerUIRowCollection.Phase, [JSONValue]) {
        switch set {
        case .weatherBriefing:
            let sentences = briefing?.sentences.map(WeatherBriefingRenderer.render) ?? [WeatherCopy.text("briefing.unavailable")]
            return (.ready, sentences.prefix(limit).map { .object(["text": .string($0)]) })
        case .weatherHourly:
            let feed = hourly
            let phase: ServerUIRowCollection.Phase
            if !hasCaller, feed.forecasts.isEmpty { phase = .unavailable }
            else if feed.error != nil { phase = .failed }
            else if isStale(feed) { phase = .stale }
            else { phase = feed.showsPlaceholders ? .loading : .ready }
            let unit = current.temperatureUnit
            let zone = TimeZone.current
            let records: [JSONValue] = feed.forecasts.prefix(limit).enumerated().map { index, forecast in
                let hour = WeatherFormat.summaryHour(forecast, index: index, temperatureUnit: unit, timeZone: zone)
                return .object(["time": .string(hour.time), "symbol": .string(WeatherSymbols.condition(forecast.condition)),
                                "temperature": .string(hour.degree), "spoken": .string(hour.spoken)])
            }
            return (phase, records)
        }
    }

    func setVisible(_ owner: UUID, _ visible: Bool) {
        let wasEmpty = consumers.isEmpty
        if visible { consumers.insert(owner) } else { consumers.remove(owner) }
        if wasEmpty, !consumers.isEmpty { driver.activate() }
        else if !wasEmpty, consumers.isEmpty { driver.deactivate() }
    }
}
#endif
