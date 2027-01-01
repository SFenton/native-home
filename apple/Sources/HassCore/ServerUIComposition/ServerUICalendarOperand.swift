import Foundation

extension ServerUIOperand {
    func evaluateCalendar(_ environment: some ServerUIReading) -> ServerUIReadResult {
        guard case .calendar(let op, let of, let args, let pattern) = self, let clock = environment.clock else { return .unavailable }
        let raw = of.evaluate(environment)
        guard let text = Self.textValue(raw) else { return Self.missing(raw) }
        if op == "parse-time" {
            let on = args["on"]?.evaluate(environment)
            if let on, Self.textValue(on) == nil { return Self.missing(on) }
            return Self.textResult(ServerUIZonedTime.parseTime(text, on?.json?.string, clock))
        }
        guard let date = ServerUIZonedTime.localDate(text, clock: clock) else { return .unavailable }
        switch op {
        case "start-of-day": return Self.textResult(ServerUIZonedTime.zonedText(.init(days: date.wall.days, seconds: 0), clock.timeZone))
        case "add-days":
            let raw = args["days"]?.evaluate(environment) ?? .unavailable
            guard let days = Self.integer(raw) else { return Self.missing(raw) }
            return Self.textResult(ServerUIZonedTime.addDays(text, days, clock))
        case "format-pattern": return Self.textResult(pattern.flatMap { ServerUIZonedTime.formatPattern($0, text, clock) })
        case "weekday": return .value(.number(Double(ServerUIZonedTime.weekday(date.wall.days))))
        default: return .unavailable
        }
    }
}
