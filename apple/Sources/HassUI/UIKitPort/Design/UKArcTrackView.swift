#if os(iOS)
import HassCore
import UIKit

// MARK: - Arc track

/// A curve with a horizon and a marker at its progress (`sh.arc-track@1`): the weather panel's daylight arc made generic.
///
/// It takes the document's arc (a value: curve, box, inks, widths) and the progress read from it, and places the parts with ``ServerUIArcLayout``,
/// the arithmetic the shared corpus pins. The arc is as wide as the room allows up to its `maxWidth`, sits at the leading edge when it mirrors (the left otherwise), and is as tall as the
/// box's shape gives. Positions scale with the width; line widths, dashes and the marker are points and do not. The curve has a round cap and the
/// horizon a butt cap (the schema has no cap, so every arc draws them so). The marker moves at once: the sun's progress is a slow reading and the
/// contract gives an arc no glide.
///
/// For VoiceOver the arc is hidden, or one element named by the document whose value is its text or the marker's percent (HIG, Accessibility). It
/// mirrors in a right-to-left language unless the document says it does not.
@MainActor
final class UKArcTrackView: UIView, UKGridMeasuring, UKStackMeasuring {
    private(set) var arc: ServerUIArcTrack?
    /// The progress now drawn, in the arc's own scale.
    private(set) var progress: Double?
    var waveform: (points: [ServerUIArcLayout.WavePoint], marker: ServerUIArcLayout.WavePoint?)?
    var labelTexts: (up: String, down: String)?
    private let upLabel = UILabel.uk(.caption1, ink: UKDesignInk.secondary, lines: 1)
    private let downLabel = UILabel.uk(.caption1, ink: UKDesignInk.secondary, lines: 1)
    /// How many times a progress or an arc changed what was drawn.
    private(set) var drawCount = 0
    /// What was last placed, for tests.
    private(set) var placed: ServerUIArcLayout.Layout?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        addSubview(upLabel); addSubview(downLabel)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: UKArcTrackView, _) in view.setNeedsDisplay() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Applying

    /// Draws `arc` with `progress`. Nothing changes when both are what is drawn.
    func apply(_ arc: ServerUIArcTrack, progress: Double?, speech: UKGaugeSpeech) {
        applySpeech(speech, progress: progress, arc: arc)
        let lookChanged = self.arc != arc
        guard lookChanged || progress != self.progress || waveform != nil else { return }
        self.arc = arc
        self.progress = progress
        drawCount += 1
        if lookChanged {
            invalidateIntrinsicContentSize()
            ukRemeasureContainers(includingSelf: true)
        }
        setNeedsDisplay()
    }

    private func applySpeech(_ value: UKGaugeSpeech, progress: Double?, arc: ServerUIArcTrack) {
        switch value {
        case .hidden:
            isAccessibilityElement = false
            accessibilityLabel = nil
            accessibilityValue = nil
        case .value(let label, let text):
            isAccessibilityElement = true
            accessibilityTraits = .none
            accessibilityLabel = label
            let percent = arc.marker == nil ? nil : ServerUIArcLayout.progress(progress, scale: arc.scale).map { $0 * 100 }
            accessibilityValue = (text?.isEmpty == false ? text : nil) ?? percent.map { "\(Int($0.rounded()))%" }
        }
    }

    // MARK: Measuring

    private func drawWidth(forAvailable width: CGFloat) -> CGFloat { min(width, CGFloat(arc?.maxWidth ?? .infinity)) }

    func gridHeight(forWidth width: CGFloat) -> CGFloat {
        guard let arc else { return 0 }
        return drawWidth(forAvailable: width) * CGFloat(arc.box.height / arc.box.width)
            + labelHeight(for: width)
    }

    private func labelHeight(for width: CGFloat) -> CGFloat {
        guard let texts = labelTexts else { return 0 }
        let up = (texts.up as NSString).size(withAttributes: [.font: upLabel.font!]).width
        let down = (texts.down as NSString).size(withAttributes: [.font: downLabel.font!]).width
        let height = max(upLabel.font.lineHeight, downLabel.font.lineHeight)
        return up + down + 8 <= width ? height + 4 : height * 2 + 8
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: drawWidth(forAvailable: size.width), height: gridHeight(forWidth: size.width)) }
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: bounds.width > 0 ? gridHeight(forWidth: bounds.width) : UIView.noIntrinsicMetric)
    }
    var stackNaturalWidth: CGFloat { CGFloat(arc?.maxWidth ?? 100) }
    var stackFillsWidth: Bool { true }
    var stackShrinks: Bool { true }

    // MARK: Drawing

    /// Where the arc's left edge was drawn across the view, for tests of the direction.
    private(set) var drawnOrigin: CGFloat = 0

    override func draw(_ rect: CGRect) {
        guard let arc else { return }
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let width = drawWidth(forAvailable: bounds.width)
        if let texts = labelTexts {
            let upWidth = (texts.up as NSString).size(withAttributes: [.font: upLabel.font!]).width
            let downWidth = (texts.down as NSString).size(withAttributes: [.font: downLabel.font!]).width
            let height = max(upLabel.font.lineHeight, downLabel.font.lineHeight), y = bounds.height - labelHeight(for: width)
            upLabel.text = texts.up; downLabel.text = texts.down
            if upWidth + downWidth + 8 <= width {
                upLabel.frame = CGRect(x: 0, y: y, width: upWidth, height: height)
                downLabel.frame = CGRect(x: width - downWidth, y: y, width: downWidth, height: height)
            } else {
                upLabel.frame = CGRect(x: 0, y: y, width: width, height: height)
                downLabel.frame = CGRect(x: 0, y: y + height + 4, width: width, height: height)
            }
        } else { upLabel.text = nil; downLabel.text = nil }
        let layout = ServerUIArcLayout.layoutArc(arc.layoutInput(width: Double(width), value: progress, rtl: rtl))
        placed = layout
        // An arc that mirrors stands at the leading edge of the room it has; one that does not stands where a left-to-right layout puts it.
        let origin = rtl && arc.mirrors ? bounds.width - CGFloat(layout.width) : 0
        drawnOrigin = origin
        func point(_ value: ServerUIArcLayout.Point) -> CGPoint { CGPoint(x: origin + CGFloat(value.x), y: CGFloat(value.y)) }
        let traits = traitCollection
        if let horizon = arc.horizon, let line = layout.horizon {
            let path = UIBezierPath()
            path.move(to: point(line.from))
            path.addLine(to: point(line.to))
            path.lineWidth = CGFloat(horizon.width)
            path.lineCapStyle = .butt
            UKStyledText.color(horizon.ink).resolvedColor(with: traits).setStroke()
            path.stroke()
        }
        if case .waveform(let value) = arc.shape, let waveform {
            let path = UIBezierPath(); let scale = width / CGFloat(arc.box.width)
            for (index, point) in waveform.points.enumerated() { let at = CGPoint(x: origin + CGFloat(point.x) * scale, y: CGFloat(point.y) * scale); if index == 0 { path.move(to: at) } else { path.addLine(to: at) } }
            let horizon = CGFloat(arc.horizon?.line.from.y ?? arc.box.height / 2) * scale
            let fill = UIBezierPath(cgPath: path.cgPath)
            fill.addLine(to: CGPoint(x: origin + width, y: horizon))
            fill.addLine(to: CGPoint(x: origin, y: horizon))
            fill.close()
            for (rect, band) in [(CGRect(x: origin, y: 0, width: width, height: horizon), value.above), (CGRect(x: origin, y: horizon, width: width, height: bounds.height - horizon), value.below)] {
                let context = UIGraphicsGetCurrentContext(); context?.saveGState(); context?.clip(to: rect)
                if let ink = band.fill { UKStyledText.color(ink).resolvedColor(with: traits).setFill(); fill.fill() }
                UKStyledText.color(band.ink).resolvedColor(with: traits).setStroke(); path.lineWidth = CGFloat(arc.width); path.stroke()
                context?.restoreGState()
            }
            if let marker = arc.marker, let spot = waveform.marker {
                let center = CGPoint(x: origin + CGFloat(spot.x) * scale, y: CGFloat(spot.y) * scale), size = CGFloat(marker.size)
                if let glow = marker.glow { UKStyledText.color(glow.ink).withAlphaComponent(0.22).setFill(); UIBezierPath(ovalIn: CGRect(x: center.x - CGFloat(glow.radius), y: center.y - CGFloat(glow.radius), width: CGFloat(glow.radius * 2), height: CGFloat(glow.radius * 2))).fill() }
                UKStyledText.color(marker.ink).setFill(); UIBezierPath(ovalIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)).fill()
            }
            return
        }
        let curve = UIBezierPath()
        curve.move(to: point(layout.curve.from))
        curve.addQuadCurve(to: point(layout.curve.to), controlPoint: point(layout.curve.control))
        curve.lineWidth = CGFloat(arc.width)
        curve.lineCapStyle = .round
        if let dash = arc.dash { curve.setLineDash([CGFloat(dash.stroke), CGFloat(dash.gap)], count: 2, phase: 0) }
        UKStyledText.color(arc.ink).resolvedColor(with: traits).setStroke()
        curve.stroke()
        if let marker = arc.marker, let spot = layout.marker {
            let size = CGFloat(marker.size), centre = point(.init(spot.x, spot.y))
            UKStyledText.color(marker.ink).resolvedColor(with: traits).setFill()
            UIBezierPath(ovalIn: CGRect(x: centre.x - size / 2, y: centre.y - size / 2, width: size, height: size)).fill()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        setNeedsDisplay()
    }
}
#endif
