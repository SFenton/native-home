import HassCore
import UIKit
import XCTest
@testable import HassUI

// MARK: - Colours that follow state, on a device

/// Hosted checks for `sh.ink-rules@1` and `sh.symbol-disc@1` over `accept/ink-rules-template-card.json`: the card the Studio's Library places,
/// ordinary grouped stacks, symbols and texts inside a saved component. The app has no code for the card, so these hold the generic nodes to
/// what one needs: one lit button, a badge that follows state, a call to the authored target, a question where the author asked for one, and
/// controls a finger and VoiceOver can use. Placeholder entity ids only; the layout checks run at the iPhone, iPhone Duo and iPad widths.
@MainActor
final class ServerUIInkRulesHostedTests: XCTestCase {
    private static let widths: [CGFloat] = [390, 744, 1024]
    private static let entity = "alarm_control_panel.demo_house"
    private static let names = ["Disarm", "Home", "Away", "Night"]
    private var store = EntityStore()

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    // MARK: Fixture

    private struct Card {
        let host: UKServerUIRenderer
        let page: UKServerUIPage
        let status: UKStackView, buttons: [UKStackView], badge: UKSymbolPartView, title: UKServerUIText, label: UKServerUIText
    }

    /// The case with the components of its third page on the page the renderer opens first.
    private func card(state: String, width: CGFloat = 390, caller: (any HassServiceCalling)? = HostedCaller()) throws -> Card {
        store = EntityStore()
        store.replaceAll([entity(state)])
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: ServerUIRendererFixture.corpus("accept/ink-rules-template-card.json")))
        let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: XCTUnwrap(pages[2]["components"]))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/2/components", to: XCTUnwrap(pages[0]["components"]))
        let host = try UKServerUIRenderer(publication: .decode(JSONEncoder().encode(json)), context: UKContext(store: store, caller: caller),
                                          backdrop: ServerUIRendererFixture.backdrop())
        _ = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 1180)))
        HostedPage.wait(0.1)
        let page = try ServerUIRendererFixture.root(host)
        page.view.layoutIfNeeded()
        func part<T: UIView>(_ id: String) throws -> T { try XCTUnwrap(page.nodes["demo-card~security-\(id)"]?.view as? T, "\(id) at \(width)") }
        return try Card(host: host, page: page, status: part("status"), buttons: ["disarm", "home", "away", "night"].map { try part($0) },
                        badge: part("badge"), title: part("state"), label: part("home-label"))
    }

    private func entity(_ state: String) -> EntityState { EntityState(entityId: Self.entity, state: state) }

    private static func rgb(_ red: Int, _ green: Int, _ blue: Int) -> [Int] { [red, green, blue] }
    private static func channels(_ color: UIColor?) -> [Int] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color?.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return [red, green, blue].map { Int(($0 * 255).rounded()) }
    }

    // MARK: Colours

    /// Which buttons say they are the chosen one.
    private func chosen(_ card: Card) -> [String] { zip(Self.names, card.buttons).filter { $1.accessibilityValue == "Selected" }.map(\.0) }

    func testTheBadgeTheWordsAndOneButtonFollowTheStateAtEveryFamilyWidth() throws {
        let green = Self.rgb(67, 160, 71), blue = Self.rgb(30, 136, 229), purple = Self.rgb(142, 36, 170), red = Self.rgb(229, 57, 53)
        for width in Self.widths {
            let card = try card(state: "disarmed", width: width)
            for (state, words, fill, button) in [("disarmed", "Disarmed", green, "Disarm"), ("armed_home", "Armed Home", blue, "Home"),
                                                 ("armed_night", "Armed Night", purple, "Night"), ("armed_away", "Armed Away", red, "Away")] {
                store.apply([entity(state)])
                XCTAssertTrue(HostedPage.until(2) { self.chosen(card) == [button] }, "\(state) at \(width): \(chosen(card))")
                XCTAssertEqual(Self.channels(card.badge.drawnDisc?.color), fill, "\(state) at \(width)")
                XCTAssertEqual(card.status.accessibilityValue, words, "\(state) at \(width)")
            }
            store.apply([entity("armed_home")])
            XCTAssertTrue(HostedPage.until(2) { self.chosen(card) == ["Home"] })
            XCTAssertEqual(Self.channels(card.label.drawnInk), [255, 255, 255], "a lit button's words are white at \(width)")
            HostedPage.hideTracked()
        }
    }

    func testTheHeaderIsDrawnAndTheFourButtonsShareOneRowAtEveryFamilyWidth() throws {
        for width in Self.widths {
            let card = try card(state: "armed_home", width: width)
            let disc = try XCTUnwrap(card.badge.drawnDisc)
            XCTAssertEqual(disc.frame.width, 44, accuracy: 0.5, "at \(width)")
            XCTAssertGreaterThan(card.title.bounds.width, 60, "the grouped words are drawn at \(width)")
            let frames = card.buttons.map { $0.convert($0.bounds, to: card.page.view) }
            for frame in frames {
                XCTAssertEqual(frame.minY, frames[0].minY, accuracy: 0.5, "one row at \(width)")
                XCTAssertEqual(frame.size.width, frames[0].width, accuracy: 1, "equal widths at \(width)")
                XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44, "at \(width)")
            }
            HostedPage.hideTracked()
        }
    }

    // MARK: Commands

    func testAButtonCallsItsServiceOnceAndTheChosenOneCallsNothing() async throws {
        let caller = HostedCaller(), card = try card(state: "disarmed", caller: caller)
        card.buttons[0].sendActions(for: .touchUpInside)
        HostedPage.wait(0.1)
        XCTAssertTrue(caller.calls.isEmpty, "the state is already the one this button sets")
        card.buttons[3].sendActions(for: .touchUpInside)
        let sent = await HostedPage.settle { caller.calls == ["alarm_control_panel.alarm_arm_night"] && self.chosen(card) == ["Night"] }
        XCTAssertTrue(sent, "\(caller.calls): the card shows the new state before the server answers")
        XCTAssertEqual(card.status.accessibilityValue, "Armed Night", "the words change with the badge and the button")
        XCTAssertTrue(String(describing: caller.data.first?["entity_id"]).contains(Self.entity), "the use's own entity: \(caller.data)")
    }

    func testAButtonThatAsksSendsNothingUntilItIsConfirmed() async throws {
        let caller = HostedCaller(), card = try card(state: "armed_home", caller: caller)
        for (answer, calls) in [("Cancel", [String]()), ("Disarm", ["alarm_control_panel.alarm_disarm"])] {
            card.buttons[0].sendActions(for: .touchUpInside)
            let asked = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: card.page).map { !$0.isBeingPresented } == true })
            XCTAssertTrue(asked, answer)
            let alert = try XCTUnwrap(FeatureHost.alert(on: card.page))
            XCTAssertTrue(caller.calls.isEmpty, "nothing is sent while it asks")
            XCTAssertTrue(FeatureHost.answer(alert, answer))
            let closed = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: card.page) == nil })
            XCTAssertTrue(closed, answer)
            await card.host.callRunner.waitForCalls()
            XCTAssertEqual(caller.calls, calls, answer)
        }
    }

    func testAnUnavailableEntityLightsNothingAndSendsNothing() throws {
        let caller = HostedCaller(), card = try card(state: "unavailable", caller: caller)
        XCTAssertEqual(card.status.accessibilityValue, "Unavailable")
        XCTAssertEqual(chosen(card), [])
        for button in card.buttons { button.sendActions(for: .touchUpInside) }
        HostedPage.wait(0.1)
        XCTAssertTrue(caller.calls.isEmpty)
    }

    // MARK: Accessibility

    func testButtonsAreNamedAndKeepTheirSizeAtTheLargestTextSize() throws {
        for width in Self.widths {
            let card = try card(state: "armed_home", width: width)
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                card.page.traitOverrides.preferredContentSizeCategory = category
                HostedPage.wait(0.1)
                card.page.view.layoutIfNeeded()
                XCTAssertEqual(card.buttons.map(\.accessibilityLabel), Self.names, "at \(width)")
                XCTAssertTrue(card.buttons.allSatisfy { $0.isAccessibilityElement && $0.accessibilityTraits.contains(.button) }, "at \(width)")
                for (button, name) in zip(card.buttons, Self.names) {
                    XCTAssertGreaterThanOrEqual(min(button.bounds.width, button.bounds.height), 44, "\(name) at \(width)")
                }
            }
            HostedPage.hideTracked()
        }
    }
}
