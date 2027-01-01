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
        let color = UKColorPickerControl(title: "Color", presets: [], identifier: "bound-color") { _ in }
        let time = UKClockTimeField.make(title: "Time", time: "07:00", identifier: "bound-time") { _ in }
        let date = UKDatePickerLine(title: "Date", mode: .date, date: Date(), identifier: "bound-date") { _ in }
        let slider = UKValueSliderRow("Decimal slider", value: 0.3, identifier: "bound-slider", range: 0...1, step: 0.1, format: "{value}") { _ in }
        slider.ticks(interval: 0.1, labels: [0: "0", 1: "1"])
        let rows = UKRepeatingRowsView(config: .init(itemTitle: "Row {n}", addLabel: "Add Row", removeLabel: "Remove", reorder: true,
            fields: [.init(key: "time", label: "Time", control: "time")]), identifier: "form-rows") {}
        rows.show([.object(["id": .string("r1"), "values": .object(["time": .string("07:00")])])], edit: { _, _, _ in }, move: { _, _ in }, remove: { _ in })
        let attachments = UKAttachmentsView(config: .init(sources: ["photos", "files"], accept: ["image/*", "application/pdf"], maxFiles: 3, maxFileBytes: 15_728_640, addLabel: "Add Attachment", operation: "upload"), identifier: "form-files") { _ in }
        let schedule = UILabel(); schedule.text = "Schedule • Weekday grouping • 07:00"; schedule.accessibilityIdentifier = "schedule.weekday"
        let hold = UIButton(type: .system); hold.setTitle("Hold repeat", for: .normal); hold.accessibilityIdentifier = "bound-hold"
        var count = 0; let counter = UILabel(); counter.text = "0 calls"; counter.accessibilityIdentifier = "bound-hold.count"
        let repeatControl = UKHoldRepeat(initial: 0.4, interval: 0.2) { done in count += 1; counter.text = "\(count) calls"; done(true) }
        hold.addAction(UIAction { _ in repeatControl.begin() }, for: .touchDown)
        hold.addAction(UIAction { _ in repeatControl.end() }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let copy = UIButton(type: .system); copy.setTitle("Copy to Days", for: .normal); copy.accessibilityIdentifier = "schedule.copy"
        copy.addAction(UIAction { _ in let picker = UKWeekdayPicker(title: "Copy to Days", days: [], identifier: "schedule.copy.days") { _ in }; stack.addArrangedSubview(picker) }, for: .touchUpInside)
        [text, list, weekdays, rows, attachments, color, time, date, slider, hold, counter, schedule, copy].forEach { stack.addArrangedSubview($0) }
        if ProcessInfo.processInfo.environment["FENTON_GALLERY_INTERACTIVE"] == "1" {
            Task { @MainActor [weak self] in
                for (index, action) in [ { [weak weekdays] in if let weekday = weekdays?.subviews.compactMap({ $0 as? UKChipButton }).first { weekday.sendActions(for: .touchUpInside) } },
                    { [weak hold] in hold?.sendActions(for: .touchDown) },
                    { [weak hold] in hold?.sendActions(for: .touchUpInside) },
                    { [weak copy] in copy?.sendActions(for: .touchUpInside) } ].enumerated() {
                    try? await Task.sleep(for: .seconds(index == 2 ? 2 : 1))
                    guard self != nil else { return }; action()
                }
            }
        }
    }
}
#endif
