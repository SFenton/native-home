#if os(iOS)
import AVFoundation
import HassCore
import HassDesign
import UIKit

// MARK: - Camera status

/// What the Add Item camera is doing, on a dark capsule over the feed with an inline arc (``CameraStatusPill``; mockup n6-scan-item:
/// "Looking for a Barcode"). Content over the camera, not navigation, so a material rather than glass.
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
        accessibilityIdentifier = "scan.cameraActivity"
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
final class UKScanViewfinder: UIView {
    // MARK: - Model-agnostic presentation

    /// A model-free camera presentation consumed by form-flow camera rows.
    enum Step: Equatable {
        case barcode, photo

        /// Preserves the legacy `"expiry"` row identifier for photo mode until M4 retires the old sheet.
        var rawValue: String { self == .barcode ? "barcode" : "expiry" }
    }

    /// Generic camera state shown by the card.
    enum Status: Equatable { case ready, loading(String), failed(String) }

    /// Everything the viewfinder needs to render without knowing a form model.
    struct Configuration: Equatable {
        let step: Step
        let source: FormCameraController.Source
        let symbol: String
        let label: String
        let simulateTitle: String
        let status: Status
        let activityText: String?
        let offersSettings: Bool
        let preview: AVCaptureSession?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.step == rhs.step
                && lhs.source == rhs.source
                && lhs.symbol == rhs.symbol
                && lhs.label == rhs.label
                && lhs.simulateTitle == rhs.simulateTitle
                && lhs.status == rhs.status
                && lhs.activityText == rhs.activityText
                && lhs.offersSettings == rhs.offersSettings
                && lhs.preview === rhs.preview
        }

        init(step: Step, source: FormCameraController.Source, symbol: String, label: String,
             simulateTitle: String, status: Status, activityText: String? = nil,
             offersSettings: Bool = false, preview: AVCaptureSession? = nil) {
            self.step = step
            self.source = source
            self.symbol = symbol
            self.label = label
            self.simulateTitle = simulateTitle
            self.status = status
            self.activityText = activityText
            self.offersSettings = offersSettings
            self.preview = preview
        }
    }

    var onManual: () -> Void = {}
    var onSimulate: () -> Void = {}
    /// Asks the owning form to remeasure after a camera, text-size, or geometry change.
    var onGeometryNeedsUpdate: () -> Void = {}
    private(set) var step: Step
    /// The row the form holds: the card, capped at 400 pt and centred.
    let row = UKScanCameraRow()

    private var feedLabel: String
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
        let input: ScanCameraGeometry.Input
        let floor: FloorSignature
        let contentSize: CGSize
    }

    private struct FloorSignature: Equatable {
        let step: Step
        let simulatedHidden: Bool
        let statusText: String?
        let pillHidden: Bool
        let pillText: String?
        let statusStackHidden: Bool
        let settingsHidden: Bool
        let contentSizeCategory: UIContentSizeCategory
    }

    init(symbol: String, label: String, step: Step) {
        feedLabel = label
        self.step = step
        super.init(frame: .zero)
        accessibilityLabel = label
        backgroundColor = .black
        layer.cornerRadius = HassTokens.Radius.module
        layer.cornerCurve = .continuous
        clipsToBounds = true
        accessibilityIdentifier = "scan.camera"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKScanViewfinder, _) in
            view.onGeometryNeedsUpdate()
        }

        preview.previewLayer.videoGravity = .resizeAspectFill
        preview.isHidden = true
        preview.isAccessibilityElement = true
        preview.accessibilityLabel = label
        addSubview(preview)

        simulatedIcon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 56))
        simulatedIcon.tintColor = UIColor.white.withAlphaComponent(0.8)
        simulatedIcon.isAccessibilityElement = false
        var prominent = UIButton.Configuration.borderedProminent()
        prominent.title = step == .barcode ? "Simulate Scan" : "Simulate Photo"
        prominent.baseBackgroundColor = UKDesignInk.actionFill
        simulateButton.configuration = prominent
        simulateButton.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
        simulateButton.accessibilityIdentifier = "scan.simulate"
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
        settings.accessibilityIdentifier = "scan.openSettings"
        settings.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        settings.addAction(UIAction { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }, for: .touchUpInside)
        let status = UIStackView(arrangedSubviews: [statusIcon, statusArc, statusText])
        status.axis = .vertical
        status.alignment = .center
        status.spacing = HassTokens.Spacing.s
        status.isAccessibilityElement = true
        status.accessibilityIdentifier = "scan.cameraStatus"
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
        pill.accessibilityIdentifier = "scan.cameraPill"

        // The card's row: portrait like the mockup's 4:5, capped on wide sheets, where a full-width feed pushed the manual-entry button
        // under the pinned footer.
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
            step: step,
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

        let output = ScanCameraGeometry.resolve(input, floor: minimumCardHeight(forWidth:))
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
        if (row.superview as? UKScanCameraColumn)?.consumeMinimumHeightChange() == true {
            changed = true
        }
        if changed {
            invalidateIntrinsicContentSize()
            row.invalidateIntrinsicContentSize()
            (row.superview as? UKScanCameraColumn)?.remeasureMinimumHeight()
            row.superview?.invalidateIntrinsicContentSize()
            ukRemeasureContainers()
            #if DEBUG
            geometryApplyCount += 1
            #endif
        }
        revealIfNeeded(in: scroller, input: input, key: key)
        return changed
    }

    func geometryInput(in scroller: UIScrollView, before footer: UIView?) -> ScanCameraGeometry.Input? {
        guard let window, row.bounds.width > 0, scroller.bounds.height > 0 else { return nil }
        let manualHeight = (row.superview as? UKScanCameraColumn)?.manualHeight ?? HassTokens.minTarget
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
              manualHeight.isFinite, displayScale.isFinite else { return nil }
        return ScanCameraGeometry.Input(
            landscape: window.bounds.width > window.bounds.height,
            rowWidth: row.bounds.width,
            usesFullWidth: traitCollection.ukIsAccessibilitySize,
            rowTopAtRest: rowTopAtRest,
            clearBottom: clearBottom,
            manualHeight: manualHeight,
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

    private func revealIfNeeded(in scroller: UIScrollView, input: ScanCameraGeometry.Input, key: GeometryKey) {
        if step != revealedFor?.floor.step { userOwnsScroll = false }
        guard !userOwnsScroll, !traitCollection.ukIsAccessibilitySize,
              !scroller.isTracking, !scroller.isDragging, !scroller.isDecelerating,
              key != revealedFor, let column = row.superview as? UKScanCameraColumn else { return }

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
        let offset = ScanCameraGeometry.revealOffset(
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

    /// What the running camera is doing, for the pill over the feed: "Looking for a Barcode" while scanning, "Looking Up Product" while a
    /// barcode resolves, "Reading Expiration Date" while a photo is read.
    private func activity(_ model: ScanItemModel) -> String? {
        guard model.step == .barcode, model.cameraStatus == .ready,
              model.lookupStatus == .idle || model.lookupStatus == .scanning else { return nil }
        return "Looking for a Barcode"
    }

    private func configure(for step: ScanItemModel.Step) {
        let viewfinderStep: Step = step == .barcode ? .barcode : .photo
        self.step = viewfinderStep
        let barcode = viewfinderStep == .barcode
        feedLabel = barcode ? "Live item scan camera feed" : "Live expiration date camera feed"
        accessibilityLabel = feedLabel
        preview.accessibilityLabel = feedLabel
        simulated.accessibilityLabel = feedLabel
        simulatedIcon.image = UIImage(systemName: barcode ? "barcode.viewfinder" : "camera",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 56))
        simulateButton.configuration?.title = barcode ? "Simulate Scan" : "Simulate Photo"
    }

    func update(model: ScanItemModel, camera: ScanCameraController) {
        appliedConfiguration = nil
        configure(for: model.step)
        switch camera.source {
        case .live:
            preview.isHidden = false
            if preview.previewLayer.session !== camera.previewSession { preview.previewLayer.session = camera.previewSession }
            simulated.isHidden = true
        case .simulated:
            preview.isHidden = true
            simulated.isHidden = false
        case .unavailable:
            preview.isHidden = true
            simulated.isHidden = true
        }
        let status = model.cameraStatus
        statusStack.isHidden = status == .ready
        if status != .ready {
            if case let .failed(message) = status {
                statusIcon.isHidden = false
                statusArc.isHidden = true
                statusText.text = message
            } else {
                statusIcon.isHidden = true
                statusArc.isHidden = false
                statusText.text = "Starting camera…"
            }
            statusSummary?.accessibilityLabel = statusText.text
            settings.isHidden = !ScanCameraController.offersSettings(status)
        }
        if let text = activity(model) {
            pill.show(text)
            pill.isHidden = false
        } else {
            pill.isHidden = true
        }
        setNeedsLayout()
        ukRemeasureContainers(includingSelf: true)
        onGeometryNeedsUpdate()
    }
    // MARK: - Configuration application

    /// Creates a viewfinder whose presentation is independent of a form model.
    convenience init(configuration: Configuration) {
        self.init(symbol: configuration.symbol, label: configuration.label, step: configuration.step)
        apply(configuration)
    }

    /// Applies a camera presentation that is independent of `ScanItemModel`.
    func apply(_ configuration: Configuration) {
        guard appliedConfiguration != configuration else { return }
        appliedConfiguration = configuration
        step = configuration.step
        feedLabel = configuration.label
        accessibilityLabel = configuration.label
        preview.accessibilityLabel = configuration.label
        simulated.accessibilityLabel = configuration.label
        simulatedIcon.image = UIImage(
            systemName: configuration.symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 56)
        )
        simulateButton.configuration?.title = configuration.simulateTitle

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

#endif
