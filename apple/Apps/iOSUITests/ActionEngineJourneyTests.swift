import XCTest

@MainActor
final class ActionEngineJourneyTests: JourneyTestCase {
    private func launch() -> XCUIApplication {
        let app = FentonHomeApp.makeApp()
        app.launchEnvironment["FENTON_GALLERY"] = "action-engine"
        let running = startApp(app)
        XCTAssertTrue(running.buttons["gallery.action-engine.undo"].appears(timeout: 10))
        return running
    }

    func testUndoAndFailureFeedback() {
        let app = launch()
        app.buttons["gallery.action-engine.undo"].tap()
        let toast = element("server-ui.action-toast", in: app)
        XCTAssertTrue(toast.appears(timeout: 5))
        app.buttons["server-ui.action-toast.undo"].tap()
        XCTAssertTrue(app.staticTexts["gallery.action-engine.status"].wait(for: \.label, toEqual: "Undone", timeout: 5))
        app.buttons["gallery.action-engine.failure"].tap()
        XCTAssertTrue(toast.appears(timeout: 5))
        XCTAssertFalse(app.buttons["server-ui.action-toast.undo"].exists)
    }

    func testSequencePromptsAndRollback() {
        let app = launch()
        app.buttons["gallery.action-engine.sequence"].tap()
        XCTAssertTrue(app.buttons["Continue"].appears(timeout: 5))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.buttons["Apply"].appears(timeout: 5))
        app.buttons["Apply"].tap()
        XCTAssertTrue(app.staticTexts["gallery.action-engine.status"].wait(for: \.label, toEqual: "Applied", timeout: 5))
        XCTAssertTrue(app.buttons["server-ui.action-toast.undo"].appears(timeout: 5))
        app.buttons["server-ui.action-toast.undo"].tap()
        XCTAssertTrue(app.staticTexts["gallery.action-engine.status"].wait(for: \.label, toEqual: "Ready", timeout: 5))
    }
}
