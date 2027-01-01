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
        let scroll = UIScrollView(); view.addSubview(scroll); scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor), scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)])
        let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 16; stack.layoutMargins = .init(top: 8, left: 16, bottom: 8, right: 16); stack.isLayoutMarginsRelativeArrangement = true
        scroll.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor), stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor), stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)])
        let text = UKTextSubmitRow(title: "Text submit", label: "Send", placeholder: "Type here", identifier: "bound-text") { _ in }
        let list = UKStringListView(label: "Add", placeholder: "Item", identifier: "form-list") { _ in }
        let weekdays = UKWeekdayPicker(title: "Weekdays", days: [.monday], identifier: "form-days") { _ in }
        let color = UKColorPickerControl(title: "Color", presets: [], identifier: "bound-color", channels: [
            .init(mode: "hs", value: .structured(.init(sourceId: "example_color", path: ["attributes", "hs_color"])), action: .init(domain: "example", service: "set")),
            .init(mode: "kelvin", value: .operand(.literal(.number(3000))), action: .init(domain: "example", service: "set"), range: .init(minimum: 2000, maximum: 6000, step: 100))
        ]) { _, _ in }
        let time = UKClockTimeField.make(title: "Time", time: "07:00", identifier: "bound-time") { _ in }
        let date = UKDatePickerLine(title: "Date", mode: .date, date: Date(), identifier: "bound-date") { _ in }
        let slider = UKValueSliderRow("Decimal slider", value: 0.3, identifier: "bound-slider", range: 0...1, step: 0.1, format: "{value}") { _ in }
        slider.ticks(interval: 0.1, labels: [0: "0", 1: "1"])
        let rows = UKRepeatingRowsView(config: .init(itemTitle: "Row {n}", addLabel: "Add Row", removeLabel: "Remove", reorder: true,
            fields: [.init(key: "time", label: "Time", control: "time")]), identifier: "form-rows") {}
        rows.show([.object(["id": .string("r1"), "values": .object(["time": .string("07:00")])])], edit: { _, _, _ in }, move: { _, _ in }, remove: { _ in })
        let attachments = UKAttachmentsView(config: .init(sources: ["photos", "files"], accept: ["image/*", "application/pdf"], maxFiles: 3, maxFileBytes: 15_728_640, addLabel: "Add Attachment", operation: "upload"), identifier: "form-files") { _ in }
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
        hold.addAction(UIAction { _ in repeatControl.end() }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        [color, slider, schedule, rows, text, list, weekdays, attachments, time, date, hold, counter].forEach { stack.addArrangedSubview($0) }
        if ProcessInfo.processInfo.environment["FENTON_GALLERY_INTERACTIVE"] == "1" {
            Task { @MainActor [weak self] in
                for (index, action) in [ { [weak weekdays] in if let weekday = weekdays?.subviews.compactMap({ $0 as? UKChipButton }).first { weekday.sendActions(for: .touchUpInside) } },
                    { [weak hold] in hold?.sendActions(for: .touchDown) },
                    { [weak hold] in hold?.sendActions(for: .touchUpInside) },
                    { [weak schedule] in if let schedule, let button = Self.find("example_schedule.monday.copy", in: schedule) as? UIButton { button.sendActions(for: .touchUpInside) } } ].enumerated() {
                    try? await Task.sleep(for: .seconds(index == 2 ? 2 : 1))
                    guard self != nil else { return }; action()
                }
            }
        }
    }
    private static func find(_ id: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == id { return root }
        for child in root.subviews { if let found = find(id, in: child) { return found } }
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
