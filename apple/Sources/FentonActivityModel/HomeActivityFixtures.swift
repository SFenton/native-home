import Foundation

/// One activity card and its static attributes.
public struct ActivityFixture: Equatable, Sendable, Identifiable {
    public var name: String
    public var attributes: HomeActivityAttributes
    public var state: HomeActivityState
    public var isStale: Bool
    public var id: String { name }
    public init(name: String, attributes: HomeActivityAttributes, state: HomeActivityState, isStale: Bool = false) {
        self.name = name; self.attributes = attributes; self.state = state; self.isStale = isStale
    }
    public func card(now: Date = Date()) -> ActivityCard { ActivityCard(attributes: attributes, state: state, isStale: isStale, now: now) }
}

/// Neutral, relative-time gallery content; no house configuration or domain inference.
public enum HomeActivityFixtures {
    public static let jobNames = ["countdown", "countdown-hours", "countdown-long-title", "percent", "countup", "text", "waiting", "paused", "done"]
    public static let headlineNames = ["headline", "headline-paused", "headline-long"]
    public static let detailNames = ["detail", "detail-long"]
    public static let stateNames = ["rgb-tint", "unknown-symbol", "pending", "pending-stale", "notice"]
    public static let attentionNames = ["attention-critical", "attention-warning", "attention-chip", "attention-done", "attention-notice", "attention-long"]
    public static let stackNames = ["countdown", "percent", "countup", "text"]
    public static let groups = ["stack": stackNames, "jobs": jobNames, "headline": headlineNames, "detail": detailNames, "states": stateNames, "done": ["done", "attention-done"], "generic": ["rgb-tint", "unknown-symbol"], "attention": attentionNames]
    public static var allNames: [String] { jobNames + headlineNames + detailNames + stateNames + attentionNames }
    public static func fixtures(fromLaunchValue value: String, now: Date = Date()) -> [ActivityFixture] {
        if value.hasSuffix("-single"), let one = fixture(String(value.dropLast(7)), now: now) { return [one] }
        if let names = groups[value] { return names.compactMap { fixture($0, now: now) } }
        if let one = fixture(value, now: now) { return [one] }
        guard let data = Data(base64Encoded: value), let state = try? HomeActivityState.decode(data) else { return [] }
        return [ActivityFixture(name: "custom", attributes: HomeActivityAttributes(tag: "job.custom", title: "Custom"), state: state)]
    }
    public static func fixture(_ name: String, now: Date = Date()) -> ActivityFixture? {
        guard allNames.contains(name) else { return nil }
        let t = now.timeIntervalSince1970
        var title = "Timer", symbol = "timer", tint = "teal"
        var state = HomeActivityState(value: .countdown(start: Date(timeIntervalSince1970: t - 300), end: Date(timeIntervalSince1970: t + 282)), controls: [control("stop", "Stop", "stop.fill", "Stopping…")])
        switch name {
        case "countdown": break
        case "countdown-hours": state.value = .countdown(start: Date(timeIntervalSince1970: t - 600), end: Date(timeIntervalSince1970: t + 3_882))
        case "countdown-long-title": title = "A Very Long Activity Title For Layout"
        case "percent": title = "Progress"; symbol = "chart.bar.fill"; tint = "purple"; state.value = .percent; state.progress = 0.62; state.controls = []
        case "countup": title = "Elapsed"; symbol = "clock"; tint = "blue"; state.value = .countup(start: Date(timeIntervalSince1970: t - 1_930)); state.controls = []
        case "text": title = "Status"; symbol = "circle.dashed"; tint = "neutral"; state.value = .text("Ready"); state.controls = []
        case "waiting": state.phase = .waiting; state.value = .text("Starts 5:10 PM"); state.controls = []
        case "paused": state.phase = .paused; state.value = .text("Paused"); state.controls = [control("resume", "Resume", "play.fill", "Resuming…")]
        case "done": state.phase = .done; state.value = .text("Complete"); state.progress = 1; state.controls = []
        case "headline", "headline-paused", "headline-long":
            title = "Activity"; symbol = "figure.walk"; state.value = nil; state.headline = name == "headline-long" ? "A Long Headline For The Activity" : (name == "headline-paused" ? "Paused in Zone A" : "Working in Zone A"); state.short = name == "headline-paused" ? "Paused" : "Zone A"; state.controls = [control("pause", "Pause", "pause.fill", "Pausing…"), control("return", "Return", "house.fill", "Returning…")]
            if name == "headline-paused" { state.phase = .paused; state.controls = [control("resume", "Resume", "play.fill", "Resuming…"), control("return", "Return", "house.fill", "Returning…")] }
        case "detail", "detail-long": state.detail = name == "detail-long" ? "A longer detail line for the activity" : "Zone A"
        case "rgb-tint": tint = "#123456"; state.controls = []
        case "unknown-symbol": symbol = "unknown.symbol"; state.controls = []
        case "pending", "pending-stale": state = state.awaiting(control: "stop", now: now)
        case "notice": state = state.failing(notice: "Couldn't reach Home")
        default:
            let critical = name == "attention-critical" || name == "attention-long"
            title = "Activity"; symbol = "circle.dashed"; tint = "neutral"; state.phase = .attention; state.short = name == "attention-long" ? "Blocked" : nil
            state.value = .text(critical ? "Needs help" : "Attention")
            state.attention = ActivityAttention(severity: critical ? .critical : .warning, symbol: name == "attention-chip" ? "exclamationmark.triangle" : "exclamationmark", title: name == "attention-long" ? "A long attention title for layout" : (critical ? "Needs your help" : "Check the activity"), message: name == "attention-long" ? "A longer instruction to check that wrapping stays within the activity layout." : "Check the activity, then tap Resume.", chips: name == "attention-chip" ? ["Error 12"] : [])
            state.controls = [control("resume", "Resume", nil, "Resuming…"), control("done", "Done", nil, "Completing…")]
            if name == "attention-critical" { state.controls = [control("resume", "Resume", nil, "Resuming…"), control("return", "Return", nil, "Returning…"), control("done", "Done", nil, "Completing…")] }
            if name == "attention-done" { state.phase = .done; state.controls = []; state.value = .text("Complete") }
            if name == "attention-notice" { state = state.failing(notice: "Couldn't resume. Try again.") }
        }
        return ActivityFixture(name: name, attributes: HomeActivityAttributes(tag: "job.\(name)", title: title, symbol: symbol, tint: tint), state: state, isStale: name == "pending-stale")
    }
    private static func control(_ id: String, _ title: String, _ symbol: String?, _ pending: String) -> ActivityControl { ActivityControl(id: id, title: title, role: id == "return" || id == "done" ? .secondary : .primary, symbol: symbol, pendingLabel: pending) }
}
