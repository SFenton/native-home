import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class ServerUIScheduleEditorHostedTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    func testAddAndDeleteUseCanonicalPillsAndRetryIsPlain() async throws {
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: ServerUIRendererFixture.corpus("accept/schedule-editor-basic.json")))
        guard case .scheduleEditor(let definition) = publication.document.pages[0].surface.components[0] else {
            return XCTFail("Missing schedule editor")
        }
        let store = InMemoryHassScheduleStore(schedules: [.init(id: definition.scheduleId, days: [.monday: [
            .init(from: "09:00", to: "10:00", data: ["rule_id": .string("existing"), "label": .string("Existing")])
        ]])])
        let editor = UKServerUIScheduleEditorView()
        let page = UIViewController()
        let navigation = UINavigationController(rootViewController: page)
        page.view.addSubview(editor)
        editor.ukPin(to: page.view)
        editor.bind(definition, store: store, context: UKContext(store: EntityStore()))
        _ = HostedPage.show(navigation)

        let add = try await button("schedule-editor.add", in: editor)
        XCTAssertEqual(add.title, "Add Scheduled Activity")
        XCTAssertEqual(add.systemImage, "plus")
        XCTAssertEqual(add.prominence, .prominent)
        XCTAssertTrue(add.superview is UKPillRow)
        add.sendActions(for: .touchUpInside)
        let openedNew = await HostedPage.settle { navigation.viewControllers.count == 2 }
        XCTAssertTrue(openedNew)
        let new = try XCTUnwrap(navigation.topViewController)
        XCTAssertTrue(HostedPage.descendants(of: new.view).allSatisfy { $0.accessibilityIdentifier != "schedule-editor.delete" })
        navigation.popToRootViewController(animated: false)
        let returned = await HostedPage.settle { navigation.viewControllers.count == 1 }
        XCTAssertTrue(returned)

        let rule = try XCTUnwrap(HostedPage.descendants(of: editor).first { $0.accessibilityIdentifier == "schedule-editor.existing" } as? UIControl)
        rule.sendActions(for: .touchUpInside)
        let openedExisting = await HostedPage.settle { navigation.viewControllers.count == 2 && navigation.topViewController?.title == "Edit Activity" }
        XCTAssertTrue(openedExisting)
        let existing = try XCTUnwrap(navigation.topViewController)
        let times = try XCTUnwrap(HostedPage.descendants(of: existing.view).first { $0.accessibilityIdentifier == "schedule-editor.times" } as? UIStackView)
        XCTAssertEqual(times.axis, .horizontal)
        XCTAssertEqual(times.arrangedSubviews.count, 2)

        let delete = try await button("schedule-editor.delete", in: existing.view)
        XCTAssertEqual(delete.title, "Delete Activity")
        XCTAssertEqual(delete.systemImage, "trash")
        XCTAssertEqual(delete.prominence, .destructive)
        XCTAssertTrue(delete.superview is UKPillRow)
        delete.sendActions(for: .touchUpInside)
        let presented = await HostedPage.settle { existing.presentedViewController is UIAlertController }
        XCTAssertTrue(presented)
        let alert = try XCTUnwrap(existing.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.preferredStyle, .alert)
        XCTAssertEqual(alert.title, "Delete Existing?")
        XCTAssertEqual(alert.actions.map(\.title), ["Cancel", "Delete Activity"])
        XCTAssertEqual(alert.actions.map(\.style), [.cancel, .destructive])
        alert.dismiss(animated: false)

        store.listError = Failure.offline
        let retryEditor = UKServerUIScheduleEditorView()
        retryEditor.bind(definition, store: store, context: UKContext(store: EntityStore()))
        let retry = try await button("schedule-editor.retry", in: retryEditor)
        XCTAssertEqual(retry.title, "Retry")
        XCTAssertEqual(retry.systemImage, "arrow.clockwise")
        XCTAssertEqual(retry.prominence, .plain)
        XCTAssertTrue(retry.superview is UKPillRow)
    }

    func testMenuChoiceUsesHubPickerInFormRow() async throws {
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: ServerUIRendererFixture.corpus("accept/schedule-editor-fields.json")))
        guard case .scheduleEditor(let definition) = publication.document.pages[0].surface.components[0] else {
            return XCTFail("Missing schedule editor")
        }
        let store = InMemoryHassScheduleStore(schedules: [.init(id: definition.scheduleId, days: [:])])
        let editor = UKServerUIScheduleEditorView()
        let page = UIViewController()
        let navigation = UINavigationController(rootViewController: page)
        page.view.addSubview(editor)
        editor.ukPin(to: page.view)
        editor.bind(definition, store: store, context: UKContext(store: EntityStore()))
        _ = HostedPage.show(navigation)

        let add = try await button("schedule-editor.add", in: editor)
        add.sendActions(for: .touchUpInside)
        let opened = await HostedPage.settle { navigation.viewControllers.count == 2 }
        XCTAssertTrue(opened)
        let form = try XCTUnwrap(navigation.topViewController)
        let picker = try XCTUnwrap(HostedPage.descendants(of: form.view).first { $0.accessibilityIdentifier == "schedule-editor.mode" } as? UKHubPicker)
        form.view.layoutIfNeeded()
        XCTAssertTrue(picker.showsMenuAsPrimaryAction)
        XCTAssertGreaterThanOrEqual(picker.bounds.height, HassTokens.minTarget)
        XCTAssertEqual(picker.accessibilityValue, "Automatic")
        XCTAssertGreaterThanOrEqual(picker.bounds.width, picker.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width - 1)
        XCTAssertGreaterThan(picker.bounds.width, 44)
        let titles = picker.menu?.children.compactMap { ($0 as? UIAction)?.title }
        XCTAssertEqual(titles, ["Automatic", "Manual"])
        var ancestor = picker.superview
        while ancestor != nil && !(ancestor is UKRowView) { ancestor = ancestor?.superview }
        let row = try XCTUnwrap(ancestor as? UKRowView)
        var card = row.superview
        while card != nil && !(card is UKModuleView) { card = card?.superview }
        let module = try XCTUnwrap(card as? UKModuleView)
        XCTAssertEqual(module.surface, .sheet)
        XCTAssertEqual(module.layer.cornerRadius, HassTokens.Radius.module)
        XCTAssertEqual(module.backgroundColor, UKDesignSurface.sheetCell)
    }

    private enum Failure: Error { case offline }

    private func button(_ identifier: String, in root: UIView) async throws -> UKPrimaryButton {
        let found = await HostedPage.settle {
            HostedPage.descendants(of: root).contains { $0.accessibilityIdentifier == identifier }
        }
        XCTAssertTrue(found, "Missing \(identifier)")
        return try XCTUnwrap(HostedPage.descendants(of: root).first { $0.accessibilityIdentifier == identifier } as? UKPrimaryButton)
    }
}
