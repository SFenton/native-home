#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// A generic schedule helper list and editor, mounted by an authored ServerUI node.
@MainActor
final class UKServerUIScheduleEditorView: UKServerUIFittingView {
    private let column = UIStackView()
    private let bag = UKObservationBag()
    private var definition: ServerUIScheduleEditor?
    private var controller: GenericScheduleController?
    private var scheduleEntity: EntityBox?
    private var last: String?
    private var ticker: Task<Void, Never>?
    override init(frame: CGRect) {
        super.init(frame: frame)
        column.axis = .vertical; column.spacing = HassTokens.Spacing.s
        addSubview(column); column.ukPin(to: self)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        ticker?.cancel(); ticker = nil
        guard window != nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled else { return }
                self.last = nil; self.render(message: self.controller?.error.map { String(describing: $0) })
            }
        }
    }
    func bind(_ definition: ServerUIScheduleEditor, store: (any HassScheduleStoring)?, context: UKContext) {
        if self.definition != definition || controller == nil {
            self.definition = definition; bag.removeAll(); last = nil
            scheduleEntity = context.store.entity(definition.scheduleEntityId)
            controller = store.map { GenericScheduleController(definition: definition, store: $0, caller: context.caller,
                state: { context.store.value($0)?.state },
                activeRuleID: { context.store.value(definition.scheduleEntityId)?.attributes["rule_id"]?.string }) }
            if let controller {
                bag.observe(track: { [weak self] in
                    guard let self else { return }
                    _ = controller.rules; _ = controller.ready; _ = controller.loading; _ = controller.isAdmin
                    _ = controller.hasUnsupportedBlocks; _ = controller.saving
                    _ = self.scheduleEntity?.state?.state
                    _ = self.scheduleEntity?.state?.attributes["rule_id"]
                    _ = controller.error
                }, apply: { [weak self] in
                    self?.render(message: controller.error.map { String(describing: $0) })
                })
                bag.observe { [weak controller] in
                    let value = context.store.entity(definition.scheduleEntityId).state
                    _ = value?.lastChanged
                    if let controller { Task { @MainActor in await controller.reload() } }
                }
            } else { render(message: nil) }
        }
    }
    private func render(message: String?) {
        guard let definition else { return }
        let entity = scheduleEntity?.state
        let key = "\(controller?.ready ?? false):\(controller?.loading ?? false):\(controller?.isAdmin ?? false):\(controller?.hasUnsupportedBlocks ?? false):\(message ?? ""):\(entity?.state ?? ""):\(entity?.attributes["rule_id"]?.string ?? ""):\(controller?.rules.map { "\($0.id):\($0.label):\($0.start):\($0.end):\($0.days):\($0.values)" } ?? [])"
        guard key != last else { return }; last = key
        var views: [UIView] = []
        if let controller {
            if controller.loading && !controller.ready { views.append(label(definition.labels.loading)) }
            if let message { views.append(UKInlineAlertView(message, severity: .error)); views.append(action("Retry", id: "\(definition.node.id).retry", systemImage: "arrow.clockwise", prominence: .plain) { [weak controller] in Task { await controller?.reload() } }) }
            if controller.ready && controller.rules.isEmpty && message == nil { views.append(label(definition.labels.empty)) }
            if controller.ready && !controller.isAdmin { views.append(label(definition.labels.readOnly)) }
            if controller.hasUnsupportedBlocks { views.append(label("This schedule contains unsupported blocks.")) }
            for rule in controller.rules {
                let active = controller.isRunning(rule), summary = controller.summaryText(for: rule)
                let detail = [summary, active ? definition.labels.activeSuffix : ""].filter { !$0.isEmpty }.joined(separator: " • ")
                var content = UKRowContent(rule.label, subtitle: [controller.daysSummary(for: rule.days), controller.timeRangeText(start: rule.start, end: rule.end)].joined(separator: " · "),
                    symbol: definition.itemIcon?.drawn, showsChevron: controller.canEdit)
                content.titleWeight = .bold; content.identifier = "\(definition.node.id).\(rule.id)"
                let row = UKRowView(content, surface: .sheet)
                let stack = UIStackView(arrangedSubviews: [row])
                stack.axis = .vertical
                stack.alignment = .fill
                if !detail.isEmpty {
                    let tertiary = label(detail); tertiary.font = UKFont.preferred(.footnote); tertiary.textColor = active ? UKDesignInk.action : UKDesignInk.secondary
                    stack.addArrangedSubview(tertiary)
                }
                if controller.canEdit {
                    let button = UIControl()
                    row.installTapTarget(button)
                    button.isAccessibilityElement = true
                    button.accessibilityTraits = .button
                    button.accessibilityIdentifier = "\(definition.node.id).\(rule.id)"
                    button.accessibilityLabel = [rule.label, controller.daysSummary(for: rule.days), controller.timeRangeText(start: rule.start, end: rule.end), detail].filter { !$0.isEmpty }.joined(separator: ", ")
                    button.addAction(UIAction { [weak self] _ in self?.open(rule) }, for: .touchUpInside)
                }
                views.append(stack)
            }
            if controller.canEdit { views.append(action(definition.labels.add, id: "\(definition.node.id).add", systemImage: "plus", prominence: .prominent) { [weak self] in self?.open(nil) }) }
        } else { views.append(label(definition.labels.readOnly)) }
        column.ukSetArranged(views)
        ukRemeasureContainers(includingSelf: true)
    }
    private func label(_ text: String) -> UILabel {
        let label = UILabel.uk(.body, ink: UKDesignInk.secondary); label.text = text; label.numberOfLines = 0; return label
    }
    private func action(_ title: String, id: String, systemImage: String? = nil,
                        prominence: UKPrimaryButton.Prominence = .prominent,
                        run: @escaping () -> Void) -> UIView {
        let button = UKPrimaryButton(title, systemImage: systemImage, prominence: prominence, action: run)
        button.accessibilityIdentifier = id
        return UKPillRow(button, side: HassTokens.Spacing.s)
    }
    private func open(_ rule: GenericScheduleRule?) {
        guard let controller, let definition, let page = ukOwningViewController else { return }
        let editor = UKScheduleActivityEditor(definition: definition, controller: controller, rule: rule)
        if let nav = page.navigationController { nav.pushViewController(editor, animated: true) }
        else { let nav = UINavigationController(rootViewController: editor); page.present(nav, animated: true) }
    }
}

@MainActor
private final class UKScheduleActivityEditor: UIViewController, UITextFieldDelegate {
    private let definition: ServerUIScheduleEditor
    private let controller: GenericScheduleController
    private var draft: GenericScheduleRule
    private let isExisting: Bool
    private let scroll = UIScrollView()
    private let column = UIStackView()
    private let times = UIStackView()
    private let fields = UIStackView()
    private let alert = UIStackView()
    private var confirm: UKSheetConfirmItem?
    private var fieldViews: [String: UIView] = [:]
    private var choiceButtons: [String: [UKChipButton]] = [:]
    private var visibility: [String] = []
    init(definition: ServerUIScheduleEditor, controller: GenericScheduleController, rule: GenericScheduleRule?) {
        self.definition = definition; self.controller = controller; draft = rule ?? controller.newDraft(); isExisting = rule != nil
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UKDesignSurface.systemGround
        title = isExisting ? definition.labels.editTitle : definition.labels.newTitle
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(close))
        confirm = UKSheetConfirmItem("Save", identifier: "\(definition.node.id).save") { [weak self] in self?.save() }
        navigationItem.rightBarButtonItem = confirm?.barButtonItem
        scroll.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(scroll)
        scroll.ukPin(to: view)
        column.axis = .vertical; column.spacing = HassTokens.Spacing.m; column.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(column)
        NSLayoutConstraint.activate([column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            column.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            column.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            column.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)])
        let name = UITextField(); name.borderStyle = .roundedRect; name.text = draft.label; name.placeholder = definition.labels.nameLabel
        name.accessibilityIdentifier = "\(definition.node.id).name"; name.delegate = self
        name.addAction(UIAction { [weak self] _ in self?.draft.label = name.text ?? ""; self?.changed() }, for: .editingChanged)
        column.addArrangedSubview(UKBedroomField.labeled(definition.labels.nameLabel, field: name))
        column.addArrangedSubview(UKWeekdayPicker(title: "Days", days: draft.days, identifier: "\(definition.node.id).days") { [weak self] days in
            self?.draft.days = days; self?.changed()
        })
        times.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        times.distribution = .fillEqually
        times.spacing = HassTokens.Spacing.m
        times.accessibilityIdentifier = "\(definition.node.id).times"
        times.addArrangedSubview(UKClockTimeField.make(title: "Start", time: draft.start, identifier: "\(definition.node.id).start") { [weak self] value in
            self?.draft.start = value; self?.changed()
        })
        times.addArrangedSubview(UKClockTimeField.make(title: "End", time: draft.end, identifier: "\(definition.node.id).end") { [weak self] value in
            self?.draft.end = value; self?.changed()
        })
        column.addArrangedSubview(times)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKScheduleActivityEditor, _) in
            self.times.axis = self.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        }
        fields.axis = .vertical; fields.spacing = HassTokens.Spacing.m
        column.addArrangedSubview(fields)
        alert.axis = .vertical; column.addArrangedSubview(alert)
        if isExisting {
            let button = UKPrimaryButton(definition.labels.deleteConfirm, systemImage: "trash", prominence: .destructive) { [weak self] in
                self?.delete()
            }
            button.accessibilityIdentifier = "\(definition.node.id).delete"
            column.addArrangedSubview(UKPillRow(button, side: HassTokens.Spacing.s, bottom: HassTokens.Spacing.s))
        }
        changed()
    }
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let key = textField.accessibilityIdentifier?.components(separatedBy: ".").last
        let field = definition.fields.first { $0.key == key }
        let max: Int
        if case .text(_, let value, _) = field?.kind { max = value ?? 200 }
        else { max = textField.accessibilityIdentifier == "\(definition.node.id).name" ? 40 : 200 }
        return ((textField.text as NSString?)?.replacingCharacters(in: range, with: string).utf16.count ?? 0) <= max
    }
    private func changed() {
        let visible = definition.fields.filter { controller.isFieldVisible($0, in: draft.values) }.map(\.key)
        if visible != visibility {
            visibility = visible; fieldViews = [:]; choiceButtons = [:]
            var views: [UIView] = [], dials: [UIView] = []
            func flush() { if !dials.isEmpty { let row = UIStackView(arrangedSubviews: dials); row.axis = .horizontal; row.distribution = .fillEqually; row.spacing = 8; views.append(row); dials = [] } }
            for field in definition.fields where visible.contains(field.key) {
                if field.kind.isDial { dials.append(make(field)); if dials.count == 2 { flush() }; continue }
                flush(); views.append(make(field))
            }
            flush(); fields.ukSetArranged(views)
        } else {
            for field in definition.fields where visible.contains(field.key) {
                if let dial = fieldViews[field.key] as? UKDialControlView { apply(dial, field) }
                if let picker = fieldViews[field.key] as? UKHubPicker { apply(picker, field) }
                if case .choice(.grid, let options, _) = field.kind {
                    for (button, option) in zip(choiceButtons[field.key] ?? [], options) {
                        button.show(chosen: draft.values[field.key] == option.value.json)
                    }
                }
            }
        }
        let message: String?
        if draft.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { message = "Enter a name." }
        else if draft.days.isEmpty { message = "Choose at least one day." }
        else if draft.start.count != 5 || draft.end.count != 5 ||
            draft.start.range(of: ServerUIScheduleEditor.timePattern, options: .regularExpression) == nil ||
            draft.end.range(of: ServerUIScheduleEditor.timePattern, options: .regularExpression) == nil ||
            draft.start == draft.end { message = "Start and end times must differ and be valid." }
        else if let conflict = controller.conflict(for: draft) { message = "Overlaps \(conflict.label)." }
        else { message = nil }
        if alert.arrangedSubviews.first?.accessibilityLabel != message.map({ "Error: \($0)" }) {
            alert.ukSetArranged(message.map { [UKInlineAlertView($0, severity: .error)] } ?? [])
        }
        confirm?.update(isEnabled: controller.isValid(draft) && controller.conflict(for: draft) == nil && !controller.saving)
    }
    private func make(_ field: ServerUIScheduleEditor.Field) -> UIView {
        let id = "\(definition.node.id).\(field.key)"
        let view: UIView
        switch field.kind {
        case .choice(let style, let options, _):
            if style == .menu {
                let picker = UKHubPicker(label: field.label, identifier: id) { _ in }
                apply(picker, field)
                fieldViews[field.key] = picker
                let row = UKRowView(.init(field.label, style: .module), accessory: picker, surface: .sheet)
                view = UKModuleListView(hasGlyphs: false, surface: .sheet, rows: [row])
            } else {
                let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 8
                stack.addArrangedSubview(UKBedroomField.labeled(field.label, field: UIView()))
                var row = UIStackView(); row.axis = .horizontal; row.distribution = .fillEqually; row.spacing = 8
                for (index, option) in options.enumerated() {
                    let button = UKChipButton(title: option.label, accessibilityTitle: option.label, shape: .rounded(12), spacing: 4,
                        boldWhenSelected: false, identifier: "\(id).\(option.label)", symbol: option.icon?.drawn) { [weak self] in
                            self?.draft.values[field.key] = option.value.json; self?.changed()
                        }
                    button.show(chosen: draft.values[field.key] == option.value.json, animated: false)
                    button.heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget).isActive = true
                    choiceButtons[field.key, default: []].append(button)
                    row.addArrangedSubview(button)
                    if index % 2 == 1 || index == options.count - 1 {
                        if index % 2 == 0 { row.addArrangedSubview(UIView()) }
                        stack.addArrangedSubview(row); row = UIStackView(); row.axis = .horizontal; row.distribution = .fillEqually; row.spacing = 8
                    }
                }
                view = stack
            }
        case .number(let style, let min, let max, let step, let unit, _, _, _):
            if style == .dial {
                let dial = UKDialControlView(); apply(dial, field); fieldViews[field.key] = dial
                dial.onCommit = { [weak self] commit in self?.draft.values[field.key] = commit.values[commit.id].map(JSONValue.number); self?.changed() }
                dial.accessibilityIdentifier = id
                view = UKBedroomField.labeled(field.label, field: dial)
            } else {
                let stepper = UIStepper(); stepper.minimumValue = min; stepper.maximumValue = max; stepper.stepValue = step
                stepper.value = draft.values[field.key]?.number ?? min; stepper.accessibilityIdentifier = id
                stepper.addAction(UIAction { [weak self] _ in self?.draft.values[field.key] = .number(stepper.value); self?.changed() }, for: .valueChanged)
                var content = UKRowContent(field.label, value: unit); content.identifier = id
                let row = UKRowView(content, accessory: stepper, surface: .sheet); view = row
            }
        case .boolean(let icon, _):
            let toggle = UISwitch(); toggle.isOn = draft.values[field.key]?.bool ?? false
            toggle.addAction(UIAction { [weak self] _ in self?.draft.values[field.key] = .bool(toggle.isOn); self?.changed() }, for: .valueChanged)
            view = UKToggleLine(title: field.label, symbol: icon?.drawn, toggle: toggle, identifier: id)
        case .text(let placeholder, _, _):
            let text = UITextField(); text.borderStyle = .roundedRect; text.text = draft.values[field.key]?.string
            text.placeholder = placeholder; text.accessibilityIdentifier = id; text.delegate = self
            text.addAction(UIAction { [weak self] _ in
                let value = text.text ?? ""; self?.draft.values[field.key] = .string(value); self?.changed()
            }, for: .editingChanged)
            view = UKBedroomField.labeled(field.label, field: text)
        }
        return view
    }
    private func apply(_ picker: UKHubPicker, _ field: ServerUIScheduleEditor.Field) {
        guard case .choice(_, let options, _) = field.kind else { return }
        let selected = draft.values[field.key]
        let current = options.first { $0.value.json == selected }
        picker.update(value: current?.label ?? field.label, symbol: nil, actions: options.map { option in
            UIAction(title: option.label, image: option.icon.flatMap { UIImage(systemName: $0.drawn) },
                     state: selected == option.value.json ? .on : .off) { [weak self] _ in
                self?.draft.values[field.key] = option.value.json
                self?.changed()
            }
        })
    }
    private func apply(_ dial: UKDialControlView, _ field: ServerUIScheduleEditor.Field) {
        guard case .number(_, let min, let max, let step, let unit, let color, let trails, _) = field.kind else { return }
        let ink = Self.color(color) ?? UKDesignInk.action
        dial.apply(.init(nodeID: "\(definition.node.id).\(field.key)", title: "", size: .compact,
            stoppers: [.init(id: field.key, label: field.label, ink: ink, trail: .fromStart)],
            bands: (trails ?? []).map { .init(from: $0.from, to: $0.to, ink: Self.color($0.color) ?? ink) },
            ticks: nil, center: .init(top: nil, shows: field.key, fractionDigits: 0, unit: unit ?? "", caption: .none),
            dimmed: false, mirrors: false, enabled: true, unavailableText: "", accessibilityLabel: field.label),
            source: .init(range: .init(min: min, max: max, step: step), stoppers: [.init(id: field.key, value: draft.values[field.key]?.number)]))
    }
    private static func color(_ value: String?) -> UIColor? {
        guard let value else { return nil }
        let hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard hex.count == 6, let number = UInt32(hex, radix: 16) else { return nil }
        return UIColor.ukRGB(number)
    }
    private func save() {
        guard controller.isValid(draft), controller.conflict(for: draft) == nil else { return }
        confirm?.update(isEnabled: false, isBusy: true)
        Task { [weak self] in
            guard let self else { return }
            do { try await controller.save(draft); close() }
            catch { confirm?.update(isEnabled: true); alert.ukSetArranged([UKInlineAlertView(String(describing: error), severity: .error)]) }
        }
    }
    private func delete() {
        let trimmed = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let fits = !trimmed.isEmpty && trimmed.count <= AlertCopy.titleNameLimit
        let spec = AlertCopy.Spec(
            title: fits ? "Delete \(trimmed)?" : "\(definition.labels.deleteConfirm)?",
            message: !fits && !trimmed.isEmpty ? trimmed : nil,
            confirm: .init(title: definition.labels.deleteConfirm, role: .destructive)
        )
        UKAlerts.alert(spec, from: self, confirmID: "\(definition.node.id).delete.confirm", cancelID: "\(definition.node.id).delete.cancel") { [weak self] in
            guard let self else { return }
            Task { [weak self] in
                guard let self else { return }
                do { try await controller.delete(draft.id); close() }
                catch { self.alert.ukSetArranged([UKInlineAlertView(String(describing: error), severity: .error)]) }
            }
        }
    }
    @objc private func close() {
        if let nav = navigationController, nav.viewControllers.count > 1 { nav.popViewController(animated: true) }
        else { dismiss(animated: true) }
    }
}
#endif
