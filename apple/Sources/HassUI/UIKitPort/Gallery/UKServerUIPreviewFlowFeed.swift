#if os(iOS) && DEBUG
import Foundation
import HassCore

/// Isolated subscription data, in the websocket subscription envelope (not a service response).
final class UKServerUIPreviewFlowFeed: ServerUIFlowFeed {
    private let flags: UKServerUIPreviewFlags
    init(flags: UKServerUIPreviewFlags) { self.flags = flags }

    func subscribe(_ subscription: ServerUIFlow.Subscription, handler: @escaping @Sendable (Result<JSONValue, Error>) -> Void) -> @Sendable () -> Void {
        if case .weatherForecast(_, let kind) = subscription {
            if flags.failCalls { handler(.failure(UKServerUIRendererError(code: .unavailableSource, pointer: "/preview/gallery"))) }
            else if !flags.isConnected { handler(.failure(UKServerUIRendererError(code: .unavailableSource, pointer: "/preview/gallery"))) }
            else {
                let forecast = flags.empty ? [] : (kind == .daily ? UKPreviewForecastFixture.daily() : kind == .hourly ? UKPreviewForecastFixture.hourly() : [])
                handler(.success(.object(["type": .string(kind.rawValue), "forecast": .array(forecast)])))
            }
        } else { handler(.failure(UKServerUIRendererError(code: .unavailableSource, pointer: "/preview/gallery"))) }
        return {}
    }
}
#endif
