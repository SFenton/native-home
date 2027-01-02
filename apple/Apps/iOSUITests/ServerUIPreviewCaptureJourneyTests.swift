import XCTest

/// Opt-in captures of an offline ServerUI preview. The caller stages its publication and assets before launching.
@MainActor
final class ServerUIPreviewCaptureJourneyTests: XCTestCase {
    func testCaptureW17AppsSheet() throws {
        guard ProcessInfo.processInfo.environment["FENTON_W17_CAPTURE"] == "1" else { throw XCTSkip("W17 capture not requested") }
        let app = FentonHomeApp.makeApp()
        app.launchArguments = ["--server-ui-preview"]
        app.launchEnvironment["FENTON_APPEARANCE"] = "light"
        app.launch()
        let open = app.buttons["demo-open-sheet"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), "The offline W17 Remote did not render")
        open.tap()
        let apps = app.buttons["Apps"]
        XCTAssertTrue(apps.waitForExistence(timeout: 8), "The W17 sheet did not open")
        apps.tap()
        let movies = app.descendants(matching: .any)["demo-app-one.tile"]
        XCTAssertTrue(movies.waitForExistence(timeout: 8), "Movies did not render")
        let music = app.descendants(matching: .any)["demo-app-two"]
        XCTAssertTrue(music.waitForExistence(timeout: 8), "Music did not render")
        usleep(800_000)
        keepScreenshot(app, "native-after-iphone-sheet-apps")
    }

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

    func testCaptureRoomRecency() throws {
        guard ProcessInfo.processInfo.environment["FENTON_PREVIEW_CAPTURE"] == "1"
            || ProcessInfo.processInfo.environment["FENTON_PREVIEW_ROOM_CAPTURE"] == "1" else { throw XCTSkip("room capture not requested") }
        let app = FentonHomeApp.makeApp()
        app.launchArguments = ["--server-ui-preview"]
        app.launchEnvironment["FENTON_APPEARANCE"] = "light"
        app.launch()
        let family = FentonHomeApp.family == .iPad ? "ipad" : "iphone"
        func shot(_ step: String) {
            usleep(800_000)
            keepScreenshot(app, "native-\(family)-\(step)\(step == "rooms-grid-before" ? "" : "-after")")
        }
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        func room(_ letter: String) -> XCUIElement { app.buttons.matching(label: letter).firstMatch }
        func wait(_ element: XCUIElement) -> Bool { element.waitForExistence(timeout: 15) }
        func back() {
            let named = button("BackButton")
            let control = named.exists ? named : app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(control.waitForExistence(timeout: 10))
            control.tap()
        }
        func order() -> [String] {
            let items: [(String, CGRect)] = ["A", "B", "C", "D", "E", "F"].map { ($0, room($0).frame) }
            return items.sorted { lhs, rhs in
                let left = lhs.1, right = rhs.1
                return left.minY == right.minY ? left.minX < right.minX : left.minY < right.minY
            }.map { $0.0 }
        }
        func waitOrder(_ expected: [String]) {
            let end = Date().addingTimeInterval(12)
            while order() != expected, Date() < end { usleep(150_000) }
            XCTAssertEqual(order(), expected)
        }

        XCTAssertTrue(wait(button("open-rooms")), "Home did not render")
        XCTAssertTrue(wait(app.staticTexts["lights"]), "Home status rail did not render")
        shot("home-status-pills")
        button("open-rooms").tap()
        XCTAssertTrue(wait(room("A")))
        waitOrder(["A", "B", "C", "D", "E", "F"])
        shot("rooms-grid-before")
        room("C").tap()
        XCTAssertTrue(wait(app.navigationBars["C"]), "Third room did not open")
        usleep(1_200_000)
        back()
        XCTAssertTrue(wait(room("C")))
        waitOrder(["C", "A", "B", "D", "E", "F"])
        shot("rooms-grid-c-first")
        room("B").tap()
        XCTAssertTrue(wait(app.navigationBars["B"]), "Second room did not open")
        usleep(1_200_000)
        back()
        XCTAssertTrue(wait(room("B")))
        waitOrder(["B", "C", "A", "D", "E", "F"])
        shot("rooms-grid-b-first")
        room("A").tap()
        XCTAssertTrue(wait(app.navigationBars["A"]), "Room Overview did not open")
        XCTAssertTrue(wait(app.staticTexts["Room"]), "Room Overview component did not render")
        shot("room-overview")
    }
}
