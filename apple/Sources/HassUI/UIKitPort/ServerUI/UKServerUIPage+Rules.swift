#if os(iOS)
import HassCore
import HassDesign
import HassTelemetry
import UIKit

// MARK: - Per-node rules and bound controls

extension UKServerUIPage {
    typealias Rules = ServerUICompositionDocument

    /// Shows or hides one node in place by its `visibleWhen`.
    ///
    /// The node's view is built once and only its `isHidden` changes, so a rule never reloads, re-fades or reorders a screen. The
    /// observation reads exactly the entities the predicate names (and the call runner's pending flag), so one entity change touches
    /// only the nodes that read it. A node is never hidden while a bound control inside it has a call on its way, so a tap in
    /// flight cannot disappear under the finger.
    func observeVisibility(of entry: UKServerUINode, rule: ServerUIVisibility, component: Rules.Component) {
        let guarded = Self.boundControlIDs(in: component)
        let affectedIDs = Self.allNodeIDs(in: component)
        entry.bag.observe { [weak self, weak entry] in
            guard let self, let entry, let renderer = self.renderer else { return }
            entry.runIsVisibility = true
            var shown = rule.isShown(renderer.reader(), previous: entry.shown)
            let holdsBedroomTarget = (entry.view as? UKServerUIBedroomControl)?.hasTargetInteraction == true
            if !shown && (holdsBedroomTarget || guarded.contains(where: { renderer.callRunner.isBusy(node: $0) })) {
                shown = true
            }
            entry.shown = shown
            if let alert = entry.view as? UKInlineAlertView, alert.messageHidden { shown = false }
            let wasHidden = entry.view.isHidden
            if let section = entry.view as? UKServerUISection { section.isShownByRule = shown } else { entry.view.isHidden = !shown }
            guard entry.view.isHidden != wasHidden else { return LogicCost.skippedEqual() }
            for id in affectedIDs { self.continuousLinks.noteChildChanged(id: id) }
            entry.view.ukRemeasureContainers()
            self.body?.contentChanged(animated: false)
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }

    /// Every node id in `component`'s subtree, so visibility changes refresh linked continuous-follow participants.
    static func allNodeIDs(in component: Rules.Component) -> [String] {
        var ids: [String] = []
        func visit(_ component: Rules.Component) {
            ids.append(component.node.id)
            component.childComponents.forEach(visit)
        }
        visit(component)
        return ids
    }

    /// The ids of every authored service control in `component`'s subtree.
    static func boundControlIDs(in component: Rules.Component) -> [String] {
        var ids: [String] = []
        func visit(_ component: Rules.Component) {
            switch component {
            case .boundControl(let control): ids.append(control.node.id)
            case .dialControl(let control): ids.append(control.node.id)
            case .dialBedSideTarget(let control): ids.append(control.node.id)
            default: break
            }
            component.childComponents.forEach(visit)
        }
        visit(component)
        return ids
    }

    /// Binds a `bound-control` node to its canonical control and its authored calls.
    func bindBoundControl(_ control: Rules.BoundControl, entry: UKServerUINode, nodeKey: String,
                          renderer: UKServerUIRenderer) {
        let installation = entry.installBoundCallbacks(nodeKey: nodeKey, control: control)
        switch (control.kind, control.surface) {
        case (.button, .tile):
            guard let view = entry.view as? UKGlassTileView, let action = control.action else { return }
            entry.bag.observe { [weak self, weak view, weak renderer] in
                guard let self, let view, let renderer else { return }
                let allowed = installation.isEnabled(control.node, in: renderer.reader()) && renderer.isEnabled(action.action, from: self)
                if let repeatConfig = control.holdRepeat, let _ = action.call {
                    let hold = UKHoldRepeat.install(view, initial: Double(repeatConfig.initialDelayMs) / 1000, interval: Double(repeatConfig.repeatIntervalMs) / 1000) { done in
                        guard !renderer.callRunner.isBusy(node: control.node.id) else { done(true); return }
                        renderer.activate(action.action, from: self, source: view, site: control.node.id, completion: done)
                    }
                    if !allowed || view.isHidden || view.window == nil { hold.cancel() }
                } else { UKHoldRepeat.uninstall(view) }
                view.holdRepeating = control.holdRepeat != nil && action.call != nil
                view.suppressTap = view.holdRepeating
                let subtitle = control.row.subtitle.flatMap { renderer.bindings.string($0).value }
                let spec = TileActionSpec(id: "button", verb: control.node.title, symbol: control.icon?.drawn ?? "play", isOn: false, phase: allowed ? .ready : .unavailable, feedback: .optimistic)
                let model = UKGlassTileModel(title: control.node.title, subtitle: subtitle, symbol: control.icon?.drawn ?? "play", family: .neutral, isActive: false, isUnavailable: !allowed, behavior: .perform("button"), actions: [spec].items, identifier: control.node.id)
                view.configure(model, environment: UKTileEnvironment(context: self.context), animated: false, perform: { [weak self, weak view] _ in guard let self, let view, renderer.isEnabled(action.action, from: self) else { return }; renderer.activate(action.action, from: self, source: view, site: control.node.id) })
            }
        case (.button, .key), (.toggle, .key):
            guard let view = entry.view as? UKKeyButton else { return }
            entry.bag.observe { [weak self, weak view, weak renderer] in
                guard let self, let view, let renderer else { return }
                let reader = renderer.reader()
                let state = control.isOn?.evaluate(reader) ?? .unknown
                let on = state == .yes
                let toggle = control.kind == .toggle
                let action = toggle ? (on ? control.offAction : control.onAction) : control.action
                let allowed = installation.isEnabled(control.node, in: reader) && action.map { renderer.isEnabled($0.action, from: self) } != false
                view.size = control.key?.size ?? .regular
                view.configure(title: control.node.title, symbol: control.icon?.drawn ?? "power", toggle: toggle, active: on,
                    activeSymbol: control.key?.activeIcon?.drawn, activeLabel: control.key?.activeLabel, activeFill: control.key?.activeFill,
                    failed: renderer.callRunner.isFailed(node: control.node.id))
                view.isEnabled = allowed && (!toggle || state != .unknown)
                if let repeatConfig = control.holdRepeat, let action, action.call != nil {
                    let hold = UKHoldRepeat.install(view, initial: Double(repeatConfig.initialDelayMs) / 1000, interval: Double(repeatConfig.repeatIntervalMs) / 1000) { done in
                        guard !renderer.callRunner.isBusy(node: control.node.id) else { done(true); return }
                        renderer.activate(action.action, from: self, source: view, site: control.node.id, completion: done)
                    }
                    if !view.isEnabled || view.isHidden || view.window == nil { hold.cancel() }
                } else { UKHoldRepeat.uninstall(view) }
                view.suppressTap = control.holdRepeat != nil && action?.call != nil
                view.action = { [weak self, weak view] in
                    guard let self, let view, let renderer = self.renderer else { return }
                    renderer.withCellScope(of: view) {
                        let fresh = control.isOn?.evaluate(renderer.reader()) ?? .unknown
                        guard (!toggle || fresh != .unknown), installation.isEnabled(control.node, in: renderer.reader()),
                              let action = toggle ? (fresh == .yes ? control.offAction : control.onAction) : control.action,
                              renderer.isEnabled(action.action, from: self) else { return }
                        if toggle && (fresh == .yes) != on { return }
                        let requested = fresh != .yes
                        let deferred: (() -> ServerUICallService.Resolved?)?
                        if toggle, let call = action.call, call.asksConfirmation(of: renderer.reader().viewer, in: renderer.reader()) {
                            let confirmation = UKServerUIBoundToggleConfirmation(requestedOn: requested, slot: requested ? "on" : "off", action: call)
                            deferred = { [weak self, weak view] in
                                guard let self, let view, let renderer = self.renderer else { return nil }
                                return renderer.withCellScope(of: view) {
                                    let reader = renderer.reader(control: .bool(requested))
                                    let now = control.isOn?.evaluate(reader) ?? .unknown
                                    let currentOn: Bool? = now == .unknown ? nil : now == .yes
                                    let currentAction = (requested ? control.onAction : control.offAction)?.call
                                    guard confirmation.admits(ownerIsCurrent: true, enabled: installation.isEnabled(control.node, in: reader),
                                                              currentOn: currentOn, currentAction: currentAction) else { return nil }
                                    return call.resolve(reader)
                                }
                            }
                        } else { deferred = nil }
                        renderer.activate(action.action, from: self, source: view, control: toggle ? .bool(fresh != .yes) : nil,
                            site: toggle ? control.node.id + (fresh == .yes ? "#off" : "#on") : control.node.id,
                            deferredConfirmation: deferred)
                    }
                }
            }
        case (.button, _):
            guard let wrapper = entry.view as? UKServerUIPrimaryButton, let action = control.action else { return }
            entry.bag.observe { [weak self, weak entry, weak wrapper, weak renderer] in
                guard let self, let entry, let wrapper, let renderer,
                      self.renderer === renderer, entry.view === wrapper,
                      entry.ownsBoundCallbacks(installation) else { return }
                let button = wrapper.button
                let nodeEnabled = renderer.withCellScope(of: button) {
                    installation.isEnabled(control.node, in: renderer.reader())
                }
                let globallyEnabled = renderer.withCellScope(of: button) {
                    renderer.isEnabled(action.action, from: self)
                }
                wrapper.show(title: control.node.title, symbol: control.icon?.drawn)
                button.accessibilityIdentifier = control.node.id
                button.isEnabled = nodeEnabled && globallyEnabled
                if let repeatConfig = control.holdRepeat, let call = action.call {
                    let hold = UKHoldRepeat.install(button, initial: Double(repeatConfig.initialDelayMs) / 1000, interval: Double(repeatConfig.repeatIntervalMs) / 1000) { done in
                        guard !renderer.callRunner.isBusy(node: control.node.id) else { done(true); return }
                        renderer.activate(action.action, from: self, source: button, site: control.node.id, completion: done)
                    }
                    if !button.isEnabled { hold.cancel() }
                } else { UKHoldRepeat.uninstall(button) }
                button.action = { [weak self, weak entry, weak wrapper, weak button, weak renderer] () -> Void in
                    guard let self, let entry, let wrapper, let button, let renderer,
                          self.renderer === renderer,
                          self.nodes[nodeKey] === entry, entry.view === wrapper, wrapper.button === button,
                          entry.ownsBoundCallbacks(installation) else { return }
                    if control.holdRepeat != nil && action.call != nil { return }
                    renderer.withCellScope(of: button) {
                        let reader = renderer.reader()
                        let enabled = installation.isEnabled(control.node, in: reader) && renderer.isEnabled(action.action, from: self)
                        guard enabled else { return }
                        let deferredConfirmation: (() -> ServerUICallService.Resolved?)?
                        if let call = action.call, call.asksConfirmation(of: reader.viewer, in: reader) {
                            let admission = UKServerUIBoundButtonAdmission(
                                repeatItem: renderer.deferredRepeatItemClaim(of: button))
                            deferredConfirmation = { [weak self, entry, weak wrapper, weak button, weak renderer] in
                                guard let self, let wrapper, let button, let renderer,
                                      self.renderer === renderer,
                                      self.nodes[nodeKey] === entry, entry.view === wrapper, wrapper.button === button,
                                      entry.ownsBoundCallbacks(installation) else { return nil }
                                return renderer.withCellScope(of: button) {
                                    let reader = renderer.reader()
                                    let enabled = installation.isEnabled(control.node, in: reader)
                                    guard admission.admits(
                                        ownerIsCurrent: true, enabled: enabled,
                                        currentRepeatItem: renderer.deferredRepeatItemClaim(of: button)
                                    ) else { return nil }
                                    return call.resolve(reader)
                                }
                            }
                        } else {
                            deferredConfirmation = nil
                        }
                        renderer.activate(
                            action.action, from: self, source: button,
                            symbol: control.icon?.drawn ?? "", site: control.node.id,
                            deferredConfirmation: deferredConfirmation
                        )
                    }
                }
            }
        case (.toggle, .tile):
            guard let view = entry.view as? UKGlassTileView else { return }
            UKHoldRepeat.uninstall(view)
            var first = true
            entry.bag.observe { [weak self, weak view, weak renderer] in
                guard let self, let view, let renderer else { return }
                let reader = renderer.reader()
                let state = control.isOn?.evaluate(reader) ?? .unknown
                let isOn = state == .yes, unknown = state == .unknown
                let busy = renderer.callRunner.isBusy(node: control.node.id)
                let failed = renderer.callRunner.isFailed(node: control.node.id)
                let action = isOn ? control.offAction : control.onAction
                let call = action?.call
                let allowed = installation.isEnabled(control.node, in: renderer.reader()) && action.map { renderer.isEnabled($0.action, from: self) } != false
                let symbol = control.icon?.drawn ?? "power"
                var confirmation: TileActionSpec.Confirmation?
                if let call, call.asksConfirmation(of: reader.viewer, in: reader),
                   case .additional(let style, let title, let message, let confirmLabel, _, let destructive) = call.confirmation {
                    confirmation = .init(title: title, message: message, confirmVerb: confirmLabel, isDestructive: destructive,
                                         style: style == .dialog ? .dialog : .alert)
                }
                let spec = TileActionSpec(id: "toggle", verb: isOn ? "Turn Off" : "Turn On", symbol: symbol, isOn: isOn,
                                          phase: unknown || !allowed ? .unavailable : (busy ? .inFlight : .ready), feedback: .optimistic,
                                          isError: failed, confirmation: confirmation)
                var model = UKGlassTileModel(title: control.node.title, subtitle: control.row.subtitle.flatMap { renderer.bindings.string($0).value } ?? (unknown ? control.unavailableText : (isOn ? "On" : "Off")),
                                             symbol: symbol, family: .neutral, isActive: isOn, isUnavailable: unknown, isError: failed,
                                             behavior: .perform("toggle"), actions: [spec].items, identifier: control.node.id)
                model.stateCandidates = ["On", "Off", control.unavailableText]
                model.reapplyGeneration = self.context.store.reapplyGeneration
                view.configure(model, environment: UKTileEnvironment(context: self.context), animated: !first, perform: { [weak self, weak view] _ in
                    guard let self, let view, let renderer = self.renderer else { return }
                    renderer.withCellScope(of: view) {
                        let now = control.isOn?.evaluate(renderer.reader()) ?? .unknown
                        guard now != .unknown, installation.isEnabled(control.node, in: renderer.reader()),
                              let action = now == .yes ? control.offAction : control.onAction else { return }
                        // The tile already asked the question it was configured with, when the direction has not flipped since.
                        renderer.activate(action.action, from: self, source: view, control: .bool(now != .yes),
                                          site: control.node.id + (now == .yes ? "#off" : "#on"),
                                          confirmed: (now == .yes) == isOn && confirmation != nil)
                    }
                })
                first = false
                view.ukRemeasureContainers()
            }
        default:
            guard let view = entry.view as? UKServerUILocalControl else { return }
            let memories = entry.textMemories
            entry.bag.observe { [weak self, weak entry, weak view, weak renderer] in
                guard let self, let view, let renderer else { return }
                // Read so the shown value is put back when a call ends, whether or not Home Assistant echoed it.
                _ = renderer.callRunner.isBusy(node: control.node.id)
                var binding = UKServerUIBoundBinding(control: control, reader: renderer.reader()) { [weak self, weak entry, weak view, weak renderer] call, value, slot in
                    guard let self, let entry, let view, let renderer,
                          self.renderer === renderer,
                          self.nodes[nodeKey] === entry, entry.view === view,
                          entry.ownsBoundCallbacks(installation) else { return }
                    if control.kind == .toggle {
                        guard installation.isEnabled(control.node, in: renderer.reader()),
                              case .bool(let requested)? = value,
                              slot == (requested ? "on" : "off"),
                              (requested ? control.onAction : control.offAction)?.call == call else { return }
                        let current = control.isOn?.evaluate(renderer.reader()) ?? .unknown
                        guard current != .unknown, requested != (current == .yes) else { return }
                    }
                    let deferredConfirmation: (() -> ServerUICallService.Resolved?)?
                    let confirmationReader = renderer.reader()
                    if control.kind == .toggle, case .bool(let requested)? = value,
                       call.asksConfirmation(of: confirmationReader.viewer, in: confirmationReader) {
                        let confirmation = UKServerUIBoundToggleConfirmation(
                            requestedOn: requested, slot: slot, action: call)
                        let repeatItem = renderer.deferredRepeatItemClaim(of: view)
                        deferredConfirmation = { [weak self, weak entry, weak view, weak renderer] in
                            guard let self, let entry, let view, let renderer,
                                  self.renderer === renderer,
                                  self.nodes[nodeKey] === entry, entry.view === view,
                                  entry.ownsBoundCallbacks(installation) else { return nil }
                            return renderer.withCellScope(of: view) {
                                guard repeatItem.admits(renderer.deferredRepeatItemClaim(of: view)) else { return nil }
                                let reader = renderer.reader(control: value)
                                let state = control.isOn?.evaluate(reader) ?? .unknown
                                let currentOn: Bool?
                                switch state {
                                case .yes: currentOn = true
                                case .no: currentOn = false
                                case .unknown: currentOn = nil
                                }
                                let enabled = installation.isEnabled(control.node, in: renderer.reader())
                                let currentAction = (requested ? control.onAction : control.offAction)?.call
                                guard confirmation.admits(ownerIsCurrent: true, enabled: enabled,
                                                          currentOn: currentOn, currentAction: currentAction) else {
                                    return nil
                                }
                                return call.resolve(reader)
                            }
                        }
                    } else {
                        deferredConfirmation = nil
                    }
                    renderer.activate(.callService(call), from: self, source: view, control: value,
                                      site: control.node.id + "#" + slot, deferredConfirmation: deferredConfirmation)
                }
                binding.player = { [weak self, weak view, weak renderer] action, value, slot in
                    guard let self, let view, let renderer else { return }
                    renderer.activate(action.action, from: self, source: view, control: value, site: control.node.id + "#" + slot)
                }
                binding.withCurrentSender = { [weak self, weak entry, weak view, weak renderer] run in
                    guard let self, let entry, let view, let renderer,
                          self.renderer === renderer,
                          self.nodes[nodeKey] === entry, entry.view === view,
                          entry.ownsBoundCallbacks(installation) else { return }
                    renderer.withCellScope(of: view) { run() }
                }
                binding.continuous = { [weak self, weak view, weak renderer] call, value, done in
                    guard let self, let view, let renderer else { done(false); return }
                    renderer.activate(.callService(call), from: self, source: view, control: .number(value),
                                      site: control.node.id + "#set", confirmed: false, clearing: .confirmation, revertAfter: 4, completion: done)
                }
                binding.sendResult = { [weak self, weak view, weak renderer] call, value, slot, done in
                    guard let self, let view, let renderer else { done(false); return }
                    renderer.activate(.callService(call), from: self, source: view, control: value,
                                      site: control.node.id + "#" + slot, completion: done)
                }
                binding.event = { [weak self, weak view, weak renderer] slot, value, call, done in
                    guard let self, let view, let renderer else { done(false); return }
                    if call { renderer.continuousCall(slot, value: value, page: self, source: view, site: control.node.id + "#event", completion: done) }
                    else { renderer.continuousLocal(slot, value: value, source: view); done(true) }
                }
                binding.releaseEvent = { [weak self, weak view, weak renderer] slot, value in
                    guard let self, let view, let renderer else { return }
                    renderer.continuousRelease(slot, value: value, page: self, source: view, site: control.node.id + "#release")
                }
                // A row's own parts: its subtitle follows the house, and its failure words show while the failed face does.
                binding.strings = { memories.string($0, slot: "subtitle", bindings: renderer.bindings) }
                binding.failed = renderer.callRunner.isFailed(node: control.node.id)
                view.apply(binding, surface: self.context.surface,
                          enabled: installation.isEnabled(control.node, in: renderer.reader()) && (control.kind != .toggle || [control.onAction, control.offAction].compactMap { $0 }.allSatisfy { renderer.isEnabled($0.action, from: self) }),
                          boundInstallation: installation, links: self.continuousLinks)
            }
        }
    }
}
#endif
