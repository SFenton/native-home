import XCTest

/// Authored Add Item flow: the corpus behavior rendered through FENTON_GALLERY=form-flow on iPhone, Duo and iPad.
/// Fixture values and service names are generic; personal flows remain in the private configuration checkout.
@MainActor
final class FormFlowJourneyTests: JourneyTestCase {
    override class var rotatingFamilies: [FentonHomeApp.Family] { [.iPad] }

    private func openFlow(variant: String? = nil, hang: String? = nil, timeoutMS: Int? = nil,
                          arguments: [String] = [], owner: String = #function) -> XCUIApplication {
        let app = FentonHomeApp.makeApp()
        app.launchEnvironment["FENTON_FORM_FLOW_TEST"] = owner
        app.launchEnvironment["FENTON_GALLERY"] = "form-flow"
        app.launchEnvironment["FENTON_FORM_CAMERA"] = "simulated"
        if let variant { app.launchEnvironment["FENTON_FORMFLOW_VARIANT"] = variant }
        if let hang { app.launchEnvironment["FENTON_GALLERY_HANG"] = hang }
        if let timeoutMS { app.launchEnvironment["FENTON_FORMFLOW_TIMEOUT_MS"] = String(timeoutMS) }
        app.launchArguments += arguments
        let started = startApp(app)
        XCTAssertTrue(element("formflow.barcode.barcode", in: started).appears(timeout: 20),
                      "The form-flow gallery did not open: \(started.debugDescription)")
        XCTAssertTrue(element("formCamera.simulate", in: started).appears(timeout: 10),
                      "The simulated camera did not settle: \(started.debugDescription)")
        settleScreen(timeout: 5)
        return started
    }

    private func bringIntoTree(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        let item = element(id, in: app)
        if item.exists { return true }
        let list = app.collectionViews.firstMatch
        let window = app.windows.firstMatch
        guard !list.frame.isEmpty, !window.frame.isEmpty else { return false }
        let x = (list.frame.midX - window.frame.minX) / window.frame.width
        let bottom = (list.frame.maxY - window.frame.minY) / window.frame.height - 0.08
        let top = (list.frame.minY - window.frame.minY) / window.frame.height + 0.08
        let deadline = Date().addingTimeInterval(timeout)
        var round = 0
        while Date() < deadline {
            let down = round % 2 == 0
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: down ? bottom : top))
            let finish = window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: down ? top : bottom))
            start.press(forDuration: 0.05, thenDragTo: finish)
            if item.waitForExistence(timeout: 0.5) { return true }
            round += 1
        }
        return item.exists
    }

    private func tap(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 10) {
        let control = element(id, in: app)
        if !control.waitForExistence(timeout: 1) {
            _ = bringIntoTree(id, in: app, timeout: min(timeout, 5))
        }
        XCTAssertTrue(control.waitForExistence(timeout: timeout), "Missing \(id): \(app.debugDescription)")
        let window = app.windows.firstMatch.frame
        let settleDeadline = Date().addingTimeInterval(min(timeout, 5))
        var settledFrame: CGRect?
        while Date() < settleDeadline {
            if let snapshot = try? control.snapshot() {
                let frame = snapshot.frame
                let valid = !frame.isEmpty && frame.width.isFinite && frame.height.isFinite
                    && frame.width > 0 && frame.height > 0
                if valid {
                    settledFrame = frame
                    if window.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                        if control.isHittable { control.tap(); return }
                    } else {
                        break
                    }
                }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        if let frame = settledFrame, control.isEnabled,
           window.contains(CGPoint(x: frame.midX, y: frame.midY)) {
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return
        }
        scrollTo(control, in: app, scroller: { app.collectionViews.firstMatch }, deadline: timeout)
        XCTAssertTrue(control.wait(for: \.isEnabled, toEqual: true, timeout: timeout))
        control.tap()
    }

    private func resolveBarcode(_ app: XCUIApplication) {
        tap("formCamera.simulate", in: app)
        XCTAssertTrue(element("formflow.status", in: app).appears(timeout: 10))
        XCTAssertTrue(element("formflow.barcode.name", in: app).appears(timeout: 10))
    }

    private func openReview(_ app: XCUIApplication) {
        resolveBarcode(app)
        settleScreen(timeout: 3)
        tap("formflow.primary", in: app)
        XCTAssertTrue(element("formflow.expiry.photo", in: app).appears(timeout: 10))
        tap("formflow.expiry.photo.shutter", in: app)
        settleScreen(timeout: 3)
        XCTAssertTrue(element("formflow.status", in: app).disappears(timeout: 0.5)
                      || element("formflow.primary", in: app).wait(for: \.isEnabled, toEqual: true, timeout: 10))
        tap("formflow.primary", in: app)
        XCTAssertTrue(element("formflow.review.name", in: app).appears(timeout: 10), app.debugDescription)
    }

    func testHappyPathAddsAndShowsDone() {
        let app = openFlow()
        openReview(app)
        tap("formflow.primary", in: app)
        let done = element("formflow.done.state", in: app)
        XCTAssertTrue(done.appears(timeout: 10), app.debugDescription)
        XCTAssertTrue(done.label.contains("Item Added"), done.label)
        let action = element("formflow.done", in: app)
        XCTAssertEqual(action.label, "Done")
        action.tap()
        XCTAssertTrue(element("formflow.open", in: app).appears(timeout: 5))
    }

    func testManualNameAndDatePresetPath() {
        let app = openFlow()
        tap("formflow.barcode.manualName", in: app)
        let name = app.textFields["formflow.barcode.name"]
        XCTAssertTrue(name.appears(timeout: 5))
        name.tap()
        name.typeText("Oat Milk")
        tap("formflow.primary", in: app)
        tap("formflow.expiry.manualDate", in: app)
        tap("formflow.expiry.expiryQuick.1", in: app)
        tap("formflow.primary", in: app)
        XCTAssertTrue(element("formflow.review.name", in: app).appears(timeout: 5))
    }

    func testCancelDuringHungLookupClosesWithoutStopWaitingPrompt() {
        let app = openFlow(hang: "resolve")
        tap("formCamera.simulate", in: app)
        XCTAssertTrue(element("formflow.busy", in: app).appears(timeout: 5))
        let cancel = app.buttons["sheet.cancel"]
        XCTAssertTrue(cancel.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        cancel.tap()
        XCTAssertTrue(element("formflow.open", in: app).appears(timeout: 5))
        XCTAssertFalse(app.alerts["Stop Waiting?"].exists)
    }

    func testCancelDuringHungAddConfirmsStopWaiting() {
        let app = openFlow(hang: "add")
        openReview(app)
        tap("formflow.primary", in: app)
        XCTAssertTrue(element("formflow.busy", in: app).appears(timeout: 5))
        tap("formflow.back", in: app)
        let alert = app.alerts["Stop Waiting?"]
        XCTAssertTrue(alert.appears(timeout: 5))
        XCTAssertTrue(alert.staticTexts.allElementsBoundByIndex.contains { $0.label == "The item may still be added." })
        alert.buttons["Stop"].tap()
        XCTAssertTrue(element("formflow.open", in: app).appears(timeout: 5))
    }

    func testTimeoutShowsStatusAndRescanRetry() {
        let app = openFlow(variant: "timeout", timeoutMS: 400)
        tap("formCamera.simulate", in: app)
        let status = element("formflow.status", in: app)
        XCTAssertTrue(status.appears(timeout: 10))
        XCTAssertTrue(status.label.contains("Unable to resolve barcode"), status.label)
        tap("formflow.barcode.scanAgain", in: app)
        XCTAssertTrue(element("formflow.barcode.barcode", in: app).appears(timeout: 10))
        Thread.sleep(forTimeInterval: 1.0)
        tap("formCamera.simulate", in: app)
        XCTAssertTrue(element("formflow.barcode.name", in: app).appears(timeout: 10))
    }

    func testReviewFieldOrderMatchesThePublication() throws {
        let app = openFlow()
        openReview(app)
        let ids = ["formflow.review.name", "formflow.review.quantity", "formflow.review.location",
                   "formflow.review.hasExpiry", "formflow.review.prepared"]
        let window = app.windows.firstMatch.frame
        func onScreen(_ id: String) -> CGRect? {
            let item = element(id, in: app)
            let frame = item.frame
            return item.exists && !frame.isEmpty && window.contains(CGPoint(x: frame.midX, y: frame.midY)) ? frame : nil
        }
        for (above, below) in zip(ids, ids.dropFirst()) {
            XCTAssertTrue(scrollTo(element(below, in: app), in: app, scroller: { app.collectionViews.firstMatch }, deadline: 10))
            if onScreen(above) == nil {
                XCTAssertTrue(scrollTo(element(above, in: app), in: app, scroller: { app.collectionViews.firstMatch }, deadline: 10))
            }
            let upper = try XCTUnwrap(onScreen(above))
            let lower = try XCTUnwrap(onScreen(below))
            XCTAssertLessThan(upper.minY, lower.minY, "\(above) precedes \(below)")
        }
    }

    func testRescanCooldownIgnoresAnImmediateRepeat() {
        let app = openFlow()
        resolveBarcode(app)
        tap("formflow.barcode.scanAgain", in: app)
        tap("formCamera.simulate", in: app)
        XCTAssertFalse(element("formflow.busy", in: app).waitForExistence(timeout: 0.9),
                       "the same barcode is suppressed during the authored cooldown")
    }

    func testCameraKeepsLandscapeGeometry() throws {
        try XCTSkipIf(FentonHomeApp.family == .iPhone, "iPhone is portrait-locked")
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
        let app = openFlow()
        let camera = element("formflow.barcode.barcode", in: app)
        XCTAssertTrue(camera.appears(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        camera.settled(maxWait: 10)
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(camera.frame.maxY, window.maxY + 1)
        XCTAssertTrue(element("formflow.primary", in: app).isHittable)
    }

    func testFooterAndFieldsRemainReachableAtAX5() {
        let app = openFlow(arguments: FentonHomeApp.ax5)
        let camera = element("formflow.barcode.barcode", in: app)
        let primary = element("formflow.primary", in: app)
        XCTAssertFalse(camera.frame.isEmpty)
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        XCTAssertTrue(primary.isHittable || scrollTo(primary, in: app, scroller: { app.collectionViews.firstMatch }))
        XCTAssertLessThanOrEqual(primary.frame.maxX, app.windows.firstMatch.frame.maxX + 1)
        XCTAssertLessThanOrEqual(camera.frame.maxX, app.windows.firstMatch.frame.maxX + 1)
        tap("formflow.primary", in: app)
        XCTAssertTrue(element("formflow.expiry.photo", in: app).appears(timeout: 5))
    }

    func testFormFlowAccessibilityAudit() throws {
        let app = openFlow()
        XCTAssertTrue(element("formflow.barcode.manualName", in: app).appears(timeout: 5))
        try FentonHomeApp.audit(app, ax5Page: { self.openFlow(arguments: FentonHomeApp.ax5) },
                                presenter: app.buttons["formflow.open"])
    }
}
