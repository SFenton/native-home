#if os(iOS)
import HassDesign
import UIKit

/// What a tile face shows: the inputs of `GlassTileFace`.
struct UKTileFaceContent: Equatable {
    var title: String
    var subtitle: String?
    var symbol: String
    /// The glyph and rim colour of a tinted face; defaults to the family's glyph colour.
    var tint: UIColor
    /// Whether the caller chose ``tint``; a tinted face with none and no family is an icon with no colour of its own (`sh.tile-ink-default@1`).
    var hasOwnTint = false
    var family: ColorFamily?
    /// A solid fill the caller owns (a room's colour); wins over the family.
    var fillRGB: UInt32?
    /// What ``fillRGB`` is while the interface is dark, when it differs (`sh.solid-appearance@1`); nil keeps ``fillRGB``.
    var fillDarkRGB: UInt32?
    var offFill: AppearanceFill?
    var disabledFill: AppearanceFill?
    /// The icon's colour on a face that is neither filled nor an error (`sh.tile-ink@1`); nil keeps the grey.
    var glyphTint: AppearanceFill?
    /// The state line is white at 92% on a style fill (`sh.tile-ink@1`, `fillInk: soft`).
    var softFillInk = false
    var isActive: Bool
    var isUnavailable: Bool
    var isDisabled = false
    /// The red error face.
    var isError = false
    /// Needs attention and nothing has failed: the error face's recipe in the warning ink.
    var isWarning = false
    /// A tile with no disc swaps its glyph for the compact arc while a tap would do nothing.
    var showsArc = false
    var showsChevron = false
    /// 0...1 fill from the leading edge, or nil.
    var level: Double?
    /// The level fill's colour on a tinted face, or a light's colour washed over the lit band.
    var levelTint: UIColor?
    /// A state wash over a dark face.
    var wash: UIColor?
    /// Room kept free at the trailing edge for an accessory.
    var trailingInset: CGFloat = 0
    /// Room kept free at the bottom for an accessory rail under the text.
    var bottomInset: CGFloat = 0
    /// Draws no leading glyph: the tile's first action disc carries the state glyph (`TileActionPlacement.carriesGlyph`).
    var hidesGlyph = false
    /// The read-only face: flat, with no sheen, no rim and no tinted stroke.
    var isFlat = false
    var showsSwipeGrabber = false
    var isSwiping = false
    /// How the text sits in the room the grid gave the tile (`TileTextFit`).
    var textFit: TileTextFit = .natural
    /// Names the ticker probes for UI tests (the tile's identifier).
    var probeIdentifier: String?

    init(title: String, subtitle: String? = nil, symbol: String, tint: UIColor? = nil, family: ColorFamily? = nil, fillRGB: UInt32? = nil,
         fillDarkRGB: UInt32? = nil, glyphTint: AppearanceFill? = nil, softFillInk: Bool = false, isActive: Bool, isUnavailable: Bool = false, isError: Bool = false, isWarning: Bool = false, showsArc: Bool = false,
         showsChevron: Bool = false, level: Double? = nil, levelTint: UIColor? = nil, wash: UIColor? = nil, trailingInset: CGFloat = 0, bottomInset: CGFloat = 0, hidesGlyph: Bool = false,
         isFlat: Bool = false, textFit: TileTextFit = .natural, probeIdentifier: String? = nil, showsSwipeGrabber: Bool = false, isSwiping: Bool = false,
         isDisabled: Bool = false, offFill: AppearanceFill? = nil, disabledFill: AppearanceFill? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint ?? family.map { UIColor($0.glyphToken) } ?? UIColor.tintColor
        hasOwnTint = tint != nil
        self.family = family
        self.fillRGB = fillRGB
        self.fillDarkRGB = fillDarkRGB
        self.glyphTint = glyphTint
        self.softFillInk = softFillInk
        self.isActive = isActive
        self.isUnavailable = isUnavailable
        self.isDisabled = isDisabled
        self.offFill = offFill
        self.disabledFill = disabledFill
        self.isError = isError
        self.isWarning = isWarning
        self.showsArc = showsArc
        self.showsChevron = showsChevron
        self.level = level
        self.levelTint = levelTint
        self.wash = wash
        self.trailingInset = trailingInset
        self.bottomInset = bottomInset
        self.hidesGlyph = hidesGlyph
        self.isFlat = isFlat
        self.showsSwipeGrabber = showsSwipeGrabber
        self.isSwiping = isSwiping
        self.textFit = textFit
        self.probeIdentifier = probeIdentifier
    }

    /// What decides the tile's colours (`GlassTileFace.TileColorKey`): a change cross-fades the ground, rim, ink and glyph together.
    /// The level is in it only as whether a band is drawn: its width is progress, not state colour.
    struct ColorKey: Equatable {
        var isActive: Bool
        var isError: Bool
        var isWarning: Bool
        var isUnavailable: Bool
        var isDisabled: Bool
        var offRGB: UInt32?
        var offDarkRGB: UInt32?
        var disabledRGB: UInt32?
        var disabledDarkRGB: UInt32?
        var family: ColorFamily?
        var fillRGB: UInt32?
        var fillDarkRGB: UInt32?
        var glyphTint: AppearanceFill?
        var softFillInk: Bool
        var wash: UIColor?
        var tint: UIColor
        var levelTint: UIColor?
        var hasLevel: Bool
        var isSwiping: Bool
    }

    var colorKey: ColorKey {
        ColorKey(isActive: isActive, isError: isError, isWarning: isWarning, isUnavailable: isUnavailable, isDisabled: isDisabled,
                 offRGB: offFill?.light, offDarkRGB: offFill?.dark, disabledRGB: disabledFill?.light, disabledDarkRGB: disabledFill?.dark,
                 family: family, fillRGB: fillRGB, fillDarkRGB: fillDarkRGB, glyphTint: glyphTint,
                 softFillInk: softFillInk, wash: wash, tint: tint, levelTint: levelTint, hasLevel: !isError && !isDisabled && !isUnavailable && (level ?? 0) > 0,
                 isSwiping: isSwiping)
    }
}

/// The tile's drawing, shared by ``UKGlassTileView`` and ``UKBrightnessTileView`` so every entity tile looks the same: the UIKit
/// counterpart of `GlassTileFace`.
///
/// **Cost.** A face is a flat ground layer, an optional level band, and one finish layer whose image (sheen, hairline and tint stroke)
/// is drawn once per tile size and shared (``UKTileFinishImage``), so scrolling a grid redraws nothing. Layout is by hand
/// (`layoutSubviews`/`sizeThatFits`), so measuring 300 tiles is text measurement only.
@MainActor
final class UKGlassTileFaceView: UIView {
    // MARK: Inputs

    private(set) var content: UKTileFaceContent
    private(set) var environment = UKTileEnvironment()
    /// The control is enabled (SwiftUI `isEnabled`): a disabled control draws its neutral glyph in grey and its tint stroke fainter.
    var isEnabled = true { didSet { if isEnabled != oldValue { refresh(animated: false) } } }

    // MARK: Parts

    private let groundLayer = CALayer()
    private let groundGradient = CAGradientLayer()
    private let ornamentClip = CALayer()
    private let bandLayer = CAGradientLayer()
    private let swipeGrabberLayer = CALayer()
    private let finishLayer = CALayer()
    private let glyphView = UIImageView()
    /// The compact arc that stands in for the glyph of a tile with no disc, scaled with the glyph.
    private let glyphArc = UKArcSpinnerView(.compact, label: "")
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let pendingBar = UKPendingValueBar()
    private let chevronView = UIImageView()
    /// The scrolling text of a tile the grid could not widen any more (`TileTextFit.ticker`); made on first use.
    private var titleTicker: UKTickerLabel?
    private var subtitleTicker: UKTickerLabel?
    private let remainderClipView = UIView()
    private let remainderContentView = UIView()
    private var bandClipView: UIView?
    private var bandContentView: UIView?
    private var bandGlyph: UIImageView?
    private var bandTitle: UILabel?
    private var bandSubtitle: UILabel?
    private var bandChevron: UIImageView?
    private var bandTitleTicker: UKTickerLabel?
    private var bandSubtitleTicker: UKTickerLabel?
    private var splitInk = false
    private var splitExitGeneration = 0
    private var isAnimatingSplitExit = false
    private var heldEffect: StateTileLook.Indicator?

    private var paint: UKTilePaint?
    private var observers: UKObserverTokens?
    private var hasConfigured = false
    private var lastFinishSize: CGSize = .zero

    // MARK: Init

    init(content: UKTileFaceContent) {
        self.content = content
        super.init(frame: .zero)
        clipsToBounds = false
        isAccessibilityElement = false
        for layer in [groundLayer, groundGradient, ornamentClip, finishLayer] {
            layer.cornerRadius = HassTokens.Radius.tile
            layer.cornerCurve = .continuous
        }
        groundGradient.isHidden = true
        groundGradient.startPoint = CGPoint(x: 0.5, y: 0)
        groundGradient.endPoint = CGPoint(x: 0.5, y: 1)
        bandLayer.startPoint = CGPoint(x: 0.5, y: 0)
        bandLayer.endPoint = CGPoint(x: 0.5, y: 1)
        ornamentClip.addSublayer(bandLayer)
        ornamentClip.addSublayer(swipeGrabberLayer)
        swipeGrabberLayer.isHidden = true
        swipeGrabberLayer.cornerRadius = 2
        swipeGrabberLayer.cornerCurve = .continuous
        bandLayer.isHidden = true
        finishLayer.contentsGravity = .resize
        finishLayer.contentsScale = UIScreen.main.scale
        for layer in [groundLayer, groundGradient, ornamentClip, finishLayer] { self.layer.addSublayer(layer) }

        glyphView.contentMode = .center
        titleLabel.numberOfLines = 0
        subtitleLabel.numberOfLines = 0
        chevronView.contentMode = .center
        for label in [titleLabel, subtitleLabel] { label.isAccessibilityElement = false; label.lineBreakMode = .byWordWrapping }
        for view in [glyphView, chevronView, pendingBar] { view.isAccessibilityElement = false }
        glyphArc.isAccessibilityElement = false
        glyphArc.alpha = 0
        glyphArc.isHidden = true
        remainderClipView.clipsToBounds = true
        remainderClipView.isUserInteractionEnabled = false
        remainderContentView.isUserInteractionEnabled = false
        addSubview(remainderClipView)
        remainderClipView.addSubview(remainderContentView)
        for view in [glyphView, glyphArc, titleLabel, subtitleLabel, pendingBar, chevronView] as [UIView] { remainderContentView.addSubview(view) }
        pendingBar.isHidden = true

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: UKGlassTileFaceView, _) in view.refresh(animated: false)
        }
        observers = NotificationCenter.default.ukObserveAccessibility { [weak self] in self?.refresh(animated: false) }
        refresh(animated: false)
        if content.showsArc { crossFadeGlyphArc(animated: false) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Configure

    /// Shows `content`. A change of state colour cross-fades (0.6 s) once the face is on screen; the first call never animates.
    func apply(_ content: UKTileFaceContent, environment: UKTileEnvironment, animated: Bool = true) {
        let colorChanged = content.colorKey != self.content.colorKey || environment != self.environment
        let levelChanged = content.level != self.content.level
        let symbolChanged = content.symbol != self.content.symbol
        let old = self.content
        self.content = content
        self.environment = environment
        if old.showsArc != content.showsArc { crossFadeGlyphArc(animated: animated && hasConfigured) }
        refresh(animated: animated && hasConfigured && colorChanged, levelOnly: levelChanged && !colorChanged && hasConfigured && animated,
                symbolTransition: symbolChanged && hasConfigured && animated && old.symbol != content.symbol)
        hasConfigured = true
    }

    // MARK: Arc and effects

    /// The glyph and the compact arc cross-fade on `quick`, also under Reduce Motion.
    private func crossFadeGlyphArc(animated: Bool) {
        let shows = content.showsArc
        if shows { glyphArc.isHidden = false }
        let work = { [self] in
            glyphView.alpha = shows ? 0 : (content.isUnavailable || content.isDisabled ? 0.5 : 1)
            glyphArc.alpha = shows ? 1 : 0
        }
        if animated, window != nil {
            UIView.animate(withDuration: UKMotion.quickDuration, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: work) { [weak self] _ in
                guard let self else { return }
                if !self.content.showsArc { self.glyphArc.isHidden = true }
            }
        } else {
            work()
            glyphArc.isHidden = !shows
        }
        glyphArc.color = UIColor(restInks.primary)
    }

    /// Plays a symbol effect on the face glyph: a held one until ``stopEffects()``, a once-only one (bounce, wiggle) or a warning's pulse a
    /// single time. Still while animations are paused, and never under Reduce Motion. Breathe and wiggle need iOS 18; before it they pulse and
    /// bounce.
    func playEffect(_ indicator: StateTileLook.Indicator, once: Bool) {
        guard indicator.isSymbolEffect, !UKDesign.animationsPaused, !UKDesign.reduceMotion, !content.showsArc, window != nil else { return }
        if !once { heldEffect = indicator }
        for target in [glyphView, bandGlyph].compactMap({ $0 }) {
            applySymbolEffect(indicator, once: once, to: target)
        }
    }

    private func applySymbolEffect(_ indicator: StateTileLook.Indicator, once: Bool, to imageView: UIImageView) {
        let options: SymbolEffectOptions = once ? .repeat(1) : .default
        switch indicator {
        case .pulse: imageView.addSymbolEffect(.pulse, options: options)
        case .bounce: imageView.addSymbolEffect(.bounce, options: .repeat(1))
        case .breathe:
            if #available(iOS 18.0, *) { imageView.addSymbolEffect(.breathe, options: options) } else { imageView.addSymbolEffect(.pulse, options: options) }
        case .wiggle:
            if #available(iOS 18.0, *) { imageView.addSymbolEffect(.wiggle, options: .repeat(1)) } else { imageView.addSymbolEffect(.bounce, options: .repeat(1)) }
        case .none, .arc: break
        }
    }

    /// Stops every held effect on the face glyph.
    func stopEffects() {
        heldEffect = nil
        glyphView.removeAllSymbolEffects()
        bandGlyph?.removeAllSymbolEffects()
    }

    // MARK: Resolved style

    /// The traits the face draws for: its own, or the ones a grid measuring with this face as a prototype supplies.
    private var measureTraits: UITraitCollection?
    private var traits: UITraitCollection { measureTraits ?? traitCollection }

    private var appearance: TileAppearance { UKDesign.tileAppearance(surface: environment.surface, traits: traits) }
    private var finish: TileFinish { UKDesign.effectiveFinish(environment.finish, traits: traits) }
    /// The solid fill for the traits the face draws for: the dark member of an authored light and dark pair while the interface is dark
    /// (`sh.solid-appearance@1`), else ``UKTileFaceContent/fillRGB``. Nil when the face has no solid fill.
    var drawnFillRGB: UInt32? {
        guard let light = content.fillRGB else { return nil }
        return traits.userInterfaceStyle == .dark ? content.fillDarkRGB ?? light : light
    }
    private var style: TileFaceStyle {
        .resolve(family: content.family, isActive: content.isActive, isError: content.isError, isWarning: content.isWarning,
                 isUnavailable: content.isUnavailable, isDisabled: content.isDisabled,
                 solidFill: drawnFillRGB)
    }
    private var effectiveLevel: Double? {
        style == .error || content.isDisabled || content.isUnavailable ? nil : content.level
    }

    private func resolved(_ fill: AppearanceFill?) -> UInt32? { fill?.rgb(isDark: appearance == .dark) }
    private var groundRGB: UInt32? {
        if style == .error || style == .warning { return nil }
        return content.isDisabled || content.isUnavailable ? resolved(content.disabledFill) ?? resolved(content.offFill) : resolved(content.offFill)
    }
    private var neutralInks: (primary: HassRGB, secondary: HassRGB, glyph: HassRGB) {
        let usable = isEnabled && !content.isDisabled && !content.isUnavailable
        let primary = TileFaceInk.primaryToken(style: style.isFilledOrLit ? .off : style, appearance: appearance)
        let secondary = style == .error || style == .warning
            ? TileFaceInk.secondaryToken(style: style, appearance: appearance, finish: finish, surface: environment.surface,
                                         hasWash: content.wash != nil, inkDefault: environment.inkDefault, isEnabled: usable)
            : TileFaceInk.secondaryToken(style: .off, appearance: appearance, finish: finish, surface: environment.surface,
                                         hasWash: content.wash != nil, inkDefault: environment.inkDefault, isEnabled: usable)
        return (primary, secondary, TileFaceInk.glyphToken(style: style.isFilledOrLit ? .off : style, appearance: appearance, finish: finish,
                                                           isEnabled: usable,
                                                           family: content.family, tintGlyph: .white, inkDefault: environment.inkDefault,
                                                           hasOwnTint: content.hasOwnTint))
    }
    private var restInks: (primary: HassRGB, secondary: HassRGB, glyph: HassRGB) {
        if let rgb = groundRGB {
            let ink = TileFaceInk.onGround(rgb: rgb, surface: environment.surface, finish: finish)
            return (ink.primary, ink.secondary, ink.glyph)
        }
        return neutralInks
    }
    private var bandInks: (primary: HassRGB, secondary: HassRGB, glyph: HassRGB) {
        switch style {
        case .lit: return (LitTile.inkToken, LitTile.secondaryInkToken, LitTile.glyphToken)
        case .filled(let family): return (family.inkToken, family.secondaryInkToken, family.inkToken)
        case .colored: return (RoomPalette.inkToken, RoomPalette.inkToken, RoomPalette.inkToken)
        default: return neutralInks
        }
    }
    /// The colour and opacity the glyph is drawn in, and the state line's colour, for tests of the inks.
    var drawnGlyphColor: UIColor { glyphView.tintColor }
    var drawnGlyphAlpha: CGFloat { glyphView.alpha }
    var drawnGlyphArcColor: UIColor { glyphArc.color }
    var drawnTitleColor: UIColor { titleLabel.textColor }
    var drawnStateLineColor: UIColor { subtitleLabel.textColor }
    var drawnBandTitleColor: UIColor? { bandTitle?.textColor }
    var drawnBandStateLineColor: UIColor? { bandSubtitle?.textColor }
    /// The band's frame in the face's coordinates (its right edge is the level), for tests of where the swipe's bubble sits.
    var drawnBandFrame: CGRect { bandLayer.frame }
    var drawnGroundColor: UIColor? { groundLayer.isHidden ? nil : groundLayer.backgroundColor.map { UIColor(cgColor: $0) } }
    var drawnBandColor: UIColor? { bandLayer.isHidden ? nil : bandLayer.colors?.first.map { UIColor(cgColor: $0 as! CGColor) } }
    var isSplitInkActive: Bool { splitInk }
    var bandInkHostFrame: CGRect? { bandClipView?.isHidden == false ? bandClipView?.frame : nil }
    /// The swipe affordance's frame and ink alpha; hidden when unavailable or not authored.
    var drawnSwipeGrabberFrame: CGRect? { swipeGrabberLayer.isHidden ? nil : swipeGrabberLayer.frame }
    var drawnSwipeGrabberAlpha: CGFloat { swipeGrabberLayer.backgroundColor?.alpha ?? 0 }
    private var layoutKind: TileLayout { environment.layout.resolved(accessibilitySize: traits.ukIsAccessibilitySize) }

    /// The caller's tint as a glyph on the face: unchanged on dark, darkened to 3:1 on a light cell.
    private func tintGlyph(_ tint: UIColor) -> UIColor {
        guard appearance == .light else { return tint }
        let rgba = tint.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).ukRGBA
        let shaded = TileFaceStyle.lightGlyph(forTint: (Double(rgba.r), Double(rgba.g), Double(rgba.b)))
        return UIColor(red: shaded.red, green: shaded.green, blue: shaded.blue, alpha: rgba.a)
    }

    // MARK: Refresh

    private func refresh(animated: Bool, levelOnly: Bool = false, symbolTransition: Bool = false) {
        let style = style
        let appearance = appearance
        let finish = finish
        let content = content
        let tintGlyph = tintGlyph(content.tint)
        let rest = restInks, band = bandInks
        let glyphEnabled = isEnabled && !content.isUnavailable && !content.isDisabled

        updateTextAndGlyph(symbolTransition: symbolTransition)

        let paint = UKTilePaint.make(UKTilePaintInput(
            style: style, surface: environment.surface, appearance: appearance, finish: finish, tint: content.tint, tintGlyph: tintGlyph,
            wash: content.wash, level: effectiveLevel, levelTint: content.levelTint, isEnabled: isEnabled, isUnavailable: content.isUnavailable,
            isDisabled: content.isDisabled, offFill: resolved(content.offFill), disabledFill: resolved(content.disabledFill),
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled, traits: traits, isFlat: content.isFlat,
            usesDefaultBandTint: !content.hasOwnTint && (content.family == nil || content.family == .neutral)))

        // Inks.
        // A tinted face draws the caller's tint (a UIColor made legible above); every other face is a raw token.
        let usesTintedGlyph = { () -> Bool in
            if case .tinted = style, glyphEnabled,
               !TileFaceInk.usesPrimaryGlyph(environment.inkDefault, family: content.family, hasOwnTint: content.hasOwnTint) { return true }
            return false
        }()
        let restGlyphColor: UIColor
        // An authored icon colour (`sh.tile-ink@1`) replaces the grey on a face that is neither filled nor an error, enabled or not: it is a
        // colour the document chose, and an unavailable tile draws it at 50% as it draws the grey one (`glyphAlpha` below).
        if let authored = content.glyphTint, AuthoredTileInk.glyphTintApplies(to: style) { restGlyphColor = UIColor(authored.token) }
        else if groundRGB != nil { restGlyphColor = UIColor(rest.glyph) }
        else if usesTintedGlyph { restGlyphColor = tintGlyph }
        else { restGlyphColor = UIColor(rest.glyph) }

        let bandGlyphColor: UIColor
        if style.isFilledOrLit { bandGlyphColor = UIColor(band.glyph) }
        else if let authored = content.glyphTint, AuthoredTileInk.glyphTintApplies(to: style) { bandGlyphColor = UIColor(authored.token) }
        else if usesTintedGlyph { bandGlyphColor = tintGlyph }
        else { bandGlyphColor = UIColor(band.glyph) }

        let bandCoversTile = paint.band?.fraction == 1
        let bandSecondary = AuthoredTileInk.stateLineToken(style: style, softFillInk: content.softFillInk, plain: band.secondary)
        let faceInk = bandCoversTile ? band : rest
        let primary = UIColor(faceInk.primary)
        let secondary = UIColor(bandCoversTile ? bandSecondary : rest.secondary)
        let chevronColor = secondary.ukOpacity(0.8)
        let glyphAlpha: CGFloat = content.showsArc ? 0 : (content.isUnavailable || content.isDisabled ? 0.5 : 1)

        let wasSplit = splitInk
        splitInk = (paint.band.map { $0.fraction > 0 && $0.fraction < 1 } ?? false) && (rest.primary != band.primary || rest.secondary != bandSecondary || rest.glyph != band.glyph)
        let animatingSplitExit = levelOnly && window != nil && !UKDesign.reduceMotion && wasSplit && !splitInk
        if splitInk, bandClipView == nil { ensureBandInk(); updateTextAndGlyph() }
        if !wasSplit && splitInk {
            splitExitGeneration += 1
            isAnimatingSplitExit = false
            UIView.performWithoutAnimation { bandClipView?.isHidden = false; layoutBand() }
        } else if !splitInk && !animatingSplitExit {
            splitExitGeneration += 1
            isAnimatingSplitExit = false
            bandClipView?.isHidden = true
        }
        bandTitle?.textColor = UIColor(band.primary)
        bandSubtitle?.textColor = UIColor(bandSecondary)
        bandTitleTicker?.textColor = UIColor(band.primary)
        bandSubtitleTicker?.textColor = UIColor(bandSecondary)
        bandGlyph?.tintColor = bandGlyphColor
        bandGlyph?.alpha = glyphAlpha
        bandChevron?.tintColor = UIColor(bandSecondary).ukOpacity(0.8)

        let animate = animated && window != nil
        let applyInks = { [self] in
            titleLabel.textColor = primary
            subtitleLabel.textColor = secondary
            titleTicker?.textColor = primary
            subtitleTicker?.textColor = secondary
            glyphView.tintColor = bandCoversTile ? bandGlyphColor : restGlyphColor
            chevronView.tintColor = chevronColor
            glyphView.alpha = glyphAlpha
            updateGlyphArcColor(for: paint)
        }
        let work = { [self] in
            applyInks()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyPaint(paint)
            CATransaction.commit()
        }
        if animate && !levelOnly {
            // Ground, rim, ink and glyph cross-fade together (0.6 s, 0.2 s with Reduce Motion).
            UKMotion.stateFade("GlassTile", view: self, animated: true, work)
        } else if animatingSplitExit {
            splitExitGeneration += 1
            let generation = splitExitGeneration
            isAnimatingSplitExit = true
            let before = (bandLayer.frame, swipeGrabberLayer.frame, remainderClipView.frame, remainderContentView.frame, bandClipView?.frame, bandContentView?.frame)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyPaint(paint)
            CATransaction.commit()
            let afterBand = bandLayer.frame
            let afterGrabber = swipeGrabberLayer.frame
            let size = bounds.size
            let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
            let targetW: CGFloat = (paint.band?.fraction ?? 0) >= 1 ? size.width : 0
            let targetBandClip = CGRect(x: rtl ? size.width - targetW : 0, y: 0, width: targetW, height: size.height)
            let targetBandContent = CGRect(x: rtl ? -(size.width - targetW) : 0, y: 0, width: size.width, height: size.height)
            let targetRemClip = CGRect(x: rtl ? 0 : targetW, y: 0, width: size.width - targetW, height: size.height)
            let targetRemContent = CGRect(x: rtl ? 0 : -targetW, y: 0, width: size.width, height: size.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bandLayer.frame = before.0
            swipeGrabberLayer.frame = before.1
            CATransaction.commit()
            UIView.performWithoutAnimation {
                bandClipView?.isHidden = false
                remainderClipView.frame = before.2
                remainderContentView.frame = before.3
                if let beforeClip = before.4 { bandClipView?.frame = beforeClip }
                if let beforeContent = before.5 { bandContentView?.frame = beforeContent }
            }
            UKMotion.quick {
                bandLayer.frame = afterBand
                swipeGrabberLayer.frame = afterGrabber
            }
            UIView.animate(withDuration: UKMotion.quickDuration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.remainderClipView.frame = targetRemClip
                self.remainderContentView.frame = targetRemContent
                self.bandClipView?.frame = targetBandClip
                self.bandContentView?.frame = targetBandContent
            } completion: { _ in
                guard self.splitExitGeneration == generation, !self.splitInk else { return }
                self.isAnimatingSplitExit = false
                self.bandClipView?.isHidden = true
                self.remainderClipView.frame = self.bounds
                self.remainderContentView.frame = self.bounds
                applyInks()
            }
        } else if levelOnly && window != nil {
            let before = (bandLayer.frame, swipeGrabberLayer.frame, remainderClipView.frame, remainderContentView.frame, bandClipView?.frame, bandContentView?.frame)
            work()
            let after = (bandLayer.frame, swipeGrabberLayer.frame, remainderClipView.frame, remainderContentView.frame, bandClipView?.frame, bandContentView?.frame)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bandLayer.frame = before.0
            swipeGrabberLayer.frame = before.1
            CATransaction.commit()
            UIView.performWithoutAnimation {
                remainderClipView.frame = before.2
                remainderContentView.frame = before.3
                if let beforeClip = before.4 { bandClipView?.frame = beforeClip }
                if let beforeContent = before.5 { bandContentView?.frame = beforeContent }
            }
            UKMotion.quick {
                bandLayer.frame = after.0
                swipeGrabberLayer.frame = after.1
            }
            if UKDesign.reduceMotion {
                remainderClipView.frame = after.2
                remainderContentView.frame = after.3
                if let afterClip = after.4 { bandClipView?.frame = afterClip }
                if let afterContent = after.5 { bandContentView?.frame = afterContent }
            } else {
                UIView.animate(withDuration: UKMotion.quickDuration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    self.remainderClipView.frame = after.2
                    self.remainderContentView.frame = after.3
                    if let afterClip = after.4 { self.bandClipView?.frame = afterClip }
                    if let afterContent = after.5 { self.bandContentView?.frame = afterContent }
                }
            }
        } else {
            work()
        }
        setNeedsLayout()
        invalidateIntrinsicContentSize()
    }

    private func ensureBandInk() {
        guard bandClipView == nil else { return }
        let clip = UIView(), host = UIView()
        clip.clipsToBounds = true
        clip.isUserInteractionEnabled = false
        clip.isAccessibilityElement = false
        clip.accessibilityElementsHidden = true
        host.isUserInteractionEnabled = false
        host.isAccessibilityElement = false
        host.accessibilityElementsHidden = true
        clip.addSubview(host)
        addSubview(clip)
        bandClipView = clip
        bandContentView = host
        let glyph = UIImageView(), title = UILabel(), subtitle = UILabel(), chevron = UIImageView()
        glyph.contentMode = .center
        chevron.contentMode = .center
        for label in [title, subtitle] { label.numberOfLines = 0; label.lineBreakMode = .byWordWrapping; label.isAccessibilityElement = false }
        for view in [glyph, title, subtitle, chevron] as [UIView] { view.isAccessibilityElement = false; host.addSubview(view) }
        bandGlyph = glyph; bandTitle = title; bandSubtitle = subtitle; bandChevron = chevron
        if let heldEffect, !UKDesign.animationsPaused, !UKDesign.reduceMotion, !content.showsArc, window != nil {
            applySymbolEffect(heldEffect, once: false, to: glyph)
        }
    }

    /// Sets the labels' fonts and text, the glyph and the pending bar: everything that decides the face's size.
    private func updateTextAndGlyph(symbolTransition: Bool = false) {
        let content = content
        let style = style
        let fit = content.textFit
        titleLabel.font = UKFont.tileTitle(traits)
        subtitleLabel.font = UKFont.preferred(.footnote, monospacedDigit: true, traits: traits)
        titleLabel.text = content.title
        bandTitle?.font = titleLabel.font
        bandSubtitle?.font = subtitleLabel.font
        bandTitle?.text = content.title
        let showsPending = content.subtitle != nil && environment.valuesPending
        subtitleLabel.text = showsPending ? nil : content.subtitle
        bandSubtitle?.text = subtitleLabel.text
        pendingBar.isHidden = !showsPending
        switch fit {
        case .natural:
            // Wraps to as many lines as it needs; a single-line subtitle shrinks a little before it truncates.
            titleLabel.numberOfLines = 0
            titleLabel.lineBreakMode = .byWordWrapping
            subtitleLabel.numberOfLines = environment.singleLineSubtitle ? 1 : 0
            subtitleLabel.adjustsFontSizeToFitWidth = environment.singleLineSubtitle
            subtitleLabel.minimumScaleFactor = environment.singleLineSubtitle ? 0.85 : 0
            subtitleLabel.lineBreakMode = .byWordWrapping
        case .oneLine, .ticker:
            // One line: the grid widened the tile to fit it.
            titleLabel.numberOfLines = 1
            titleLabel.lineBreakMode = .byTruncatingTail
            subtitleLabel.numberOfLines = 1
            subtitleLabel.adjustsFontSizeToFitWidth = false
            subtitleLabel.minimumScaleFactor = 0
            subtitleLabel.lineBreakMode = .byTruncatingTail
        }
        subtitleLabel.baselineAdjustment = .alignCenters
        titleLabel.isHidden = fit == .ticker
        subtitleLabel.isHidden = content.subtitle == nil || showsPending || fit == .ticker
        bandTitle?.isHidden = titleLabel.isHidden
        bandSubtitle?.isHidden = subtitleLabel.isHidden
        updateTickers(showsPending: showsPending)

        let isRow = layoutKind == .row
        glyphView.isHidden = content.hidesGlyph
        bandGlyph?.isHidden = content.hidesGlyph
        let image = UKFont.symbol(content.symbol, style: isRow ? .title2 : .title3, filled: content.isActive || style.isColored, traits: traits)
        if symbolTransition, window != nil, !UKDesign.reduceMotion, let image {
            glyphView.setSymbolImage(image, contentTransition: .replace)
        } else {
            glyphView.image = image
        }
        bandGlyph?.image = image
        chevronView.image = UKFont.symbol("chevron.right", style: .footnote, weight: .semibold, traits: traits)
        chevronView.isHidden = !content.showsChevron
        bandChevron?.image = chevronView.image
        bandChevron?.isHidden = chevronView.isHidden
    }

    /// Makes, feeds and hides the scrolling text: the title and state line of a tile the grid could not widen (`TileTextFit.ticker`),
    /// which wrap instead at accessibility sizes and under Reduce Motion (the ticker's own rule).
    private func updateTickers(showsPending: Bool) {
        guard content.textFit == .ticker else {
            titleTicker?.isHidden = true
            subtitleTicker?.isHidden = true
            bandTitleTicker?.isHidden = true
            bandSubtitleTicker?.isHidden = true
            return
        }
        let wraps = traits.ukIsAccessibilitySize
        if titleTicker == nil {
            let ticker = UKTickerLabel(content.title, textStyle: .subheadline, weight: .bold, wraps: wraps)
            ticker.textColor = titleLabel.textColor
            remainderContentView.addSubview(ticker)
            titleTicker = ticker
        }
        if subtitleTicker == nil {
            let ticker = UKTickerLabel(content.subtitle ?? "", textStyle: .footnote, wraps: wraps)
            ticker.monospacedDigit = true
            ticker.textColor = subtitleLabel.textColor
            remainderContentView.addSubview(ticker)
            subtitleTicker = ticker
        }
        titleTicker?.text = content.title
        titleTicker?.wraps = wraps
        titleTicker?.probe = content.probeIdentifier.map { "\($0).title.ticker" }
        titleTicker?.isHidden = false
        subtitleTicker?.text = content.subtitle ?? ""
        subtitleTicker?.wraps = wraps
        subtitleTicker?.probe = content.probeIdentifier.map { "\($0).subtitle.ticker" }
        subtitleTicker?.isHidden = content.subtitle == nil || showsPending
        if let host = bandContentView {
            if bandTitleTicker == nil {
                let ticker = UKTickerLabel(content.title, textStyle: .subheadline, weight: .bold, wraps: wraps)
                ticker.isMirror = true
                ticker.isAccessibilityElement = false
                host.addSubview(ticker)
                bandTitleTicker = ticker
            }
            if bandSubtitleTicker == nil {
                let ticker = UKTickerLabel(content.subtitle ?? "", textStyle: .footnote, wraps: wraps)
                ticker.monospacedDigit = true
                ticker.isMirror = true
                ticker.isAccessibilityElement = false
                host.addSubview(ticker)
                bandSubtitleTicker = ticker
            }
            bandTitleTicker?.text = content.title
            bandTitleTicker?.wraps = wraps
            bandTitleTicker?.isHidden = false
            bandSubtitleTicker?.text = content.subtitle ?? ""
            bandSubtitleTicker?.wraps = wraps
            bandSubtitleTicker?.isHidden = subtitleTicker?.isHidden == true
            titleTicker?.mirror = bandTitleTicker
            subtitleTicker?.mirror = bandSubtitleTicker
        }
    }

    /// The height a face with `content` takes `width` wide, for a grid that measures every tile with one prototype. Touches only
    /// text and glyph, never the layers.
    func measuredHeight(content: UKTileFaceContent, environment: UKTileEnvironment, width: CGFloat, traits: UITraitCollection) -> CGFloat {
        measureTraits = traits
        self.content = content
        self.environment = environment
        updateTextAndGlyph()
        return frames(width: width, height: nil).size.height
    }

    private func applyPaint(_ new: UKTilePaint) {
        paint = new
        func cg(_ color: UIColor) -> CGColor { color.resolvedColor(with: traits).cgColor }
        if let bottom = new.ground.bottom {
            groundGradient.colors = [cg(new.ground.top), cg(bottom)]
            groundGradient.isHidden = false
            groundLayer.isHidden = true
        } else {
            groundLayer.backgroundColor = cg(new.ground.top)
            groundLayer.isHidden = false
            groundGradient.isHidden = true
        }
        if let band = new.band {
            bandLayer.colors = [cg(band.fill.top), cg(band.fill.bottom ?? band.fill.top)]
            bandLayer.isHidden = false
        } else {
            bandLayer.isHidden = true
        }
        layoutBand()
        layoutSwipeGrabber()
        updateFinishImage(force: true)
    }

    /// Places the band and shade for the current level. The ornaments clip to the tile's rounded shape only when partial: a full
    /// band takes the tile's corners itself, which costs no offscreen pass.
    private func layoutBand() {
        let size = bounds.size
        ornamentClip.frame = CGRect(origin: .zero, size: size)
        let partial = paint?.band.map { $0.fraction < 1 } ?? false
        ornamentClip.masksToBounds = partial
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let scale = window?.screen.scale ?? traits.displayScale
        let pixels = scale > 0 ? scale : 1
        let width = ((size.width * (paint?.band?.fraction ?? 0)) * pixels).rounded() / pixels
        if paint?.band != nil, !bandLayer.isHidden {
            bandLayer.frame = CGRect(x: rtl ? size.width - width : 0, y: 0, width: width, height: size.height)
            bandLayer.cornerRadius = partial ? 0 : HassTokens.Radius.tile
            bandLayer.cornerCurve = .continuous
        }
        if splitInk {
            bandClipView?.frame = CGRect(x: rtl ? size.width - width : 0, y: 0, width: width, height: size.height)
            bandContentView?.frame = CGRect(x: rtl ? -(size.width - width) : 0, y: 0, width: size.width, height: size.height)
            remainderClipView.frame = CGRect(x: rtl ? 0 : width, y: 0, width: size.width - width, height: size.height)
            remainderContentView.frame = CGRect(x: rtl ? 0 : -width, y: 0, width: size.width, height: size.height)
        } else if !isAnimatingSplitExit {
            remainderClipView.frame = bounds
            remainderContentView.frame = bounds
        }
        updateGlyphArcColor()
    }

    private func updateGlyphArcColor(for activePaint: UKTilePaint? = nil) {
        let currentPaint = activePaint ?? paint
        let fraction = currentPaint?.band?.fraction ?? 0
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let inBand: Bool
        if fraction >= 1 {
            inBand = true
        } else if fraction > 0, bounds.width > 0 {
            let x = glyphArc.frame.width > 0 ? glyphArc.frame.midX : glyphView.frame.midX
            let logicalX = rtl ? bounds.width - x : x
            inBand = logicalX < bounds.width * fraction
        } else {
            inBand = false
        }
        glyphArc.color = UIColor((inBand ? bandInks : restInks).primary)
    }

    private func layoutSwipeGrabber() {
        let shown = content.showsSwipeGrabber && !content.isUnavailable && !content.isDisabled && style != .error
        swipeGrabberLayer.isHidden = !shown
        guard shown else { return }
        let pad = HassTokens.Spacing.m
        let chevronReserve = content.showsChevron ? GlassTileFace.chevronReserve : 0
        let edgeInset: CGFloat = 6, bandInset: CGFloat = 4, grabberWidth: CGFloat = 4
        let usableHeight = max(0, bounds.height - content.bottomInset)
        let grabberHeight = min(24, max(14, usableHeight - 2 * pad))
        let minX = edgeInset
        let maxX: CGFloat
        if content.trailingInset > 0 || content.showsChevron {
            let trailingControlStart = bounds.width - pad - chevronReserve - max(0, content.trailingInset - HassTokens.Spacing.s)
            maxX = trailingControlStart - edgeInset - grabberWidth
        } else {
            maxX = bounds.width - edgeInset - grabberWidth
        }
        guard maxX >= minX, usableHeight >= 14 else { swipeGrabberLayer.isHidden = true; return }
        let level = min(1, max(0, effectiveLevel ?? 0))
        let rawX = bounds.width * level - grabberWidth - bandInset
        let logicalX = min(maxX, max(minX, rawX))
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let scale = window?.screen.scale ?? traits.displayScale
        let alignedScale = scale > 0 ? scale : 1
        let grabberX = (rtl ? bounds.width - logicalX - grabberWidth : logicalX) * alignedScale
        let grabberY = (usableHeight - grabberHeight) / 2 * alignedScale
        swipeGrabberLayer.frame = CGRect(x: grabberX.rounded() / alignedScale, y: grabberY.rounded() / alignedScale,
                                          width: grabberWidth, height: grabberHeight)
        let inBand = paint?.band.map { $0.fraction > 0 && (rtl ? bounds.width - (swipeGrabberLayer.frame.midX) : swipeGrabberLayer.frame.midX) < bounds.width * $0.fraction } ?? false
        let ink = inBand ? bandInks.primary : restInks.primary
        let alpha: CGFloat
        if traits.accessibilityContrast == .high { alpha = content.isSwiping ? 1 : 0.95 }
        else { alpha = content.isSwiping ? 0.85 : 0.62 }
        swipeGrabberLayer.backgroundColor = UIColor(ink).resolvedColor(with: traits).withAlphaComponent(alpha).cgColor
    }

    private func updateFinishImage(force: Bool = false) {
        guard let paint else { return }
        let size = bounds.size
        guard force || size != lastFinishSize else { return }
        lastFinishSize = size
        let scale = window?.screen.scale ?? traits.displayScale
        finishLayer.contentsScale = scale
        if UKPerfSwitches.isOff(.ukTileFinish) { finishLayer.contents = nil; return }
        finishLayer.contents = UKTileFinishImage.image(size: size, scale: scale > 0 ? scale : UIScreen.main.scale,
                                                       radius: HassTokens.Radius.tile, paint: paint)?.cgImage
    }

    /// Where the state line is drawn, in the face's coordinates (the tile exposes it as a static text, as SwiftUI's text children are).
    var subtitleFrame: CGRect { subtitleLabel.isHidden ? (subtitleTicker?.frame ?? .zero) : subtitleLabel.frame }

    // MARK: Layout

    private struct Frames {
        var size: CGSize
        var glyph: CGRect
        var title: CGRect
        var subtitle: CGRect
        var pending: CGRect
        var chevron: CGRect
    }

    private func measure(_ label: UILabel, width: CGFloat) -> CGFloat {
        guard label.text?.isEmpty == false else { return 0 }
        if label.numberOfLines == 1 { return ceil(label.font.lineHeight) }
        return ceil(label.sizeThatFits(CGSize(width: max(width, 1), height: CGFloat.greatestFiniteMagnitude)).height)
    }

    private func measure(_ ticker: UKTickerLabel?, width: CGFloat) -> CGFloat {
        guard let ticker, !ticker.isHidden else { return 0 }
        return ceil(ticker.sizeThatFits(CGSize(width: max(width, 1), height: 0)).height)
    }

    /// All the frames for a face `width` wide; its height is the natural one, or `height` (a cell stretching it) when larger.
    private func frames(width: CGFloat, height: CGFloat?) -> Frames {
        let pad = HassTokens.Spacing.m
        let verticalPad = pad
        let layout = layoutKind
        let content = content
        let chevronReserve = content.showsChevron ? GlassTileFace.chevronReserve : 0
        let hasTrailingDisc = content.trailingInset > 0
        let grabberReserve: CGFloat = !content.showsSwipeGrabber || (!hasTrailingDisc && !content.showsChevron) ? 0 : (hasTrailingDisc ? 6 : 14)
        let contentWidth = max(0, width - 2 * pad - chevronReserve - content.trailingInset - grabberReserve)
        let hidesGlyph = content.hidesGlyph
        let glyphSize = glyphView.image?.size ?? .zero
        let glyphHeight = hidesGlyph ? 0 : glyphSize.height
        let rowGlyphWidth = GlassTileFace.rowGlyphWidth
        let isRow = layout == .row
        let glyphColumn = isRow && !hidesGlyph ? rowGlyphWidth + HassTokens.Spacing.m : 0
        let textWidth = max(0, contentWidth - glyphColumn)
        let textSpacing: CGFloat = layout == .stackedTop ? HassTokens.Spacing.s : 2

        let ticks = content.textFit == .ticker
        let titleHeight = ticks ? measure(titleTicker, width: textWidth) : measure(titleLabel, width: textWidth)
        let hasSubtitle = content.subtitle != nil
        let pendingSize = pendingBar.isHidden ? CGSize.zero : pendingBar.sizeThatFits(.zero)
        let subtitleHeight = !pendingBar.isHidden ? pendingSize.height : (ticks ? measure(subtitleTicker, width: textWidth) : measure(subtitleLabel, width: textWidth))
        let textHeight = titleHeight + (hasSubtitle ? textSpacing + subtitleHeight : 0)

        // With no glyph the stack has only the text (the spacer of an anchored-bottom tile still keeps its minimum gap).
        let natural: CGFloat
        switch layout {
        case .row: natural = max(glyphHeight, textHeight)
        case .anchoredBottom: natural = glyphHeight + TileMetrics.glyphGap + textHeight
        case .centeredStack: natural = hidesGlyph ? textHeight : glyphHeight + HassTokens.Spacing.xs + textHeight
        case .stackedTop: natural = hidesGlyph ? textHeight : glyphHeight + HassTokens.Spacing.s + textHeight
        }
        let minContent = TileMetrics.minContentHeight(
            layout: layout, titleLines: environment.titleLines,
            glyphHeight: UKFont.scaled(TileMetrics.glyphHeight, relativeTo: .title3, traits: traits),
            titleLineHeight: UKFont.scaled(TileMetrics.titleLineHeight, relativeTo: .subheadline, traits: traits))
        let naturalFrame = max(natural + content.bottomInset, minContent)
        let totalHeight = max(naturalFrame + 2 * verticalPad, height ?? 0)
        let frameHeight = totalHeight - 2 * verticalPad

        // Where the block of glyph and text starts, for the arrangements that centre it.
        let centred = verticalPad + (frameHeight - natural - content.bottomInset) / 2
        var glyphY = verticalPad, textY = verticalPad
        switch layout {
        case .row:
            glyphY = centred + (natural - glyphHeight) / 2
            textY = centred + (natural - textHeight) / 2
        case .anchoredBottom:
            glyphY = verticalPad
            textY = verticalPad + (frameHeight - content.bottomInset) - textHeight
        case .centeredStack:
            glyphY = centred
            textY = centred + (hidesGlyph ? 0 : glyphHeight + HassTokens.Spacing.xs)
        case .stackedTop:
            glyphY = verticalPad
            textY = pad + (hidesGlyph ? 0 : glyphHeight + HassTokens.Spacing.s)
        }
        let glyphX = pad
        let textX = pad + glyphColumn
        let glyphWidth = isRow ? rowGlyphWidth : max(glyphSize.width, 1)
        let chevronSize = chevronView.image?.size ?? .zero
        return Frames(
            size: CGSize(width: width, height: totalHeight),
            glyph: CGRect(x: glyphX, y: glyphY, width: isRow ? glyphWidth : glyphSize.width, height: glyphHeight),
            title: CGRect(x: textX, y: textY, width: textWidth, height: titleHeight),
            subtitle: CGRect(x: textX, y: textY + titleHeight + textSpacing, width: textWidth, height: subtitleHeight),
            pending: CGRect(x: textX, y: textY + titleHeight + textSpacing, width: pendingSize.width, height: pendingSize.height),
            chevron: CGRect(x: width - pad - chevronSize.width, y: (totalHeight - chevronSize.height) / 2, width: chevronSize.width, height: chevronSize.height))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        frames(width: size.width, height: nil).size
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: frames(width: bounds.width > 0 ? bounds.width : 170, height: nil).size.height) }

    /// The natural height at `width` (a grid measures with this).
    func height(forWidth width: CGFloat) -> CGFloat { frames(width: width, height: nil).size.height }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = frames(width: bounds.width, height: bounds.height)
        let mirror = effectiveUserInterfaceLayoutDirection == .rightToLeft
        func place(_ view: UIView, _ rect: CGRect) {
            view.frame = mirror ? CGRect(x: bounds.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect
        }
        place(glyphView, frames.glyph)
        glyphArc.scaleOverride = UKFont.scaled(1, relativeTo: layoutKind == .row ? .title2 : .title3, traits: traits)
        let arc = glyphArc.sizeThatFits(.zero)
        glyphArc.frame = CGRect(x: glyphView.frame.midX - arc.width / 2, y: glyphView.frame.midY - arc.height / 2, width: arc.width, height: arc.height)
        if content.showsArc, glyphArc.superview !== self { addSubview(glyphArc) }
        else if !content.showsArc, glyphArc.superview !== remainderContentView { remainderContentView.addSubview(glyphArc) }
        updateGlyphArcColor()
        place(titleLabel, frames.title)
        place(subtitleLabel, frames.subtitle)
        if let titleTicker { place(titleTicker, frames.title) }
        if let subtitleTicker { place(subtitleTicker, frames.subtitle) }
        place(pendingBar, frames.pending)
        if !pendingBar.isHidden, pendingBar.superview !== self { addSubview(pendingBar) }
        else if pendingBar.isHidden, pendingBar.superview !== remainderContentView { remainderContentView.addSubview(pendingBar) }
        place(chevronView, frames.chevron)
        if let bandGlyph { place(bandGlyph, frames.glyph) }
        if let bandTitle { place(bandTitle, frames.title) }
        if let bandSubtitle { place(bandSubtitle, frames.subtitle) }
        if let bandChevron { place(bandChevron, frames.chevron) }
        if let bandTitleTicker { place(bandTitleTicker, frames.title) }
        if let bandSubtitleTicker { place(bandSubtitleTicker, frames.subtitle) }
        let isRTL = mirror
        titleLabel.textAlignment = isRTL ? .right : .left
        subtitleLabel.textAlignment = isRTL ? .right : .left
        bandTitle?.textAlignment = titleLabel.textAlignment
        bandSubtitle?.textAlignment = subtitleLabel.textAlignment
        bandTitle?.numberOfLines = titleLabel.numberOfLines
        bandTitle?.lineBreakMode = titleLabel.lineBreakMode
        bandSubtitle?.numberOfLines = subtitleLabel.numberOfLines
        bandSubtitle?.lineBreakMode = subtitleLabel.lineBreakMode
        bandSubtitle?.adjustsFontSizeToFitWidth = subtitleLabel.adjustsFontSizeToFitWidth
        bandSubtitle?.minimumScaleFactor = subtitleLabel.minimumScaleFactor
        titleTicker?.textAlignment = titleLabel.textAlignment
        subtitleTicker?.textAlignment = subtitleLabel.textAlignment
        bandTitleTicker?.textAlignment = titleLabel.textAlignment
        bandSubtitleTicker?.textAlignment = subtitleLabel.textAlignment
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [groundLayer, groundGradient, finishLayer] { layer.frame = bounds }
        layoutBand()
        layoutSwipeGrabber()
        updateFinishImage()
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { updateFinishImage(force: true) }
    }
}
#endif
