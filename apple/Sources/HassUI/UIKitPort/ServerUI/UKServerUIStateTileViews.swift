#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - The state-styled tile over an authored style

/// Binds a `state-tile` node (`sh.state-style@1`): the style the tile resolves to decides the four layers, and a tap runs the
/// state's action as an authored `call-service` through the renderer's one call path.
///
/// A gap at run time degrades the tile and never rejects the layout: an unavailable style or capability draws the unknown look,
/// and a glyph this OS does not draw falls back to the node's own icon.
@MainActor
enum UKServerUIStateTileViews {
    typealias D = ServerUICompositionDocument

    /// The style a tile shows, the entity's state and the resolved look, for the bind below and for tests.
    struct Face {
        var model: UKGlassTileModel
        var spec: TileActionSpec?
        var discSpecs: [String: TileActionSpec] = [:]
        /// The screen hides its values and the style has a word for that, so the line the tile authors stays unread.
        var hidesAuthoredLine = false
        var styleGlyph = false
    }

    /// The face for `tile` now.
    /// - Parameters:
    ///   - library: The document's style library.
    ///   - capability: Whether this device negotiated the capability.
    ///   - state: The entity's live state.
    ///   - request: Where the request stands, the screen's privacy and the first load.
    ///   - shown: The state a call put on the entity until Home Assistant's own arrives (`StateRequest.pendingStates`); the look follows it
    ///     while the disc and the words of a call in flight still follow the live state.
    ///   - hidden: Whether the screen redacts its values, which shows the style's hidden words.
    ///   - sending: Whether the call is on the wire, which is when the pending words show; defaults to `request.isInFlight`.
    static func face(for tile: D.StateTile, binding: ServerUIStateTileBinding, library: ServerUIStateStyleLibrary?, capability: Bool, state: EntityState?,
                     request: UKStateTileLooks.Request, shown: String? = nil, sending: Bool? = nil, hidden: Bool = false) -> Face {
        let entityId = binding.entityId
        guard let style = binding.resolve(in: library, capability: capability) else {
            // No authored style is available: the tile is unavailable, with the node's own icon.
            var look = StateTileLook(icon: tile.icon.drawn, colour: .init(.unknown, active: false), text: "Unavailable", hasAction: false)
            look.indicator = .none
            var model = UKGlassTileModel(title: tile.node.title, subtitle: look.text, symbol: look.icon, family: .neutral, isActive: false,
                                         isUnavailable: true, kind: .state, identifier: tile.node.id)
            model.look = look
            UKServerUITileInk.apply(tile.ink, fillInk: nil, to: &model)
            UKServerUITileInk.apply(tile.ground, to: &model)
            return Face(model: model, spec: nil)
        }
        // A screen that hides its values, or a tile that has none yet, reads as the unknown state; a call on its way shows the state
        // it asked for, and the words of the call still follow the state the entity is in. An entity that cannot be read says which way.
        let unreadable = hidden || state?.isUnavailable != true ? nil : state
        let shownState = request.isUnknown ? unreadable : state?.showing(shown)
        let resolution = style.resolve(shownState, entityId: entityId)
        var spec = style.spec(for: shownState, entityId: entityId, requestInFlight: request.isInFlight)
        let callSpec = shown == nil ? spec : style.spec(for: state, entityId: entityId, requestInFlight: request.isInFlight)
        // An authored action symbol this OS cannot draw degrades to the fallback glyph; the call it runs is untouched.
        if let drawn = spec.map({ ServerUISymbolFallback.resolve($0.symbol) }) { spec?.symbol = drawn }
        // A state that gives no glyph, or one this OS does not draw, keeps the tile's own icon.
        let glyph = resolution.hasGlyph && UKServerUIPreflight.facts.drawsSymbol(resolution.glyph) ? resolution.glyph : tile.icon.drawn
        let leading = tile.glyphPlacement == .leading ? (resolution.leadingGlyph.flatMap {
            UKServerUIPreflight.facts.drawsSymbol($0) ? $0 : nil
        } ?? tile.icon.drawn) : glyph
        var words = resolution.words
        if hidden, let hiddenWords = style.hiddenWords { words = hiddenWords }
        else if request.isUnknown {}
        else if request.failed { words = style.request?.errorWords ?? "Error" }
        else if sending ?? request.isInFlight, let service = callSpec?.call?.service, let pending = style.request?.pendingWords[service] { words = pending }
        let look = UKStateTileLooks.look(resolution, request: request, icon: glyph, text: words, isActive: resolution.isActive,
                                         hasDisc: spec != nil)
        let isUnknown = request.isUnknown || look.stateClass == .unknown
        let hasDisc = spec != nil && !isUnknown
        let authoredDiscs = !tile.parts.discs.isEmpty
        // Authored discs own the trailing strip; only explicit leading placement adds the style's own disc beside them.
        let showsStyleDisc = !authoredDiscs || tile.glyphPlacement == .leading
        var model: UKGlassTileModel
        if hasDisc {
            model = UKGlassTileModel(title: tile.node.title, subtitle: words, symbol: leading, family: .neutral,
                                     isActive: resolution.isActive, isUnavailable: isUnknown,
                                     isError: look.stateClass == .error,
                                     behavior: tile.action == nil ? .perform(style.actionId) : .navigate,
                                     actions: showsStyleDisc ? spec.map { [$0].items } ?? [] : [], identifier: tile.node.id)
        } else if tile.action != nil {
            model = UKGlassTileModel(title: tile.node.title, subtitle: words, symbol: leading, family: .neutral,
                                     isActive: resolution.isActive, isUnavailable: isUnknown,
                                     isError: look.stateClass == .error, behavior: .navigate, identifier: tile.node.id)
        } else {
            model = UKGlassTileModel(title: tile.node.title, subtitle: words, symbol: leading, family: .neutral,
                                     isActive: resolution.isActive, isUnavailable: isUnknown,
                                     isError: look.stateClass == .error, kind: .state, identifier: tile.node.id)
        }
        model.fillRGB = resolution.fill
        model.fillDarkRGB = resolution.fillDark
        model.keepsLeadingGlyph = tile.glyphPlacement == .leading || (authoredDiscs && tile.parts.bodyDiscId == nil)
        if let swipe = tile.swipe {
            model.stateCandidates.append(swipe.format(swipe.range.max))
            if let zero = swipe.zeroWord { model.stateCandidates.append(zero) }
        }
        model.stateCandidates += style.rules.compactMap(\.words) + style.rules.flatMap(\.states).map { StateStyle.title($0) }
            + (style.request.map { Array($0.pendingWords.values) + [$0.errorWords] } ?? []) + ["Unavailable"]
        model.look = look
        model.isWarning = resolution.stateClass == .warning && !isUnknown && !request.failed && !request.isInFlight
        UKServerUITileInk.apply(tile.ink, fillInk: resolution.fillInk, to: &model)
        UKServerUITileInk.apply(tile.ground, to: &model)
        // The state's own icon colour (`sh.state-style-glyph-tint@1`) beats the tile's static tint; it draws on the same faces (`AuthoredTileInk`).
        if let tint = resolution.glyphTint { model.glyphTint = AppearanceFill(light: tint, dark: resolution.glyphTintDark ?? tint) }
        return Face(model: model, spec: spec, hidesAuthoredLine: hidden && style.hiddenWords != nil, styleGlyph: resolution.glyphTint != nil)
    }

    static func bind(_ tile: D.StateTile, entry: UKServerUINode, page: UKServerUIPage, renderer: UKServerUIRenderer,
                     feedbackSources: Set<String>) {
        if case let .wakeFace(sourceId, feedback) = tile.binding {
            guard let view = entry.view as? UKServerUIStateTileWithFeedback else { return }
            guard case .wake(let wake)? = renderer.bindings.bedroom(sourceId), let destination = tile.action else {
                view.showMissing(feedback.label + ": " + feedback.unavailableText)
                renderer.onError(.init(code: .unavailableSource, pointer: "/document/dataSources"))
                return
            }
            let sharedFeedback = feedbackSources.contains(sourceId)
            let open: () -> Void = { [weak view, weak page, weak renderer] in
                guard let view, let page else { return }
                renderer?.activate(destination, from: page, source: view)
            }
            entry.bag.observe { [weak view, weak page] in
                guard let view, let page else { return }
                let model = UKServerUIBedroomProvider.tileFace(wake, symbol: tile.icon.drawn)
                let message = sharedFeedback ? nil : wake.error ?? (wake.live.available ? nil : feedback.unavailableText)
                view.apply(model, message: message, context: page.context, action: open)
            }
            return
        }
        guard let view = entry.view as? UKGlassTileView else { return }
        bindEntityOrBed(tile, view: view, bag: entry.bag, page: page, renderer: renderer, node: entry)
    }

    private static func bindEntityOrBed(_ tile: D.StateTile, view: UKGlassTileView, bag: UKObservationBag, page: UKServerUIPage,
                                        renderer: UKServerUIRenderer, node: UKServerUINode? = nil) {
        var first = true
        var lastCountdownSize = CGSize.zero
        /// The in-flight phase the last `configure` that ran drew — the drag's hold (C8) defers models, but a phase change
        /// since this is drawn now (see the hold below).
        var drawnInFlight = false
        let memories = node?.textMemories ?? UKServerUITextMemories()  // the subtitle's last answer (`sh.text-keep@1`)
        var shownGround: ServerUITileGround?
        let swipe = UKServerUITileSwipeBinding(tile: tile, view: view, page: page, renderer: renderer)
        bag.observe { [weak view, weak page, weak renderer] in
            guard let view, let page, let renderer else { return }
            let hidden = ScreenshotPrivacy.isRedacting
            let loading = page.context.valuesPending
            let busy = renderer.callRunner.isBusy(node: tile.node.id)
            let failed = renderer.callRunner.isFailed(node: tile.node.id)
            let allowed = renderer.isEnabled(node: tile.node)
            let unavailable: Bool
            let isProjected: Bool
            var face: Face
            var inFlightNow = false
            var countdownSizing: String?
            switch tile.binding {
            case .stateStyle(let style):
                isProjected = false
                let state = page.context.store.entity(style.entityId).state
                let entityUnavailable = state?.isUnavailable != false
                if let state { renderer.callRunner.live(style.entityId, ["state"], .string(state.state)) }
                inFlightNow = busy && renderer.callRunner.isPending(entityID: style.entityId, node: tile.node.id)
                face = Self.face(for: tile, binding: style, library: renderer.publication.document.stateStyles,
                                 capability: renderer.stateStylesEnabled, state: state,
                                 request: .init(isInFlight: inFlightNow, failed: !hidden && failed, isUnknown: hidden || loading || entityUnavailable),
                                 shown: busy ? renderer.callRunner.pendingState(style.entityId) : nil,
                                 sending: renderer.callRunner.isSending(node: tile.node.id), hidden: hidden)
                unavailable = entityUnavailable || face.model.isUnavailable
            case .bedSideFace(let sourceId):
                isProjected = true
                let bed: BedSideController?
                if !hidden, !loading, case .bed(let controller)? = renderer.bindings.bedroom(sourceId) { bed = controller }
                else { bed = nil }
                unavailable = bed?.sideAvailable != true
                let projected = bed.map { UKServerUIBedroomProvider.tileFace($0, isAvailable: !unavailable) }
                var model = UKGlassTileModel(title: tile.node.title, symbol: tile.icon.drawn, family: projected?.family ?? .neutral,
                                             isActive: projected?.isActive ?? false, isUnavailable: unavailable,
                                             kind: .state, identifier: tile.node.id)
                model.navigationEnabled = allowed && bed?.tileBodyAvailable == true
                UKServerUITileInk.apply(tile.ink, fillInk: nil, to: &model)
                UKServerUITileInk.apply(tile.ground, to: &model)
                face = Face(model: model, spec: nil)
                if case .read(let read, _, _)? = tile.parts.subtitle, read.sourceId == sourceId, read.path == ["stateText"],
                   tile.node.visibleWhen?.isShown(renderer.reader(), previous: node?.shown) != false {
                    countdownSizing = bed?.tileCountdownSizingText()
                }
            case .wakeFace:
                assertionFailure("Wake projections have a separate feedback host")
                return
            }
            let ground = tile.ground.resolved(in: renderer.reader(), keeping: shownGround)
            shownGround = ground
            UKServerUITileInk.apply(ground, to: &face.model)
            if !face.styleGlyph { UKServerUITileInk.apply(tile.ink, fillInk: nil, to: &face.model, reader: renderer.reader()) }
            if let artwork = tile.artwork, !hidden {
                let url: URL?
                let local: Bool
                switch artwork.source {
                case .asset(let id): url = page.stagedAssetURL(id); local = true
                case .staticPath(let path):
                    url = page.context.connection.flatMap { $0.server }.flatMap { ServerUIStaticArtworkURL.make(server: $0, path: path) }; local = false
                case .request(let reference):
                    let values = reference.params.mapValues { $0.evaluate(renderer.reader()).json }
                    let params = values.compactMapValues { $0 }
                    url = params.count == values.count ? page.context.connection.flatMap { $0.server } .flatMap { ServerUIHttpImageURL.make(server: $0, requestId: reference.requestId, params: params) } : nil
                    local = false
                case .entityPictureOperand(let operand):
                    let id = operand.evaluate(renderer.reader()).json?.string
                    let picture = id.flatMap { page.context.store.entity($0).state?.attributes["entity_picture"]?.string }
                    url = id.flatMap { id in page.context.connection.flatMap { $0.server } .flatMap { ServerUIEntityPictureURL.make(server: $0, entity: id, attribute: picture) } }; local = false
                case .entityPicture(let sourceID):
                    let id = renderer.bindings.entityID(for: sourceID).value
                    let picture = id.flatMap { page.context.store.entity($0).state?.attributes["entity_picture"]?.string }
                    url = id.flatMap { id in page.context.connection.flatMap { $0.server } .flatMap { ServerUIEntityPictureURL.make(server: $0, entity: id, attribute: picture) } }
                    local = false
                }
                let background = artwork.background?.rgb(isDark: page.traitCollection.userInterfaceStyle == .dark).map {
                    UIColor(red: CGFloat($0.red) / 255, green: CGFloat($0.green) / 255, blue: CGFloat($0.blue) / 255, alpha: 1)
                }
                face.model.artwork = .init(placement: artwork.placement == .icon ? .icon : .fill,
                    fit: artwork.fit == .contain ? .contain : .cover, url: url, isLocal: local, background: background)
            }
            face.model.reapplyGeneration = page.context.store.reapplyGeneration
            if let personal = tile.personalization, !hidden, let viewer = renderer.viewerResidentId() {
                face.model.title = viewer == personal.residentId ? personal.ownTitle : personal.otherTitle
            }
            face.model.isDisabled = !allowed
            // `enabledWhen`: while it says no, the action's disc dims in place and the taps do nothing.
            if !allowed, let spec = face.spec {
                face.spec = spec.with(phase: .unavailable)
                if tile.parts.discs.isEmpty || tile.glyphPlacement == .leading { face.model.actions = face.spec.map { [$0].items } ?? [] }
            }
            var subtitle: String?
            if !(isProjected && hidden), !face.hidesAuthoredLine, let value = tile.parts.subtitle {
                switch memories.string(value, slot: "subtitle", bindings: renderer.bindings) {
                case .ready(let text): subtitle = text
                case .loading where isProjected && loading: subtitle = "Loading"
                case .loading, .unavailable: break
                }
            }
            var discMemory = node?.layoutMemory ?? UKServerUILayoutMemory()
            face.discSpecs = UKServerUIStateTileParts.apply(tile, to: &face.model, reader: renderer.reader(), subtitle: subtitle,
                unknown: hidden || loading || unavailable, allowed: allowed, busy: busy, sending: renderer.callRunner.isSending(node: tile.node.id),
                read: { renderer.bindings.textResult($0) }, memory: &discMemory, subtitleSizingText: countdownSizing,
                domainSpec: { action in
                    if isProjected && (hidden || loading) { return nil }
                    return renderer.bindings.bedroom(action.sourceId)?.powerSpec()
                })
            if tile.action != nil, !isProjected { face.model.navigationEnabled = allowed }
            node?.layoutMemory = discMemory
            let ticks = countdownSizing != nil && subtitle != nil && face.model.subtitle == subtitle
            if ticks {
                _ = renderer.bindings.appState.secondClockForReading()
                face.model.updatesSubtitleFrequently = true
            }
            swipe?.apply(to: &face.model, allowed: allowed, unknown: hidden || loading || unavailable, failed: failed)
            // A drag holds its tile: the latest model waits for the finger to lift (C8).
            let configure: () -> Void = { [first] in view.configure(face.model, environment: UKTileEnvironment(context: page.context), animated: !first,
                           action: tile.action.map { destination in { [weak page, weak renderer, weak view] in
                               guard let page, allowed else { return }
                               renderer?.activate(destination, from: page, source: view)
                           } },
                           perform: { [weak page, weak renderer, weak view] id in
                guard let page, let renderer, let view, allowed else { return }
                if let disc = tile.parts.discs.first(where: { UKServerUIStateTileParts.itemID($0) == id }) {
                    if case .domain(let action) = disc.action, let expected = face.discSpecs[id] {
                        renderer.activateBedSidePower(action, expected: expected,
                                                      site: UKServerUIStateTileParts.site(page.surfaceID, tile: tile, disc: disc),
                                                      from: page, source: view)
                        return
                    }
                    // Filed under the node: the view's own identifier is `<id>.tile` once it has discs, and the tile would not find its call.
                    renderer.activate(disc.action, from: page, source: view, site: tile.node.id)
                    return
                }
                guard let style = tile.binding.stateStyle, let call = face.spec?.call else { return }
                // The tile asked the question it carries before this runs.
                // The style's own feedback: the state the entity shows once the call is on its way, until the real one arrives.
                let request = style.resolve(in: renderer.publication.document.stateStyles, capability: renderer.stateStylesEnabled)?.request
                let optimistic = request?.pendingStates[call.service].map {
                    [ServerUICallService.Optimistic(sourceId: style.entityId, value: $0,
                                                    revertAfterSeconds: Double(request?.settleTimeout.components.seconds ?? 45),
                                                    failsOnTimeout: request?.onTimeout == .error)]
                } ?? []
                let authored = ServerUICallService(domain: call.domain, service: call.service,
                                                   target: ["entity_id": .literal(.string(style.entityId))], optimistic: optimistic)
                renderer.activate(.callService(authored), from: page, source: view, site: tile.node.id, confirmed: true)
            }) }
            // C8 holds the model while the finger is down, but the disc's arc is the pending's, not the frame's: the release
            // drops the held `configure`, and the house usually confirms before the next rebuild — a power transition declared
            // mid-drag (off→on) would never draw its arc. A phase change since the last `configure` that ran draws now; the
            // band and the words keep following the finger (``UKServerUITileSwipeBinding.apply``).
            let held = swipe?.holdIfActive(configure) == true
            if !held || inFlightNow != drawnInFlight {
                configure()
                drawnInFlight = inFlightNow
            }
            first = false
            if ticks {
                let width = view.bounds.width
                view.ukRemeasureContainers(ifSizeChangedFrom: &lastCountdownSize, atWidth: width > 0 ? width : 10_000)
            } else {
                lastCountdownSize = .zero
                view.ukRemeasureContainers()
            }
        }
    }
}

// MARK: - Tile with a separate provider feedback line

/// The tile stays a navigation button; the provider's footnote is its own reading stop.
@MainActor
final class UKServerUIStateTileWithFeedback: UKServerUIFittingView {
    var tile: UKGlassTileView { measured.content }
    private let measured: UKMeasuredView<UKGlassTileView>
    private let feedback = UILabel.uk(.footnote, ink: UKDesignInk.primary)

    init(_ definition: ServerUICompositionDocument.StateTile) {
        let id = definition.node.id
        measured = UKMeasuredView(UKGlassTileView(model: .init(title: definition.node.title, symbol: definition.icon.drawn,
                                                              isActive: false, kind: .navigate, identifier: id)))
        super.init(frame: .zero)
        measured.accessibilityIdentifier = id + ".input"
        feedback.accessibilityIdentifier = id + ".error"
        feedback.isHidden = true
        let column = UIStackView(arrangedSubviews: [measured, feedback])
        column.axis = .vertical
        column.spacing = HassTokens.Spacing.s
        addSubview(column)
        column.ukPin(to: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var gridMinimumWidth: CGFloat { measured.isHidden ? 0 : measured.gridMinimumWidth }

    func apply(_ model: UKGlassTileModel, message: String?, context: UKContext, action: @escaping () -> Void) {
        measured.isHidden = false
        tile.configure(model, environment: UKTileEnvironment(context: context), action: action)
        showFeedback(message)
    }

    func showMissing(_ message: String) {
        measured.isHidden = true
        showFeedback(message)
    }

    private func showFeedback(_ message: String?) {
        feedback.text = message
        feedback.isHidden = message == nil
        ukRemeasureContainers(includingSelf: true)
    }
}
#endif
