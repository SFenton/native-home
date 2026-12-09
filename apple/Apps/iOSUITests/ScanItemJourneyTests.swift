import XCTest

/// Add Item: the scan, expiry, review, timeout and completion journey on iPhone, iPhone Duo and iPad. The debug gallery uses
/// fixture services and a simulated camera, so the tests never read or change the house.
@MainActor
final class ScanItemJourneyTests: JourneyTestCase {
    override class var rotatingFamilies: [FentonHomeApp.Family] { [.iPad] }

    private func openScan(hang: String? = nil, timeoutMS: Int? = nil, initialStep: String? = nil,
                          arguments: [String] = [], autoSimulate: Bool = false, barcode: String? = nil,
                          owner: String = #function) -> XCUIApplication {
        let configured = FentonHomeApp.makeApp()
        configured.launchEnvironment["FENTON_SCAN_TEST"] = owner
        configured.launchEnvironment["FENTON_GALLERY"] = "inventory"
        configured.launchEnvironment["FENTON_GALLERY_OPEN"] = "scan-server"
        configured.launchEnvironment["FENTON_SCAN_CAMERA"] = "simulated"
        if let barcode { configured.launchEnvironment["FENTON_GALLERY_BARCODE"] = barcode }
        let fixtureStep = autoSimulate && FentonHomeApp.family == .iPad ? "found" : initialStep
        if let hang { configured.launchEnvironment["FENTON_GALLERY_HANG"] = hang }
        if let timeoutMS { configured.launchEnvironment["FENTON_EVERSHELF_TIMEOUT_MS"] = String(timeoutMS) }
        if let fixtureStep { configured.launchEnvironment["FENTON_GALLERY_SCAN_STEP"] = fixtureStep }
        configured.launchArguments += arguments
        let app = startApp(configured)
        let expected: String = switch fixtureStep {
        case "found": "scan.status"
        case "expiry": "scan.camera"
        case "manual-expiry": "scan.hasExpiry"
        case "review": "scan.product"
        case "done": "scan.result"
        default: "scan.camera"
        }
        XCTAssertTrue(scanElement(expected, in: app).appears(timeout: 20),
                      "The Add Item sheet did not open: \(app.debugDescription)")
        settleScreen(timeout: 5)
        return app
    }

    private func productionIdentifier(_ identifier: String) -> String {
        switch identifier {
        case "scan.barcode": return "scan.camera"
        case "scan.review", "scan.adding": return "scan.product"
        case "scan.name": return "scan-form.4:item.name"
        case "scan.quantity": return identifier
        case "scan.location.dispensa": return "scan-form.8:location.location.dispensa"
        case "scan.location.frigo": return "scan-form.8:location.location.frigo"
        case "scan.hasExpiry": return "scan-form.10:expiration.hasExpiry"
        case "scan.expiry": return "scan-form.10:expiration.expiry"
        case "scan.prepared": return "scan-form.8:prepared.prepared"
        case "scan.quick.1-week": return "scan-form.5:quick.quickExpiry.1-week"
        case "scan.cancel", "scan.cancelBusy": return "sheet.cancel"
        case "scan.back": return "sheet.back"
        case "scan.add": return "scan-form.save"
        default: return identifier
        }
    }

    private func scanElement(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        element(productionIdentifier(identifier), in: app)
    }

    private func scanList(in app: XCUIApplication) -> XCUIElement {
        app.collectionViews.firstMatch
    }

    private func bringIntoTree(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        let item = scanElement(id, in: app)
        if item.exists { return true }
        let listFrame = scanList(in: app).frame
        let window = app.windows.firstMatch
        let windowFrame = window.frame
        guard !listFrame.isEmpty, !windowFrame.isEmpty else { return false }
        let x = (listFrame.midX - windowFrame.minX) / windowFrame.width
        let bottom = (listFrame.maxY - windowFrame.minY) / windowFrame.height - 0.08
        let top = (listFrame.minY - windowFrame.minY) / windowFrame.height + 0.08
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

    @discardableResult
    private func reveal(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        scrollTo(scanElement(id, in: app), in: app, scroller: { self.scanList(in: app) }, deadline: timeout)
    }

    private func tap(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 10) {
        func current() -> XCUIElement {
            let identifier = productionIdentifier(id)
            var buttons = app.buttons.matching(NSPredicate(format: "identifier == %@", identifier))
                .allElementsBoundByIndex.filter(\.exists)
            let label = [
                "scan.simulate": "Simulate Scan",
                "scan.scanAgain": "Scan Barcode Again",
                "scan.manualName": "Manually Enter Name",
                "scan.manualExpiry": "Manually Enter Expiration Date",
            ][id]
            if let label, app.buttons[label].exists { buttons.append(app.buttons[label]) }
            return buttons.first(where: { $0.isEnabled && $0.isHittable })
                ?? buttons.last(where: \.isEnabled) ?? scanElement(id, in: app)
        }
        var item = current()
        if !item.exists, ["scan.scanAgain", "scan.simulate"].contains(id) {
            _ = bringIntoTree(id, in: app, timeout: timeout)
            item = current()
        }
        if !item.waitForExistence(timeout: timeout) {
            XCTFail("Control \(id) did not enter the accessibility tree: \(app.debugDescription)")
            return
        }
        item = current()
        _ = item.wait(for: \.isEnabled, toEqual: true, timeout: min(timeout, 5))
        if id == "scan.cancelBusy" {
            let deadline = Date().addingTimeInterval(min(timeout, 5))
            var hittable = false
            repeat {
                item = current()
                let frame = item.frame
                hittable = item.exists && item.isEnabled && item.isHittable && !frame.isEmpty
                    && frame.width.isFinite && frame.height.isFinite
                    && frame.width > 0 && frame.height > 0
                if !hittable { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            } while !hittable && Date() < deadline
            XCTAssertTrue(hittable, "Control scan.cancelBusy did not become hittable: \(item.frame)")
            guard hittable else { return }
        }
        if !item.wait(for: \.isHittable, toEqual: true, timeout: min(timeout, 2)) {
            let list = scanList(in: app)
            for _ in 0..<6 where item.exists && !item.isHittable {
                let frame = item.frame
                if !frame.isEmpty {
                    if frame.midY > list.frame.midY { list.swipeUp() } else { list.swipeDown() }
                } else {
                    _ = bringIntoTree(id, in: app, timeout: 1)
                }
                _ = item.wait(for: \.isHittable, toEqual: true, timeout: 0.5)
                item = current()
            }
        }
        if item.isHittable {
            item.tap()
        } else {
            XCTAssertFalse(item.frame.isEmpty, "Control \(id) has no frame")
            XCTAssertTrue(app.windows.firstMatch.frame.contains(
                CGPoint(x: item.frame.midX, y: item.frame.midY)),
                "Control \(id) has no visible center: \(item.frame)")
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func scanFound(_ app: XCUIApplication) {
        if FentonHomeApp.family != .iPad { tap("scan.simulate", in: app) }
        XCTAssertTrue(scanElement("scan.forward", in: app).wait(for: \.isEnabled, toEqual: true, timeout: 10),
                      "The barcode fixture result did not enable Next: \(app.debugDescription)")
    }

    private func goToReview(_ app: XCUIApplication) {
        scanFound(app)
        tap("scan.forward", in: app)
        XCTAssertTrue(scanElement("scan.expiry", in: app).appears(timeout: 5) || scanElement("scan.camera", in: app).appears(timeout: 5))
        tap("scan.forward", in: app)
        XCTAssertTrue(scanElement("scan.product", in: app).appears(timeout: 5), "Review did not open")
    }

    func testHappyPathAddsAndShowsDone() {
        let app = openScan(autoSimulate: true)
        goToReview(app)
        tap("scan.add", in: app)
        XCTAssertTrue(scanElement("scan.result", in: app).appears(timeout: 5),
                      "Add did not reach completion: \(app.debugDescription)")
        let result = scanElement("scan.result", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("Added to Fridge"), result.label)
        let done = app.buttons["scan.done"]
        XCTAssertTrue(done.appears(timeout: 5))
        XCTAssertEqual(done.label, "Close")
        XCTAssertFalse(app.buttons[productionIdentifier("scan.cancel")].exists, "completion has no leading action")
        XCTAssertFalse(app.buttons[productionIdentifier("scan.back")].exists, "completion has no leading action")
        done.tap()
        XCTAssertTrue(app.buttons["inventory.scan"].appears(timeout: 5), "closing completion returns to Inventory")
    }

    func testManualNamePath() {
        let app = openScan()
        tap("scan.manualName", in: app)
        let name = app.textFields[productionIdentifier("scan.name")]
        XCTAssertTrue(name.appears(timeout: 5))
        name.tap(); name.typeText("Oat Milk\n")
        XCTAssertEqual(name.value as? String, "Oat Milk")
        let forward = scanElement("scan.forward", in: app)
        XCTAssertTrue(forward.wait(for: \.isEnabled, toEqual: true, timeout: 5), "the entered name enables Next")
        forward.tap()
        XCTAssertTrue(scanElement("scan.manualExpiry", in: app).appears(timeout: 10),
                      "Expiry did not open: \(app.debugDescription)")
        tap("scan.manualExpiry", in: app)
        XCTAssertTrue(scanElement("scan.hasExpiry", in: app).appears(timeout: 5), "Manual expiry fields did not open")
        tap("scan.quick.1-week", in: app)
        let expiry = app.switches[productionIdentifier("scan.hasExpiry")]
        XCTAssertTrue(expiry.appears(timeout: 5))
        XCTAssertEqual(expiry.value as? String, "1")
        tap("scan.forward", in: app)
        tap("scan.add", in: app)
        XCTAssertTrue(scanElement("scan.result", in: app).appears(timeout: 5))
    }

    func testCancelDuringHungLookup() {
        let app = openScan(hang: "resolve")
        tap("scan.simulate", in: app)
        XCTAssertTrue(scanElement("scan.processing", in: app).appears(timeout: 5),
                      "a hung lookup shows its processing state")
        XCTAssertTrue(scanElement("scan.cancelBusy", in: app).wait(for: \.isEnabled, toEqual: true, timeout: 5),
                      "a hung lookup exposes the busy Cancel action")
        tap("scan.cancelBusy", in: app)
        let confirmation = app.sheets["Discard changes?"]
        XCTAssertTrue(confirmation.appears(timeout: 5), "the scanned barcode is a draft, so Cancel asks first")
        XCTAssertFalse(app.alerts["Stop Waiting?"].exists, "a lookup never asks the Add question")
        confirmation.buttons.matching(NSPredicate(format: "label == %@", "Discard Changes")).firstMatch.tap()
        XCTAssertTrue(app.buttons["inventory.scan"].appears(timeout: 5), "Discard did not close the sheet")
    }

    func testCancelWithEditedDraftAsksBeforeLeaving() {
        let app = openScan(initialStep: "found")
        tap("scan.cancel", in: app)
        let confirmation = app.sheets["Discard changes?"]
        XCTAssertTrue(confirmation.appears(timeout: 5))
        confirmation.buttons.matching(NSPredicate(format: "label == %@", "Discard Changes")).firstMatch.tap()
        XCTAssertTrue(app.buttons["inventory.scan"].appears(timeout: 5))
    }

    func testSwipeWithEditedDraftAsksBeforeLeaving() {
        let app = openScan(initialStep: "found")
        let sheetBar = app.navigationBars["Add Item"]
        XCTAssertTrue(sheetBar.waitForExistence(timeout: 5), "the sheet nav bar is the drag origin")
        let start = sheetBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: 0, dy: 220))
        start.press(forDuration: 0.1, thenDragTo: end)
        let confirmation = app.sheets["Discard changes?"]
        XCTAssertTrue(confirmation.appears(timeout: 5), "swipe-down reaches the shared discard guard")
        confirmation.buttons.matching(NSPredicate(format: "label == %@", "Discard Changes")).firstMatch.tap()
        XCTAssertTrue(app.buttons["inventory.scan"].appears(timeout: 5))
    }

    func testCancelDuringHungAddConfirms() {
        let app = openScan(hang: "add", autoSimulate: true)
        goToReview(app)
        tap("scan.add", in: app)
        let result = scanElement("scan.result", in: app)
        XCTAssertTrue(result.appears(timeout: 5))
        XCTAssertTrue(result.label.contains("Adding to Fridge"), result.label)
        tap("scan.cancelBusy", in: app)
        let alert = app.alerts["Stop Waiting?"]
        XCTAssertTrue(alert.appears(timeout: 5))
        XCTAssertTrue(alert.staticTexts.allElementsBoundByIndex.contains { $0.label == "The item may still be added to Fridge." })
        alert.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["inventory.scan"].appears(timeout: 2))
    }

    func testTimeoutShowsRetry() {
        let app = openScan(hang: "resolve", timeoutMS: 500, autoSimulate: true)
        if FentonHomeApp.family != .iPad { tap("scan.simulate", in: app) }
        let status = scanElement("scan.status", in: app)
        XCTAssertTrue(status.appears(timeout: 3))
        XCTAssertTrue(status.label.contains("Home Assistant didn't answer"), status.label)
        XCTAssertTrue(app.textFields[productionIdentifier("scan.name")].exists)
        XCTAssertTrue(bringIntoTree("scan.scanAgain", in: app, timeout: 5), "Scan Again is not reachable after timeout")
    }

    func testReviewOrderMatchesWeb() throws {
        let app = openScan(autoSimulate: true)
        goToReview(app)
        let ids = ["scan.name", "scan.quantity", "scan.location.dispensa", "scan.hasExpiry", "scan.prepared"]
        // The accessibility tree lists a collection view's cells in reuse order, not layout order (iPad Pro 11, iOS 27.0
        // CI, 2026-12-07: prepared came back before hasExpiry), so each adjacent pair is compared by frame while both are on screen.
        let window = app.windows.firstMatch.frame
        func onScreen(_ id: String) -> CGRect? {
            let item = scanElement(id, in: app)
            guard item.exists else { return nil }
            let frame = item.frame
            return !frame.isEmpty && window.contains(CGPoint(x: frame.midX, y: frame.midY)) ? frame : nil
        }
        for (above, below) in zip(ids, ids.dropFirst()) {
            XCTAssertTrue(reveal(below, in: app), "Missing or unreachable \(below)")
            if onScreen(above) == nil { XCTAssertTrue(reveal(above, in: app), "Missing or unreachable \(above)") }
            let upper = try XCTUnwrap(onScreen(above), "\(above) is on screen beside \(below)")
            let lower = try XCTUnwrap(onScreen(below), "\(below) is on screen beside \(above)")
            XCTAssertLessThan(upper.minY, lower.minY, "\(above) sits above \(below), following the web order")
        }
    }

    func testRescanCooldown() {
        let app = openScan(autoSimulate: true)
        scanFound(app)
        tap("scan.scanAgain", in: app)
        XCTAssertTrue(scanElement("scan.simulate", in: app).appears(timeout: 5),
                      "Scan Again reveals the simulated camera without scavenger scrolling")
        tap("scan.simulate", in: app)
        XCTAssertFalse(scanElement("scan.processing", in: app).waitForExistence(timeout: 0.9),
                       "The same simulated barcode was delivered during the cooldown")
    }

    func testCameraSurvivesLandscapeRotation() throws {
        try XCTSkipIf(FentonHomeApp.family == .iPhone, "iPhone is portrait-locked")
        let tolerance = 1 / max(1, UIScreen.main.scale)

        func waitForStableGeometry(in app: XCUIApplication) {
            var previous: CGRect?
            var stableSamples = 0
            let camera = scanElement("scan.camera", in: app)
            let expectation = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in
                    let current = camera.frame
                    if let previous,
                       abs(current.minX - previous.minX) <= tolerance,
                       abs(current.minY - previous.minY) <= tolerance,
                       abs(current.width - previous.width) <= tolerance,
                       abs(current.height - previous.height) <= tolerance {
                        stableSamples += 1
                    } else {
                        stableSamples = 0
                    }
                    previous = current
                    return stableSamples >= 2
                },
                object: app
            )
            let result = XCTWaiter().wait(for: [expectation], timeout: 10)
            XCTAssertEqual(result, .completed, "camera and footer did not settle for two samples")
        }

        func assertGeometry(_ app: XCUIApplication, pose: String) {
            let camera = scanElement("scan.camera", in: app)
            let manual = scanElement("scan.manualName", in: app)
            let forward = scanElement("scan.forward", in: app)
            let simulate = scanElement("scan.simulate", in: app)
            let pill = scanElement("scan.cameraPill", in: app)
            XCTAssertTrue(camera.exists && manual.exists && forward.exists && simulate.exists && pill.exists,
                          "\(pose): all scan geometry controls exist")
            XCTAssertTrue(simulate.isHittable, "\(pose): Simulate Scan remains reachable")
            XCTAssertLessThanOrEqual(simulate.frame.maxY, pill.frame.minY + tolerance,
                                     "\(pose): the camera pill overlaps Simulate Scan")

            let windowFrame = app.windows.firstMatch.frame
            let multiplier = windowFrame.width > windowFrame.height ? 9.0 / 16.0 : 5.0 / 4.0
            let manualClears = manual.frame.maxY + 16 <= forward.frame.minY + tolerance
            let aspectBound = abs(camera.frame.height - camera.frame.width * multiplier) <= tolerance
            let clearanceBound = abs(
                manual.frame.maxY + 16 - forward.frame.minY
            ) <= tolerance && camera.frame.height <= camera.frame.width * multiplier + tolerance
            let floorBound = manualClears
            let cameraFrame = camera.frame, manualFrame = manual.frame, footerFrame = forward.frame
            XCTAssertTrue((aspectBound && manualClears) || clearanceBound || floorBound,
                          "\(pose): camera geometry is unbound; camera=\(cameraFrame) manual=\(manualFrame) footer=\(footerFrame) window=\(windowFrame)")
            XCTAssertTrue(manualClears,
                          "\(pose): manual entry crosses the footer; manual=\(manualFrame) footer=\(footerFrame)")
        }

        func assertSimulatedResult(in app: XCUIApplication, pose: String) {
            tap("scan.simulate", in: app)
            XCTAssertTrue(scanElement("scan.status", in: app).appears(timeout: 10),
                          "The \(pose) camera did not produce the barcode result")
        }
        func sheetFrame(in app: XCUIApplication) -> CGRect { scanList(in: app).frame }
        func frameInSheet(_ frame: CGRect, in app: XCUIApplication) -> CGRect {
            let origin = sheetFrame(in: app).origin
            return frame.offsetBy(dx: -origin.x, dy: -origin.y)
        }
        func framesEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
            abs(lhs.minX - rhs.minX) <= tolerance
                && abs(lhs.minY - rhs.minY) <= tolerance
                && abs(lhs.width - rhs.width) <= tolerance
                && abs(lhs.height - rhs.height) <= tolerance
        }

        if FentonHomeApp.family == .iPhoneDuo {
            let app = openScan()
            waitForStableGeometry(in: app)
            assertGeometry(app, pose: "Duo found pose")
            let sheet = sheetFrame(in: app)
            add(XCTAttachment(string: "Duo: pose audited, rotation covered by hosted poses; sheet=\(sheet)"))
            assertSimulatedResult(in: app, pose: "Duo found pose")
            keepScreenshot(app, "scan-camera-iPhoneDuo-found-pose")
            return
        }

        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
        let app = openScan()
        waitForStableGeometry(in: app)
        assertGeometry(app, pose: "iPad portrait before")
        keepScreenshot(app, "scan-camera-iPad-portrait-before")

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForStableGeometry(in: app)
        assertGeometry(app, pose: "iPad landscape")
        keepScreenshot(app, "scan-camera-iPad-landscape")
        assertSimulatedResult(in: app, pose: "landscape after rotation")
        keepScreenshot(app, "scan-camera-iPad-landscape-result")

        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        let returnedApp = openScan()
        waitForStableGeometry(in: returnedApp)
        let beforeSheet = sheetFrame(in: returnedApp)
        let portrait = frameInSheet(scanElement("scan.camera", in: returnedApp).frame, in: returnedApp)
        add(XCTAttachment(string: "before sheet frame: \(beforeSheet)"))
        assertGeometry(returnedApp, pose: "iPad portrait round-trip start")

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForStableGeometry(in: returnedApp)
        XCUIDevice.shared.orientation = .portrait
        waitForStableGeometry(in: returnedApp)
        assertGeometry(returnedApp, pose: "iPad portrait round-trip end")

        let afterSheet = sheetFrame(in: returnedApp)
        let returned = frameInSheet(scanElement("scan.camera", in: returnedApp).frame, in: returnedApp)
        add(XCTAttachment(string: "after sheet frame: \(afterSheet)"))
        if framesEqual(beforeSheet, afterSheet) {
            XCTAssertTrue(framesEqual(returned, portrait),
                          "camera relative to the unchanged sheet returns: before=\(portrait) after=\(returned)")
        }
        assertSimulatedResult(in: returnedApp, pose: "portrait return")
        keepScreenshot(returnedApp, "scan-camera-iPad-portrait-return")
    }

    /// On every family the camera card leaves manual entry above the pinned footer when the sheet opens (iPad's form sheet is
    /// far shorter than its window).
    func testManualEntryOpensAboveTheFooter() {
        let app = openScan()
        let manual = scanElement("scan.manualName", in: app)
        let forward = scanElement("scan.forward", in: app)
        XCTAssertTrue(manual.exists && forward.exists)
        let tolerance = 1 / max(1, UIScreen.main.scale)
        XCTAssertLessThanOrEqual(manual.frame.maxY + 16, forward.frame.minY + tolerance,
                                 "manual entry opened under the pinned footer")
    }

    func testScanFlowScreenshots() {
        let family: String = switch FentonHomeApp.family {
        case .iPhone: "iphone"
        case .iPhoneDuo: "duo"
        case .iPad: "ipad"
        }
        func capture(_ app: XCUIApplication, _ step: String) {
            keepScreenshot(app, "scan-\(family)-\(step)")
        }

        let barcode = openScan()
        XCTAssertTrue(scanElement("scan.camera", in: barcode).appears(timeout: 5))
        capture(barcode, "barcode-step")

        let found = openScan(initialStep: "found")
        XCTAssertTrue(scanElement("scan.status", in: found).appears(timeout: 5))
        capture(found, "found-status")

        let notFound = openScan(barcode: "0000000000000")
        tap("scan.simulate", in: notFound)
        XCTAssertTrue(scanElement("scan.status", in: notFound).appears(timeout: 5))
        capture(notFound, "not-found-status")

        let expiry = openScan(initialStep: "expiry")
        XCTAssertTrue(scanElement("scan.camera", in: expiry).appears(timeout: 5))
        capture(expiry, "expiry-step")

        let review = openScan(initialStep: "review")
        XCTAssertTrue(scanElement("scan.product", in: review).appears(timeout: 5))
        capture(review, "review")

        let adding = openScan(hang: "add", initialStep: "review")
        tap("scan.add", in: adding)
        XCTAssertTrue(scanElement("scan.result", in: adding).appears(timeout: 5))
        capture(adding, "adding-busy")
        tap("scan.cancelBusy", in: adding)
        let alert = adding.alerts["Stop Waiting?"]
        XCTAssertTrue(alert.appears(timeout: 5))
        capture(adding, "stop-waiting-alert")
        alert.buttons["Stop"].tap()

        let done = openScan(initialStep: "done")
        XCTAssertTrue(scanElement("scan.result", in: done).appears(timeout: 10))
        XCTAssertTrue(done.buttons["scan.done"].appears(timeout: 5))
        capture(done, "done")
    }

    func testScanSheetAccessibilityAudit() throws {
        func audit(_ step: String?, arguments: [String] = []) throws {
            let app = openScan(initialStep: step, arguments: arguments)
            switch step {
            case nil:
                XCTAssertTrue(bringIntoTree("scan.camera", in: app, timeout: 5))
                XCTAssertTrue(app.descendants(matching: .any).matching(
                    NSPredicate(format: "label == %@", "Live item scan camera feed")).firstMatch.exists,
                    "the viewfinder has a VoiceOver description")
            case "found":
                XCTAssertTrue(bringIntoTree("scan.status", in: app, timeout: 5))
                XCTAssertFalse(scanElement("scan.status", in: app).label.isEmpty,
                               "the status row has a VoiceOver description")
            case "expiry":
                XCTAssertTrue(scanElement("scan.camera", in: app).appears(timeout: 5))
            case "review":
                XCTAssertTrue(scanElement("scan.review", in: app).appears(timeout: 5))
            case "done":
                let result = scanElement("scan.result", in: app)
                XCTAssertTrue(result.appears(timeout: 10))
                let completed = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label CONTAINS 'Added to '"), object: result)
                XCTAssertEqual(XCTWaiter().wait(for: [completed], timeout: 10), .completed,
                               "completion reached its settled state: \(result.label)")
                XCTAssertTrue(app.buttons["scan.forward"].disappears(timeout: 5), "the completed form removed its step footer")
                let done = app.buttons["scan.done"]
                XCTAssertTrue(done.appears(timeout: 5), "completion has a Close action")
                XCTAssertEqual(done.label, "Close")
                result.settled(maxWait: 5)
                done.settled(maxWait: 5)
                settleScreen(timeout: 5)
            default: XCTFail("Unknown scan audit state \(step ?? "nil")")
            }
            let large: (() throws -> XCUIApplication)? = arguments.isEmpty
                ? { self.openScan(initialStep: step, arguments: FentonHomeApp.ax5) }
                : nil
            try FentonHomeApp.audit(app, ax5Page: large, presenter: app.buttons["inventory.scan"])
        }

        for arguments in [[], FentonHomeApp.ax5] {
            try audit(nil, arguments: arguments)
            try audit("found", arguments: arguments)
            try audit("expiry", arguments: arguments)
            try audit("review", arguments: arguments)
            try audit("done", arguments: arguments)
        }
    }

}
