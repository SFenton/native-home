#if os(iOS)
import AVFoundation
import HassCore
import HassDesign
import UIKit

// MARK: - Camera status

/// What the camera is doing, on a dark capsule over the feed with an inline arc. Content over the camera, not navigation, so a material
/// rather than glass.
final class UKCameraStatusPill: UIView {
    private let label = UILabel()
    private let arc = UKArcSpinnerView(.compact, label: "")
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private static let compactHorizontalPadding = HassTokens.Spacing.m + 2
    private static let expandedHorizontalPadding = compactHorizontalPadding + 8
    private var leadingPadding: NSLayoutConstraint!
    private var trailingPadding: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        blur.clipsToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blur)
        label.font = UKFont.rowTitle()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.numberOfLines = 0
        arc.color = .white
        arc.isAccessibilityElement = false
        let row = UIStackView(arrangedSubviews: [arc, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = HassTokens.Spacing.s
        row.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(row)
        leadingPadding = row.leadingAnchor.constraint(
            equalTo: blur.contentView.leadingAnchor, constant: Self.compactHorizontalPadding
        )
        trailingPadding = row.trailingAnchor.constraint(
            equalTo: blur.contentView.trailingAnchor, constant: -Self.compactHorizontalPadding
        )
        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor), blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor), blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: HassTokens.Spacing.s),
            row.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -HassTokens.Spacing.s),
            leadingPadding, trailingPadding,
        ])
        isAccessibilityElement = true
        accessibilityTraits = .updatesFrequently
        accessibilityIdentifier = "formCamera.activity"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var displayedText: String? { label.text }

    /// Holds the continuous arc still for deterministic hosted and gallery captures.
    var holdsSpinnerStill: Bool {
        get { arc.isPaused }
        set { arc.isPaused = newValue }
    }

    func show(_ text: String) {
        label.text = text
        accessibilityLabel = text
    }

    /// The most the pill may take: the feed's width, which the card fixes. The title wraps within it (never at the pill's own width).
    func setMaxWidth(_ width: CGFloat) {
        let padding = horizontalPadding(forWidth: width)
        let tolerance = 0.5 / max(1, traitCollection.displayScale)
        if abs(leadingPadding.constant - padding) > tolerance { leadingPadding.constant = padding }
        if abs(trailingPadding.constant + padding) > tolerance { trailingPadding.constant = -padding }
        UKWrapWidth.set(label, to: labelWidth(forWidth: width, padding: padding))
    }

    fileprivate func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        let padding = horizontalPadding(forWidth: width)
        let labelWidth = labelWidth(forWidth: width, padding: padding)
        let sizingLabel = UILabel()
        sizingLabel.font = label.font
        sizingLabel.text = label.text
        sizingLabel.numberOfLines = 0
        sizingLabel.textAlignment = label.textAlignment
        sizingLabel.preferredMaxLayoutWidth = labelWidth
        let textHeight = sizingLabel.systemLayoutSizeFitting(
            CGSize(width: labelWidth, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return ceil(2 * HassTokens.Spacing.s + max(arc.intrinsicContentSize.height, textHeight))
    }

    private func horizontalPadding(forWidth width: CGFloat) -> CGFloat {
        let available = labelWidth(forWidth: width, padding: Self.compactHorizontalPadding)
        let singleLineWidth = NSString(string: label.text ?? "").size(withAttributes: [.font: label.font as Any]).width
        return traitCollection.ukIsAccessibilitySize || singleLineWidth > available + 0.5
            ? Self.expandedHorizontalPadding : Self.compactHorizontalPadding
    }

    private func labelWidth(forWidth width: CGFloat, padding: CGFloat) -> CGFloat {
        max(1, width - 2 * padding - 24 - HassTokens.Spacing.s)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let wraps = label.bounds.height > label.font.lineHeight + 1
        blur.layer.cornerRadius = wraps || traitCollection.ukIsAccessibilitySize
            ? min(bounds.height / 2, 22)
            : bounds.height / 2
        blur.layer.cornerCurve = .continuous
    }
}

/// The camera card (26 pt corners, on the sheet ground) with its status pill: the live feed, the simulated viewfinder, or the camera's
/// status.
final class UKCameraViewfinder: UIView {
    // MARK: - Presentation

    /// The camera state shown by the card.
    enum Status: Equatable { case ready, loading(String), failed(String) }

    /// Everything the viewfinder needs to render without knowing a form model.
    struct Configuration: Equatable {
        let source: FormCameraController.Source
        let label: String
        let status: Status
        let activityText: String?
        let offersSettings: Bool
        let preview: AVCaptureSession?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.source == rhs.source
                && lhs.label == rhs.label
                && lhs.status == rhs.status
                && lhs.activityText == rhs.activityText
                && lhs.offersSettings == rhs.offersSettings
                && lhs.preview === rhs.preview
        }

        init(source: FormCameraController.Source, label: String, status: Status, activityText: String? = nil,
             offersSettings: Bool = false, preview: AVCaptureSession? = nil) {
            self.source = source
            self.label = label
            self.status = status
            self.activityText = activityText
            self.offersSettings = offersSettings
            self.preview = preview
        }
    }

    var onSimulate: () -> Void = {}
    /// Asks the owning form to remeasure after a camera, text-size, or geometry change.
    var onGeometryNeedsUpdate: () -> Void = {}
    /// The row the form holds: the card, capped at 400 pt and centred.
    let row = UKCameraCardRow()

    private var appliedConfiguration: Configuration?
    private let preview = CameraPreview.PreviewView()
    private let simulated = UIStackView()
    private let simulatedIcon = UIImageView()
    private let simulateButton = UIButton(type: .system)
    private let statusStack = UIStackView()
    private let statusIcon = UIImageView()
    private let statusArc = UKArcSpinnerView(.page, label: "Starting camera")
    private let statusText = UILabel()
    private let settings = UIButton(type: .system)
    private let pill = UKCameraStatusPill()
    private var aspectConstraint: NSLayoutConstraint!
    private var rowHeightConstraint: NSLayoutConstraint!
    private var reportedLayoutSize: CGSize?
    private var lastGeometry: GeometryKey?
    private weak var revealScroller: UIScrollView?
    private var revealedFor: GeometryKey?
    private var userOwnsScroll = false
    #if DEBUG
    private(set) var geometryApplyCount = 0
    private(set) var geometryLayoutPassCount = 0
    #endif

    private struct GeometryKey: Equatable {
        let input: FormCameraGeometry.Input
        let floor: FloorSignature
        let contentSize: CGSize
    }

    private struct FloorSignature: Equatable {
        let simulatedHidden: Bool
        let statusText: String?
        let pillHidden: Bool
        let pillText: String?
        let statusStackHidden: Bool
        let settingsHidden: Bool
        let contentSizeCategory: UIContentSizeCategory
    }

    init(label: String) {
        super.init(frame: .zero)
        accessibilityLabel = label
        backgroundColor = .black
        layer.cornerRadius = HassTokens.Radius.module
        layer.cornerCurve = .continuous
        clipsToBounds = true
        accessibilityIdentifier = "formCamera.card"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKCameraViewfinder, _) in
            view.onGeometryNeedsUpdate()
        }

        preview.previewLayer.videoGravity = .resizeAspectFill
        preview.isHidden = true
        preview.isAccessibilityElement = true
        preview.accessibilityLabel = label
        addSubview(preview)

        simulatedIcon.image = UIImage(systemName: "viewfinder", withConfiguration: UIImage.SymbolConfiguration(pointSize: 56))
        simulatedIcon.tintColor = UIColor.white.withAlphaComponent(0.8)
        simulatedIcon.isAccessibilityElement = false
        var prominent = UIButton.Configuration.borderedProminent()
        prominent.title = "Simulate"
        prominent.baseBackgroundColor = UKDesignInk.actionFill
        simulateButton.configuration = prominent
        simulateButton.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        simulateButton.accessibilityIdentifier = "formCamera.simulate"
        simulateButton.addAction(UIAction { [weak self] _ in self?.onSimulate() }, for: .touchUpInside)
        simulated.axis = .vertical
        simulated.alignment = .center
        simulated.spacing = HassTokens.Spacing.m
        simulated.addArrangedSubview(simulatedIcon)
        simulated.addArrangedSubview(simulateButton)
        simulated.isHidden = true
        simulated.accessibilityContainerType = .semanticGroup
        simulated.accessibilityLabel = label
        addSubview(simulated)

        statusIcon.image = UIImage(systemName: "exclamationmark.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 42))
        statusIcon.tintColor = .white
        statusIcon.isAccessibilityElement = false
        statusArc.color = .white
        statusArc.isAccessibilityElement = false
        statusText.font = .ukFont(.body)
        statusText.adjustsFontForContentSizeCategory = true
        statusText.textColor = .white
        statusText.numberOfLines = 0
        statusText.textAlignment = .center
        var bordered = UIButton.Configuration.bordered()
        bordered.title = "Open Settings"
        bordered.baseForegroundColor = .white
        settings.configuration = bordered
        settings.accessibilityIdentifier = "formCamera.openSettings"
        settings.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        settings.addAction(UIAction { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }, for: .touchUpInside)
        let status = UIStackView(arrangedSubviews: [statusIcon, statusArc, statusText])
        status.axis = .vertical
        status.alignment = .center
        status.spacing = HassTokens.Spacing.s
        status.isAccessibilityElement = true
        status.accessibilityIdentifier = "formCamera.status"
        statusStack.axis = .vertical
        statusStack.alignment = .center
        statusStack.spacing = HassTokens.Spacing.s
        statusStack.addArrangedSubview(status)
        statusStack.addArrangedSubview(settings)
        statusStack.isHidden = true
        self.statusSummary = status
        addSubview(statusStack)
        addSubview(pill)
        pill.isHidden = true
        pill.accessibilityIdentifier = "formCamera.activity"

        // The card's row: portrait 4:5, capped on wide sheets, where a full-width feed pushed the rows below it under the pinned footer.
        translatesAutoresizingMaskIntoConstraints = false
        rowHeightConstraint = row.heightAnchor.constraint(equalToConstant: 400)
        row.setContentHuggingPriority(.required, for: .vertical)
        row.setContentCompressionResistancePriority(.required, for: .vertical)
        row.addSubview(self)
        let fill = widthAnchor.constraint(equalTo: row.widthAnchor)
        fill.priority = UILayoutPriority(750)
        aspectConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: 5.0 / 4.0)
        aspectConstraint.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: row.topAnchor), bottomAnchor.constraint(equalTo: row.bottomAnchor),
            centerXAnchor.constraint(equalTo: row.centerXAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: 400), fill,
            leadingAnchor.constraint(greaterThanOrEqualTo: row.leadingAnchor), trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
            aspectConstraint, rowHeightConstraint,
        ])
    }

    private var statusSummary: UIStackView?

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onGeometryNeedsUpdate() }
    }

    /// Holds all continuous camera arcs still while this view is shown in the form-flow fixture gallery.
    func holdSpinnersStill(_ hold: Bool) {
        statusArc.isPaused = hold
        pill.holdsSpinnerStill = hold
    }

    /// Applies the current camera geometry during the host's layout pass.
    @discardableResult
    func applyGeometry(in scroller: UIScrollView, before footer: UIView?) -> Bool {
        guard let input = geometryInput(in: scroller, before: footer) else { return false }
        installRevealTracking(in: scroller)
        #if DEBUG
        geometryLayoutPassCount += 1
        #endif
        let floor = FloorSignature(
            simulatedHidden: simulated.isHidden,
            statusText: statusText.text,
            pillHidden: pill.isHidden,
            pillText: pill.displayedText,
            statusStackHidden: statusStack.isHidden,
            settingsHidden: settings.isHidden,
            contentSizeCategory: traitCollection.preferredContentSizeCategory
        )
        let key = GeometryKey(input: input, floor: floor, contentSize: scroller.contentSize)
        if key == lastGeometry { return false }
        lastGeometry = key

        let output = FormCameraGeometry.resolve(input, floor: minimumCardHeight(forWidth:))
        var changed = false
        if abs(aspectConstraint.multiplier - output.multiplier) > 0.001 {
            aspectConstraint.isActive = false
            aspectConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: output.multiplier)
            aspectConstraint.isActive = true
            changed = true
        }
        let priority: UILayoutPriority = input.usesFullWidth ? .init(rawValue: 1) : .init(rawValue: 999)
        if aspectConstraint.priority != priority {
            aspectConstraint.priority = priority
            changed = true
        }
        let pixelTolerance = 0.5 / input.displayScale
        if abs(rowHeightConstraint.constant - output.cap) >= pixelTolerance {
            rowHeightConstraint.constant = output.cap
            changed = true
        }
        if abs(row.preferredHeight - output.cap) >= pixelTolerance {
            row.preferredHeight = output.cap
            changed = true
        }
        if (row.superview as? UKCameraColumn)?.consumeMinimumHeightChange() == true {
            changed = true
        }
        if changed {
            invalidateIntrinsicContentSize()
            row.invalidateIntrinsicContentSize()
            (row.superview as? UKCameraColumn)?.remeasureMinimumHeight()
            row.superview?.invalidateIntrinsicContentSize()
            ukRemeasureContainers()
            #if DEBUG
            geometryApplyCount += 1
            #endif
        }
        revealIfNeeded(in: scroller, input: input, key: key)
        return changed
    }

    func geometryInput(in scroller: UIScrollView, before footer: UIView?) -> FormCameraGeometry.Input? {
        guard let window, row.bounds.width > 0, scroller.bounds.height > 0 else { return nil }
        let shutterHeight = (row.superview as? UKCameraColumn)?.shutterHeight ?? HassTokens.minTarget
        let rowTopAtRest = row.convert(.zero, to: scroller).y + scroller.adjustedContentInset.top
        let scrollerTopInWindow = scroller.convert(scroller.bounds.origin, to: nil).y
        let clearBottom: CGFloat
        if let footer, footer.window === window, !footer.isHidden, footer.alpha > 0, footer.bounds.height > 0 {
            clearBottom = footer.convert(.zero, to: nil).y - scrollerTopInWindow
        } else {
            clearBottom = scroller.bounds.height - scroller.adjustedContentInset.bottom
        }
        let displayScale = max(1, traitCollection.displayScale)
        guard rowTopAtRest.isFinite, clearBottom.isFinite, clearBottom > 0,
              shutterHeight.isFinite, displayScale.isFinite else { return nil }
        return FormCameraGeometry.Input(
            landscape: window.bounds.width > window.bounds.height,
            rowWidth: row.bounds.width,
            usesFullWidth: traitCollection.ukIsAccessibilitySize,
            rowTopAtRest: rowTopAtRest,
            clearBottom: clearBottom,
            shutterHeight: shutterHeight,
            displayScale: displayScale,
            floorKey: []
        )
    }

    private func installRevealTracking(in scroller: UIScrollView) {
        guard revealScroller !== scroller else { return }
        revealScroller?.panGestureRecognizer.removeTarget(self, action: #selector(scrollerPanned(_:)))
        revealScroller = scroller
        lastGeometry = nil
        revealedFor = nil
        userOwnsScroll = false
        scroller.panGestureRecognizer.addTarget(self, action: #selector(scrollerPanned(_:)))
    }

    @objc private func scrollerPanned(_ recognizer: UIPanGestureRecognizer) {
        if recognizer.state == .began { userPanned() }
    }

    func userPanned() {
        userOwnsScroll = true
    }

    private func revealIfNeeded(in scroller: UIScrollView, input: FormCameraGeometry.Input, key: GeometryKey) {
        guard !userOwnsScroll, !traitCollection.ukIsAccessibilitySize,
              !scroller.isTracking, !scroller.isDragging, !scroller.isDecelerating,
              key != revealedFor, let column = row.superview as? UKCameraColumn else { return }

        let minimumOffset = -scroller.adjustedContentInset.top
        let maximumOffset = max(
            minimumOffset,
            scroller.contentSize.height - scroller.bounds.height + scroller.adjustedContentInset.bottom
        )
        let columnBottomInFrame = column.convert(CGPoint(x: 0, y: column.bounds.height), to: scroller).y
            - scroller.contentOffset.y
        guard minimumOffset.isFinite, maximumOffset.isFinite,
              columnBottomInFrame.isFinite, scroller.contentOffset.y.isFinite else { return }
        let baseBottom = columnBottomInFrame + scroller.contentOffset.y - minimumOffset
        let offset = FormCameraGeometry.revealOffset(
            current: minimumOffset,
            columnBottomInFrame: baseBottom,
            clearBottom: input.clearBottom,
            minOffset: minimumOffset,
            maxOffset: maximumOffset,
            displayScale: input.displayScale
        ) ?? minimumOffset
        if abs(offset - scroller.contentOffset.y) > 0.5 / input.displayScale {
            scroller.setContentOffset(CGPoint(x: scroller.contentOffset.x, y: offset), animated: false)
        }
        revealedFor = key
    }

    func minimumCardHeight(forWidth width: CGFloat) -> CGFloat {
        let fit = CGSize(width: max(1, width - 2 * HassTokens.Spacing.l), height: 0)
        let stack = !simulated.isHidden ? simulated : !statusStack.isHidden ? statusStack : nil
        let stackHeight: CGFloat
        if stack === simulated {
            stackHeight = simulated.systemLayoutSizeFitting(
                fit, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
            ).height
        } else if stack === statusStack {
            stackHeight = fittingStatusStackHeight(forWidth: fit.width)
        } else {
            stackHeight = 0
        }
        let pillHeight = pill.isHidden ? 0 : pill.fittingHeight(forWidth: max(1, width - 2 * HassTokens.Spacing.m))
        let pillGap = pillHeight > 0 ? HassTokens.Spacing.s : 0
        return ceil(2 * HassTokens.Spacing.l + stackHeight + pillGap + pillHeight)
    }

    private func fittingStatusStackHeight(forWidth width: CGFloat) -> CGFloat {
        let stackMargins = statusStack.isLayoutMarginsRelativeArrangement
            ? statusStack.directionalLayoutMargins
            : .zero
        let summaryMargins = statusSummary?.isLayoutMarginsRelativeArrangement == true
            ? statusSummary?.directionalLayoutMargins ?? .zero
            : .zero
        let summaryWidth = max(1, width - stackMargins.leading - stackMargins.trailing
            - summaryMargins.leading - summaryMargins.trailing)
        let sizingText = UILabel()
        sizingText.font = statusText.font
        sizingText.text = statusText.text
        sizingText.numberOfLines = 0
        sizingText.textAlignment = statusText.textAlignment
        sizingText.preferredMaxLayoutWidth = summaryWidth
        let textHeight = ceil(sizingText.systemLayoutSizeFitting(
            CGSize(width: summaryWidth, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
        var summaryHeights = [CGFloat]()
        if !statusIcon.isHidden { summaryHeights.append(statusIcon.intrinsicContentSize.height) }
        if !statusArc.isHidden { summaryHeights.append(statusArc.intrinsicContentSize.height) }
        if !statusText.isHidden { summaryHeights.append(textHeight) }
        let summaryHeight = summaryHeights.reduce(0, +)
            + CGFloat(max(0, summaryHeights.count - 1)) * (statusSummary?.spacing ?? 0)
            + summaryMargins.top + summaryMargins.bottom
        let settingsWidth = max(1, width - stackMargins.leading - stackMargins.trailing)
        let settingsHeight = settings.isHidden ? 0 : fittingSettingsButtonHeight(forWidth: settingsWidth)
        let visible = [summaryHeight, settingsHeight].filter { $0 > 0 }
        return visible.reduce(0, +)
            + CGFloat(max(0, visible.count - 1)) * statusStack.spacing
            + stackMargins.top + stackMargins.bottom
    }

    private func fittingSettingsButtonHeight(forWidth width: CGFloat) -> CGFloat {
        guard let configuration = settings.configuration else { return HassTokens.minTarget }
        let label = UILabel()
        label.font = settings.titleLabel?.font ?? UKFont.preferred(.body)
        label.text = configuration.title
        label.numberOfLines = 0
        label.textAlignment = .center
        let insets = configuration.contentInsets
        let available = max(1, width - insets.leading - insets.trailing)
        label.preferredMaxLayoutWidth = available
        let textHeight = label.systemLayoutSizeFitting(
            CGSize(width: available, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return ceil(max(HassTokens.minTarget, textHeight + insets.top + insets.bottom))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        preview.frame = bounds
        let fit = CGSize(width: max(1, bounds.width - 2 * HassTokens.Spacing.l), height: bounds.height)
        UKWrapWidth.set(statusText, to: fit.width)
        let pillMaxWidth = max(1, bounds.width - 2 * HassTokens.Spacing.m)
        pill.setMaxWidth(pillMaxWidth)
        let pillSize = pill.systemLayoutSizeFitting(CGSize(width: pillMaxWidth, height: 0), withHorizontalFittingPriority: .fittingSizeLevel,
                                                    verticalFittingPriority: .fittingSizeLevel)
        pill.frame = CGRect(x: (bounds.width - pillSize.width) / 2, y: bounds.height - HassTokens.Spacing.l - pillSize.height, width: pillSize.width, height: pillSize.height)
        let contentBottom = pill.isHidden ? bounds.height - HassTokens.Spacing.l : pill.frame.minY - HassTokens.Spacing.s
        let contentTop = HassTokens.Spacing.l
        let contentHeight = max(0, contentBottom - contentTop)
        for stack in [simulated, statusStack] {
            let size = stack.systemLayoutSizeFitting(CGSize(width: fit.width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            stack.frame = CGRect(x: (bounds.width - min(size.width, fit.width)) / 2, y: contentTop + max(0, (contentHeight - size.height) / 2),
                                 width: min(size.width, fit.width), height: size.height)
        }
        if reportedLayoutSize == nil
            || abs(bounds.width - (reportedLayoutSize?.width ?? 0)) > 0.5
            || abs(bounds.height - (reportedLayoutSize?.height ?? 0)) > 0.5 {
            reportedLayoutSize = bounds.size
            onGeometryNeedsUpdate()
        }
    }

    // MARK: - Configuration application

    /// Applies a camera presentation, changing only what differs.
    func apply(_ configuration: Configuration) {
        guard appliedConfiguration != configuration else { return }
        appliedConfiguration = configuration
        accessibilityLabel = configuration.label
        preview.accessibilityLabel = configuration.label
        simulated.accessibilityLabel = configuration.label
        let previewSession: AVCaptureSession?
        switch configuration.source {
        case .live:
            previewSession = configuration.preview
            preview.isHidden = false
            simulated.isHidden = true
        case .simulated:
            previewSession = nil
            preview.isHidden = true
            simulated.isHidden = false
        case .unavailable:
            previewSession = nil
            preview.isHidden = true
            simulated.isHidden = true
        }
        if preview.previewLayer.session !== previewSession {
            preview.previewLayer.session = previewSession
        }

        switch configuration.status {
        case .ready:
            statusStack.isHidden = true
            settings.isHidden = true
        case let .loading(text):
            statusStack.isHidden = false
            statusIcon.isHidden = true
            statusArc.isHidden = false
            statusText.text = text
            statusSummary?.accessibilityLabel = text
            settings.isHidden = !configuration.offersSettings
        case let .failed(text):
            statusStack.isHidden = false
            statusIcon.isHidden = false
            statusArc.isHidden = true
            statusText.text = text
            statusSummary?.accessibilityLabel = text
            settings.isHidden = !configuration.offersSettings
        }

        if let activityText = configuration.activityText {
            pill.show(activityText)
            pill.isHidden = false
        } else {
            pill.isHidden = true
        }
        setNeedsLayout()
        ukRemeasureContainers(includingSelf: true)
        onGeometryNeedsUpdate()
    }
}

// MARK: - Card and shutter

/// The shutter under the camera, in the action tint.
final class UKCameraShutterButton: UIButton {
    /// Runs the action the camera row owns.
    var onAction: () -> Void

    init(title: String, identifier: String, action: @escaping () -> Void) {
        onAction = action
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: "camera")
        configuration.imagePadding = HassTokens.Spacing.s
        configuration.baseForegroundColor = UKDesignInk.action
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.hyphenationFactor = 0
            paragraph.usesDefaultHyphenation = false
            attributes.paragraphStyle = paragraph
            return attributes
        }
        self.configuration = configuration
        accessibilityIdentifier = identifier
        accessibilityLabel = title
        accessibilityTraits = .button
        addAction(UIAction { [weak self] _ in self?.onAction() }, for: .touchUpInside)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        updateImagePlacement()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (button: UKCameraShutterButton, _) in
            button.updateImagePlacement()
            (button.superview as? UKCameraColumn)?.remeasureMinimumHeight()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func updateImagePlacement() {
        guard var configuration else { return }
        configuration.imagePlacement = traitCollection.ukIsAccessibilitySize ? .top : .leading
        self.configuration = configuration
    }
}

/// Lays out the camera and its optional shutter as one intrinsically sized form row.
final class UKCameraColumn: UIView {
    private let finder: UKCameraViewfinder
    private let showsShutter: Bool
    private let shutter = UKCameraShutterButton(title: "", identifier: "", action: {})
    private var onShutter: () -> Void = {}
    private var measuredMinimumHeight: CGFloat = 0
    private var reportedLayoutSize: CGSize?
    private var minimumHeightRevision = 1
    private var consumedMinimumHeightRevision = 0

    init(finder: UKCameraViewfinder, showsShutter: Bool = true) {
        self.finder = finder
        self.showsShutter = showsShutter
        super.init(frame: .zero)
        finder.row.translatesAutoresizingMaskIntoConstraints = true
        shutter.translatesAutoresizingMaskIntoConstraints = true
        shutter.isHidden = !showsShutter
        addSubview(finder.row)
        addSubview(shutter)
        shutter.onAction = { [weak self] in self?.onShutter() }
        measuredMinimumHeight = minimumHeight
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (column: UKCameraColumn, _) in
            column.remeasureMinimumHeight()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The laid-out shutter height, without measuring during a geometry pass.
    var shutterHeight: CGFloat { showsShutter ? max(HassTokens.minTarget, shutter.bounds.height) : 0 }

    /// The row's complete height, including the shutter, at the card's current width.
    var minimumHeight: CGFloat {
        let width = finder.row.bounds.width > 0 ? finder.row.bounds.width : 400
        let buttonHeight = shutter.systemLayoutSizeFitting(
            CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return finder.row.preferredHeight + (showsShutter ? max(HassTokens.minTarget, buttonHeight) : 0)
    }

    /// Changes the action below the camera without rebuilding the row that owns the running camera.
    func showShutter(title: String, identifier: String, action: @escaping () -> Void) {
        shutter.configuration?.title = title
        shutter.accessibilityIdentifier = identifier
        shutter.accessibilityLabel = title
        onShutter = action
        remeasureMinimumHeight()
    }

    /// Updates the optional action's enabled state in place.
    func setShutterEnabled(_ enabled: Bool) {
        shutter.isEnabled = enabled
        shutter.alpha = enabled ? 1 : 0.4
    }

    /// Refreshes the exact form-row height after the camera or shutter changes its text metrics.
    func remeasureMinimumHeight() {
        let height = minimumHeight
        guard abs(measuredMinimumHeight - height) > 0.5 else { return }
        measuredMinimumHeight = height
        minimumHeightRevision += 1
        invalidateIntrinsicContentSize()
        invalidateHostingCell()
        ukRemeasureContainers(includingSelf: true)
        finder.onGeometryNeedsUpdate()
    }

    private func invalidateHostingCell() {
        var owner: UIView? = superview
        var hostingCell: UICollectionViewCell?
        var collection: UICollectionView?
        while let current = owner {
            if hostingCell == nil, let cell = current as? UICollectionViewCell { hostingCell = cell }
            if let found = current as? UICollectionView { collection = found; break }
            owner = current.superview
        }
        guard let hostingCell, let collection else { return }
        (hostingCell as? UKFormListCell)?.setMeasuredInnerHeight(measuredMinimumHeight)
        if let path = collection.indexPath(for: hostingCell) {
            let invalidation = UICollectionViewLayoutInvalidationContext()
            invalidation.invalidateItems(at: [path])
            collection.collectionViewLayout.invalidateLayout(with: invalidation)
        } else {
            collection.collectionViewLayout.invalidateLayout()
        }
        collection.setNeedsLayout()
    }

    /// Tells the form that this row's self-sized height changed since its last geometry pass.
    func consumeMinimumHeightChange() -> Bool {
        remeasureMinimumHeight()
        guard consumedMinimumHeightRevision != minimumHeightRevision else { return false }
        consumedMinimumHeightRevision = minimumHeightRevision
        return true
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: minimumHeight) }

    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width, height: minimumHeight) }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        var size = super.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: horizontalFittingPriority,
            verticalFittingPriority: verticalFittingPriority
        )
        size.width = targetSize.width.isFinite ? targetSize.width : size.width
        size.height = max(minimumHeight, size.height.isFinite ? size.height : 0)
        return size
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        remeasureMinimumHeight()
        let cameraHeight = finder.row.preferredHeight
        finder.row.frame = CGRect(x: 0, y: 0, width: bounds.width, height: cameraHeight)
        let buttonHeight = showsShutter ? max(HassTokens.minTarget, shutter.systemLayoutSizeFitting(
            CGSize(width: bounds.width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height) : 0
        shutter.frame = CGRect(x: 0, y: cameraHeight, width: bounds.width, height: buttonHeight)
        remeasureMinimumHeight()
        if bounds.width > 0, reportedLayoutSize == nil
            || abs(bounds.width - (reportedLayoutSize?.width ?? 0)) > 0.5
            || abs(bounds.height - (reportedLayoutSize?.height ?? 0)) > 0.5 {
            reportedLayoutSize = bounds.size
            finder.onGeometryNeedsUpdate()
        }
    }
}

/// The camera portion of ``UKCameraColumn``; its intrinsic height is set by the owning form geometry.
final class UKCameraCardRow: UIView {
    /// The camera card height chosen by the form viewport and its content floor.
    var preferredHeight: CGFloat = 400 {
        didSet {
            guard preferredHeight != oldValue else { return }
            invalidateIntrinsicContentSize()
            superview?.invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: preferredHeight) }

    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width, height: preferredHeight) }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
                                          verticalFittingPriority: UILayoutPriority) -> CGSize {
        var size = super.systemLayoutSizeFitting(
            targetSize, withHorizontalFittingPriority: horizontalFittingPriority,
            verticalFittingPriority: verticalFittingPriority
        )
        size.height = max(size.height.isFinite ? size.height : 0, preferredHeight)
        return size
    }
}

#endif
