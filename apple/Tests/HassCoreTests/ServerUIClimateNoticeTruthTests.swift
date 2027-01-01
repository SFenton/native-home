import Foundation
import Testing
@testable import HassCore

struct ServerUIClimateNoticeTruthTests {
    typealias P = ServerUIPredicate
    typealias O = ServerUIOperand

    struct Reader: ServerUIReading {
        var states: [String: String]
        var away: String?
        var loading = false
        var viewer: ServerUIViewer? { nil }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        func readRaw(sourceId: String) -> ServerUIReadResult {
            if loading { return .loading }
            return states[sourceId].map { .value(.string($0)) } ?? .unavailable
        }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult {
            if path == ["attributes", "away_mode_active"] {
                return away.map { .value(.bool($0 == "true")) } ?? .unavailable
            }
            guard let state = states[sourceId] else { return loading ? .loading : .unavailable }
            if ["unknown", "unavailable", "Unknown", "Unavailable"].contains(state) { return .unavailable }
            return .value(.string(state))
        }
        func readStateText(sourceId: String, path: [String]) -> ServerUIReadResult {
            if path == ["state"] { return readRaw(sourceId: sourceId) }
            return read(sourceId: sourceId, path: path)
        }
    }

    static let trueTest = P.exists(.literal(.number(1)))
    static func state(_ source: String, _ values: [String], _ path: [String] = ["state"]) -> P { .state(sourceId: source, path: path, values: values) }
    static func text(_ value: String) -> O { .literal(.string(value)) }
    static func count(_ tests: [P]) -> O { .count((tests + [trueTest]).map { .init(test: $0, personEntityIds: nil) }) }
    static func yes(_ test: P) -> P { .compare(.above, left: count([test]), right: .literal(.number(1))) }
    static func away() -> P {
        let mode = state("mode", ["Away"]), attrT = state("room", ["true"], ["attributes", "away_mode_active"])
        let attrF = state("room", ["false"], ["attributes", "away_mode_active"]), fallback = state("fallback", ["on"])
        return .compare(.above, left: count([mode, mode, attrT, fallback]), right: count([attrF]))
    }
    static func visible(whole: Bool) -> P {
        let mode = state("mode", ["Away"])
        let known = P.not(state("mode", ["unknown", "Unknown", "unavailable", "Unavailable"]))
        let attrT = state("room", ["true"], ["attributes", "away_mode_active"])
        let attrF = state("room", ["false"], ["attributes", "away_mode_active"])
        let fb = state("fallback", ["on"])
        let bad = P.compare(.below, left: count([known]), right: .literal(.number(2)))
        let entityAway = P.compare(.above, left: count([attrT, fb]), right: count([attrF]))
        let sources = whole ? ["mode", "fallback", "vacation"] : ["mode", "room", "fallback", "vacation"]
        let loaded = P.any(sources.map { .exists(.rawState(sourceId: $0)) })
        return .all([loaded, .any(whole ? [mode, bad] : [mode, bad, entityAway])])
    }
    static func message() -> O {
        let mode = state("mode", ["unknown", "Unknown"])
        let reasonKnown = P.not(state("reason", ["unknown", "unavailable"]))
        let reason = P.all([reasonKnown, .compare(.ne, left: .rawState(sourceId: "reason"), right: text(""))])
        return .choose(cases: [
            .init(when: .all([away(), yes(state("vacation", ["on"]))]), then: text("Vacation away")),
            .init(when: away(), then: text("Away active")),
        ], otherwise: .format(pattern: "{mode}. {reason}", args: [
            "mode": .choose(cases: [.init(when: yes(mode), then: text("Unknown Mode"))], otherwise: text("Unavailable Mode")),
            "reason": .choose(cases: [.init(when: yes(reason), then: .rawState(sourceId: "reason"))], otherwise: text("No reason")),
        ], formats: [:]))
    }

    @Test func roomNoticeUsesRoomAttributeBeforeFallbackAndShowsLoadingSafely() {
        let visibility = ServerUIVisibility(predicate: Self.visible(whole: false), whenUnknown: .hide)
        let cases: [(Reader, Bool, String?)] = [
            (.init(states: ["mode": "Home"], away: "true"), true, "Away active"),
            (.init(states: ["mode": "Home", "fallback": "on"], away: "false"), false, "Unavailable Mode. No reason"),
            (.init(states: ["mode": "Home", "fallback": "on"]), true, "Away active"),
            (.init(states: ["mode": "Away", "fallback": "on"], away: "false"), true, "Away active"),
            (.init(states: ["mode": "Away", "vacation": "on"]), true, "Vacation away"),
            (.init(states: ["mode": "unknown", "reason": "Nobody home"]), true, "Unknown Mode. Nobody home"),
            (.init(states: ["mode": "unavailable"]), true, "Unavailable Mode. No reason"),
            (.init(states: ["room": "heat"]), true, "Unavailable Mode. No reason"),
            (.init(states: [:]), false, nil),
            (.init(states: [:], loading: true), false, nil),
        ]
        for (reader, shown, expected) in cases {
            #expect(visibility.isShown(reader, previous: true) == shown)
            if let expected { #expect(Self.message().evaluate(reader) == .value(.string(expected))) }
        }
    }

    @Test func wholeNoticeOmitsRoomForLoadingButSharesTheAwayAndMessageRecipes() {
        let visibility = ServerUIVisibility(predicate: Self.visible(whole: true), whenUnknown: .hide)
        let cases: [(Reader, Bool, String?)] = [
            (.init(states: ["room": "heat"], away: "true"), false, "Away active"),
            (.init(states: ["mode": "Home"], away: "true"), false, "Away active"),
            (.init(states: ["mode": "Home", "fallback": "on"], away: "false"), false, "Unavailable Mode. No reason"),
            (.init(states: ["mode": "Away"], away: "false"), true, "Away active"),
            (.init(states: ["mode": "Away", "vacation": "on"]), true, "Vacation away"),
            (.init(states: ["mode": "unknown", "reason": "Nobody home"]), true, "Unknown Mode. Nobody home"),
            (.init(states: [:]), false, nil),
            (.init(states: [:], loading: true), false, nil),
        ]
        for (reader, shown, expected) in cases {
            #expect(visibility.isShown(reader, previous: true) == shown)
            if let expected { #expect(Self.message().evaluate(reader) == .value(.string(expected))) }
        }
    }
}
