@testable import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor final class UKHostedBoundInputsTests: XCTestCase {
    func testDecimalSliderAndTextSubmitUseExplicitValues() {
        var value: Double?
        let slider = UKValueSliderRow("Level", value: 0, identifier: "bound-slider", range: 0...1, step: 0.1, format: "{value}") { value = $0 }
        slider.accessibilityIncrement(); slider.accessibilityIncrement(); slider.accessibilityIncrement()
        XCTAssertEqual(value, 0.3)
        var text: String?
        let row = UKTextSubmitRow(title: "Text", label: "Send", placeholder: nil, identifier: "bound-text") { text = $0 }
        let field = row.arrangedSubviews.compactMap { $0 as? UITextField }.first
        field?.text = "  example  "
        XCTAssertTrue(row.textFieldShouldReturn(field!))
        XCTAssertEqual(text, "example")
    }
    func testRepeatingRowsUseTypedControlsAndRowPredicates() {
        let config = ServerUIFormFlow.Repeat(itemTitle: "Row {n}", addLabel: "Add", removeLabel: "Remove", fields: [
            .init(key: "number", label: "Number", control: "number"),
            .init(key: "time", label: "Time", control: "time"),
            .init(key: "choice", label: "Choice", control: "choice"),
            .init(key: "hidden", label: "Hidden", control: "text", visibleWhen: .all([]))
        ])
        let view = UKRepeatingRowsView(config: config, identifier: "rows", definitions: ["choice": .init(key: "choice", kind: .choice, options: [.init(value: "one", label: "One")])],
            visible: { _, _, predicate in predicate == nil }, enabled: { _, _, _ in true }, add: {})
        let row = JSONValue.object(["id": .string("r1"), "values": .object(["number": .number(3), "time": .string("07:00")])])
        view.show([row], edit: { _, _, _ in }, move: { _, _ in }, remove: { _ in })
        XCTAssertTrue(HostedPage.descendants(of: view).contains { $0 is UIDatePicker })
        XCTAssertTrue(HostedPage.descendants(of: view).contains { $0 is UKTodoPickerRow })
        XCTAssertFalse(HostedPage.descendants(of: view).contains { $0.accessibilityIdentifier == "rows.r1.hidden" })
    }
    func testHighPrecisionSliderUsesIntegerIndexes() {
        let row = UKValueSliderRow("Precision", value: 999999, identifier: "precision", range: 999999...999999.001, step: 0.000001, format: "{value}") { _ in }
        let slider = HostedPage.descendants(of: row).compactMap { $0 as? UISlider }.first
        XCTAssertEqual(slider?.minimumValue, 0)
        XCTAssertEqual(slider?.maximumValue, 1000)
        row.accessibilityIncrement()
        XCTAssertEqual(row.value, 999999.000001, accuracy: 0.0000001)
    }
    func testDualColorWellUsesAuthoredHSWhileActiveModeIsKelvin() async {
        let action = ServerUICallService(domain: "example", service: "set")
        let channels = [
            ServerUICompositionDocument.BoundControl.Color.Channel(mode: "hs", value: .structured(.init(sourceId: "example_color", path: ["attributes", "hs"])), action: action, range: nil),
            .init(mode: "kelvin", value: .operand(.literal(.number(3000))), action: action, range: .init(minimum: 2000, maximum: 6000, step: 100))
        ]
        var sent: String?
        let view = UKColorPickerControl(title: "Color", presets: [], identifier: "color", channels: channels) { mode, _ in sent = mode }
        view.quiet(10); view.active("kelvin")
        let well = HostedPage.descendants(of: view).compactMap { $0 as? UIColorWell }.first!
        well.selectedColor = UIColor(hue: 0.5, saturation: 0.8, brightness: 1, alpha: 1); well.sendActions(for: .valueChanged)
        let done = await FeatureHost.settleAsync(until: { sent != nil })
        XCTAssertTrue(done); XCTAssertEqual(sent, "hs")
    }
    func testUnavailableActiveKelvinFallsBackToHSAndRefreshesAllChannels() async {
        typealias D = ServerUICompositionDocument
        let hs = ServerUICallService(domain: "example", service: "hs")
        let kelvin = ServerUICallService(domain: "example", service: "kelvin")
        var control = D.BoundControl(node: .init(id: "color", title: "Color", span: 1), icon: nil, kind: .colorPicker, surface: .row,
            isOn: nil, value: nil, range: nil, valueFormat: nil, options: [], onAction: nil, offAction: nil, action: nil, unavailableText: "Unavailable")
        control.color = .init(channels: [
            .init(mode: "hs", value: .structured(.init(sourceId: "example_hs", path: ["value"])), action: hs),
            .init(mode: "kelvin", value: .structured(.init(sourceId: "example_kelvin", path: ["value"])), action: kelvin,
                  range: .init(minimum: 2000, maximum: 6000, step: 100))
        ], activeMode: .literal(.string("kelvin")), presets: [])
        control.commit = .settle(quietMs: 10)
        let bindings = UKServerUIBindings(sources: [], context: .sheetPlaceholder)
        var values: [String: JSONValue] = ["example_hs": .array([.number(120), .number(70)])]
        var sent: (String, String, JSONValue)?
        func binding() -> UKServerUIBoundBinding {
            let snapshot = values
            var reader = UKServerUIReader(bindings: bindings, viewerSource: UKServerUIViewerSource(), runner: nil)
            reader[keyPath: \.local] = { snapshot[$0] }
            var binding = UKServerUIBoundBinding(control: control, reader: reader) { _, _, _ in }
            binding.sendResult = { call, value, slot, done in sent = (call.service, slot, value); done(true) }
            return binding
        }
        let view = UKServerUILocalControl()
        view.apply(binding(), surface: .page)
        XCTAssertEqual(binding().value(), .array([.number(120), .number(70)]))
        let picker = view.drawnControl as! UKColorPickerControl
        let well = HostedPage.descendants(of: picker).compactMap { $0 as? UIColorWell }.first!
        let slider = HostedPage.descendants(of: picker).compactMap { $0 as? UISlider }.first!
        var hue: CGFloat = 0, saturation: CGFloat = 0
        XCTAssertNotNil(well.selectedColor)
        well.selectedColor?.getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
        XCTAssertEqual(hue, 120.0 / 360, accuracy: 0.01); XCTAssertEqual(saturation, 0.7, accuracy: 0.01)
        XCTAssertTrue(picker.isUserInteractionEnabled)

        values = ["example_hs": .array([.number(240), .number(50)]), "example_kelvin": .number(4100)]
        view.apply(binding(), surface: .page)
        XCTAssertEqual(binding().value(), .number(4100))
        XCTAssertEqual(slider.value, 21)
        well.selectedColor?.getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
        XCTAssertEqual(hue, 240.0 / 360, accuracy: 0.01); XCTAssertEqual(saturation, 0.5, accuracy: 0.01)

        values = ["example_hs": .array([.number(240), .number(50)]), "example_kelvin": .null]
        view.apply(binding(), surface: .page)
        XCTAssertEqual(binding().value(), .array([.number(240), .number(50)]))
        XCTAssertTrue(picker.isUserInteractionEnabled)
        well.selectedColor = UIColor(hue: 0.1, saturation: 0.4, brightness: 1, alpha: 1); well.sendActions(for: .valueChanged)
        let done = await FeatureHost.settleAsync(until: { sent != nil })
        XCTAssertTrue(done); XCTAssertEqual(sent?.0, "hs"); XCTAssertEqual(sent?.1, "hs")
        XCTAssertEqual(sent?.2.array?.count, 2)

        values = [:]
        view.apply(binding(), surface: .page)
        XCTAssertNil(binding().value()); XCTAssertFalse(picker.isUserInteractionEnabled)
    }
    func testHoldFirstSynchronousFailureDoesNotScheduleRepeats() async {
        var calls = 0
        let hold = UKHoldRepeat(initial: 0.01, interval: 0.01) { done in calls += 1; done(false) }
        hold.begin(); await FeatureHost.settleAsync(0.08)
        XCTAssertEqual(calls, 1)
    }
    func testAdminAttachmentIDsSurviveRemovingFirstImage() {
        let a = AdminTodoUpload.Image(data: Data([1]), filename: "a.png", mimeType: "image/png")
        let b = AdminTodoUpload.Image(data: Data([2]), filename: "b.png", mimeType: "image/png")
        let ids = UKAdminTodoAttachments.identifiers([a,b], previous: [], ids: [])
        let next = UKAdminTodoAttachments.identifiers([b], previous: [a,b], ids: ids)
        XCTAssertEqual(next, [ids[1]])
        XCTAssertNotEqual(ids[0], ids[1])
    }
    func testDetachedAttachmentIDsPurgeRawDataImmediately() {
        let a = ServerUIUploadPayload(id: "a", identity: "", data: Data([1]), contentType: "image/png", filename: "a.png")
        let b = ServerUIUploadPayload(id: "b", identity: "", data: Data([2]), contentType: "image/png", filename: "b.png")
        let view = UKAttachmentsView(config: .init(sources: ["photos"], accept: ["image/png"], maxFiles: 2, maxFileBytes: 100, addLabel: "Add", operation: "upload"), identifier: "attachments") { _ in }
        view.show([a, b], failed: nil)
        XCTAssertEqual(Set(view.rowFiles.keys), ["a", "b"])
        view.show([b], failed: nil)
        XCTAssertEqual(Set(view.rowFiles.keys), ["b"])
        XCTAssertNil(view.rowFiles["a"])
        XCTAssertEqual(view.rowFiles["b"]?.data, b.data)
        XCTAssertEqual(view.arrangedSubviews.count, 2)
        view.show([], failed: nil)
        XCTAssertTrue(view.rowFiles.isEmpty)
        XCTAssertEqual(view.arrangedSubviews.count, 1)
    }
    func testPickerDeliversWithoutCachingOutsideActiveRows() {
        let file = ServerUIUploadPayload(id: "file", identity: "", data: Data([1, 2, 3]), contentType: "image/png", filename: "file.png")
        var delivered: [String] = []
        let view = UKAttachmentsView(config: .init(sources: ["photos"], accept: ["image/png"], maxFiles: 2, maxFileBytes: 100, addLabel: "Add", operation: "upload"), identifier: "attachments") { delivered.append($0.id) }
        view.picked(file)
        XCTAssertEqual(delivered, ["file"])
        XCTAssertEqual(view.remaining, 0)
        XCTAssertTrue(view.rowFiles.isEmpty)
        view.show([file], failed: nil)
        XCTAssertEqual(view.rowFiles["file"]?.data, file.data)
        view.show([], failed: nil)
        XCTAssertTrue(view.rowFiles.isEmpty)
        XCTAssertEqual(view.remaining, 0)
    }
    func testDateLimitsReverseAndRecover() {
        let picker = UKDatePickerLine(title: "Date", mode: .date, date: Date(), identifier: "date") { _ in }
        picker.applyLimits(min: "2027-01-02", max: "2027-01-01"); XCTAssertFalse(picker.picker.isEnabled)
        picker.applyLimits(min: "2027-01-01", max: "2027-01-02"); XCTAssertTrue(picker.picker.isEnabled)
    }
}
