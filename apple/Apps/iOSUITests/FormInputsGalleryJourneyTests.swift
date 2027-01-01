import XCTest

@MainActor
final class FormInputsGalleryJourneyTests: JourneyTestCase {
    private func launch(_ scenario: String) -> XCUIApplication {
        let app = FentonHomeApp.makeApp()
        app.launchEnvironment["FENTON_GALLERY"] = "form-inputs"
        app.launchEnvironment["FENTON_GALLERY_CAPTURE"] = scenario
        return startApp(app)
    }

    private func reveal(_ id: String, in app: XCUIApplication) -> XCUIElement {
        let target = element(id, in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(id): \(app.debugDescription)")
        let window = app.windows.firstMatch.frame
        if !target.isHittable, !window.contains(CGPoint(x: target.frame.midX, y: target.frame.midY)) {
            _ = scrollTo(target, in: app, scroller: { app.scrollViews.firstMatch }, deadline: 10)
        }
        return target
    }

    private func tap(_ id: String, in app: XCUIApplication) {
        let target = reveal(id, in: app)
        if target.isHittable { target.tap() }
        else { target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    private func choice(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let candidates = [app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch,
                          app.menuItems.matching(NSPredicate(format: "label == %@", title)).firstMatch,
                          app.cells.matching(NSPredicate(format: "label == %@", title)).firstMatch]
        for candidate in candidates where candidate.waitForExistence(timeout: 2) { return candidate }
        return candidates[0]
    }

    private func slider(_ id: String, in app: XCUIApplication) {
        let target = reveal(id, in: app)
        if target.elementType == .slider { target.adjust(toNormalizedSliderPosition: 0.7) }
        else { target.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.1, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))) }
    }

    func testFormFlowV2RealGestures() {
        let app = launch("form-flow-v2")
        let items = reveal("formflow.details.items.input", in: app)
        XCTAssertTrue(items.exists)
        keepScreenshot(app, "native-form-flow-v2--uikit")
        tap("formflow.details.days.tuesday", in: app)
        items.tap(); items.typeText("Example item")
        tap("formflow.details.items.add", in: app)
        XCTAssertTrue(app.buttons["Remove Example item"].waitForExistence(timeout: 5))
        tap("formflow.details.rows.add", in: app)
        tap("formflow.details.rows.r1.Move Up", in: app)
        tap("formflow.details.rows.seed.Remove", in: app)
        tap("formflow.details.choice", in: app)
        let two = choice("Two", in: app)
        XCTAssertTrue(two.waitForExistence(timeout: 5), app.debugDescription); two.tap()
        tap("formflow.details.files.add", in: app)
        if app.buttons["Photos"].waitForExistence(timeout: 2) || app.buttons["Files"].exists {
            if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
            else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }
        }
        tap("gallery.form.demoPick", in: app)
        tap("formflow.details.files.demo-file.remove", in: app)
        tap("gallery.form.demoPick", in: app)
        tap("gallery.form.submit", in: app)
        XCTAssertTrue(app.staticTexts["form-files.status"].wait(for: \.label, toEqual: "Uploaded 1 file(s)", timeout: 8))
    }

    func testBoundControlsRealGestures() {
        let app = launch("bound-controls")
        XCTAssertTrue(reveal("bound-color.warm", in: app).exists)
        keepScreenshot(app, "native-bound-controls--uikit")
        reveal("bound-color.warm", in: app).tap()
        slider("bound-color.kelvin", in: app)
        reveal("bound-hold", in: app).tap()
        reveal("bound-hold", in: app).press(forDuration: 1.1)
        XCTAssertTrue(app.staticTexts["bound-hold.count"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(app.staticTexts["bound-hold.count"].label, "0 calls")
        let text = reveal("bound-text" + ".input", in: app)
        text.tap(); text.typeText("Example message")
        Thread.sleep(forTimeInterval: 0.6)
        reveal("bound-text" + ".submit", in: app).tap()
        reveal("bound-time", in: app).tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.1)).tap()
        reveal("bound-date", in: app).tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.1)).tap()
        slider("bound-slider", in: app)
    }

    func testScheduleCopyRealGestures() {
        let app = launch("schedule-editor")
        XCTAssertTrue(reveal("example_schedule.monday.copy", in: app).exists)
        keepScreenshot(app, "native-schedule-editor--uikit")
        reveal("example_schedule.monday.copy", in: app).tap()
        reveal("example_schedule.copy.tuesday", in: app).tap()
        reveal("example_schedule.copy.confirm", in: app).tap()
        XCTAssertTrue(element("example_schedule.copy.confirm", in: app).disappears(timeout: 5))
    }

    func testScrubbedStepOneRealGesture() {
        let app = FentonHomeApp.makeApp()
        app.launchEnvironment["FENTON_GALLERY"] = "form-flow"
        app.launchEnvironment["FENTON_FORM_CAMERA"] = "simulated"
        app.launchEnvironment["FENTON_APPEARANCE"] = "dark"
        let running = startApp(app)
        XCTAssertTrue(element("formflow.barcode.barcode", in: running).appears(timeout: 15))
        keepScreenshot(running, "native-form-flow--uikit")
        reveal("formCamera.simulate", in: running).tap()
        XCTAssertTrue(element("formflow.status", in: running).appears(timeout: 10))
    }

    func testCombinedInputsRealGesture() {
        let app = FentonHomeApp.makeApp()
        app.launchEnvironment["FENTON_GALLERY"] = "form-inputs"
        let running = startApp(app)
        XCTAssertTrue(reveal("bound-color.warm", in: running).exists)
        keepScreenshot(running, "native-form-inputs--uikit")
        reveal("bound-color.warm", in: running).tap()
    }
}
