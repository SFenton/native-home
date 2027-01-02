#if os(iOS)
import Foundation
import HassCore
import HassDesign
import UIKit

// MARK: - Data parts (`sh.chart@1`, `sh.linear-gauge@1`, `sh.dial@1`, `sh.arc-track@1`)

/// Binds the `chart`, `linear-gauge`, `dial` and `arc-track` nodes to their views: what each reads from state, and the values it hands the view.
///
/// The views (``UKChartView``, ``UKLinearGaugeView``, ``UKDialView``, ``UKArcTrackView``) hold values only; every read of an entity or a flow happens here, in one observation that
/// touches exactly what the node's operands and series name, so one entity change is one update of the view that reads it, and a records flow
/// that gives a new record is one update of the chart over it. A value that is still loading keeps what the view showed.
@MainActor
enum UKServerUIDataParts {
    typealias D = ServerUICompositionDocument

    /// The text of a slot, or `fallback` while it has none.
    private static func words(_ slot: D.StringValue?, name: String, memories: UKServerUITextMemories, in renderer: UKServerUIRenderer,
                              fallback: String?) -> String? {
        guard let slot else { return fallback }
        if case .ready(let text) = memories.string(slot, slot: name, bindings: renderer.bindings), !text.trimmingCharacters(in: .whitespaces).isEmpty { return text }
        return fallback
    }

    /// The number an operand gives, or `nil` when it is loading, unavailable or not a number (a `nil` hides a marker and breaks a line).
    private static func number(_ operand: ServerUIOperand?, in reader: UKServerUIReader) -> Double? {
        guard let operand else { return nil }
        switch operand.evaluate(reader).json {
        case .number(let value)?: return value.isFinite ? value : nil
        case .string(let text)?: return Double(text.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
        default: return nil
        }
    }

    // MARK: Chart

    /// The records a `source` series reads: the flow it names, or with none the list of the repeat the chart sits in.
    private static func records(of providerId: String?, in renderer: UKServerUIRenderer) -> [JSONValue] {
        providerId.flatMap { renderer.collections[$0]?.records } ?? renderer.bindings.cell?.listRecords?() ?? []
    }

    /// Binds a chart: its points (written, or read from the records), the axis they sit on, and what a screen reader says.
    ///
    /// The series is always spoken and always plays as an audio graph, whether or not the document writes `a11y.value` (HIG, Charting data, Best
    /// practices: make every chart accessible; HIG, Charts, Enhancing the accessibility of a chart: without an audio graph, give an overview).
    static func bind(_ chart: ServerUIChart, view: UKChartView, entry: UKServerUINode, renderer: UKServerUIRenderer) {
        let memories = entry.textMemories
        entry.bag.observe { [weak view, weak renderer] in
            guard let view, let renderer else { return }
            let reader = renderer.reader()
            let points: [ServerUIChart.Point]
            switch chart.series {
            case .literal(let written): points = written
            case .source(let providerId, let limit, let label, let value):
                points = ServerUIChart.sourcePoints(limit: limit, label: label, value: value, records: records(of: providerId, in: renderer), in: reader)
            }
            var content = content(chart, points: points, reader: reader)
            content.value.thresholdLabels = chart.thresholds.enumerated().map { index, threshold in
                guard let label = threshold.label else { return nil }
                return words(label, name: "threshold.\(index)", memories: memories, in: renderer, fallback: nil)
            }
            let pattern = chart.readout?.pattern ?? chart.axis?.pattern ?? "{value}"
            let digits = chart.readout?.digits ?? chart.axis?.digits ?? content.digits
            let speech = UKChartSpeech(
                label: words(chart.label, name: "label", memories: memories, in: renderer, fallback: chart.node.title) ?? chart.node.title,
                series: ServerUIChartMath.seriesText(points, pattern: pattern, digits: digits, unknownText: chart.emptyText),
                describe: { ServerUIChartMath.axisText(pattern: pattern, value: $0, digits: digits) })
            view.apply(content.value, speech: speech)
        }
    }

    /// The value a chart draws: the axis its domain gives for these points, and the look the document states.
    static func content(_ chart: ServerUIChart, points: [ServerUIChart.Point], reader: UKServerUIReader) -> (value: UKChartContent, digits: Int) {
        let peak = ServerUIChartMath.peak(of: points.map(\.value))
        var top = 0.0, base = 0.0, computedDigits = 0
        switch chart.domain {
        case .ceiling(let step, let lowest, let highest): top = ServerUIChartMath.ceilingDomain(peak: peak, step: step, min: lowest, max: highest)
        case .fixed(let lowest, let highest): (base, top) = (lowest, highest)
        case .auto(let min, let max, let padding, let step, let includeZero):
            if let range = ServerUIChartMath.autoDomain(points.map(\.value), min: number(min, in: reader), max: number(max, in: reader), padding: padding, step: step, includeZero: includeZero) { (base, top) = (range.min, range.max) }
        case .twoStep(let minimumStep, let maximumDigits, let factors):
            let axis = ServerUIChartMath.twoStepDomain(total: peak, minimumStep: number(minimumStep, in: reader) ?? 0.01, maximumFractionDigits: maximumDigits,
                                                       factors: factors ?? ServerUIChartMath.axisFactors)
            (top, computedDigits) = (axis.domain, axis.digits)
        }
        let digits = chart.axis?.digits ?? computedDigits
        var levelTexts: [String]?
        if let axis = chart.axis, let pattern = axis.pattern {
            levelTexts = ServerUIChartMath.axisLevels(axis.levels, top: top, base: base).map { ServerUIChartMath.axisText(pattern: pattern, value: $0, digits: digits) }
        }
        var value = UKChartContent(
            mark: chart.mark, points: points, top: top, base: base, levelTexts: levelTexts, gridLines: chart.axis?.levels ?? 0, height: CGFloat(chart.height),
            gap: CGFloat(chart.bar?.gap ?? 2), radius: CGFloat(chart.bar?.radius ?? 2), minimum: CGFloat(chart.bar?.minimum ?? 2),
            lineWidth: CGFloat(chart.line?.width ?? 2), dots: chart.line?.dots ?? false, labels: chart.labels,
            tint: UKStyledText.color(chart.tint), gridInk: chart.axis?.gridInk.map(UKStyledText.color), labelInk: chart.axis?.labelInk.map(UKStyledText.color),
            unknownInk: chart.bar?.unknownInk.map(UKStyledText.color), emptyText: chart.emptyText)
        value.interpolation = chart.line?.interpolation ?? .linear
        value.axisSide = chart.axis?.side ?? .leading
        value.zeroLine = chart.zeroLine
        value.thresholds = chart.thresholds
        value.thresholdValues = chart.thresholds.map { number($0.value, in: reader) }
        if case .auto = chart.domain, top <= base { value.points = [] }
        return (value, digits)
    }

    // MARK: Linear gauge

    /// Binds a gauge: the numbers its operands give now, and the name and value it tells a screen reader.
    static func bind(_ gauge: ServerUILinearGauge, view: UKLinearGaugeView, entry: UKServerUINode, renderer: UKServerUIRenderer) {
        let memories = entry.textMemories
        entry.bag.observe { [weak view, weak renderer] in
            guard let view, let renderer else { return }
            let reader = renderer.reader()
            var value = number(gauge.value, in: reader), start = number(gauge.span?.start, in: reader), size = number(gauge.span?.size, in: reader)
            if let domain = gauge.domain {
                guard let ends = ServerUIValueDomain.ends(domain, in: reader) else { view.apply(gauge, reading: UKGaugeReading(), speech: .hidden); return }
                value = ServerUIValueDomain.share(value, min: ends.min, max: ends.max)
                if let startValue = start { let share = ServerUIValueDomain.share(startValue, min: ends.min, max: ends.max); if let share { start = share } }
                if let sizeValue = size { size = sizeValue / (ends.max - ends.min) }
            }
            let reading = UKGaugeReading(value: value, spanStart: start, spanSize: size)
            let speech: UKGaugeSpeech
            switch gauge.accessibility {
            case .hidden: speech = .hidden
            case .value(let label, let value):
                speech = .value(label: words(label, name: "label", memories: memories, in: renderer, fallback: gauge.node.title) ?? gauge.node.title, value: words(value, name: "value", memories: memories, in: renderer, fallback: nil))
            }
            view.apply(gauge, reading: reading, speech: speech)
        }
    }

    // MARK: Dial and arc track

    /// What a gauge part tells an assistive technology.
    private static func speech(_ spoken: (label: D.StringValue, value: D.StringValue?)?, title: String, memories: UKServerUITextMemories,
                               in renderer: UKServerUIRenderer) -> UKGaugeSpeech {
        guard let spoken else { return .hidden }
        return .value(label: words(spoken.label, name: "label", memories: memories, in: renderer, fallback: title) ?? title,
                      value: words(spoken.value, name: "value", memories: memories, in: renderer, fallback: nil))
    }

    /// Binds a dial: the pointer's number, the words of each line in the middle, and the name and value it tells a screen reader.
    static func bind(_ dial: ServerUIDial, view: UKDialView, entry: UKServerUINode, renderer: UKServerUIRenderer) {
        let memories = entry.textMemories
        entry.bag.observe { [weak view, weak renderer] in
            guard let view, let renderer else { return }
            let reader = renderer.reader()
            let lines = dial.center.enumerated().map { index, line -> UKDialLineValue in
                switch memories.string(line.value, slot: "center.\(index)", bindings: renderer.bindings) {
                case .ready(let text): .text(text)
                case .unavailable: .unavailable
                case .loading: .loading
                }
            }
            var spoken: (label: D.StringValue, value: D.StringValue?)?
            if case .value(let label, let value) = dial.accessibility { spoken = (label, value) }
            var value = number(dial.pointer?.value, in: reader)
            if let domain = dial.domain { if let ends = ServerUIValueDomain.ends(domain, in: reader) { value = ServerUIValueDomain.share(value, min: ends.min, max: ends.max) } else { value = nil } }
            let marks = dial.marks.map { mark -> Double? in
                let value = number(mark.value, in: reader)
                guard let domain = dial.domain, let ends = ServerUIValueDomain.ends(domain, in: reader) else { return dial.domain == nil ? value : nil }
                return ServerUIValueDomain.share(value, min: ends.min, max: ends.max)
            }
            view.apply(dial, reading: UKDialReading(value: value, lines: lines, marks: marks),
                       speech: speech(spoken, title: dial.node.title, memories: memories, in: renderer))
        }
    }

    // MARK: Authored dial control

    /// Binds the generic dial to every authored operand, while the reusable control owns the drag's pending values.
    static func bind(_ control: ServerUIDialControl, view: UKServerUIDialControl, entry: UKServerUINode,
                     renderer: UKServerUIRenderer, page: UKServerUIPage) {
        let memories = entry.textMemories
        let temperatureCommand = control.temperatureCommand
        view.onTemperatureCommit = { [weak view, weak renderer] commit, edit, rejected in
            guard let temperatureCommand, let view, let renderer, view.window != nil,
                  !sequence(first: view as UIView, next: { $0.superview }).contains(where: \.isHidden),
                  renderer.isEnabled(node: control.node), !renderer.pageContext.valuesPending,
                  let climate = renderer.bindings.climates[temperatureCommand.sourceId],
                  let primaryID = control.stoppers.first?.id, let primary = commit.values[primaryID] else {
                rejected()
                return
            }
            switch edit.shape {
            case .single:
                guard commit.values.count == 1 else { rejected(); return }
                climate.submitTemperature(edit, values: ["temperature": primary], failed: rejected)
            case .range:
                guard commit.values.count == 2, let highID = control.stoppers.dropFirst().first?.id,
                      let high = commit.values[highID] else { rejected(); return }
                climate.submitTemperature(edit, values: ["target_temp_low": primary, "target_temp_high": high], failed: rejected)
            }
        }
        view.onCommit = { [weak view, weak renderer, weak page] commit, submission in
            guard let view, let renderer, let page,
                  let stopper = control.stoppers.first(where: { $0.id == commit.id }),
                  let value = commit.values[commit.id] else {
                submission(.rejected)
                return
            }
            if let action = control.action {
                renderer.activate(.callService(action), from: page, source: view.dial,
                                  controlValues: commit.values.mapValues(JSONValue.number), site: control.node.id,
                                  submission: submission)
            } else if let action = stopper.action {
                renderer.activate(.callService(action), from: page, source: view.dial,
                                  control: .number(value), site: control.node.id + "#" + commit.id,
                                  submission: submission)
            } else {
                submission(.rejected)
            }
        }
        view.onContinuousCall = { [weak view, weak renderer, weak page] id, lane, value, done in
            guard let view, let renderer, let page else { done(false); return }
            if let action = control.action {
                renderer.activate(.callService(action), from: page, source: view.dial, controlValues: view.continuousValues(id: id, value: value),
                                  site: lane, confirmed: false, clearing: .confirmation, revertAfter: 4, completion: done)
            } else if let stopper = control.stoppers.first(where: { lane == control.node.id + "#" + $0.id }), let action = stopper.action {
                renderer.activate(.callService(action), from: page, source: view.dial, control: .number(value),
                                  site: lane, confirmed: false, clearing: .confirmation, revertAfter: 4, completion: done)
            } else { done(true) }
        }
        view.isContinuousFailure = { [weak renderer] lane in renderer?.callRunner.isFailed(node: lane) == true }
        view.onContinuousEvent = { [weak view, weak renderer, weak page] slot, stopper, value, call, done in
            guard let view, let renderer, let page else { done(false); return }
            let values = view.continuousValues(id: stopper, value: value)
            if call {
                renderer.continuousCall(slot, value: value, controlValues: values, page: page, source: view.dial,
                                        site: control.node.id + "#" + stopper + "#event", completion: done)
            } else {
                renderer.continuousLocal(slot, value: value, controlValues: values, source: view.dial); done(true)
            }
        }
        view.onContinuousRelease = { [weak view, weak renderer, weak page] slot, stopper, value in
            guard let view, let renderer, let page else { return }
            renderer.continuousRelease(slot, value: value, controlValues: view.continuousValues(id: stopper, value: value), page: page, source: view.dial,
                                       site: control.node.id + "#" + stopper + "#release")
        }
        entry.bag.observe { [weak view, weak renderer, weak page] in
            guard let view, let renderer, let page else { return }
            let reader = renderer.reader()
            let source = dialControlInput(control, in: reader)
            let climate = temperatureCommand.flatMap { renderer.bindings.climates[$0.sourceId] }
            let live = climate?.entity
            let attributes = live?.attributes
            let reportedUnit = attributes?["temperature_unit"]?.string ?? attributes?["unit_of_measurement"]?.string
            let unitMatches = reportedUnit == control.center.value.unit
                || (attributes?["temperature_unit"] == nil && attributes?["unit_of_measurement"] == nil)
            let canShowReadout = !renderer.pageContext.valuesPending && live?.isUnavailable == false && unitMatches
            let edit = canShowReadout ? climate?.temperatureEdit(unit: control.center.value.unit) : nil
            let hasTypedAction = edit.map { $0.shape == .single || control.stoppers.count == 2 } ?? false
            let stoppers = control.stoppers.map {
                let ink = dialInk($0.ink.resolved(in: reader))
                let trailInk = $0.trailInk.map { dialInk($0.resolved(in: reader)) }
                return UKDialControlContent.Stopper(
                    id: $0.id,
                    label: words($0.label, name: "stopper.\($0.id).label", memories: memories, in: renderer,
                                 fallback: $0.id) ?? $0.id,
                    spokenValue: $0.spokenValue,
                    ink: ink.color,
                    inkUsesSystemRole: ink.systemRole,
                    trail: dialTrail($0.trail),
                    trailInk: trailInk?.color,
                    trailInkUsesSystemRole: trailInk?.systemRole ?? false)
            }
            let readingInk = control.reading.map { dialInk($0.ink.resolved(in: reader)) }
            let content = UKDialControlContent(
                nodeID: control.node.id,
                title: control.node.title,
                size: {
                    switch control.size {
                    case .page: .page
                    case .modal: .modal
                    case .compact: .compact
                    }
                }(),
                stoppers: stoppers,
                reading: number(control.reading?.value, in: reader),
                readingInk: readingInk?.color,
                readingInkUsesSystemRole: readingInk?.systemRole ?? false,
                bands: control.bands.map { .init(from: $0.from, to: $0.to, ink: UKStyledText.color($0.ink)) },
                ticks: control.ticksEvery,
                center: .init(
                    top: control.center.top.flatMap {
                        words($0, name: "center.top", memories: memories, in: renderer, fallback: nil)
                    },
                    shows: control.center.value.shows,
                    fractionDigits: control.center.value.fractionDigits,
                    unit: control.center.value.unit,
                    caption: dialCaption(control.center.caption, memories: memories, in: renderer)),
                dimmed: control.dimmedWhen?.evaluate(reader) == .yes,
                mirrors: control.mirrors,
                enabled: renderer.isEnabled(node: control.node) && (temperatureCommand == nil ? true : hasTypedAction),
                unavailableText: control.unavailableText,
                accessibilityLabel: words(control.accessibility.label, name: "a11y.label", memories: memories,
                                          in: renderer, fallback: control.node.title) ?? control.node.title,
                accessibilityValue: control.accessibility.value.flatMap {
                    words($0, name: "a11y.value", memories: memories, in: renderer, fallback: nil)
                },
                canShowReadout: temperatureCommand == nil ? nil : canShowReadout)
            view.apply(control, content: content, source: source,
                       failureIDs: renderer.callRunner.failureIDs(node: control.node.id),
                       temperature: climate.map { .init(target: $0.target, edit: edit) })
            page.view.setNeedsLayout()
        }
    }

    private static func dialControlInput(_ control: ServerUIDialControl, in reader: UKServerUIReader) -> DialControlMath.Input {
        func authoredNumber(_ operand: ServerUIOperand?) -> DialControlNumber? {
            guard let operand else { return nil }
            guard let value = number(operand, in: reader) else { return .unreadable }
            return .number(value)
        }
        let stoppers = control.stoppers.map {
            DialControlMath.Stopper(
                id: $0.id,
                value: number($0.value, in: reader),
                limit: $0.limit.map { .init(min: authoredNumber($0.min), max: authoredNumber($0.max)) })
        }
        let between = control.between.map {
            DialControlMath.Between(rule: $0.rule == .stop ? .stop : .free, gap: authoredNumber($0.gap))
        }
        return .init(
            range: .init(min: control.range.min, max: control.range.max, step: control.range.step),
            stoppers: stoppers,
            between: between)
    }

    private static func dialTrail(_ trail: ServerUIDialControl.Trail) -> UKDialControlContent.Trail {
        switch trail {
        case .none: .none
        case .fromStart: .fromStart
        case .toEnd: .toEnd
        }
    }

    private static func dialInk(_ ink: ServerUIDialControl.Ink) -> (color: UIColor, systemRole: Bool) {
        switch ink {
        case .exact:
            return (UKStyledText.color(ink), false)
        case .system(.secondary):
            return (UKStyledText.color(ink), true)
        }
    }

    private static func dialCaption(_ caption: ServerUIDialControl.Center.Caption?, memories: UKServerUITextMemories,
                                    in renderer: UKServerUIRenderer) -> UKDialControlContent.Caption {
        switch caption {
        case .none: .none
        case .stoppers: .stoppers
        case .text(let slot): .text(words(slot, name: "center.caption", memories: memories, in: renderer, fallback: "") ?? "")
        case .stopperValues(let caption): .stopperValues(caption, symbol: caption.icon?.drawn)
        }
    }

    /// Binds an arc: the progress its operand gives now, and the name and value it tells a screen reader.
    static func bind(_ arc: ServerUIArcTrack, view: UKArcTrackView, entry: UKServerUINode, renderer: UKServerUIRenderer) {
        let memories = entry.textMemories
        entry.bag.observe { [weak view, weak renderer] in
            guard let view, let renderer else { return }
            var spoken: (label: D.StringValue, value: D.StringValue?)?
            if case .value(let label, let value) = arc.accessibility { spoken = (label, value) }
            let reader = renderer.reader()
            if case .waveform(let value) = arc.shape {
                if let labels = arc.labels {
                    view.labelTexts = (words(labels.up, name: "up", memories: memories, in: renderer, fallback: "") ?? "",
                                       words(labels.down, name: "down", memories: memories, in: renderer, fallback: "") ?? "")
                }
                let clock = reader.clock
                func moment(_ operand: ServerUIOperand) -> Int? { guard case .string(let text)? = operand.evaluate(reader).json, let clock else { return nil }; return ServerUIZonedTime.resolved(text, clock: clock) }
                let now = clock.flatMap { ServerUIZonedTime.resolved($0.now, clock: $0) }
                view.waveform = ServerUIArcLayout.waveform(up: moment(value.up), down: moment(value.down), now: now, period: value.periodMinutes * 60, width: arc.box.width, height: arc.box.height, horizon: arc.horizon?.line.from.y ?? arc.box.height / 2)
            }
            view.apply(arc, progress: number(arc.progress, in: reader), speech: speech(spoken, title: arc.node.title, memories: memories, in: renderer))
        }
    }
}
#endif
