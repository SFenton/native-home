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
    private var form: UKServerUIFormView?
    private var host: GalleryFormHost?

    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .systemBackground; title = "Form Inputs"
        view.overrideUserInterfaceStyle = .light
        let scenario = ProcessInfo.processInfo.environment["FENTON_GALLERY_CAPTURE"] ?? ""
        if scenario == "form-flow-v2" { mountFlow(); return }
        let scroll = UIScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(scroll)
        scroll.ukPin(to: view)
        let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 16
        stack.layoutMargins = .init(top: 8, left: 16, bottom: 8, right: 16); stack.isLayoutMarginsRelativeArrangement = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        if scenario == "bound-controls" {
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
        let schedule = UKServerUIScheduleEditorView()
        let reading = GalleryScheduleReading(), caller = GalleryScheduleCaller(reading: reading)
        let context = UKContext(store: EntityStore(), caller: caller), runner = UKServerUICallRunner(context: context)
        var definition = ServerUIScheduleEditor(node: .init(id: "example_schedule", title: "Schedule", span: 1), scheduleId: "", scheduleEntityId: "",
            labels: .init(add: "Add Entry", empty: "Empty", loading: "Loading", readOnly: "Read only", activeSuffix: "Active", newTitle: "New Entry", editTitle: "Edit Entry", deleteConfirm: "Delete", nameLabel: "Name"),
            defaults: .init(label: "Entry", days: [.monday], time: "07:00"))
        definition.storage = "json"; definition.timeMode = "point"; definition.grouping = "weekday"; definition.copyToDays = .init(label: "Copy to Days", existing: "keep")
        definition.json = .init(value: .init(sourceId: "example_schedule_source", path: ["attributes", "schedule"]), saveAction: .service(.init(domain: "example", service: "save", data: ["value": .control])))
        schedule.configure(reader: reading, runner: runner); schedule.bind(definition, store: InMemoryHassScheduleStore(), context: context)
        let hold = UIButton(type: .system); hold.setTitle("Hold repeat", for: .normal); hold.accessibilityIdentifier = "bound-hold"
        var count = 0; let counter = UILabel(); counter.text = "0 calls"; counter.accessibilityIdentifier = "bound-hold.count"
        let holdRepeat = UKHoldRepeat(initial: 0.4, interval: 0.2) { done in count += 1; counter.text = "\(count) calls"; done(true) }
        hold.addAction(UIAction { _ in holdRepeat.begin() }, for: .touchDown)
        hold.addAction(UIAction { _ in holdRepeat.end() }, for: .touchUpInside)
        hold.addAction(UIAction { _ in holdRepeat.cancel() }, for: [.touchUpOutside, .touchCancel])
        let views: [UIView] = scenario == "bound-controls" ? [color, slider, hold, counter, text, time, date] :
            scenario == "schedule-editor" ? [schedule] : [color, slider, schedule, text, time, date, hold, counter]
        views.forEach { stack.addArrangedSubview($0) }
    }

    private func mountFlow() {
        let scroll = UIScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(scroll); scroll.ukPin(to: view)
        let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 12
        stack.layoutMargins = .init(top: 8, left: 16, bottom: 8, right: 16); stack.isLayoutMarginsRelativeArrangement = true
        stack.translatesAutoresizingMaskIntoConstraints = false; scroll.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor), stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor), stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)])
        let status = UILabel(); status.text = "No attachments"; status.accessibilityIdentifier = "form-files.status"; status.numberOfLines = 0
        let pick = UIButton(type: .system); pick.setTitle("Demo pick", for: .normal); pick.accessibilityIdentifier = "gallery.form.demoPick"
        let submit = UIButton(type: .system); submit.setTitle("Upload", for: .normal); submit.accessibilityIdentifier = "gallery.form.submit"
        for button in [pick, submit] { button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true; button.isAccessibilityElement = true }
        let actions = UIStackView(arrangedSubviews: [pick, submit]); actions.axis = .horizontal; actions.distribution = .fillEqually
        actions.isAccessibilityElement = false
        let form = UKServerUIFormView(); form.accessibilityIdentifier = "gallery.form"; form.heightAnchor.constraint(greaterThanOrEqualToConstant: 1000).isActive = true
        let host = GalleryFormHost(); self.host = host; self.form = form
        let (definition, flow) = Self.flow()
        form.bind(definition, factory: UKServerUIFormFlowFactory.make(definition, flow: flow, host: host, reader: GalleryFormReading()),
                  parent: self, context: .sheetPlaceholder)
        stack.addArrangedSubview(actions); stack.addArrangedSubview(status); stack.addArrangedSubview(form)
        pick.addAction(UIAction { [weak form, weak status] _ in
            guard let form, let row = form.control("formflow.details.files")?.view as? UKAttachmentsView else { status?.text = "Attachment control unavailable"; return }
            row.picked(.init(id: "demo-file", identity: "demo-file", data: Data([1, 2, 3]), contentType: "application/pdf", filename: "example.pdf"))
            if let session = form.session as? UKServerUIFormFlowSession, let file = session.engine.attachments("files").last { status?.text = "Picked \(file.filename)" }
        }, for: .touchUpInside)
        submit.addAction(UIAction { [weak form, weak status, weak host] _ in
            guard let form else { return }; form.save()
            Task { @MainActor [weak form, weak status, weak host] in
                for _ in 0..<60 {
                    if let session = form?.session as? UKServerUIFormFlowSession, session.engine.done {
                        status?.text = "Uploaded \(host?.uploads.count ?? 0) file(s)"; return
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                if let session = form?.session as? UKServerUIFormFlowSession, let error = session.engine.error { status?.text = error }
            }
        }, for: .touchUpInside)
    }

    private static func flow() -> (ServerUICompositionDocument.Form, ServerUIFormFlow) {
        func field(_ id: String, _ key: String?, _ label: String, _ control: ServerUIFormFlow.Control) -> ServerUIFormFlow.Field {
            .init(id: id, key: key, label: label, control: control, placeholder: nil, required: false, visibleWhen: nil, enabledWhen: nil)
        }
        let fields = [
            field("items", "items", "Items", .stringList(.init(addLabel: "Add", placeholder: "Item"))),
            field("days", "days", "Weekdays", .weekdaySelect),
            field("rows", "rows", "Rows", .repeatingGroup(.init(itemTitle: "Row {n}", addLabel: "Add Row", removeLabel: "Remove", reorder: true,
                fields: [.init(key: "time", label: "Time", control: "time"), .init(key: "number", label: "Number", control: "number"),
                         .init(key: "choice", label: "Choice", control: "choice")]))),
            field("choice", "choice", "Dynamic choice", .choice),
            field("files", nil, "Files", .attachments(.init(sources: ["photos", "files"], accept: ["image/*", "application/pdf"],
                maxFiles: 3, maxFileBytes: 15_728_640, addLabel: "Add Attachment", operation: "upload")))
        ]
        let draft = [
            ServerUIFormFlow.DraftKey(key: "items", kind: .stringList, maxItems: 10, itemMaxLength: 80),
            .init(key: "days", kind: .weekdays, initial: .literal(.array([.string("monday")]))),
            .init(key: "rows", kind: .records, initial: .literal(.array([.object(["id": .string("seed"), "values": .object(["time": .string("07:00"), "number": .number(2), "choice": .string("one")])])])), minItems: 0, maxItems: 10,
                  fields: [.init(key: "time", kind: .time, initial: .literal(.string("08:00"))), .init(key: "number", kind: .number, initial: .literal(.number(3)), bounds: .init(min: 0, max: 100, step: 1)),
                           .init(key: "choice", kind: .choice, initial: .literal(.string("two")), options: [.init(value: "one", label: "One"), .init(value: "two", label: "Two")])]),
            .init(key: "choice", kind: .choice, initial: .literal(.string("one")), options: [.init(value: "one", label: "One"), .init(value: "two", label: "Two")],
                  optionsFrom: .init(from: .source(.init(sourceId: "example_choices", path: ["items"])), valuePath: ["value"], labelPath: ["label"]))
        ]
        let upload = ServerUIFormFlow.Operation(id: "upload", kind: .response, service: "", target: nil, data: [], timeoutSeconds: 2,
            mode: .blocking, busyText: nil, when: nil, reuse: false, idempotencyKey: nil, failWhen: nil, failureText: .literal(.string("Upload failed")),
            blocksSubmit: false, assign: [], then: [], status: [], exitWhileBusy: nil, http: .init(requestId: "demo-upload", upload: true))
        let save = ServerUIFormFlow.Operation(id: "save", kind: .response, service: "demo_catalog.save_entry", target: nil,
            data: [.uploads(key: "files", field: "files", path: ["id"], when: nil)], timeoutSeconds: 2, mode: .blocking, busyText: nil,
            when: nil, reuse: false, idempotencyKey: nil, failWhen: nil, failureText: .literal(.string("Save failed")), blocksSubmit: false,
            assign: [], then: [], status: [], exitWhileBusy: nil)
        let step = ServerUIFormFlow.Step(id: "details", title: "Details", instructions: [], groups: [.init(id: "main", title: nil, footer: nil,
            visibleWhen: nil, fields: fields)], primary: .init(label: .literal(.string("Upload")), actions: [.submit], enabledWhen: nil), secondary: nil, onEnter: [])
        let flow = ServerUIFormFlow(title: "Form Inputs", subtitle: nil, draft: draft, steps: [step], operations: [upload, save],
            submit: .init(operation: "save", ensure: [], requires: nil, requiresText: nil, done: .init(mode: .confirm,
            title: .literal(.string("Done")), message: nil), refresh: []), exit: nil, unavailableText: nil)
        var definition = ServerUICompositionDocument.Form(node: .init(id: "formflow", title: "Form Inputs", span: 1), providerId: "",
            fields: [], saveLabel: "Upload", selectionOnly: false, success: nil)
        definition.flow = flow
        return (definition, flow)
    }
}

private struct GalleryFormReading: ServerUIReading {
    var viewer: ServerUIViewer? { nil }
    func read(sourceId: String, path: [String]) -> ServerUIReadResult {
        sourceId == "example_choices" ? .value(.array([.object(["value": .string("one"), "label": .string("One")]), .object(["value": .string("two"), "label": .string("Two")])])) : .unavailable
    }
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
