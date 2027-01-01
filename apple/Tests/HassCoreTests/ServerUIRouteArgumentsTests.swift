import Foundation
import Testing
@testable import HassCore

@Suite struct ServerUIRouteArgumentsTests {
    struct Reader: ServerUIReading {
        var viewer: ServerUIViewer? { nil }
        var item: JSONValue?
        var isFlow = false
        var visit = true
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
        func collectionVisit() -> Bool { visit }
    }

    @Test func defaultsDoNotReplaceExplicitFrozenValues() {
        let parameter = ServerUIPresentArguments.Parameter(type: "string", default: .string("default"))
        let values = ServerUIPresentArguments.freeze(["id": .literal(.string("record"))], parameters: ["id": parameter], environment: Reader())
        #expect(values == ["id": .string("record")])
        #expect(ServerUIPresentArguments.freeze([:], parameters: ["id": parameter], environment: Reader()) == ["id": .string("default")])
        #expect(ServerUIPresentArguments.freeze([:], parameters: ["id": .init(type: "string")], environment: Reader()) == nil)
    }

    @Test func pagingDeduplicatesAndRejectsMissingIdentity() {
        let paging = ServerUIFlow.Paging(cursorField: "cursor", nextCursor: ["next"], identity: ["id"])
        var state = ServerUIFlowPaging()
        let a = JSONValue.object(["id": .string("a"), "name": .string("first")])
        let b = JSONValue.object(["id": .string("a"), "name": .string("second")])
        let first = state.merge([a], response: .object(["next": .string("cursor")]), paging: paging)
        #expect(first)
        #expect(state.next == .ready && state.cursor == .string("cursor"))
        let second = state.merge([b], response: .object(["next": .null]), paging: paging)
        #expect(second)
        #expect(state.records == [b] && state.next == .end)
        let invalid = state.merge([.object([:])], response: .null, paging: paging)
        #expect(!invalid)
    }

    @Test func zonedTimeResolvesEarlierRepeatedWallTimeAndQuotedPattern() {
        let clock = ServerUIClock(now: "2026-11-01T01:45:00", utcOffsetMinutes: -480, timeZone: "America/Los_Angeles")
        #expect(ServerUIZonedTime.resolved("2026-11-01T01:30:00", clock: clock) == ServerUIZonedTime.resolved("2026-11-01T01:30:00-07:00", clock: clock))
        #expect(ServerUIZonedTime.formatPattern("'M' M 'YYYY' YYYY", "2026-11-01", clock) == "M 11 YYYY 2026")
    }

    @Test func routeParametersDecodeAndValidateEveryDeclaredKind() {
        let raw: JSONValue = .object([
            "n": .object(["type": .string("number"), "optional": .bool(true), "default": .number(2), "sample": .number(3), "label": .string("Number")]),
            "b": .object(["type": .string("boolean")]), "e": .object(["type": .string("entity-id")]),
            "r": .object(["type": .string("record"), "shape": .object(["kind": .string("object"), "fields": .object(["id": .object(["shape": .object(["kind": .string("string")])])])])]),
            "l": .object(["type": .string("list")]), "invalid": .object(["type": .number(1)]),
        ])
        let parameters = ServerUIPresentArguments.decode(raw)
        #expect(parameters.count == 5 && parameters["n"]?.label == "Number")
        #expect(ServerUIPresentArguments.decode(.null).isEmpty)
        #expect(ServerUIPresentArguments.defaults(parameters) == ["n": .number(2)])
        #expect(ServerUIPresentArguments.fits(.number(3), parameters["n"]!))
        #expect(ServerUIPresentArguments.fits(.string("3"), parameters["n"]!))
        #expect(ServerUIPresentArguments.fits(.bool(false), parameters["b"]!))
        #expect(!ServerUIPresentArguments.fits(.number(0), parameters["b"]!))
        #expect(ServerUIPresentArguments.fits(.string("light.demo_sample"), parameters["e"]!))
        #expect(!ServerUIPresentArguments.fits(.string("not-an-entity"), parameters["e"]!))
        #expect(ServerUIPresentArguments.fits(.object(["id": .string("a")]), parameters["r"]!))
        #expect(!ServerUIPresentArguments.fits(.object(["id": .number(1)]), parameters["r"]!))
        #expect(!ServerUIPresentArguments.fits(.array([]), parameters["r"]!))
        #expect(ServerUIPresentArguments.fits(.array([]), parameters["l"]!))
        #expect(!ServerUIPresentArguments.fits(.null, parameters["l"]!))
        #expect(!ServerUIPresentArguments.fits(.string("a"), .init(type: "other")))
        #expect(!ServerUIPresentArguments.fits(.string(String(repeating: "a", count: 2_001)), .init(type: "string")))
    }

    @Test func argumentFreezeReportsFailuresAndSkipsOptionalGaps() {
        let required = ServerUIPresentArguments.Parameter(type: "string")
        let optional = ServerUIPresentArguments.Parameter(type: "string", optional: true)
        let fallback = ServerUIPresentArguments.Parameter(type: "string", default: .string("fallback"))
        var failure: String?
        #expect(ServerUIPresentArguments.freeze(["id": .literal(.null)], parameters: ["id": required], environment: Reader(), failure: &failure) == nil)
        #expect(failure == "id")
        failure = nil
        #expect(ServerUIPresentArguments.freeze([:], parameters: ["id": required], environment: Reader(), failure: &failure) == nil && failure == "id")
        #expect(ServerUIPresentArguments.freeze(["id": .literal(.number(1)), "extra": .literal(.string("x"))], parameters: ["id": optional], environment: Reader()) == [:])
        #expect(ServerUIPresentArguments.freeze(["id": .literal(.null)], parameters: ["id": fallback], environment: Reader()) == ["id": .string("fallback")])
    }

    @Test func zonedTimeCoversInvalidOffsetsPatternsAndCalendarBoundaries() {
        let clock = ServerUIClock(now: "2026-11-01T01:45:00", utcOffsetMinutes: -480, timeZone: "America/Los_Angeles")
        #expect(ServerUIZonedTime.offset("invalid/zone", 0) == nil)
        #expect(ServerUIZonedTime.wallAt(0, "invalid/zone") == nil)
        #expect(ServerUIZonedTime.resolve(0, "invalid/zone") == nil)
        #expect(ServerUIZonedTime.clockInstant(.init(now: "invalid", utcOffsetMinutes: 0, timeZone: "UTC")) == nil)
        #expect(ServerUIZonedTime.inZone(clock, "invalid/zone") == nil)
        #expect(ServerUIZonedTime.explicitOffset("2026-01-01T00:00:00+05:45") == 345)
        #expect(ServerUIZonedTime.explicitOffset("2026-01-01T00:00:00Z") == 0)
        #expect(ServerUIZonedTime.explicitOffset("2026-01-01") == nil)
        #expect(ServerUIZonedTime.explicitOffset("2026-01-01T00:00:00+0x:00") == nil)
        #expect(ServerUIZonedTime.addDays("bad", 1, clock) == nil)
        #expect(ServerUIZonedTime.addDays("2026-01-01", 36_601, clock) == nil)
        #expect(ServerUIZonedTime.addDays("2026-01-01", 1, clock) == "2026-01-02")
        #expect(ServerUIZonedTime.addDays("2026-01-01T00:00:00Z", 1, clock) == "2026-01-01T16:00:00-08:00")
        #expect(ServerUIZonedTime.addCalendarDays("2026-02-28", 1) == "2026-03-01")
        #expect(ServerUIZonedTime.addCalendarDays("bad", 1) == "")
        #expect(ServerUIZonedTime.addCalendarMonths("2024-01-31", 1) == "2024-02-29")
        #expect(ServerUIZonedTime.addCalendarMonths("2025-01-31", 1) == "2025-02-28")
        #expect(ServerUIZonedTime.addCalendarMonths("0001-01-01", -12) == "")
        #expect(ServerUIZonedTime.addCalendarMonths("bad", 1) == "")
        #expect(ServerUIZonedTime.parseTime(" 1:05 PM ", "2026-01-01", clock) == "2026-01-01T13:05:00-08:00")
        #expect(ServerUIZonedTime.parseTime("13:05 PM", "2026-01-01", clock) == nil)
        #expect(ServerUIZonedTime.parseTime("25:05", "2026-01-01", clock) == nil)
        #expect(ServerUIZonedTime.parseTime("10:05", "bad", clock) == nil)
        #expect(ServerUIZonedTime.parseTime("garbage", nil, clock) == nil)
        #expect(ServerUIZonedTime.patternTokens("'unterminated") == nil)
        #expect(ServerUIZonedTime.patternTokens("Q") == nil)
        #expect(ServerUIZonedTime.patternTokens("'\n'") == nil)
        #expect(ServerUIZonedTime.formatPattern("YYYY-MM-DD ddd HH:mm:ss 'o''clock'", "2026-11-01T15:06:07", clock) == "2026-11-01 Sun 15:06:07 o'clock")
        #expect(ServerUIZonedTime.formatPattern("MMMM MMM hh h A a", "2026-11-01T15:06:07", clock) == "November Nov 03 3 PM pm")
        #expect(ServerUIZonedTime.formatPattern("invalid!", "2026-11-01", clock) == nil)
        #expect(ServerUIZonedTime.formatPattern("YYYY", "invalid", clock) == nil)
    }

    @Test func scopedReadingsForwardEverythingAndCombineGaps() {
        struct Full: ServerUIReading {
            var viewer: ServerUIViewer? { .init(userId: "u") }
            var clock: ServerUIClock? { .init(now: "2026-01-01", utcOffsetMinutes: 0, timeZone: "UTC") }
            var secondClock: ServerUIClock? { clock }
            var controlValue: JSONValue? { .bool(true) }
            var controlValues: [String: JSONValue] { ["v": .number(1)] }
            var locale: Locale? { Locale(identifier: "en_US") }
            var isFlow: Bool { true }
            func read(sourceId: String, path: [String]) -> ServerUIReadResult { .value(.string(sourceId)) }
            func readStateText(sourceId: String, path: [String]) -> ServerUIReadResult { .value(.string("text")) }
            func readRaw(sourceId: String) -> ServerUIReadResult { .value(.string("raw")) }
            func readChanged(sourceId: String) -> ServerUIReadResult { .value(.string("changed")) }
            func viewerPersonState() -> ServerUIReadResult { .loading }
            func parameter(_ name: String) -> JSONValue? { .string(name) }
            func presentArg(_ name: String) -> JSONValue? { .string(name) }
            func localState(_ stateId: String) -> JSONValue? { .string(stateId) }
        }
        let scoped = Full().scoped(item: .string("item"), index: 4)
        #expect(scoped.item == .string("item") && scoped.index == 4 && scoped.viewer?.userId == "u")
        #expect(scoped.clock != nil && scoped.secondClock == scoped.clock && scoped.locale != nil && scoped.isFlow)
        #expect(scoped.controlValue == .bool(true) && scoped.controlValues["v"] == .number(1))
        #expect(scoped.read(sourceId: "source", path: []).json == .string("source"))
        #expect(scoped.readStateText(sourceId: "source", path: []).json == .string("text"))
        #expect(scoped.readRaw(sourceId: "source").json == .string("raw"))
        #expect(scoped.readChanged(sourceId: "source").json == .string("changed"))
        #expect(scoped.viewerPersonState() == .loading)
        #expect(scoped.parameter("p") == .string("p") && scoped.presentArg("p") == .string("p") && scoped.localState("p") == .string("p"))
        #expect(scoped.collectionVisit() && scoped.drawsSymbol("x"))
        #expect(ServerUIReadResult.combine([.value(.null), .unavailable, .loading]) == .loading)
        #expect(ServerUIReadResult.combine([.value(.null), .unavailable]) == .unavailable)
        #expect(ServerUIReadResult.combine([.value(.null)]) == nil)
    }

    @Test func textOperandsCoverASCIIUnicodeGapsAndBounds() {
        let reader = Reader()
        func literal(_ text: String) -> ServerUIOperand { .literal(.string(text)) }
        func run(_ op: String, _ subject: String, _ args: [String: ServerUIOperand] = [:]) -> ServerUIReadResult {
            ServerUIOperand.text(op, literal(subject), args).evaluate(reader)
        }
        #expect(run("trim", "\u{00A0} a \u{FEFF}") == .value(.string("a")))
        #expect(run("lower", "AbC É") == .value(.string("abc É")))
        #expect(run("upper", "AbC é") == .value(.string("ABC é")))
        #expect(run("length", "e\u{301}") == .value(.number(1)))
        #expect(run("contains", "abc", ["search": literal("")]) == .value(.bool(true)))
        #expect(run("contains", "abc", ["search": literal("b")]) == .value(.bool(true)))
        #expect(run("starts-with", "abc", ["search": literal("ab")]) == .value(.bool(true)))
        #expect(run("replace", "abcabc", ["search": literal("ab"), "with": literal("x")]) == .value(.string("xcxc")))
        #expect(run("replace", "abc", ["search": literal(""), "with": literal("x")]) == .value(.string("abc")))
        #expect(run("split", "a:b:c", ["separator": literal(":")]) == .value(.array([.string("a"), .string("b"), .string("c")])))
        #expect(run("split", "", ["separator": literal(":")]) == .value(.array([])))
        #expect(run("split", "abc", ["separator": literal("")]) == .unavailable)
        #expect(run("slice", "abcde", ["start": .literal(.number(-3)), "end": .literal(.number(-1))]) == .value(.string("cd")))
        #expect(run("slice", "abcde", ["start": .literal(.number(10))]) == .value(.string("")))
        #expect(run("slice", "abcde", ["start": .literal(.number(3)), "end": .literal(.number(1))]) == .value(.string("")))
        #expect(run("slice", "abc", ["start": literal("x")]) == .unavailable)
        #expect(run("slice", "abc", ["start": .literal(.number(0)), "end": literal("x")]) == .unavailable)
        #expect(run("replace", "abc", ["search": literal("a")]) == .unavailable)
        #expect(run("bad", "abc") == .unavailable)
        #expect(ServerUIOperand.text("trim", .literal(.number(2)), [:]).evaluate(reader) == .unavailable)
    }

    @Test func collectionOperandsCoverSelectionAndGaps() {
        let reader = Reader()
        let list = ServerUIOperand.literal(.array([.number(1), .number(2), .number(3)]))
        let exists = ServerUIPredicate.exists(.item(path: []))
        let match = ServerUIPredicate.compare(.eq, left: .item(path: []), right: .literal(.number(2)))
        func run(_ op: String, _ of: ServerUIOperand = .literal(.array([.number(1), .number(2), .number(3)])),
                 _ args: [String: ServerUIOperand] = [:], _ condition: ServerUIPredicate? = nil, _ path: [String]? = nil, _ lists: [ServerUIOperand]? = nil) -> ServerUIReadResult {
            ServerUIOperand.collection(op, ["of": of].merging(args) { _, new in new }, where_: condition, path: path, lists: lists).evaluate(reader)
        }
        #expect(run("concat", list, [:], nil, nil, [list, list]) == .value(.array([.number(1), .number(2), .number(3), .number(1), .number(2), .number(3)])))
        #expect(run("concat", list, [:], nil, nil, [.literal(.number(1))]) == .unavailable)
        #expect(run("join", .literal(.array([.string("a"), .null, .string("b")])), ["separator": .literal(.string("-"))]) == .value(.string("a-b")))
        #expect(run("join", .literal(.array([.object([:])])), ["separator": .literal(.string("-"))]) == .unavailable)
        #expect(run("join", list) == .unavailable)
        #expect(run("toggle-member", list, ["value": .literal(.number(2))]) == .value(.array([.number(1), .number(3)])))
        #expect(run("toggle-member", list, ["value": .literal(.number(4))]) == .value(.array([.number(1), .number(2), .number(3), .number(4)])))
        #expect(run("toggle-member", list) == .unavailable)
        #expect(run("at", list, ["index": .literal(.number(-1))]) == .value(.number(3)))
        #expect(run("at", list, ["index": .literal(.number(3))]) == .unavailable)
        #expect(run("map", list, ["select": .item(path: [])]) == .value(.array([.number(1), .number(2), .number(3)])))
        #expect(run("flat-map", .literal(.array([.array([.number(1)]), .null])), ["select": .item(path: [])]) == .value(.array([.number(1)])))
        #expect(run("filter", list, [:], match) == .value(.array([.number(2)])))
        #expect(run("find", list, [:], match) == .value(.number(2)))
        #expect(run("find", list, [:], .exists(.read(sourceId: "none", path: [], as: .string))) == .loading)
        #expect(run("some", list, [:], match) == .value(.bool(true)))
        #expect(run("some", list, [:], .not(exists)) == .value(.bool(false)))
        #expect(run("every", list, [:], exists) == .value(.bool(true)))
        #expect(run("every", list, [:], match) == .value(.bool(false)))
        #expect(run("filter", .literal(.number(1)), [:], match) == .unavailable)
    }

    @Test func collectionSharingCountsReadsAndBoundsItsLambdas() {
        let read = ServerUIOperand.read(sourceId: "a", path: [], as: .string)
        let other = ServerUIOperand.read(sourceId: "b", path: [], as: .string)
        let item = ServerUIOperand.item(path: [])
        let exists = ServerUIPredicate.exists(read)
        let shared = ServerUIOperand.collection("map", ["of": .list([read, other, read]), "select": item], where_: nil, path: nil, lists: nil)
        #expect(shared.isShareable && shared.hasManyReads)
        #expect(ServerUIOperand.collection("filter", ["of": .list([read])], where_: exists, path: nil, lists: nil).isShareable)
        #expect(!ServerUIOperand.collection("map", ["of": item, "select": .control], where_: nil, path: nil, lists: nil).isShareable)
        #expect(ServerUIOperand.collection("concat", [:], where_: nil, path: nil, lists: [.list([read, other]), .list([read])]).hasManyReads)
        #expect(ServerUIOperand.collection("find", ["of": .list([read])], where_: .not(.exists(other)), path: nil, lists: nil).isShareable)
        #expect(ServerUIOperand.collection("at", ["of": .list([read]), "index": .literal(.number(0))], where_: nil, path: nil, lists: nil).isShareable)
        #expect(ServerUIOperand.collection("map", ["of": .list([read]), "select": .presentArg(name: "p", path: [])], where_: nil, path: nil, lists: nil).isShareable == false)
        #expect(ServerUIOperand.collection("filter", ["of": .list([read])], where_: .numeric(sourceId: "b", path: [], above: other, below: read), path: nil, lists: nil).isShareable)
        #expect(ServerUIOperand.collection("every", ["of": .list([read])], where_: .all([exists, .exists(other)]), path: nil, lists: nil).hasManyReads)
    }

    @Test func documentSourceKindsExposeTheirEntityAndMissingSourcesStayNil() {
        typealias D = ServerUICompositionDocument
        #expect(D.Source.haEntity(id: "a", entityId: .literal("light.demo_sample")).entityId == .literal("light.demo_sample"))
        #expect(D.Source.householdAwayStatus(id: "a", entityId: "sensor.demo_away").entityId == .literal("sensor.demo_away"))
        #expect(D.Source.haEntity(id: "b", entityId: .presentArg("entity", [])).entityId == .presentArg("entity", []))
        #expect(D.Source.profileAccount(id: "a").entityId == nil)
        #expect(D.Source.appState(id: "a", topic: .clock).entityId == nil)
        #expect(D.Source.mediaRemote(id: "a", providerId: "b").entityId == nil)
    }

    @Test func computedOperandParserRefusesInvalidInputsAtTheirPointers() {
        let literal = JSONValue.object(["type": .string("literal"), "value": .string("a")])
        let list = JSONValue.object(["type": .string("list"), "items": .array([literal])])
        let exists = JSONValue.object(["type": .string("exists"), "value": .object(["type": .string("item"), "path": .array([])])])
        func operand(_ type: String, _ op: String?, _ fields: [String: JSONValue] = [:]) -> JSONValue {
            var object = fields
            object["type"] = .string(type)
            if let op { object["op"] = .string(op) }
            return .object(object)
        }
        func check(_ value: JSONValue, _ code: ServerUICompositionError.Code, _ pointer: String, returns: Bool = false) {
            var parser = ServerUIExpressionParser()
            #expect((parser.operand(value, at: "/operand") != nil) == returns, "\(value)")
            #expect(parser.issues.contains { $0.code == code && $0.pointer == pointer }, "\(value): \(parser.issues)")
        }
        check(operand("text", nil, ["of": literal]), .missingRequired, "/operand/op")
        check(operand("text", "nope", ["of": literal]), .unknownVariant, "/operand/op")
        check(operand("text", "contains", ["of": literal]), .missingRequired, "/operand/search")
        check(operand("text", "split", ["of": literal, "separator": .object(["type": .string("literal"), "value": .string("")])]), .invalidValue, "/operand/separator", returns: true)
        check(operand("calendar", "format-pattern", ["of": literal, "pattern": .string("Q")]), .invalidValue, "/operand/pattern", returns: true)
        check(operand("calendar", "format-pattern", ["of": literal, "pattern": .number(2)]), .invalidValue, "/operand/pattern", returns: true)
        check(operand("collection", "concat", ["lists": .array([list])]), .limitExceeded, "/operand/lists")
        check(operand("collection", "concat", ["lists": .array([list, .number(1)])]), .invalidValue, "/operand/lists/1")
        check(operand("collection", "map", ["of": list, "select": .number(1)]), .invalidValue, "/operand/select")
        check(operand("collection", "flat-map", ["of": list, "select": .number(1)]), .invalidValue, "/operand/select")
        check(operand("collection", "filter", ["of": list, "where": .number(1)]), .invalidValue, "/operand/where")
        check(operand("collection", "some", ["of": list, "where": .number(1)]), .invalidValue, "/operand/where")
        check(operand("collection", "every", ["of": list, "where": .number(1)]), .invalidValue, "/operand/where")
        check(operand("collection", "find", ["of": list, "where": exists, "path": .array([.number(1)])]), .invalidReference, "/operand/path/0", returns: true)
        check(operand("collection", "at", ["of": list, "index": .object(["type": .string("literal"), "value": .number(0)]), "path": .array([.string("constructor")])]), .invalidReference, "/operand/path/0", returns: true)
        check(operand("collection", "at", ["of": list, "index": .object(["type": .string("literal"), "value": .number(0)]), "path": .array(Array(repeating: .string("x"), count: 9))]), .limitExceeded, "/operand/path", returns: true)
        check(operand("collection", "at", ["of": list, "index": .object(["type": .string("literal"), "value": .number(0)]), "path": .array([.string("123")])]), .invalidReference, "/operand/path/0", returns: true)
        check(operand("collection", "at", ["of": list, "index": .object(["type": .string("literal"), "value": .number(0)]), "path": .array([.string("")])]), .invalidReference, "/operand/path/0", returns: true)
        check(operand("collection", "at", ["of": list, "index": .object(["type": .string("literal"), "value": .number(0)]), "path": .array([.string("space space")])]), .invalidReference, "/operand/path/0", returns: true)
        check(operand("collection", "at", ["of": list, "index": .object(["type": .string("literal"), "value": .number(0)]), "path": .string("bad")]), .invalidValue, "/operand/path", returns: true)
        check(operand("text", "trim", ["of": literal, "extra": literal]), .unknownField, "/operand/extra")
        check(operand("list", nil, ["items": .array(Array(repeating: literal, count: 65))]), .limitExceeded, "/operand/items")
        check(operand("object", nil, ["fields": .array([])]), .invalidValue, "/operand/fields")
        check(operand("object", nil, ["fields": .object(["bad-key": literal])]), .invalidValue, "/operand/fields/bad-key", returns: true)
        check(operand("map", nil, ["of": literal, "cases": .array([]), "otherwise": literal]), .limitExceeded, "/operand/cases")
        check(operand("map", nil, ["of": literal, "cases": .array([.object(["equals": .array([]), "then": literal])]), "otherwise": literal]), .invalidValue, "/operand/cases/0/equals", returns: true)
        check(operand("choose", nil, ["cases": .array([]), "otherwise": literal]), .limitExceeded, "/operand/cases")
        check(operand("choose", nil, ["cases": .array([.object(["when": exists, "then": literal])]), "otherwise": .object(["type": .string("literal"), "value": .number(1)])]), .bindingType, "/operand/otherwise", returns: true)
        check(operand("format", nil, ["pattern": .string("{v}"), "args": .object(["v": literal]), "formats": .object(["v": .object(["duration": .object(["style": .string("compact"), "unit": .string("invalid")])])])]), .unknownVariant, "/operand/formats/v", returns: true)
        check(operand("format", nil, ["pattern": .string("{v}"), "args": .object(["v": literal]), "formats": .object(["v": .object(["number": .object(["maximumFractionDigits": .number(1.5)])])])]), .invalidValue, "/operand/formats/v/number/maximumFractionDigits", returns: true)
        check(operand("format", nil, ["pattern": .string("{v}"), "args": .object(["v": literal]), "formats": .object(["v": .object(["number": .object(["maximumFractionDigits": .number(7)])])])]), .limitExceeded, "/operand/formats/v/number/maximumFractionDigits", returns: true)
        check(operand("format", nil, ["pattern": .string("{v}"), "args": .object(["v": literal]), "formats": .object(["v": .object(["number": .object(["maximumFractionDigits": .number(1), "minimumFractionDigits": .number(2)])])])]), .invalidCombination, "/operand/formats/v/number/minimumFractionDigits", returns: true)
        check(operand("read", nil, ["from": .object(["type": .string("source"), "sourceId": .string("a"), "path": .array([.string("x"), .number(1)])]), "as": .string("string"), "missing": .string("unavailable")]), .invalidValue, "/operand/from/path/1")
        check(operand("read", nil, ["from": .object(["type": .string("source"), "sourceId": .string("a"), "path": .array([.string("123")])]), "as": .string("string"), "missing": .string("unavailable")]), .invalidReference, "/operand/from/path/0", returns: true)
        check(operand("read", nil, ["from": .object(["type": .string("source"), "sourceId": .string("a"), "path": .array([])]), "as": .string("string"), "missing": .string("unavailable")]), .limitExceeded, "/operand/from/path")
        check(operand("read", nil, ["from": .object(["type": .string("source"), "sourceId": .string("a"), "path": .array([.string("bad key")])]), "as": .string("string"), "missing": .string("unavailable")]), .invalidReference, "/operand/from/path/0", returns: true)
        check(operand("read", nil, ["from": .object(["type": .string("source"), "sourceId": .string("a"), "path": .array([.string("constructor")])]), "as": .string("string"), "missing": .string("unavailable")]), .invalidReference, "/operand/from/path/0", returns: true)
        check(operand("text", "trim", ["of": .number(1)]), .invalidValue, "/operand/of")
        check(operand("text", "slice", ["of": literal, "start": .object(["type": .string("literal"), "value": .number(1)]), "end": .number(1)]), .invalidValue, "/operand/end")
        check(operand("calendar", "add-days", ["of": literal, "days": .number(1)]), .invalidValue, "/operand/days")
        check(operand("calendar", "weekday", ["of": .number(1)]), .invalidValue, "/operand/of")
        check(operand("collection", "join", ["of": .number(1), "separator": literal]), .invalidValue, "/operand/of")
        check(operand("collection", "toggle-member", ["of": list, "value": .number(1)]), .invalidValue, "/operand/value")
        let source = JSONValue.object(["type": .string("source"), "sourceId": .string("a"), "path": .array([.string("items")])])
        check(operand("list-includes", nil, ["from": source, "value": list]), .bindingType, "/operand/value", returns: true)
        check(operand("count", nil, ["of": .array([.object(["test": exists, "viewer": .object(["personEntityIds": .array([.string("person.demo_a")])])])])]), .invalidCombination, "/operand/of/0/test/value", returns: true)
        check(operand("format", nil, ["pattern": .string("{v}"), "args": .object(["v": literal]), "formats": .object(["v": .number(1)])]), .invalidValue, "/operand/formats/v", returns: true)
        check(operand("format", nil, ["pattern": .string("{v}"), "args": .object(["v": literal]), "formats": .object(["extra": .object(["text": .object(["case": .string("upper")])])])]), .invalidReference, "/operand/formats/extra", returns: true)
    }

    @Test func computedOperandParserRefusesMalformedReadClockAndConfirmationFields() throws {
        func check(_ raw: String, _ code: ServerUICompositionError.Code, _ pointer: String) throws {
            let value = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
            var parser = ServerUIExpressionParser()
            _ = parser.operand(value, at: "/operand")
            #expect(parser.issues.contains { $0.code == code && $0.pointer == pointer }, "\(raw): \(parser.issues)")
        }
        try check(#"{"type":"read","from":{},"as":"string","missing":"unavailable"}"#, .missingRequired, "/operand/from/type")
        try check(#"{"type":"read","from":{"type":"source","sourceId":"a","path":["x"]},"missing":"unavailable"}"#, .missingRequired, "/operand/as")
        try check(#"{"type":"read","from":{"type":"invalid"},"as":"string","missing":"unavailable"}"#, .missingRequired, "/operand/from/sourceId")
        try check(#"{"type":"clock"}"#, .missingRequired, "/operand/part")
        try check(#"{"type":"clock","part":"invalid"}"#, .unknownVariant, "/operand/part")
        try check(#"{"type":"count","of":[{"test":{"type":"exists","value":{"type":"literal","value":"a"}},"viewer":{}}]}"#, .missingRequired, "/operand/of/0/viewer/personEntityIds")
    }
}
