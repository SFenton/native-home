import XCTest

/// Opt-in captures of an offline ServerUI preview. The caller stages its publication and assets before launching.
@MainActor
final class ServerUIPreviewCaptureJourneyTests: XCTestCase {
    func testCapturePreviewSurfaces() throws {
        guard ProcessInfo.processInfo.environment["FENTON_PREVIEW_CAPTURE"] == "1" else { throw XCTSkip("preview capture not requested") }
        let app = FentonHomeApp.makeApp()
        app.launchArguments = ["--server-ui-preview"]
        app.launchEnvironment["FENTON_APPEARANCE"] = "light"
        app.launch()
        let canvas = app.staticTexts["Canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        if let node = app.buttons["node-open-echo"].exists ? app.buttons["node-open-echo"] : nil {
            node.tap()
        } else {
            app.staticTexts["Inspect Sample"].tap()
        }
        XCTAssertTrue(app.staticTexts["Sample Detail"].waitForExistence(timeout: 8))
        keepScreenshot(app, "native-iphone-serverui-inline-alert")
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        if app.buttons["node-sheet"].exists { app.buttons["node-sheet"].tap() }
        else { app.staticTexts["Alert Sheet"].tap() }
        XCTAssertTrue(app.buttons["server-ui.sheet.close"].waitForExistence(timeout: 8))
        keepScreenshot(app, "native-iphone-serverui-inline-alert-sheet")
        app.buttons["server-ui.sheet.close"].tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        if app.buttons["node-swipe"].exists { app.buttons["node-swipe"].tap() }
        else { app.staticTexts["Swipe"].tap() }
        XCTAssertTrue(app.staticTexts["Swipe"].firstMatch.waitForExistence(timeout: 8))
        usleep(1_000_000)
        keepScreenshot(app, "native-iphone-serverui-swipe-tiles")
    }
}
