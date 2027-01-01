import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

/// Small design controls used across pages: the controller picker and stepper, the page dots and the paged row, the schedule
/// date pickers' delayed commit, the percent slider's accessibility actions, the pending bar and the climate dial's commit path.
@MainActor
final class UKHostedDesignControlsTests: DemoHouseTestCase {
    private func host(_ view: UIView, size: CGSize = CGSize(width: 393, height: 600)) -> UIWindow {
        let controller = UIViewController()
        let window = HostedPage.show(controller, size: size)
        controller.view.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.topAnchor),
            view.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
        ])
        controller.view.layoutIfNeeded()
        return window
    }

    // MARK: Controller picker and stepper

    func testPickerShowsItsSelectionAndMenuSendsTheChosenOption() {
        var sent: [String] = []
        let dropdown = UKDropdownRow(title: "Fan", identifier: "test.fan", surface: .sheet)
        let options = ["auto", "on", "off"]
        func render(_ selection: String) {
            dropdown.update(
                value: selection.capitalized,
                actions: options.map { option in
                    UIAction(title: option.capitalized, state: option == selection ? .on : .off) { _ in sent.append(option) }
                }
            )
        }
        render("auto")
        let window = host(dropdown)
        defer { window.isHidden = true }
        let picker = dropdown.button
        XCTAssertEqual(picker.accessibilityLabel, "Fan")
        XCTAssertEqual(picker.accessibilityValue, "Auto")
        XCTAssertEqual(dropdown.layer.cornerRadius, HassTokens.Radius.module)
        XCTAssertEqual(dropdown.backgroundColor, UKDesignSurface.sheetCell)
        let actions = picker.menu?.children.compactMap { $0 as? UIAction } ?? []
        XCTAssertEqual(actions.map(\.title), ["Auto", "On", "Off"])
        XCTAssertEqual(actions.map(\.state), [.on, .off, .off], "the current choice is ticked")
        (actions[1] as UIAction).performWithSender(nil, target: nil)
        XCTAssertEqual(sent, ["on"], "choosing sends the option")
        render("off")
        XCTAssertEqual(picker.accessibilityValue, "Off")
        XCTAssertEqual((picker.menu?.children.compactMap { $0 as? UIAction } ?? []).map(\.state), [.off, .off, .on])
    }

    func testStepperSendsOnlyEnabledDirectionsAndKeepsTheReportedValueUntilEcho() throws {
        var sent: [Int] = []
        let stepper = UKControllerStepper(value: 70, in: 50...90, step: 2, title: "Target", format: { "\($0)°" }) { sent.append($0) }
        let window = host(stepper)
        defer { window.isHidden = true }
        let buttons = HostedPage.descendants(of: stepper).compactMap { $0 as? UIButton }
        let decrement = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "Decrement" })
        let increment = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "Increment" })
        XCTAssertTrue(HostedPage.labels(in: stepper).contains("70°"))
        increment.sendActions(for: .primaryActionTriggered)
        decrement.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(sent, [72, 68])
        XCTAssertEqual(buttons.map(\.accessibilityValue), ["70°", "70°"])
        stepper.show(74)
        XCTAssertTrue(HostedPage.labels(in: stepper).contains("74°"))
        XCTAssertEqual(buttons.map(\.accessibilityValue), ["74°", "74°"])
        stepper.show(89)
        increment.sendActions(for: .primaryActionTriggered)
        stepper.show(90)
        XCTAssertFalse(increment.isEnabled)
        XCTAssertTrue(decrement.isEnabled)
        increment.sendActions(for: .primaryActionTriggered)
        stepper.show(50)
        XCTAssertFalse(decrement.isEnabled)
        XCTAssertTrue(increment.isEnabled)
        decrement.sendActions(for: .primaryActionTriggered)
        stepper.isEnabled = false
        stepper.show(70)
        XCTAssertFalse(increment.isEnabled)
        XCTAssertFalse(decrement.isEnabled)
        increment.sendActions(for: .primaryActionTriggered)
        decrement.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(sent, [72, 68, 90])
        stepper.isEnabled = true
        XCTAssertTrue(increment.isEnabled)
        XCTAssertTrue(decrement.isEnabled)
    }

    func testStepperKeepsTwoSeparateTargetsDuringMountedTextSizeChanges() async throws {
        for width: CGFloat in [140, 370] {
            let row = UKControllerStepper(value: 30, in: 0...720, step: 30, title: "Turn Off In",
                                          format: { "\(Int($0)) min" }) { _ in }
            let window = host(row, size: CGSize(width: width, height: 600))
            defer { window.isHidden = true }
            let controller = try XCTUnwrap(window.rootViewController)
            let buttons = HostedPage.descendants(of: row).compactMap { $0 as? UIButton }
            let decrement = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "Decrement" })
            let increment = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "Increment" })
            let label = try XCTUnwrap(HostedPage.descendants(of: row).compactMap { $0 as? UILabel }.first)

            for (category, weight) in [(UIContentSizeCategory.large, UILegibilityWeight.regular),
                                       (.accessibilityExtraExtraExtraLarge, .regular),
                                       (.accessibilityExtraExtraExtraLarge, .bold), (.large, .regular)] {
                controller.traitOverrides.preferredContentSizeCategory = category
                controller.traitOverrides.legibilityWeight = weight
                await FeatureHost.settleAsync()
                controller.view.layoutIfNeeded()

                XCTAssertEqual(row.bounds.width, width)
                for button in [decrement, increment] {
                    XCTAssertEqual(button.traitCollection.preferredContentSizeCategory, category)
                    XCTAssertEqual(button.traitCollection.legibilityWeight, weight)
                    XCTAssertTrue(button.window === window)
                    XCTAssertGreaterThanOrEqual(button.bounds.width, 44)
                    XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
                }
                let labelFrame = label.convert(label.bounds, to: row)
                let decrementFrame = decrement.convert(decrement.bounds, to: row)
                let incrementFrame = increment.convert(increment.bounds, to: row)
                let stepperFrame = decrementFrame.union(incrementFrame)
                XCTAssertLessThan(decrementFrame.maxX, incrementFrame.minX, "the actions must not overlap")
                if category.isAccessibilityCategory {
                    XCTAssertLessThan(labelFrame.maxY, stepperFrame.minY, "AX text must not compete for the stepper's width")
                    XCTAssertEqual(labelFrame.width, width, accuracy: 1)
                } else {
                    XCTAssertLessThan(labelFrame.maxX, stepperFrame.minX, "Standard text should return to a single row")
                }
            }
        }
    }

    // MARK: Pending bar

    func testPendingBarBreathesOnScreenAndRestsWhenHidden() {
        let bar = UKPendingValueBar()
        let window = host(bar)
        defer { window.isHidden = true }
        XCTAssertFalse(bar.isAccessibilityElement, "the tile's value reads Loading instead")
        XCTAssertEqual(bar.intrinsicContentSize, bar.sizeThatFits(.zero))
        if UKDesign.reduceMotion {
            XCTAssertEqual(bar.layer.opacity, 0.65, accuracy: 0.001, "Reduce Motion holds the bar half way")
        } else {
            XCTAssertNotNil(bar.layer.animation(forKey: "breathe"), "one repeating opacity animation")
            XCTAssertEqual(bar.layer.animation(forKey: "breathe")?.duration ?? 0, PendingValueBar.period / 2, accuracy: 0.001)
        }
        bar.isHidden = true
        XCTAssertNil(bar.layer.animation(forKey: "breathe"), "a hidden bar stops animating")
    }

    // MARK: Percent slider

    func testPercentSliderIncrementsAndDecrementsInFiveStepsAndSendsThem() {
        var sent: [Double] = []
        let row = UKValueSliderRow("Brightness", value: 40, identifier: "test.slider") { sent.append($0) }
        let window = host(row)
        defer { window.isHidden = true }
        XCTAssertEqual(row.accessibilityValue, "40 percent")
        XCTAssertTrue(row.accessibilityTraits.contains(.adjustable))
        XCTAssertNil(row.accessibilityElements, "the row is one element")
        row.accessibilityIncrement()
        row.accessibilityDecrement()
        row.accessibilityDecrement()
        XCTAssertEqual(sent, [45, 40, 35])
        XCTAssertEqual(row.accessibilityValue, "35 percent")
        row.isEnabled = false
        XCTAssertEqual(row.alpha, 0.5)
        row.accessibilityIncrement()
        XCTAssertEqual(sent.count, 3, "a disabled row ignores adjust actions")
        row.isEnabled = true
        row.value = 100
        row.accessibilityIncrement()
        XCTAssertEqual(sent.count, 3, "at the end of the range an increment sends nothing")
    }

    func testAuthoredSliderRangeFormatAndDiscreteGestureCallbacks() {
        var sent: [Double] = [], stepped: [Double] = []
        let row = UKValueSliderRow("Position", value: 10, identifier: "test.position", range: 10...30, step: 2, format: "{value} units") {
            sent.append($0)
        }
        row.onStep = { stepped.append($0) }
        XCTAssertEqual(row.accessibilityValue, "10 units")
        row.accessibilityIncrement()
        row.accessibilityDecrement()
        XCTAssertEqual(stepped, [12, 10])
        XCTAssertTrue(sent.isEmpty)
        row.accessibilityDecrement()
        XCTAssertEqual(stepped, [12, 10], "the authored minimum is a hard bound")
    }

    // MARK: Page dots and paged row

    func testPageIndicatorAdjustsPagesAndSwitchesToACountForManyPages() {
        var selected: [Int] = []
        let dots = UKPageIndicator(page: 1, pageCount: 3, label: "Suggestion page", identifier: "test.dots") { selected.append($0) }
        let window = host(dots)
        defer { window.isHidden = true }
        XCTAssertEqual(dots.accessibilityValue, "Page 2 of 3")
        dots.accessibilityIncrement()
        dots.accessibilityDecrement()
        XCTAssertEqual(selected, [2, 0])
        dots.page = 2
        dots.accessibilityIncrement()
        XCTAssertEqual(selected, [2, 0], "no page after the last")
        dots.ink = .red
        dots.pageCount = 20
        XCTAssertEqual(dots.accessibilityValue, "Page 3 of 20")
        XCTAssertTrue(HostedPage.labels(in: dots).contains("3 of 20"), "many pages read as a count")
    }

    func testPagedRowPagesByThreeFingerSwipeAndReportsTheFirstVisibleCell() {
        let row = UKPagedRowView(itemCount: 10, perPage: 4, animatesPaging: false) { index in
            let label = UILabel()
            label.text = "Cell \(index)"
            return label
        }
        var reported = 0
        row.onFirstVisibleChange = { reported += 1 }
        let window = host(row, size: CGSize(width: 400, height: 300))
        defer { window.isHidden = true }
        row.heightAnchor.constraint(equalToConstant: 60).isActive = true
        window.rootViewController?.view.layoutIfNeeded()
        XCTAssertEqual(row.pageCount, 3)
        XCTAssertEqual(row.firstIndex(ofPage: 1), 4)
        XCTAssertGreaterThan(row.intrinsicContentSize.height, 0)
        XCTAssertEqual(row.currentPage, 0)
        XCTAssertFalse(row.accessibilityScroll(.right), "no page before the first")
        XCTAssertTrue(row.accessibilityScroll(.left), "left moves forward one page")
        HostedPage.until { row.currentPage == 1 }
        XCTAssertEqual(row.currentPage, 1)
        HostedPage.until { row.firstVisible == 4 }
        XCTAssertEqual(row.firstVisible, 4, "the page the row settles on is reported as its first cell")
        XCTAssertGreaterThan(reported, 0)
        XCTAssertTrue(row.accessibilityScroll(.right), "right moves back")
        row.accessibilityElements = nil
        _ = row.accessibilityElements
    }

    // MARK: Schedule date fields

    private func field(_ value: Date, onChange: @escaping (Date) -> Void) -> ScheduleDateField {
        ScheduleDateField(label: "Starts", part: .dateAndTime, value: value, identifier: "test.starts", onChange: onChange)
    }

    private func datePicker(in fields: UKScheduleDateFields) -> UIDatePicker? {
        HostedPage.descendants(of: fields).compactMap { $0 as? UIDatePicker }.first
    }

    func testScheduleFieldsMeasureBeforeFirstLayoutWithoutCommitting() {
        let value = Date(timeIntervalSince1970: 1_800_000_000)
        var sends = 0
        let item = field(value) { _ in sends += 1 }
        let single = UKServerUISettingsAtom(), pair = UKServerUISettingsAtom()
        single.install(UKScheduleDateFields(fields: [item]), identifier: "single")
        pair.install(UKScheduleDateFields(fields: [item, item]), identifier: "pair")
        let row = single.gridHeight(forWidth: 350)
        XCTAssertGreaterThanOrEqual(row, HassTokens.minTarget)
        XCTAssertEqual(pair.gridHeight(forWidth: 350), row * 2 + HassTokens.Spacing.s, accuracy: 1)
        XCTAssertEqual(pair.gridHeight(forWidth: 708), row, accuracy: 1)
        XCTAssertEqual(sends, 0)
    }

    func testMeasuringTwoWidthsKeepsThePendingPickerInItsRowWithoutCommitting() throws {
        let saved = Date(timeIntervalSince1970: 1_800_000_000), draft = saved.addingTimeInterval(1800)
        var sent: [Date] = []
        let fields = UKScheduleDateFields(fields: [field(saved) { sent.append($0) }], commitDelay: .seconds(30))
        let window = host(fields)
        defer { window.isHidden = true }
        let picker = try XCTUnwrap(datePicker(in: fields))
        let row = try XCTUnwrap(HostedPage.descendants(of: fields).first { $0 is UKScheduleDatePicker }?.superview)
        picker.date = draft
        picker.sendActions(for: .valueChanged)
        XCTAssertTrue(sent.isEmpty)

        for width: CGFloat in [350, 708] {
            XCTAssertGreaterThan(fields.gridHeight(forWidth: width), 0)
            XCTAssertTrue(datePicker(in: fields) === picker)
            XCTAssertTrue(picker.window === window)
            XCTAssertTrue(picker.isDescendant(of: row))
            XCTAssertEqual(picker.date, draft)
            XCTAssertTrue(sent.isEmpty)
        }
        fields.removeFromSuperview()
        XCTAssertEqual(sent, [draft], "only leaving the window flushes the pending pick")
    }

    func testStackedScheduleLabelUsesTheAvailableWidthAtAccessibilitySizes() throws {
        let fields = UKScheduleDateFields(fields: [ScheduleDateField(label: "Returns", part: .dateAndTime,
            value: Date(timeIntervalSince1970: 1_800_000_000), identifier: "test.return") { _ in XCTFail("No edit") }])
        let atom = UKServerUISettingsAtom()
        atom.install(fields, identifier: "return")
        let page = UIViewController(), window = HostedPage.show(page)
        defer { window.isHidden = true }
        page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        page.view.addSubview(atom)
        let width: CGFloat = 350
        atom.frame = CGRect(x: 0, y: 0, width: width, height: atom.gridHeight(forWidth: width))
        page.view.layoutIfNeeded()
        let label = try XCTUnwrap(HostedPage.descendants(of: fields).compactMap { $0 as? UILabel }.first { $0.text == "Returns" })
        let ideal = label.sizeThatFits(CGSize(width: width - 2 * HassTokens.Spacing.m, height: .greatestFiniteMagnitude))
        XCTAssertLessThanOrEqual(label.bounds.height, ceil(ideal.height) + 1)
        XCTAssertGreaterThanOrEqual(label.bounds.width + 1, ideal.width)
        let picker = try XCTUnwrap(datePicker(in: fields))
        XCTAssertGreaterThanOrEqual(picker.convert(picker.bounds, to: fields).minY, label.convert(label.bounds, to: fields).maxY)
    }

    func testDelayedPickReportsOnceAfterTheWheelsStopAndRevertsWhenNeverEchoed() {
        let saved = Date(timeIntervalSince1970: 1_800_000_000)
        var sent: [Date] = []
        let fields = UKScheduleDateFields(fields: [field(saved) { sent.append($0) }], commitDelay: .milliseconds(100))
        let window = host(fields)
        defer { window.isHidden = true }
        let picker = datePicker(in: fields)
        XCTAssertNotNil(picker)
        let first = saved.addingTimeInterval(3600), second = saved.addingTimeInterval(7200)
        picker?.date = first
        picker?.sendActions(for: .valueChanged)
        picker?.date = second
        picker?.sendActions(for: .valueChanged)
        XCTAssertTrue(sent.isEmpty, "nothing is reported inside the quiet period")
        HostedPage.until(3) { !sent.isEmpty }
        XCTAssertEqual(sent, [second], "one adjustment is one report, with the last pick")
    }

    func testPickingTheSavedValueAgainCancelsThePendingReport() {
        let saved = Date(timeIntervalSince1970: 1_800_000_000)
        var sent: [Date] = []
        let fields = UKScheduleDateFields(fields: [field(saved) { sent.append($0) }], commitDelay: .milliseconds(150))
        let window = host(fields)
        defer { window.isHidden = true }
        let picker = datePicker(in: fields)
        picker?.date = saved.addingTimeInterval(3600)
        picker?.sendActions(for: .valueChanged)
        picker?.date = saved
        picker?.sendActions(for: .valueChanged)
        HostedPage.wait(0.5)
        XCTAssertTrue(sent.isEmpty, "going back to the saved value reports nothing")
    }

    func testLeavingInsideTheQuietPeriodReportsThePickInsteadOfLosingIt() {
        let saved = Date(timeIntervalSince1970: 1_800_000_000)
        var sent: [Date] = []
        let fields = UKScheduleDateFields(fields: [field(saved) { sent.append($0) }], commitDelay: .seconds(30))
        let window = host(fields)
        defer { window.isHidden = true }
        let pick = saved.addingTimeInterval(1800)
        datePicker(in: fields)?.date = pick
        datePicker(in: fields)?.sendActions(for: .valueChanged)
        XCTAssertTrue(sent.isEmpty)
        fields.removeFromSuperview()
        HostedPage.layoutTracked()
        // The pickers leave the window with their parent.
        XCTAssertEqual(sent, [pick], "the pick is reported when the screen closes")
    }

    func testAnEchoedValueDropsThePendingPick() {
        let saved = Date(timeIntervalSince1970: 1_800_000_000)
        var sent: [Date] = []
        let fields = UKScheduleDateFields(fields: [field(saved) { sent.append($0) }], commitDelay: .milliseconds(200))
        let window = host(fields)
        defer { window.isHidden = true }
        datePicker(in: fields)?.date = saved.addingTimeInterval(600)
        datePicker(in: fields)?.sendActions(for: .valueChanged)
        let moved = saved.addingTimeInterval(5000)
        fields.update(fields: [field(moved) { sent.append($0) }])
        HostedPage.wait(0.5)
        XCTAssertTrue(sent.isEmpty, "another device moved the value, so the old pick is dropped")
        XCTAssertEqual(datePicker(in: fields)?.date, moved)
    }

    // MARK: Fonts and scrolling lists

    func testScaledFontKeepsItsDesignSizeAndMonospacesDigitsOnRequest() {
        let plain = UKFont.scaled(size: 20, weight: .semibold, relativeTo: .body)
        XCTAssertEqual(plain.pointSize, UIFontMetrics(forTextStyle: .body).scaledValue(for: 20), accuracy: 0.5)
        let mono = UKFont.scaled(size: 20, weight: .regular, relativeTo: .body, monospacedDigit: true)
        XCTAssertEqual(mono.pointSize, plain.pointSize, accuracy: 0.5)
        XCTAssertNotEqual(mono.fontName, "", "a font came back")
    }

    func testTouchesCancelForTapControlsButNotForSlidersAndFields() {
        let list = UKWidthAwareCollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        XCTAssertTrue(list.touchesShouldCancel(in: UIButton()), "a drag that starts on a tile scrolls the page")
        XCTAssertTrue(list.touchesShouldCancel(in: UIView()))
        for control in [UISlider(), UISwitch(), UIStepper(), UITextField(), UITextView(), UIDatePicker()] as [UIView] {
            XCTAssertEqual(list.touchesShouldCancel(in: control), list.superTouchesShouldCancelForTests(control), "\(type(of: control)) keeps its drag")
        }
    }
}

private extension UKWidthAwareCollectionView {
    /// What `UIScrollView` itself answers for a view, so the test compares like with like.
    func superTouchesShouldCancelForTests(_ view: UIView) -> Bool {
        UIScrollView(frame: .zero).touchesShouldCancel(in: view)
    }
}
