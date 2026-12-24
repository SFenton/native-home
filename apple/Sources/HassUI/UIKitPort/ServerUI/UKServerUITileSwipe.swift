#if os(iOS)
import HassCore
import HassDesign
import Observation
import UIKit

// MARK: - The document's swipe on a tile (`sh.tile-swipe@1`)

extension UKTileSwipeConfig {
    /// The swipe a document authored for a tile, or `nil` when it authored none: no pan, no adjustable trait, no hint.
    ///
    init?(_ swipe: ServerUITileSwipe?) {
        guard let swipe else { return nil }
        self.init(swipe: TileSwipe(min: swipe.range.min, max: swipe.range.max, step: swipe.range.step, detent: swipe.detent),
                  format: swipe.format, zeroWord: swipe.zeroWord,
                  showsBand: swipe.showsBand, ticks: swipe.haptic == .detent,
                  label: (swipe.label ?? "value").lowercased())
    }
}

extension UKLightWords {
    /// The words a document authored, production's for the rest.
    init(_ words: ServerUIStateWords?) {
        self.init(on: words?.on, off: words?.off, unavailable: words?.unavailable, level: words?.level)
    }
}

/// A swiped `state-tile`: reads the swipe's value, draws it as the band, speaks it, and sends the one call on release through the renderer's one
/// call path (`HassConnection.callService` behind it). The band stays at the committed value, optimistic, until live state replaces it, the
/// action's `revertAfterSeconds` pass or the call fails.
@MainActor
@Observable
final class UKServerUITileSwipeBinding {
    /// The pan and VoiceOver's step.
    @ObservationIgnored let controller: UKTileSwipeController
    @ObservationIgnored private let swipe: ServerUITileSwipe
    @ObservationIgnored private let tile: ServerUICompositionDocument.StateTile
    @ObservationIgnored private weak var view: UKGlassTileView?
    @ObservationIgnored private weak var page: UKServerUIPage?
    @ObservationIgnored private weak var renderer: UKServerUIRenderer?
    @ObservationIgnored private var commitEngine: UKServerUIContinuousCommit!
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var isUnknown = false
    @ObservationIgnored private var enabledWhenMemory: Bool?
    @ObservationIgnored private weak var links: UKServerUIContinuousLinks?
    @ObservationIgnored private let registrationToken = UUID()
    @ObservationIgnored private var followPreview: Double?
    @ObservationIgnored private var pendingConfigure: (() -> Void)?
    @ObservationIgnored private var driving = false
    @ObservationIgnored private var direct = false

    init?(tile: ServerUICompositionDocument.StateTile, view: UKGlassTileView, page: UKServerUIPage, renderer: UKServerUIRenderer) {
        guard let swipe = tile.swipe, let config = UKTileSwipeConfig(swipe) else { return nil }
        self.swipe = swipe
        self.tile = tile
        self.view = view
        self.page = page
        self.renderer = renderer
        self.links = page.continuousLinks
        controller = UKTileSwipeController(host: view, config: config)
        // The map runs across the track the face draws its band and grabber in, inset by whatever the tile reserves (a chevron, discs);
        // a tile that draws no inset track gets its full bounds, where the two coincide.
        controller.trackRect = { [weak view] in view?.face.drawnSwipeTrackRect }
        let following = swipe.follow?.mode != nil && swipe.follow?.mode != .none
        let holdMs = (swipe.action?.optimistic.first?.revertAfterSeconds ?? 4) * 1_000
        commitEngine = UKServerUIContinuousCommit(policy: swipe.commit, min: swipe.range.min, max: swipe.range.max, step: swipe.range.step,
                                                   detent: swipe.detent, hasZero: !following && swipe.zeroAction != nil,
                                                   hasAction: !following && swipe.action != nil,
                                                   hasDragCall: !following && swipe.onDragChange?.hasCall == true,
                                                   holdMs: holdMs,
                                                   primary: { [weak self] value, use, done in
            if following { done(true) } else { self?.commit(value, use: use, completion: done) ?? done(true) }
        }, drag: following ? nil : { [weak self, weak page, weak view] value, call, done in
            guard let self, let page, let view else { done(true); return }
            if call { self.renderer?.continuousCall(swipe.onDragChange, value: value, page: page, source: view, site: tile.node.id + "#drag", completion: done) }
            else { self.renderer?.continuousLocal(swipe.onDragChange, value: value, source: view); done(true) }
        }, release: following ? nil : { [weak self, weak page, weak view] value in
            guard let self, let page, let view else { return }
            self.renderer?.continuousRelease(swipe.onRelease, value: value, page: page, source: view, site: tile.node.id + "#release")
        })
        controller.isEnabled = { [weak self] in self?.enabled == true }
        controller.canBegin = { [weak self] in self?.links?.canBegin(tile.node.id) != false }
        controller.shownValue = { [weak self] in self?.shown() ?? config.swipe.min }
        controller.onBegin = { [weak self] value in self?.begin(value) }
        controller.onChange = { [weak self] value in self?.move(value) }
        controller.onCancel = { [weak self] in self?.cancel() }
        controller.onStep = { [weak self] value in self?.step(value) }
        controller.onFrame = { [weak self] value in self?.frame(value) }
        controller.onEnd = { [weak self] value in self?.end(value) }
        controller.holdsCommittedFrame = { [weak self] in
            guard let self else { return false }
            return self.commitEngine.isHolding || self.page?.continuousLinks.hasActiveHold(for: tile.node.id) == true
        }
        controller.onFrameHold = { [weak view] in view?.holdSwipeFrameUntilConfigure() }
        view.swipe = controller
        if case .stateStyle = tile.binding {
            page.continuousLinks.register(id: tile.node.id, token: registrationToken, participant: .init(
                range: .init(min: swipe.range.min, max: swipe.range.max, step: swipe.range.step), follow: swipe.follow,
                displayed: { [weak self] in self?.shown() },
                isHolding: { [weak self] in self?.commitEngine.isHolding == true },
                participates: { [weak self] in self?.participates() == true },
                isDragging: { [weak self] in self?.controller.isDragging == true || self?.commitEngine.isDragging == true },
                feed: { [weak self] input, _ in self?.feed(input) },
                setFollowPreview: { [weak self] value in self?.setFollowPreview(value) }))
        }
    }

    deinit {
        let links = links, token = registrationToken, id = tile.node.id
        MainActor.assumeIsolated { links?.unregister(id: id, token: token) }
    }

    // MARK: Reading

    private func live() -> Double? {
        guard let operand = swipe.value, let renderer, case .value(.number(let number)) = operand.evaluate(renderer.reader()), number.isFinite else { return nil }
        return number
    }

    private func effective(_ own: Double?) -> Double? {
        guard swipe.follow?.display != nil, swipe.follow?.display != .own else { return own }
        return links?.aggregate(for: tile.node.id, own: own) ?? own
    }

    private func shown() -> Double? { followPreview ?? commitEngine.displayed(effective(live())) }

    private func participates() -> Bool {
        guard let view, let renderer, !isUnknown, UKServerUIContinuousLinks.visible(view), renderer.isEnabled(node: tile.node) else { return false }
        if let rule = swipe.enabledWhen, !rule.isEnabled(previous: enabledWhenMemory, in: renderer.reader()) { return false }
        return live() != nil
    }

    private func frame(_ value: Double?) {
        guard let view else { return }
        let config = controller.config
        let liveFill = config.showsBand && tile.look.filledWhen != nil
        let liveSubtitle = liveFill || (config.showsBand && (swipe.follow != nil || followPreview != nil))
        view.showSwipeFrame(level: value.map { config.swipe.fraction(of: $0) },
                            subtitle: liveSubtitle && !view.model.isError ? value.map { swipe.format($0) } : nil,
                            isActive: liveFill ? value.map { $0 > swipe.range.min } : nil,
                            usesBand: config.showsBand, fillsWhenActive: liveFill)
    }

    func holdIfActive(_ work: @escaping () -> Void) -> Bool {
        if controller.hold(work) { return true }
        guard followPreview != nil else { return false }
        pendingConfigure = work
        return true
    }

    private func setFollowPreview(_ value: Double?) {
        followPreview = value
        if let value { frame(value); return }
        if commitEngine.isHolding {
            pendingConfigure = nil
            view?.holdSwipeFrameUntilConfigure()
        } else {
            view?.showSwipeFrame(level: nil, subtitle: nil, isActive: nil, usesBand: controller.config.showsBand,
                                 fillsWhenActive: controller.config.showsBand && tile.look.filledWhen != nil)
            let work = pendingConfigure; pendingConfigure = nil; work?()
        }
    }

    private func feed(_ input: ContinuousFollowSession.Input) {
        switch input {
        case .begin(let value): commitEngine.begin(value)
        case .move(let value): commitEngine.move(value)
        case .release(let value): commitEngine.end(value)
        case .step(let from, let value): commitEngine.step(value, from: from)
        case .cancel: commitEngine.cancel()
        }
        links?.noteChildChanged(id: tile.node.id)
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime * 1_000 }

    private func begin(_ value: Double) {
        guard links?.canBegin(tile.node.id) != false else { return }
        direct = true
        driving = links?.begin(parentId: tile.node.id, startValue: value, now: now) == true
        if !driving { commitEngine.begin(value) }
        else { commitEngine.align(value) }
    }
    private func move(_ value: Double) {
        guard direct else { return }
        if driving { links?.move(parentId: tile.node.id, value: value, now: now) }
        else { commitEngine.move(value) }
    }
    private func end(_ value: Double) {
        guard direct else { return }
        direct = false
        if driving { links?.release(parentId: tile.node.id, value: value, now: now) }
        else {
            commitEngine.syncLive(effective(live()))
            commitEngine.end(value)
            links?.release(parentId: tile.node.id, value: value, now: now)
        }
        driving = false
        links?.noteChildChanged(id: tile.node.id)
    }
    private func cancel() {
        guard direct else { return }
        direct = false
        if driving { links?.cancel(parentId: tile.node.id, now: now) }
        else { commitEngine.cancel(); links?.cancel(parentId: tile.node.id, now: now) }
        driving = false
        links?.noteChildChanged(id: tile.node.id)
    }
    private func step(_ value: Double) {
        guard links?.canBegin(tile.node.id) != false else { return }
        if let follow = swipe.follow, follow.mode != .none {
            _ = links?.step(parentId: tile.node.id, value: value, now: now)
            return
        }
        commitEngine.step(value)
        links?.noteChildChanged(id: tile.node.id)
    }

    // MARK: Applying

    /// Puts the swipe's value, spoken value and adjust handler on `model` and the tile, before the tile is configured.
    func apply(to model: inout UKGlassTileModel, allowed: Bool, unknown: Bool, failed: Bool) {
        isUnknown = unknown
        let current = effective(live())
        let value = followPreview ?? commitEngine.displayed(current)
        var swipeAllowed = true
        if let rule = swipe.enabledWhen, let renderer {
            let reader = renderer.reader()
            let answer = rule.condition.evaluate(reader)
            if answer != .unknown { enabledWhenMemory = answer == .yes }
            swipeAllowed = rule.isEnabled(previous: enabledWhenMemory, in: reader)
        }
        enabled = allowed && swipeAllowed && !unknown && value != nil
        let config = controller.config
        model.progress = config.showsBand && allowed && !unknown ? value.map { config.swipe.fraction(of: $0) } : nil
        model.showsSwipeGrabber = swipe.rest == .grabber && swipe.showsBand && enabled
        view?.onAdjust = enabled ? { [weak controller] up in controller?.step(up: up) } : nil
        let aggregated = swipe.follow.map { $0.display != .own } ?? false
        let overriding = followPreview != nil || commitEngine.isDragging || commitEngine.isHolding ||
            (value != nil && current != nil && abs(value! - current!) > swipe.range.step / 2) || aggregated
        if let value, overriding, config.showsBand, enabled, !model.isError {
            model.subtitle = controller.text(value)
            let active = value > swipe.range.min
            model.isActive = active
            model.look?.colour.isActive = active
            if tile.look.filledWhen != nil { model.family = active ? .lights : .neutral }
        }
        links?.noteChildChanged(id: tile.node.id)
        guard enabled, let value else { return }
        let words = controller.text(value)
        model.spokenValue = model.subtitle.map { $0.isEmpty || $0 == words ? words : "\(words), \($0)" } ?? words
    }

    // MARK: Releasing

    private func commit(_ value: Double, use: ContinuousCommit.Effect.Use, completion: @escaping @MainActor (Bool) -> Void) {
        guard let action = use == .zero ? swipe.zeroAction : swipe.action, let page, let renderer, let view else { completion(true); return }
        let seconds = action.optimistic.first?.revertAfterSeconds ?? 4
        renderer.activate(.callService(action), from: page, source: view, control: .number(value), site: tile.node.id,
                          confirmed: false, clearing: .confirmation, revertAfter: seconds, completion: completion)
    }
}
#endif
