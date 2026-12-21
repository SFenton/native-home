#if os(iOS)
import HassCore
import HassDesign
import HassTelemetry
import UIKit

// MARK: - Authored dial control

/// Values and resolved colours for one generic dial (`sh.dial-control@1`).
struct UKDialControlContent {
    enum Trail { case none, fromStart, toEnd }
    enum Caption {
        case none
        case stoppers
        case text(String, symbol: String? = nil)
        case stopperValues(ServerUIDialControl.Center.StopperCaption, symbol: String?)
    }

    struct Stopper {
        var id: String
        var label: String
        var spokenValue: String?
        var ink: UIColor
        var inkUsesSystemRole = false
        var trail: Trail
        var trailInk: UIColor?
        var trailInkUsesSystemRole = false
    }

    struct Band {
        var from: Double
        var to: Double
        var ink: UIColor
    }

    struct Center {
        enum NumberStyle: Equatable { case decimal, signedLevel }
        enum NumeralEmphasis: Equatable { case standard, prominent }

        var top: String?
        var shows: String
        var fractionDigits: Int
        var unit: String
        var caption: Caption
        var primaryText: String? = nil
        var numberStyle = NumberStyle.decimal
        var numeralEmphasis = NumeralEmphasis.standard
    }

    var nodeID: String
    var title: String
    var size: ThermostatDial.Size
    var stoppers: [Stopper]
    var reading: Double?
    var readingInk: UIColor?
    var readingInkUsesSystemRole = false
    var bands: [Band]
    var ticks: Double?
    var center: Center
    var dimmed: Bool
    var mirrors: Bool
    var enabled: Bool
    var unavailableText: String
    var accessibilityLabel: String
    var accessibilityValue: String?
    var canShowReadout: Bool? = nil
    /// Stopper positions to paint as feedback while disabled, without handles or accessibility actions.
    var pendingStopperIDs: Set<String> = []

    func readoutAvailable(in state: DialControlMath.State) -> Bool {
        canShowReadout ?? (state != .unavailable)
    }

    var usesSystemInk: Bool {
        readingInkUsesSystemRole || stoppers.contains {
            $0.inkUsesSystemRole || $0.trailInkUsesSystemRole
        }
    }
}

/// The canonical UIKit control for a generic one- or two-stopper dial. It takes resolved values and sends one commit on release.
@MainActor
final class UKDialControlView: UIView, UKGridMeasuring {
    /// Sends the editor's commit when a drag is released or a VoiceOver adjustment changes a stopper.
    var onCommit: (DialControlEditor.Commit) -> Void = { _ in }
    /// Reports whether a pointer drag is holding the control in an editing state.
    var onEditingChanged: ((Bool) -> Void)?
    var usesContinuous = false
    var onContinuous: ((String, String, Double) -> Void)?
    private(set) var editor = DialControlEditor()
    private(set) var source: DialControlMath.Input?
    private(set) var content: UKDialControlContent?
    private(set) var drawCount = 0

    private let face = UKDialControlFace()
    private let actionLine = UILabel()
    private let captionLine = UKDialCaptionView()
    private let lines = UIStackView()
    private let column = UIStackView()
    private let inner = UIView()
    private var widthLimit: NSLayoutConstraint!
    private var lastEditing = false
    private var definitionKey: ([String], DialControlMath.Range)?
    private var dragInterval: Telemetry.Interval?

    /// Whether a handle currently owns an in-progress drag.
    var isEditing: Bool { editor.activeID != nil }
    /// The source with any pending or active preview applied.
    var displayed: DialControlMath.Input? {
        guard let source else { return nil }
        return editor.displayed(source)
    }
    var dialSide: CGFloat { face.side }
    var handleViews: [String: UKDialHandleView] { face.handleViews }
    var readoutView: UKDialControlReadout { face.readout }
    var faceView: UIView { face }
    var faceDrawCount: Int { face.drawCount }

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(inner)
        inner.translatesAutoresizingMaskIntoConstraints = false
        widthLimit = inner.widthAnchor.constraint(lessThanOrEqualToConstant: ThermostatDial.Size.page.maxSide + ThermostatDial.gutter * 2)
        let fill = inner.widthAnchor.constraint(equalTo: widthAnchor)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            widthLimit, fill,
            inner.centerXAnchor.constraint(equalTo: centerXAnchor),
            inner.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            inner.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            inner.topAnchor.constraint(equalTo: topAnchor),
            inner.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        column.axis = .vertical
        column.spacing = HassTokens.Spacing.m
        column.alignment = .fill
        inner.addSubview(column)
        column.ukPin(to: inner)
        face.heightAnchor.constraint(equalTo: face.widthAnchor).isActive = true
        column.addArrangedSubview(face)
        lines.axis = .vertical
        lines.spacing = HassTokens.Spacing.xs
        lines.alignment = .center
        lines.addArrangedSubview(actionLine)
        actionLine.widthAnchor.constraint(equalTo: lines.widthAnchor).isActive = true
        lines.addArrangedSubview(captionLine)
        lines.isAccessibilityElement = false
        lines.accessibilityElementsHidden = true
        column.addArrangedSubview(lines)
        actionLine.font = UKFont.preferred(.subheadline, bold: true)
        actionLine.adjustsFontForContentSizeCategory = true
        actionLine.textAlignment = .center
        actionLine.numberOfLines = 0
        actionLine.lineBreakMode = .byWordWrapping
        actionLine.textColor = UIColor(HassTokens.RGB.Ink.secondary)
        face.onDrag = { [weak self] id, point in self?.drag(id, to: point) }
        face.onEnd = { [weak self] id, point in self?.endDrag(id, at: point) }
        face.onCancel = { [weak self] id in self?.cancelDrag(id) }
        face.onAdjust = { [weak self] id, increment in self?.adjust(id, increment: increment) }
        face.onTap = { [weak self] point in self?.tap(at: point) }
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self,
                                 UITraitLayoutDirection.self]) { (view: UKDialControlView, _) in
            view.refresh()
        }
        registerForTraitChanges([UITraitAccessibilityContrast.self, UITraitUserInterfaceStyle.self]) { (view: UKDialControlView, _) in
            guard view.content?.usesSystemInk == true else { return }
            view.refresh()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window == nil, editor.activeID != nil else { return }
        editor.cancelDrag()
        refresh()
        finishDrag(detail: "disappear")
    }

    /// Replaces the authored values and lets the editor preserve a pending value while its source keeps the edit's base.
    /// A typed controller can take ownership of the submitted value and its rollback in the same render.
    func apply(_ content: UKDialControlContent, source: DialControlMath.Input,
               handingOff transaction: DialControlEditor.Transaction? = nil) {
        let key = (content.stoppers.map(\.id), source.range)
        if definitionKey?.0 != key.0 || definitionKey?.1 != key.1 { clearEdits() }
        if let transaction { _ = editor.rollBack(transaction) }
        editor.reconcile(source)
        definitionKey = key
        self.content = content
        self.source = source
        widthLimit.constant = content.size.maxSide + ThermostatDial.gutter * 2
        accessibilityIdentifier = content.nodeID
        refresh()
    }

    /// Drops the matching edit after Home Assistant refuses it; an older failure cannot undo a newer drag.
    func rollBack(id: String, value: Double) {
        editor.rollBack(id: id, value: value)
        refresh()
    }

    /// Makes the edit one node tuple or one independent stopper transaction before the action starts.
    func transaction(for commit: DialControlEditor.Commit, grouped: Bool) -> DialControlEditor.Transaction {
        guard let source else {
            preconditionFailure("a dial cannot commit before it has resolved a source")
        }
        return editor.transaction(for: commit, grouped: grouped, source: source)
    }

    /// Rolls back only previews still owned by this submission generation.
    @discardableResult
    func rollBack(_ transaction: DialControlEditor.Transaction) -> Bool {
        let rolledBack = editor.rollBack(transaction)
        if rolledBack { refresh() }
        return rolledBack
    }

    /// Discards previews when the host changes the authored node or its action shape.
    func resetEdits() {
        clearEdits()
        refresh()
    }

    private func clearEdits() {
        let active = editor.activeID
        if active != nil { finishDrag(detail: "reset") }
        editor.reset()
        if let active { face.handleViews[active]?.cancelTracking() }
    }

    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        let side = min(width, widthLimit.constant)
        return ceil(column.systemLayoutSizeFitting(
            CGSize(width: side, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: gridHeight(forWidth: size.width))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        face.setLayoutDirection(effectiveUserInterfaceLayoutDirection)
    }

    override var semanticContentAttribute: UISemanticContentAttribute {
        didSet { face.setLayoutDirection(effectiveUserInterfaceLayoutDirection) }
    }

    private func refresh() {
        guard let content, let source else { return }
        let shown = editor.displayed(source)
        let state = DialControlMath.state(shown)
        let available = content.readoutAvailable(in: state)
        let caption = available ? content.centerCaption(in: shown) : ""
        let textSize = traitCollection.preferredContentSizeCategory
        let accessibility = textSize.isAccessibilityCategory
        face.setLayoutDirection(effectiveUserInterfaceLayoutDirection)
        face.apply(content, source: shown, state: state, activeID: editor.activeID, caption: caption, traits: traitCollection)
        actionLine.isHidden = !accessibility || !available || (content.center.top ?? "").isEmpty
        captionLine.update(accessibility && !caption.isEmpty ? caption : nil, symbol: content.captionSymbol,
                           ink: UIColor(HassTokens.RGB.Ink.secondary), numberOfLines: 2)
        lines.isHidden = actionLine.isHidden && captionLine.isHidden
        actionLine.text = content.center.top
        let editing = isEditing
        drawCount += 1
        invalidateIntrinsicContentSize()
        ukRemeasureContainers()
        if editing != lastEditing {
            lastEditing = editing
            onEditingChanged?(editing)
        }
    }

    private func rawValue(at point: CGPoint) -> Double? {
        guard let source else { return nil }
        return face.rawValue(at: point, range: source.range)
    }

    private func drag(_ id: String, to point: CGPoint) {
        guard let source, let raw = rawValue(at: point) else { return }
        if dragInterval == nil {
            dragInterval = Telemetry.begin(Telemetry.Name.dialDrag, page: "Dial", id)
        }
        let before = editor.displayed(source).stoppers.first(where: { $0.id == id })?.value
        if usesContinuous, editor.activeID != id { onContinuous?(id, "begin", before ?? 0) }
        _ = editor.drag(source, id: id, raw: raw)
        let after = editor.displayed(source).stoppers.first(where: { $0.id == id })?.value
        if before != after { UKTapFeedback.step() }
        if usesContinuous, let after { onContinuous?(id, "move", after) }
        refresh()
    }

    private func endDrag(_ id: String, at point: CGPoint) {
        guard editor.activeID == id else { return }
        guard let source, let raw = rawValue(at: point) else {
            cancelDrag(id)
            return
        }
        if usesContinuous {
            let value = editor.drag(source, id: id, raw: raw)
            editor.cancelDrag()
            refresh()
            finishDrag(detail: "commit")
            if let value { onContinuous?(id, "end", value) }
            return
        }
        let commit = editor.endDrag(source, id: id, raw: raw)
        refresh()
        finishDrag(detail: commit == nil ? "unchanged" : "commit")
        if let commit { onCommit(commit) }
    }

    private func cancelDrag(_ id: String) {
        guard editor.activeID == id else { return }
        if usesContinuous { onContinuous?(id, "cancel", 0) }
        editor.cancelDrag()
        refresh()
        finishDrag(detail: "cancelled")
    }

    private func adjust(_ id: String, increment: Bool) {
        guard content?.enabled == true, let source else { return }
        if usesContinuous {
            guard let shown = editor.displayed(source).stoppers.first(where: { $0.id == id })?.value,
                  let value = DialControlMath.adjust(editor.displayed(source), id: id, direction: increment ? 1 : -1) else { return }
            if value != shown { onContinuous?(id, "step", value) }
            refresh()
            return
        }
        let commit = editor.adjust(source, id: id, direction: increment ? 1 : -1)
        refresh()
        if let commit { onCommit(commit) }
    }

    private func tap(at point: CGPoint) {
        guard let source, let raw = rawValue(at: point) else { return }
        let displayed = editor.displayed(source)
        if usesContinuous, let id = DialControlMath.nearest(displayed, raw: raw),
           let value = DialControlMath.move(displayed, id: id, raw: raw)?.value {
            let start = displayed.stoppers.first(where: { $0.id == id })?.value ?? value
            onContinuous?(id, "begin", start)
            onContinuous?(id, "end", value)
            refresh()
            return
        }
        let commit = editor.tap(source, raw: raw)
        refresh()
        if let commit { onCommit(commit) }
    }

    private func finishDrag(detail: String) {
        guard let dragInterval else { return }
        _ = Telemetry.end(dragInterval, detail: detail)
        self.dragInterval = nil
    }
}

// MARK: - Value presentation

extension UKDialControlContent {
    func formatted(_ value: Double) -> String {
        let power = pow(10, Double(center.fractionDigits))
        let rounded = (value * power).rounded() / power + 0
        let text = String(format: "%.\(center.fractionDigits)f", rounded)
        return center.numberStyle == .signedLevel && rounded > 0 ? "+" + text : text
    }

    func centerValue(in input: DialControlMath.Input, reading: Double?) -> Double? {
        if center.shows == "reading" { return reading }
        return input.stoppers.first(where: { $0.id == center.shows })?.value
    }

    func centerCaption(in input: DialControlMath.Input) -> String {
        switch center.caption {
        case .none: ""
        case .text(let text, _): text
        case .stoppers:
            input.stoppers.compactMap(\.value).map(formatted).joined(separator: " · ")
        case .stopperValues(let caption, _):
            caption.text(values: input.stoppers.compactMap(\.value), unit: center.unit, fractionDigits: center.fractionDigits)
        }
    }

    var captionSymbol: String? {
        switch center.caption {
        case .text(_, let symbol), .stopperValues(_, let symbol): symbol
        case .none, .stoppers: nil
        }
    }

    var captionContext: ServerUIDialControl.Center.StopperCaption.Context? {
        if case let .stopperValues(caption, _) = center.caption { return caption.context }
        return nil
    }

    func centerNumeral(_ value: Double) -> String {
        guard captionContext != nil else { return formatted(value) }
        return ServerUIDialControl.Center.StopperCaption.number(value, fractionDigits: center.fractionDigits, compact: true)
    }
}

// MARK: - Face

@MainActor
private final class UKDialControlFace: UIView {
    var onDrag: (String, CGPoint) -> Void = { _, _ in }
    var onEnd: (String, CGPoint) -> Void = { _, _ in }
    var onCancel: (String) -> Void = { _ in }
    var onAdjust: (String, Bool) -> Void = { _, _ in }
    var onTap: (CGPoint) -> Void = { _ in }
    let readout = UKDialControlReadout()
    private(set) var handleViews: [String: UKDialHandleView] = [:]
    private var content: UKDialControlContent?
    private var input: DialControlMath.Input?
    private var state: DialControlMath.State = .unavailable
    private var activeID: String?
    private var placedSide: CGFloat = -1
    private var layoutDirection: UIUserInterfaceLayoutDirection = .leftToRight
    private var mirrored = false
    private(set) var drawCount = 0

    var side: CGFloat { max(min(bounds.width, bounds.height) - ThermostatDial.gutter * 2, 0) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        addSubview(readout)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        addGestureRecognizer(tap)
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        registerForTraitChanges([UITraitAccessibilityContrast.self, UITraitUserInterfaceStyle.self,
                                 UITraitPreferredContentSizeCategory.self]) { (view: UKDialControlFace, _) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(_ content: UKDialControlContent, source: DialControlMath.Input, state: DialControlMath.State, activeID: String?,
               caption: String, traits: UITraitCollection) {
        self.content = content
        self.input = source
        self.state = state
        self.activeID = activeID
        updateMirroring()
        syncHandles()
        readout.apply(content, input: source, state: state, captionText: caption, traits: traits)
        setNeedsDisplay()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = side
        let square = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        readout.frame = square
        positionHandles()
        readout.resize(to: side)
        if side != placedSide {
            placedSide = side
            setNeedsDisplay()
        }
        accessibilityElements = [readout] + (content?.stoppers ?? []).compactMap { handleViews[$0.id] }
    }

    func setLayoutDirection(_ direction: UIUserInterfaceLayoutDirection) {
        layoutDirection = direction
        updateMirroring()
    }

    private func updateMirroring() {
        let next = layoutDirection == .rightToLeft && content?.mirrors == true
        guard next != mirrored else { return }
        mirrored = next
        positionHandles()
        setNeedsLayout()
        setNeedsDisplay()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let range = input?.range, content?.enabled == true, state == .editable else { return handleContains(point) }
        let side = side
        let squarePoint = CGPoint(x: point.x - (bounds.width - side) / 2, y: point.y - (bounds.height - side) / 2)
        let geometry = ThermostatDialGeometry(min: range.min, max: range.max, step: range.step)
        return handleContains(point) || geometry.isOnRing(squarePoint, side: side)
    }

    private func handleContains(_ point: CGPoint) -> Bool {
        handleViews.values.contains { !$0.isHidden && $0.frame.contains(point) }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard content?.enabled == true, state == .editable else { return }
        onTap(gesture.location(in: self))
    }

    func rawValue(at point: CGPoint, range: DialControlMath.Range) -> Double? {
        guard side > 0 else { return nil }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let x = Double(point.x - center.x) * (mirrored ? -1 : 1)
        let y = Double(point.y - center.y)
        let degrees = (atan2(y, x) * 180 / .pi).truncatingRemainder(dividingBy: 360)
        let normalized = (degrees + 360).truncatingRemainder(dividingBy: 360)
        let along = (normalized - 135 + 360).truncatingRemainder(dividingBy: 360)
        let held = along > 270 ? (along - 270 < 45 ? 270 : 0) : along
        return range.min + held / 270 * (range.max - range.min)
    }

    private func point(for value: Double, range: DialControlMath.Range) -> CGPoint {
        let side = side
        let radians = DialControlMath.angle(range, value, mirrored: mirrored) * .pi / 180
        let radius = side * CGFloat(ThermostatDialGeometry.ringRadiusRatio)
        let origin = CGPoint(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2)
        return CGPoint(x: origin.x + side / 2 + cos(radians) * radius,
                       y: origin.y + side / 2 + sin(radians) * radius)
    }

    private func path(from: Double, to: Double) -> UIBezierPath {
        guard let range = input?.range else { return UIBezierPath() }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = side * CGFloat(ThermostatDialGeometry.ringRadiusRatio)
        return UIBezierPath(
            arcCenter: center, radius: radius,
            startAngle: CGFloat(DialControlMath.angle(range, from, mirrored: mirrored) * .pi / 180),
            endAngle: CGFloat(DialControlMath.angle(range, to, mirrored: mirrored) * .pi / 180),
            clockwise: !mirrored)
    }

    override func draw(_ rect: CGRect) {
        drawCount += 1
        guard let content, let input else { return }
        let colors = traitCollection
        let visualAlpha = !content.readoutAvailable(in: state) || content.dimmed ? 0.45 : 1
        let radius = side * CGFloat(ThermostatDialGeometry.ringRadiusRatio)
        let width = side * 24 / 320
        let context = UIGraphicsGetCurrentContext()
        context?.saveGState()
        context?.setAlpha(CGFloat(visualAlpha))

        let track = path(from: input.range.min, to: input.range.max)
        track.lineWidth = width
        track.lineCapStyle = .round
        UIColor(HassTokens.RGB.Ink.track(increasedContrast: traitCollection.accessibilityContrast == .high))
            .resolvedColor(with: colors).setStroke()
        track.stroke()

        for band in content.bands {
            let shape = path(from: band.from, to: band.to)
            shape.lineWidth = width
            band.ink.resolvedColor(with: colors).setStroke()
            shape.stroke()
        }

        let shownByID = Dictionary(uniqueKeysWithValues: input.stoppers.map { ($0.id, $0.value) })
        if state == .editable, content.enabled {
            for (index, stopper) in content.stoppers.enumerated() {
                guard let value = shownByID[stopper.id] ?? nil else { continue }
                let from: Double
                let to: Double
                switch stopper.trail {
                case .none: continue
                case .fromStart: (from, to) = (input.range.min, value)
                case .toEnd: (from, to) = (value, input.range.max)
                }
                let shape = path(from: from, to: to)
                shape.lineWidth = width
                shape.lineCapStyle = .round
                (stopper.trailInk ?? stopper.ink).resolvedColor(with: colors).setStroke()
                shape.stroke()
                _ = index
            }
        }

        if let every = content.ticks {
            for tick in DialControlMath.ticks(input.range, every: every) {
                let location = point(for: tick, range: input.range)
                let onInk = content.bands.contains { tick >= $0.from && tick <= $0.to }
                    || (state == .editable && content.enabled && content.stoppers.contains {
                        guard let value = shownByID[$0.id] ?? nil else { return false }
                        return ($0.trail == .fromStart && tick <= value) || ($0.trail == .toEnd && tick >= value)
                    })
                let color = onInk ? UIColor.white : UIColor(HassTokens.RGB.Ink.primary)
                color.resolvedColor(with: colors).setFill()
                UIBezierPath(ovalIn: CGRect(x: location.x - 2, y: location.y - 2, width: 4, height: 4)).fill()
            }
        }

        if let activeID {
            if let bounds = DialControlMath.bounds(input, id: activeID) {
                for mark in [bounds.lowerMark, bounds.upperMark].compactMap({ $0 }) {
                    let angle = DialControlMath.angle(input.range, mark, mirrored: mirrored) * .pi / 180
                    let past = CGFloat(8) * side / 320
                    let inner = radius - width / 2 - past
                    let outer = radius + width / 2 + past
                    let center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
                    let first = CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner)
                    let second = CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer)
                    let line = UIBezierPath()
                    line.move(to: first)
                    line.addLine(to: second)
                    line.lineWidth = side * 3 / 320
                    UIColor(HassTokens.RGB.Ink.primary).resolvedColor(with: colors).setStroke()
                    line.stroke()
                }
            }
        }

        if content.readoutAvailable(in: state), let value = content.reading, let ink = content.readingInk {
            let location = point(for: value, range: input.range)
            UIColor.black.withAlphaComponent(0.9).resolvedColor(with: colors).setStroke()
            ink.resolvedColor(with: colors).setFill()
            let marker = UIBezierPath(ovalIn: CGRect(x: location.x - 9, y: location.y - 9, width: 18, height: 18))
            marker.lineWidth = 3
            marker.fill()
            marker.stroke()
        }
        context?.restoreGState()

        if state == .editable, !content.enabled, content.readoutAvailable(in: state), side > 0 {
            for stopper in content.stoppers where content.pendingStopperIDs.contains(stopper.id) {
                guard let value = shownByID[stopper.id] ?? nil else { continue }
                let location = point(for: value, range: input.range)
                let marker = UIBezierPath(ovalIn: CGRect(x: location.x - 10, y: location.y - 10, width: 20, height: 20))
                UIColor.white.setFill()
                stopper.ink.resolvedColor(with: colors).setStroke()
                marker.lineWidth = 4
                marker.fill()
                marker.stroke()
            }
        }
    }

    private func syncHandles() {
        guard let content, let input else { return }
        let shown: [String: Double]
        if state == .editable, content.enabled {
            shown = Dictionary(uniqueKeysWithValues: input.stoppers.compactMap {
                guard let value = $0.value else { return nil }
                return ($0.id, value)
            })
        } else {
            shown = [:]
        }
        let available = content.stoppers.enumerated().filter { shown[$0.element.id] != nil }
        for (id, view) in handleViews where available.allSatisfy({ $0.element.id != id }) {
            view.removeFromSuperview()
            handleViews[id] = nil
        }
        for (index, stopper) in available {
            guard handleViews[stopper.id] == nil else { continue }
            let handle: ThermostatTargets.Handle = content.stoppers.count == 1 ? .target : index == 0 ? .low : .high
            let view = UKDialHandleView(handle: handle)
            view.onDrag = { [weak self] point in self?.onDrag(stopper.id, point) }
            view.onEnd = { [weak self] point in self?.onEnd(stopper.id, point) }
            view.onCancel = { [weak self] in self?.onCancel(stopper.id) }
            view.onAdjust = { [weak self] increment in self?.onAdjust(stopper.id, increment) }
            view.coordinateSpaceView = self
            addSubview(view)
            handleViews[stopper.id] = view
        }
        for stopper in available.map(\.element) {
            guard let view = handleViews[stopper.id], let value = shown[stopper.id] else { continue }
            view.setRim(stopper.ink, animated: window != nil && !UKMotion.reduceMotion)
            view.configureAccessibility(label: stopper.label, value: spokenValue(stopper, value: value))
            view.accessibilityIdentifier = content.nodeID + ".handle." + stopper.id
            view.isDragging = activeID == stopper.id
        }
        positionHandles()
    }

    private func positionHandles() {
        guard let input else { return }
        for (id, view) in handleViews {
            guard let value = input.stoppers.first(where: { $0.id == id })?.value else { continue }
            view.center = point(for: value, range: input.range)
        }
    }

    private func spokenValue(_ stopper: UKDialControlContent.Stopper, value: Double) -> String {
        let number = content?.formatted(value) ?? "\(value)"
        if let authored = stopper.spokenValue { return authored.replacingOccurrences(of: "{value}", with: number) }
        let unit = content?.center.unit ?? ""
        return (number + (unit.isEmpty ? "" : " " + unit)).trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Readout

@MainActor
final class UKDialControlReadout: UIView {
    private let top = UILabel()
    private let numeral = UILabel()
    private let caption = UKDialCaptionView()
    private let stack = UIStackView()
    private var widthConstraint: NSLayoutConstraint!
    private var usesAccessibilityLayout = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 4
        for label in [top, numeral] {
            label.textAlignment = .center
            stack.addArrangedSubview(label)
        }
        stack.addArrangedSubview(caption)
        top.font = UKFont.preferred(.subheadline, bold: true)
        top.adjustsFontForContentSizeCategory = true
        top.textColor = UIColor(HassTokens.RGB.Ink.secondary)
        numeral.adjustsFontSizeToFitWidth = true
        numeral.numberOfLines = 1
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        widthConstraint = stack.widthAnchor.constraint(equalToConstant: 100)
        NSLayoutConstraint.activate([
            widthConstraint,
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(_ content: UKDialControlContent, input: DialControlMath.Input, state: DialControlMath.State, captionText: String,
               traits: UITraitCollection) {
        // The parent places the same lines outside the face at AX sizes; descendants may still have their previous traits.
        usesAccessibilityLayout = traits.preferredContentSizeCategory.isAccessibilityCategory
        let unavailable = !content.readoutAvailable(in: state)
        top.isHidden = usesAccessibilityLayout || unavailable || (content.center.top ?? "").isEmpty
        caption.update(!usesAccessibilityLayout && !captionText.isEmpty ? captionText : nil, symbol: content.captionSymbol,
                       ink: UIColor(HassTokens.RGB.Ink.secondary), numberOfLines: 1)
        top.text = content.center.top
        let value = unavailable ? nil : content.centerValue(in: input, reading: content.reading)
        let digits = content.center.primaryText ?? value.map(content.centerNumeral)
            ?? (unavailable ? content.unavailableText : "–")
        let size: Double
        switch (content.center.numeralEmphasis, content.size) {
        case (.prominent, _): size = 76
        case (.standard, .compact): size = 48
        case (.standard, .page), (.standard, .modal): size = content.center.numberStyle == .signedLevel ? 76 : 72
        }
        let fontSize = UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: size, compatibleWith: traits)
        let boldText = traits.legibilityWeight == .unspecified
            ? UIAccessibility.isBoldTextEnabled : traits.legibilityWeight == .bold
        let weight: UIFont.Weight = boldText ? .regular : .light
        let primary = NSMutableAttributedString(
            string: digits,
            attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: weight),
                .foregroundColor: UIColor(HassTokens.RGB.Ink.primary)
            ])
        if !unavailable, content.center.primaryText == nil, value != nil, !content.center.unit.isEmpty {
            if content.center.numeralEmphasis == .prominent, primary.length > 0 {
                primary.addAttribute(.kern, value: 2, range: NSRange(location: primary.length - 1, length: 1))
            }
            primary.append(NSAttributedString(string: content.center.unit, attributes: [
                .font: UIFont.systemFont(ofSize: fontSize * 0.32, weight: .bold),
                .foregroundColor: UIColor(HassTokens.RGB.Ink.primary),
                .baselineOffset: fontSize * 0.42,
            ]))
        }
        numeral.attributedText = primary
        numeral.minimumScaleFactor = usesAccessibilityLayout ? 0.6 : 0.4
        resize(to: min(bounds.width, bounds.height))
        accessibilityIdentifier = content.nodeID + ".readout"
        let name = content.accessibilityLabel.isEmpty ? content.title : content.accessibilityLabel
        if let context = content.captionContext {
            accessibilityLabel = context.label(name: name, top: content.center.top,
                                               currentText: value.map { _ in digits + content.center.unit })
            accessibilityValue = context.value(caption: captionText)
        } else {
            accessibilityLabel = name
            accessibilityValue = content.accessibilityValue
                ?? (value == nil ? content.unavailableText : "\(digits) \(content.center.unit)".trimmingCharacters(in: .whitespaces))
        }
    }

    func resize(to side: CGFloat) {
        widthConstraint.constant = max(side * (usesAccessibilityLayout ? 0.8 : 0.62), 1)
    }
}
#endif
