#if os(iOS) && DEBUG
import HassCore
import HassDemoHouse
import UIKit

extension UKGallery {
    static func formInputs(_ page: ComponentGallery.Page) -> UIViewController? {
        page == .formInputs ? UKFormInputsGallery() : nil
    }
}

@MainActor final class UKFormInputsGallery: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .systemBackground; title = "Form Inputs"
        let scenario = ProcessInfo.processInfo.environment["FENTON_GALLERY_CAPTURE"] ?? ""
        let scroll = UIScrollView(); view.addSubview(scroll); scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor), scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)])
        let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 16; stack.layoutMargins = .init(top: 8, left: 16, bottom: 8, right: 16); stack.isLayoutMarginsRelativeArrangement = true
        let interactive = ProcessInfo.processInfo.environment["FENTON_GALLERY_INTERACTIVE"] == "1"
        let direct = scenario == "bound-controls" || scenario == "form-flow-v2" && !interactive
        stack.translatesAutoresizingMaskIntoConstraints = false
        if direct {
            scroll.isHidden = true; view.addSubview(stack)
            NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor), stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)])
        } else {
            scroll.addSubview(stack)
            NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor), stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor), stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)])
        }
        let text = UKTextSubmitRow(title: "Text submit", label: "Send", placeholder: "Type here", identifier: "bound-text") { _ in }
        let list = UKStringListView(label: "Add", placeholder: "Item", identifier: "form-list") { _ in }
        let weekdays = UKWeekdayPicker(title: "Weekdays", days: [.monday], identifier: "form-days") { _ in }
        weak var colorView: UKColorPickerControl?
        let color = UKColorPickerControl(title: "Color", presets: [.init(id: "warm", label: "Warm", mode: "kelvin", value: .number(2700)),
            .init(id: "cool", label: "Cool", mode: "kelvin", value: .number(5500))], identifier: "bound-color", channels: [
            .init(mode: "hs", value: .structured(.init(sourceId: "example_color", path: ["attributes", "hs_color"])), action: .init(domain: "example", service: "set")),
            .init(mode: "kelvin", value: .operand(.literal(.number(3000))), action: .init(domain: "example", service: "set"), range: .init(minimum: 2000, maximum: 6000, step: 100))
        ]) { mode, value in colorView?.show(mode: mode, value: value) }
        colorView = color
        color.quiet(100); color.show(mode: "hs", value: .array([.number(210), .number(70)])); color.show(mode: "kelvin", value: .number(3000)); color.active("kelvin")
        let time = UKClockTimeField.make(title: "Time", time: "07:00", identifier: "bound-time") { _ in }
        let date = UKDatePickerLine(title: "Date", mode: .date, date: Date(), identifier: "bound-date") { _ in }
        let slider = UKValueSliderRow("Decimal slider", value: 0.3, identifier: "bound-slider", range: 0...1, step: 0.1, format: "{value}") { _ in }
        slider.ticks(interval: 0.1, labels: [0: "0", 1: "1"])
        weak var repeating: UKRepeatingRowsView?
        var rowState: [JSONValue] = [.object(["id": .string("r1"), "values": .object(["time": .string("07:00"), "number": .number(2), "choice": .string("one")])])]
        var nextRow = 2
        let rowFields: [ServerUIFormFlow.RowField] = scenario == "form-flow-v2" ? [
            .init(key: "time", label: "Time", control: "time"), .init(key: "number", label: "Number", control: "number"), .init(key: "choice", label: "Choice", control: "choice")
        ] : [.init(key: "time", label: "Time", control: "time")]
        func renderRows() {
            repeating?.show(rowState, edit: { id, key, value in
                guard let index = rowState.firstIndex(where: { $0["id"]?.string == id }), case .object(var row) = rowState[index], case .object(var values) = row["values"] else { return }
                values[key] = value; row["values"] = .object(values); rowState[index] = .object(row); renderRows()
            }, move: { id, index in
                guard let current = rowState.firstIndex(where: { $0["id"]?.string == id }), rowState.indices.contains(index) else { return }
                rowState.insert(rowState.remove(at: current), at: index); renderRows()
            }, remove: { id in rowState.removeAll { $0["id"]?.string == id }; renderRows() })
        }
        let rows = UKRepeatingRowsView(config: .init(itemTitle: "Row {n}", addLabel: "Add Row", removeLabel: "Remove", reorder: true, fields: rowFields),
            identifier: "form-rows", definitions: ["choice": .init(key: "choice", kind: .choice, options: [.init(value: "one", label: "One"), .init(value: "two", label: "Two")])]) {
                let id = "r\(nextRow)"; nextRow += 1
                rowState.append(.object(["id": .string(id), "values": .object(["time": .string("08:00"), "number": .number(3), "choice": .string("two")])]))
                renderRows()
            }
        repeating = rows; renderRows()
        let attachments = UKAttachmentsView(config: .init(sources: ["photos", "files"], accept: ["image/*", "application/pdf"], maxFiles: 3, maxFileBytes: 15_728_640, addLabel: "Add Attachment", operation: "upload"), identifier: "form-files") { _ in }
        let attachmentStatus = UILabel(); attachmentStatus.text = "No attachments"; attachmentStatus.accessibilityIdentifier = "form-files.status"
        let pickDemo = UIButton(type: .system); pickDemo.setTitle("Demo pick", for: .normal); pickDemo.accessibilityIdentifier = "form-files.demo"
        let uploadDemo = UIButton(type: .system); uploadDemo.setTitle("Upload", for: .normal); uploadDemo.accessibilityIdentifier = "form-files.upload"
        weak var attachmentView = attachments
        var galleryFlow: UKServerUIFormFlowSession?
        let galleryHost = GalleryFormHost()
        attachments.onPick { [weak attachments, weak attachmentStatus] file in
            attachments?.show([file], failed: nil); attachmentStatus?.text = "Picked \(file.filename)"
        }
        attachments.actions(retry: { _ in }, remove: { [weak attachments, weak attachmentStatus] _ in
            attachments?.show([], failed: nil); attachmentStatus?.text = "Removed"
        })
        pickDemo.addAction(UIAction { _ in
            if scenario == "form-flow-v2", galleryFlow == nil { return }
            attachmentView?.picked(.init(id: "demo-file", identity: "demo-file", data: Data([1, 2, 3]), contentType: "application/pdf", filename: "example.pdf"))
            if let files = galleryFlow?.engine.attachments("files"), let file = files.last { attachmentStatus.text = "Picked \(file.filename)" }
        }, for: .touchUpInside)
        uploadDemo.addAction(UIAction { _ in
            guard scenario == "form-flow-v2", let session = galleryFlow else { attachmentStatus.text = "Upload unavailable"; return }
            Task { @MainActor in
                try? await session.save()
                attachmentStatus.text = session.engine.done ? "Uploaded \(galleryHost.uploads.count) file(s)" : session.engine.error ?? "Upload failed"
            }
        }, for: .touchUpInside)
        weak var choiceView: UKTodoPickerRow?
        weak var choiceLabel: UILabel?
        func choose(_ value: String) {
            choiceView?.update(options: [.init("One", "one"), .init("Two", "two")], selected: value) { choose($0) }
            choiceLabel?.text = "Dynamic choice: \(value == "one" ? "One" : "Two")"
        }
        let choice = UKTodoPickerRow(title: "Dynamic choice", identifier: "form-choice")
        let choiceHeading = UILabel(); choiceHeading.font = .preferredFont(forTextStyle: .headline)
        choiceView = choice; choiceLabel = choiceHeading; choose("one")
        let schedule = UKServerUIScheduleEditorView()
        let store = EntityStore()
        let reading = GalleryScheduleReading()
        let caller = GalleryScheduleCaller(reading: reading)
        let context = UKContext(store: store, caller: caller)
        let runner = UKServerUICallRunner(context: context)
        var definition = ServerUIScheduleEditor(node: .init(id: "example_schedule", title: "Schedule", span: 1), scheduleId: "", scheduleEntityId: "",
            labels: .init(add: "Add Entry", empty: "Empty", loading: "Loading", readOnly: "Read only", activeSuffix: "Active", newTitle: "New Entry", editTitle: "Edit Entry", deleteConfirm: "Delete", nameLabel: "Name"),
            defaults: .init(label: "Entry", days: [.monday], time: "07:00"))
        definition.storage = "json"; definition.timeMode = "point"; definition.grouping = "weekday"; definition.copyToDays = .init(label: "Copy to Days", existing: "keep")
        definition.json = .init(value: .init(sourceId: "example_schedule_source", path: ["attributes", "schedule"]), saveAction: .service(.init(domain: "example", service: "save", data: ["value": .control])))
        schedule.configure(reader: reading, runner: runner); schedule.bind(definition, store: InMemoryHassScheduleStore(), context: context)
        let hold = UIButton(type: .system); hold.setTitle("Hold repeat", for: .normal); hold.accessibilityIdentifier = "bound-hold"
        var count = 0; let counter = UILabel(); counter.text = "0 calls"; counter.accessibilityIdentifier = "bound-hold.count"
        let repeatControl = UKHoldRepeat(initial: 0.4, interval: 0.2) { done in count += 1; counter.text = "\(count) calls"; done(true) }
        hold.addAction(UIAction { _ in repeatControl.begin() }, for: .touchDown)
        hold.addAction(UIAction { _ in repeatControl.end() }, for: .touchUpInside)
        hold.addAction(UIAction { _ in repeatControl.cancel() }, for: [.touchUpOutside, .touchCancel])
        let views: [UIView] = scenario == "form-flow-v2" ? [list, weekdays, rows, choiceHeading, choice, attachments, attachmentStatus, pickDemo, uploadDemo] :
            scenario == "bound-controls" ? [color, slider, hold, counter, text, time, date] :
            scenario == "schedule-editor" ? [schedule] : [color, slider, schedule, rows, text, list, weekdays, attachments, time, date, hold, counter]
        views.forEach { stack.addArrangedSubview($0) }
        if scenario == "form-flow-v2" {
            let (definition, flow) = Self.attachmentFlow()
            let factory = UKServerUIFormFlowFactory.make(definition, flow: flow, host: galleryHost, reader: GalleryFormReading())
            Task { @MainActor [weak self, weak stack, weak attachments] in
                guard let opened = try? await factory.open(), let session = opened as? UKServerUIFormFlowSession,
                      let field = session.groups.first?.fields.first,
                      let control = session.control(for: field, identifier: "form-files", report: { _ in }),
                      let row = control.view as? UKAttachmentsView, let stack, let attachments,
                      let index = stack.arrangedSubviews.firstIndex(of: attachments) else { return }
                galleryFlow = session; attachmentView = row
                stack.removeArrangedSubview(attachments); attachments.removeFromSuperview()
                stack.insertArrangedSubview(row, at: index)
                control.update(field, true)
                self?.galleryControl = control
                self?.galleryFlow = session
            }
        }
        if interactive {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if scenario == "form-flow-v2" {
                    if let field = Self.find("form-list.input", in: stack) as? UITextField { field.text = "Example item" }
                    (Self.find("form-list.add", in: stack) as? UIButton)?.sendActions(for: .touchUpInside)
                    if let chip = Self.find("form-days.tuesday", in: stack) as? UKChipButton { chip.sendActions(for: .touchUpInside) }
                    try? await Task.sleep(for: .seconds(1))
                    (Self.find("form-rows.add", in: stack) as? UIButton)?.sendActions(for: .touchUpInside)
                    scroll.scrollRectToVisible(rows.convert(rows.bounds, to: scroll), animated: true)
                    try? await Task.sleep(for: .seconds(1))
                    (Self.find("form-rows.r2.Move Up", in: stack) as? UIButton)?.sendActions(for: .touchUpInside)
                    try? await Task.sleep(for: .seconds(1))
                    (Self.find("form-rows.r1.Remove", in: stack) as? UIButton)?.sendActions(for: .touchUpInside)
                    choose("two")
                    scroll.scrollRectToVisible(attachments.convert(attachments.bounds, to: scroll), animated: true)
                    try? await Task.sleep(for: .seconds(1))
                    pickDemo.sendActions(for: .touchUpInside)
                    try? await Task.sleep(for: .seconds(1))
                    uploadDemo.sendActions(for: .touchUpInside)
                    try? await Task.sleep(for: .seconds(1))
                    if let attachmentView, let remove = HostedDescendant.button("Remove", in: attachmentView) {
                        remove.sendActions(for: .touchUpInside)
                        if galleryFlow?.engine.attachments("files").isEmpty == true { attachmentStatus.text = "Removed" }
                    }
                } else if scenario == "bound-controls" {
                    (Self.find("bound-color.warm", in: stack) as? UIButton)?.sendActions(for: .touchUpInside)
                    try? await Task.sleep(for: .milliseconds(600))
                    if let kelvin = Self.find("bound-color.kelvin", in: stack) as? UISlider { kelvin.value = 22; kelvin.sendActions(for: .valueChanged) }
                    try? await Task.sleep(for: .milliseconds(600))
                    hold.sendActions(for: .touchDown); hold.sendActions(for: .touchUpInside)
                    try? await Task.sleep(for: .milliseconds(600))
                    hold.sendActions(for: .touchDown); try? await Task.sleep(for: .milliseconds(800)); hold.sendActions(for: .touchUpInside)
                    try? await Task.sleep(for: .milliseconds(600))
                    if let field = Self.find("bound-text" + ".input", in: stack) as? UITextField { field.text = "Example message"; field.sendActions(for: .editingChanged) }
                    try? await Task.sleep(for: .milliseconds(600))
                    (Self.find("bound-text" + ".submit", in: stack) as? UIButton)?.sendActions(for: .touchUpInside)
                    try? await Task.sleep(for: .milliseconds(600))
                    time.picker.date = time.picker.date.addingTimeInterval(3600); time.picker.sendActions(for: .valueChanged)
                    try? await Task.sleep(for: .milliseconds(600))
                    date.picker.date = date.picker.date.addingTimeInterval(86_400); date.picker.sendActions(for: .valueChanged)
                    try? await Task.sleep(for: .milliseconds(600))
                    slider.accessibilityIncrement(); slider.accessibilityIncrement()
                    scroll.scrollRectToVisible(date.convert(date.bounds, to: scroll), animated: true)
                } else {
                    if let chip = Self.find("form-days.tuesday", in: stack) as? UKChipButton { chip.sendActions(for: .touchUpInside) }
                    hold.sendActions(for: .touchDown); try? await Task.sleep(for: .seconds(1)); hold.sendActions(for: .touchUpInside)
                    if scenario == "schedule-editor", let button = Self.find("example_schedule.monday.copy", in: schedule) as? UIButton {
                        button.sendActions(for: .touchUpInside)
                        try? await Task.sleep(for: .seconds(1))
                        if let navigation = self.presentedViewController as? UINavigationController, let sheet = navigation.topViewController,
                           let chip = Self.find("example_schedule.copy.tuesday", in: sheet.view) as? UKChipButton {
                            chip.sendActions(for: .touchUpInside)
                            try? await Task.sleep(for: .seconds(1))
                            if let item = sheet.navigationItem.rightBarButtonItem, let action = item.action {
                                UIApplication.shared.sendAction(action, to: item.target, from: item, for: nil)
                            }
                        }
                    }
                }
            }
        }
    }
    private static func find(_ id: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == id { return root }
        for child in root.subviews { if let found = find(id, in: child) { return found } }
        return nil
    }
    private var galleryControl: UKServerUIFormControl?
    private var galleryFlow: UKServerUIFormFlowSession?
    private static func attachmentFlow() -> (ServerUICompositionDocument.Form, ServerUIFormFlow) {
        let field = ServerUIFormFlow.Field(id: "files", key: nil, label: "Files", control: .attachments(.init(sources: ["photos", "files"],
            accept: ["image/*", "application/pdf"], maxFiles: 3, maxFileBytes: 15_728_640, addLabel: "Add Attachment", operation: "upload")),
            placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil)
        let upload = ServerUIFormFlow.Operation(id: "upload", kind: .response, service: "", target: nil, data: [], timeoutSeconds: 2,
            mode: .blocking, busyText: nil, when: nil, reuse: false, idempotencyKey: nil, failWhen: nil, failureText: .literal(.string("Upload failed")),
            blocksSubmit: false, assign: [], then: [], status: [], exitWhileBusy: nil, http: .init(requestId: "demo-upload", upload: true))
        let save = ServerUIFormFlow.Operation(id: "save", kind: .response, service: "demo_catalog.save_entry", target: nil,
            data: [.uploads(key: "files", field: "files", path: ["id"], when: nil)], timeoutSeconds: 2, mode: .blocking, busyText: nil,
            when: nil, reuse: false, idempotencyKey: nil, failWhen: nil, failureText: .literal(.string("Save failed")), blocksSubmit: false,
            assign: [], then: [], status: [], exitWhileBusy: nil)
        let step = ServerUIFormFlow.Step(id: "details", title: "Details", instructions: [], groups: [.init(id: "main", title: nil, footer: nil,
            visibleWhen: nil, fields: [field])], primary: .init(label: .literal(.string("Upload")), actions: [.submit], enabledWhen: nil), secondary: nil, onEnter: [])
        let flow = ServerUIFormFlow(title: "Attachments", subtitle: nil, draft: [], steps: [step], operations: [upload, save],
            submit: .init(operation: "save", ensure: [], requires: nil, requiresText: nil, done: .init(mode: .confirm,
            title: .literal(.string("Done")), message: nil), refresh: []), exit: nil, unavailableText: nil)
        var definition = ServerUICompositionDocument.Form(node: .init(id: "formflow", title: "Attachments", span: 1), providerId: "",
            fields: [.init(key: "files", label: "Files", control: .text)], saveLabel: "Upload", selectionOnly: false, success: nil)
        definition.flow = flow
        return (definition, flow)
    }
}

private struct GalleryFormReading: ServerUIReading {
    var viewer: ServerUIViewer? { nil }
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
}

@MainActor private final class GalleryFormHost: ServerUIFormFlowHost {
    private(set) var uploads: [String] = []
    func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue {
        if request.id == "upload" {
            try await Task.sleep(for: .milliseconds(200))
            let id = request.upload?.id ?? "file"; uploads.append(id); return .object(["id": .string(id)])
        }
        return .object(["success": .bool(true)])
    }
    func now() -> Date { Date() }
    var timeZone: TimeZone { .current }
    func uuid() -> String { UUID().uuidString }
    func refresh(_ target: ServerUIFormFlow.Refresh) async throws {}
    func sleep(_ duration: Duration) async throws { try await Task.sleep(for: duration) }
    func serviceNames() async throws -> Set<String> { ["demo_catalog.save_entry"] }
}

@MainActor private enum HostedDescendant {
    static func button(_ title: String, in root: UIView) -> UIButton? {
        if let button = root as? UIButton, button.title(for: .normal) == title { return button }
        for child in root.subviews { if let button = button(title, in: child) { return button } }
        return nil
    }
}

private final class GalleryScheduleReading: ServerUIReading, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: JSONValue = .object(["version": .number(1), "entries": .array([.object(["id": .string("one"), "label": .string("Morning"), "days": .array([.string("monday")]), "time": .string("07:00")])])])
    var value: JSONValue { get { lock.lock(); defer { lock.unlock() }; return stored } set { lock.lock(); defer { lock.unlock() }; stored = newValue } }
    var viewer: ServerUIViewer? { nil }
    func read(sourceId: String, path: [String]) -> ServerUIReadResult { .value(value) }
    func viewerPersonState() -> ServerUIReadResult { .unavailable }
}
@MainActor private final class GalleryScheduleCaller: HassServiceCalling {
    let reading: GalleryScheduleReading
    init(reading: GalleryScheduleReading) { self.reading = reading }
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        if let value = data["value"] as? JSONValue { reading.value = value }
        else if let value = data["value"], JSONSerialization.isValidJSONObject(value), let bytes = try? JSONSerialization.data(withJSONObject: value), let decoded = try? JSONDecoder().decode(JSONValue.self, from: bytes) { reading.value = decoded }
    }
}
#endif
