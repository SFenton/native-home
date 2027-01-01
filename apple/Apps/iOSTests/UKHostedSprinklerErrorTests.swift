@testable import HassCore
import UIKit
import XCTest
@testable import HassUI

/// Refused sprinkler gestures show a visible notice on their live ServerUI atom.
@MainActor
final class UKHostedSprinklerErrorTests: DemoHouseTestCase {
    private struct Stuck: LocalizedError { var errorDescription: String? { "The valve is stuck." } }

    private final class Refusing: HassServiceCalling {
        func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws { throw Stuck() }
    }

    private func fixture() throws -> (ServerUIDeviceProviders, ServerUISprinklerSource, UKContext) {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIDeviceProvidersFixture.json")))
        let source = try XCTUnwrap(publication.document.dataSources.first {
            if case .deviceProvider("sprinkler", _) = $0 { return true }
            return false
        })
        let store = EntityStore()
        store.replaceAll([
            .init(entityId: "sensor.demo_sprinkler", state: "auto"),
            .init(entityId: "select.demo_mode", state: "auto"),
            .init(entityId: "valve.demo_zone", state: "open"),
            .init(entityId: "switch.demo_program", state: "on", attributes: ["frequency": .object(["days": .array([.number(0)])]), "start_times": .array([.string("07:00")]), "budget": .number(100)])
        ])
        let providers = try ServerUIDeviceProviders(sources: [source], store: store, caller: Refusing())
        return (providers, try XCTUnwrap(providers.sprinklers["sprinkler"]), UKGalleryChrome.context(store: store).with { $0.surface = .sheet })
    }

    private func atom(_ kind: ServerUIDeviceControl.Kind, providers: ServerUIDeviceProviders, context: UKContext) -> UKServerUIDeviceAtom {
        let atom = UKServerUIDeviceAtom()
        let node = ServerUICompositionDocument.Node(id: kind.rawValue, title: kind == .card ? "Controller" : "Apply", span: 1)
        let control = ServerUIDeviceControl(node: node, domain: .sprinkler, sourceId: "sprinkler", kind: kind,
                                            entityId: nil, copySourceId: nil, zone: kind == .apply ? 0 : nil, action: nil, confirmation: nil)
        atom.bind(control, providers: providers, context: context, presenter: { nil }, navigate: { _, _ in }, onError: { XCTFail("\($0)") })
        return atom
    }

    private func visibleNotice(in atom: UKServerUIDeviceAtom) -> Bool {
        let column = atom.subviews.compactMap { $0 as? UKColumnView }.first
        guard let box = column?.views.last as? UKLabelBox, !box.isHidden else { return false }
        return !box.label.isHidden && box.label.text?.isEmpty == false
    }

    func testTheCardShowsARefusedStop() throws {
        let (providers, source, context) = try fixture()
        let atom = atom(.card, providers: providers, context: context)
        let host = UIViewController()
        atom.frame = CGRect(x: 0, y: 0, width: 360, height: 250)
        host.view.addSubview(atom)
        let window = HostedPage.show(host, size: CGSize(width: 393, height: 852))
        defer { window.isHidden = true }
        let tile = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKGlassTileView }.first)
        let disc = try XCTUnwrap(HostedPage.descendants(of: tile).compactMap { $0 as? UKTileActionDisc }.first)
        disc.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until(5) { source.controller.errorMessage != nil }, "the refusal is recorded")
        XCTAssertTrue(HostedPage.until(3) { self.visibleNotice(in: atom) }, "the card's atom says why")
    }

    func testTheScheduleApplyShowsARefusedSave() async throws {
        let (providers, source, context) = try fixture()
        let atom = atom(.apply, providers: providers, context: context)
        let host = UIViewController()
        atom.frame = CGRect(x: 0, y: 0, width: 360, height: 120)
        host.view.addSubview(atom)
        let window = HostedPage.show(host, size: CGSize(width: 393, height: 852))
        defer { window.isHidden = true }
        let draft = try XCTUnwrap(source.draft(0))
        draft.update { $0.budget = 105 }
        let button = try XCTUnwrap(HostedPage.descendants(of: atom).compactMap { $0 as? UKGreyCapsuleButton }.first)
        let enabled = await HostedPage.settle { button.isEnabled }
        XCTAssertTrue(enabled, "the edited schedule is enabled: \(draft.canSave)")
        button.sendActions(for: .touchUpInside)
        let refused = await HostedPage.settle { draft.error != nil }
        XCTAssertTrue(refused, "the refused save is recorded")
        let visible = await HostedPage.settle { self.visibleNotice(in: atom) }
        XCTAssertTrue(visible, "the schedule atom says why")
    }
}
