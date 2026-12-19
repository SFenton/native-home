@testable import HassCore
import HassDemoHouse
import HassDesign
import UIKit
import XCTest
@testable import HassUI

/// The generic authored form rows: retained chrome, live busy/completion states, camera geometry and all-family accessibility.
@MainActor
final class UKServerUIFormFlowHostedTests: DemoHouseTestCase {
    private struct Screen {
        let renderer: UKServerUIRenderer
        let window: UIWindow
        let page: UKServerUIPage
        let session: UKServerUIFormFlowSession
    }

    private func screen(size: CGSize, variant: String? = nil, hang: String? = nil,
                        timeoutMS: Int? = nil, confirmLabel: String? = nil) async throws -> Screen {
        GalleryHouse.install()
        let publication = try ServerUICompositionPublication.decode(
            UKFormFlowGallery.publicationData(confirmLabel: confirmLabel)
        )
        let store = EntityStore()
        let userID = try XCTUnwrap(DemoHouse.config.chores.people.first?.haUserId)
        let fixtures = try UKServerUIPreviewFixtures(
            configuration: .init(viewerUserID: userID, administrator: true), store: store
        )
        let backdrop = try ServerUIRendererFixture.backdrop()
        try fixtures.prepare(publication, backdrop: backdrop)
        var environment = ProcessInfo.processInfo.environment
        if let variant { environment["FENTON_FORMFLOW_VARIANT"] = variant }
        if let hang { environment["FENTON_GALLERY_HANG"] = hang }
        if let timeoutMS { environment["FENTON_FORMFLOW_TIMEOUT_MS"] = String(timeoutMS) }
        let host = try ServerUIFormFlowFixtureHost(environment: environment)
        let renderer = try UKServerUIRenderer(
            publication: publication, context: fixtures.context, backdrop: backdrop,
            records: fixtures.records, formFlowHost: host, roomResidentId: { fixtures.viewerKey },
            accountProvider: fixtures, shellHeader: fixtures.header
        )
        let window = HostedPage.show(renderer, size: size)
        let root = try ServerUIRendererFixture.root(renderer, "tab-inventory")
        try renderer.perform(.present(modalId: "modal-form-flow", arguments: .init(), ifPresented: .reject), from: root)
        XCTAssertTrue(HostedPage.until(8) { renderer.modal?.topViewController is UKServerUIPage })
        let page = try XCTUnwrap(renderer.modal?.topViewController as? UKServerUIPage)
        let opened = await FeatureHost.settleAsync(until: { page.formView?.session != nil })
        XCTAssertTrue(opened)
        let session = try XCTUnwrap(page.formView?.session as? UKServerUIFormFlowSession)
        return Screen(renderer: renderer, window: window, page: page, session: session)
    }

    func testEmbeddedGalleryFixturesEqualTheContractCorpusExactly() throws {
        let corpus = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Tests/HassCoreTests/ContractCorpus", isDirectory: true).standardizedFileURL
        XCTAssertEqual(UKServerUIFormFlowFixtures.publication,
                       try Data(contentsOf: corpus.appendingPathComponent("reject/pending-form-flow-add-item.json")))
        XCTAssertEqual(UKServerUIFormFlowFixtures.evaluation,
                       try Data(contentsOf: corpus.appendingPathComponent("evaluation/form-flow-add-item-happy.json")))
    }

    func testHeaderAndStatusUpdateWithoutReplacingOrTouchingAnUnrelatedFieldAcrossFamilies() async throws {
        var announcements: [String] = []
        UKFormAnnouncements.sink = { announcements.append($0) }
        defer { UKFormAnnouncements.sink = nil }
        for width in [393.0, 466.0, 1024.0] {
            let screen = try await screen(size: CGSize(width: width, height: 900))
            await screen.session.scan("12345")
            let statusAppeared = await FeatureHost.settleAsync(until: {
                FeatureHost.view("formflow.status", in: screen.page.view) != nil
            })
            XCTAssertTrue(statusAppeared)
            let message = try XCTUnwrap(screen.session.status?.message)
            XCTAssertTrue(announcements.contains(message), "the status change is sent to VoiceOver")
            let field = try XCTUnwrap(FeatureHost.view("formflow.barcode.name", in: screen.page.view))
            let updates = try XCTUnwrap(screen.page.formView?.retainedControlUpdateCount("formflow.barcode.name"))
            screen.session.engine.set("brand", .string("Garden Market"))
            await FeatureHost.settleAsync(0.2)
            XCTAssertTrue(field === FeatureHost.view("formflow.barcode.name", in: screen.page.view),
                          "an unrelated draft key retains the width \(width) text control")
            XCTAssertEqual(screen.page.formView?.retainedControlUpdateCount("formflow.barcode.name"), updates,
                           "an unrelated draft edit costs no update of that retained control")
            XCTAssertNil(FeatureHost.view("formflow.status", in: screen.page.view),
                         "editing a draft clears the previous operation status in place")
            screen.window.isHidden = true
        }
    }

    func testBusyRowBackAndDoneChromeStayLive() async throws {
        let busyHost = UIViewController()
        busyHost.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let busyRow = UKFormBusyRow("Looking Up Product With Several Lines Of Long Status Copy")
        busyRow.translatesAutoresizingMaskIntoConstraints = false
        busyHost.view.addSubview(busyRow)
        NSLayoutConstraint.activate([
            busyRow.topAnchor.constraint(equalTo: busyHost.view.topAnchor),
            busyRow.leadingAnchor.constraint(equalTo: busyHost.view.leadingAnchor),
            busyRow.trailingAnchor.constraint(equalTo: busyHost.view.trailingAnchor),
        ])
        let busyWindow = HostedPage.show(busyHost, size: CGSize(width: 393, height: 240))
        busyHost.view.layoutIfNeeded()
        let busyLabel = try XCTUnwrap(HostedPage.descendants(of: busyRow).compactMap { $0 as? UILabel }.first)
        let stack = try XCTUnwrap(busyLabel.superview as? UIStackView)
        XCTAssertGreaterThanOrEqual(stack.frame.minY, busyRow.bounds.minY + HassTokens.Spacing.xl - 0.5)
        XCTAssertLessThanOrEqual(stack.frame.maxY, busyRow.bounds.maxY - HassTokens.Spacing.xl + 0.5)
        XCTAssertEqual(busyRow.accessibilityIdentifier, "formflow.busy")
        XCTAssertEqual(busyRow.accessibilityValue, "Busy")
        busyWindow.isHidden = true

        let screen = try await screen(size: CGSize(width: 393, height: 852))
        await screen.session.scan("12345")
        await screen.session.press("primary")
        let backAppeared = await FeatureHost.settleAsync(until: {
            screen.page.navigationItem.leftBarButtonItem?.accessibilityIdentifier == "formflow.back"
        })
        XCTAssertTrue(backAppeared)
        let shutter = try XCTUnwrap(FeatureHost.view("formflow.expiry.photo.shutter", in: screen.page.view))
        XCTAssertEqual(shutter.accessibilityLabel, "Read Expiration Date")
        XCTAssertTrue(shutter.accessibilityTraits.contains(.button))
        await screen.session.capture("data:image/jpeg;base64,AAA=")
        await screen.session.press("primary")
        XCTAssertFalse(screen.page.formView?.hostsScanCamera == true, "review has no active camera step")
        try await screen.session.save()
        let doneAppeared = await FeatureHost.settleAsync(until: {
            FeatureHost.view("formflow.done.state", in: screen.page.view) != nil
        })
        XCTAssertTrue(doneAppeared)
        XCTAssertEqual(screen.page.navigationItem.rightBarButtonItem?.accessibilityIdentifier, "formflow.done")
        XCTAssertEqual(screen.page.navigationItem.rightBarButtonItem?.accessibilityLabel, "Done")
        XCTAssertNil(screen.page.navigationItem.leftBarButtonItem)
        screen.window.isHidden = true
    }

    func testStepFooterClearsTheCameraAtNormalAndAX5Sizes() throws {
        for width in [393.0, 466.0, 1024.0] {
            let host = UIViewController()
            host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let scroller = UIScrollView()
            let footer = UKFormStepFooter()
            footer.update(primaryTitle: "Next", primaryEnabled: true,
                          secondaryTitle: "Skip", secondaryEnabled: true)
            let row = UKServerUIBarcodeScannerRow(
                configuration: .init(symbologies: [.ean13], cooldownMilliseconds: 800, armedWhen: nil, onValue: []),
                identifier: "formflow.test.camera",
                camera: FormCameraController(source: .simulated),
                armed: { true }, onScan: { _ in }
            )
            host.view.addSubview(scroller)
            scroller.addSubview(row)
            host.view.addSubview(footer)
            footer.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                footer.leadingAnchor.constraint(equalTo: host.view.leadingAnchor, constant: 16),
                footer.trailingAnchor.constraint(equalTo: host.view.trailingAnchor, constant: -16),
                footer.bottomAnchor.constraint(equalTo: host.view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            ])
            let window = HostedPage.show(host, size: CGSize(width: width, height: 852))
            scroller.frame = host.view.bounds
            row.frame = CGRect(x: 16, y: 32, width: min(600, width - 32), height: scroller.bounds.height)
            host.view.layoutIfNeeded()
            row.update(enabled: true)
            XCTAssertTrue(row.applyGeometry(in: scroller, before: footer))
            host.view.layoutIfNeeded()
            let finder = try XCTUnwrap(FeatureHost.view("formflow.test.camera", in: host.view) as? UKScanViewfinder)
            let footerFrame = footer.convert(footer.bounds, to: host.view)
            let scrollerFrame = scroller.convert(scroller.bounds, to: host.view)
            let visibleFooterInput = try XCTUnwrap(finder.geometryInput(in: scroller, before: footer))
            XCTAssertEqual(visibleFooterInput.clearBottom, footerFrame.minY - scrollerFrame.minY, accuracy: 0.5,
                           "visible footer sets clearBottom to the footer top at width \(width)")
            let finderFrame = finder.convert(finder.bounds, to: host.view)
            XCTAssertLessThanOrEqual(finderFrame.maxY, footerFrame.minY + 0.5,
                                     "the real camera clears the AX5 footer at width \(width)")

            footer.isHidden = true
            _ = finder.applyGeometry(in: scroller, before: footer)
            host.view.layoutIfNeeded()
            let hiddenFooterHeight = finder.bounds.height

            let nilFooterInput = try XCTUnwrap(finder.geometryInput(in: scroller, before: nil))
            XCTAssertEqual(nilFooterInput.clearBottom,
                           scroller.bounds.height - scroller.adjustedContentInset.bottom,
                           accuracy: 0.5)
            _ = finder.applyGeometry(in: scroller, before: nil)
            host.view.layoutIfNeeded()
            XCTAssertEqual(finder.bounds.height, hiddenFooterHeight, accuracy: 0.5,
                           "nil footer matches hidden-footer camera height at width \(width)")
            window.isHidden = true
        }
    }

    func testFlowControlsExposeLabelsTraitsAndSelectedStateAtAX5() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852))
        screen.page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        FeatureHost.settle(0.2)
        let camera = try XCTUnwrap(FeatureHost.view("formflow.barcode.barcode", in: screen.page.view))
        XCTAssertFalse(camera.accessibilityLabel?.isEmpty != false)
        let manual = try XCTUnwrap(FeatureHost.view("formflow.barcode.manualName", in: screen.page.view))
        XCTAssertTrue(manual.accessibilityTraits.contains(.button))
        XCTAssertTrue(FeatureHost.press("formflow.barcode.manualName", in: screen.page.view))
        await FeatureHost.settleAsync(0.2)
        let name = try XCTUnwrap(FeatureHost.view("formflow.barcode.name", in: screen.page.view))
        XCTAssertTrue(name is UITextField || HostedPage.descendants(of: name).contains { $0 is UITextField })
        screen.window.isHidden = true
    }

    func testDatePresetControlWritesTheDateAndFollowUpAction() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852))
        await screen.session.press("manualName")
        await screen.session.engine.set("name", .string("Oat Milk"))
        await screen.session.press("primary")
        await screen.session.press("manualDate")
        let visible = await FeatureHost.settleAsync(until: {
            FeatureHost.view("formflow.expiry.expiryQuick.1", in: screen.page.view) != nil
        })
        XCTAssertTrue(visible)
        let preset = try XCTUnwrap(FeatureHost.view("formflow.expiry.expiryQuick.1", in: screen.page.view))
        XCTAssertTrue(FeatureHost.press("formflow.expiry.expiryQuick.1", in: screen.page.view))
        await FeatureHost.settleAsync(0.3)
        XCTAssertTrue(preset.accessibilityTraits.contains(.selected))
        XCTAssertEqual(screen.session.engine.draft["hasExpiry"], .bool(true))
        XCTAssertEqual(screen.session.engine.draft["expiry"], .string("2026-02-07"))
        screen.window.isHidden = true
    }

    func testCameraRowsStopUnconditionallyWhenTheyLeaveTheWindow() {
        for photo in [false, true] {
            var stops = 0
            let live = FormCameraController.LiveHarness(
                start: { _, _, _ in },
                stop: { stops += 1 },
                capturePhoto: { _, _ in Data([0xFF, 0xD8]) },
                setOnBarcode: { _ in },
                resumeScanning: {}
            )
            let camera = FormCameraController(source: .live, live: live)
            let row: UIView = photo
                ? UKServerUIPhotoCaptureRow(
                    configuration: .init(maxSide: 1600, quality: 0.8, shutterLabel: "Read Date", onCapture: []),
                    identifier: "formflow.expiry.photo", camera: camera, onCapture: { _ in }
                )
                : UKServerUIBarcodeScannerRow(
                    configuration: .init(symbologies: [.ean13], cooldownMilliseconds: 800, armedWhen: nil, onValue: []),
                    identifier: "formflow.barcode.barcode", camera: camera, armed: { true }, onScan: { _ in }
                )
            let host = UIViewController()
            host.view.addSubview(row)
            row.frame = CGRect(x: 16, y: 16, width: 361, height: 500)
            let window = HostedPage.show(host, size: CGSize(width: 393, height: 852))
            (row as? UKServerUIBarcodeScannerRow)?.update(enabled: true)
            (row as? UKServerUIPhotoCaptureRow)?.update(enabled: true)
            FeatureHost.settle(0.1)
            let before = stops
            row.removeFromSuperview()
            FeatureHost.settle(0.1)
            XCTAssertEqual(stops, before + 1, photo ? "photo row stops once off-window" : "barcode row stops once off-window")
            window.isHidden = true
        }
    }

    func testBusyExitAlertUsesTheAuthoredConfirmationLabel() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852), hang: "add",
                                       confirmLabel: "End Operation")
        await screen.session.scan("12345")
        await screen.session.press("primary")
        await screen.session.capture("data:image/jpeg;base64,AAA=")
        await screen.session.press("primary")
        let save = Task { try await screen.session.save() }
        let busy = await FeatureHost.settleAsync(until: { screen.session.isBusy })
        XCTAssertTrue(busy)
        let back = try XCTUnwrap(screen.page.navigationItem.leftBarButtonItem)
        XCTAssertTrue(FeatureHost.press(back))
        let asked = await FeatureHost.settleAsync(until: {
            FeatureHost.alert(on: screen.renderer) != nil
        })
        XCTAssertTrue(asked)
        let alert = try XCTUnwrap(FeatureHost.alert(on: screen.renderer))
        XCTAssertTrue(alert.actions.contains { $0.title == "End Operation" },
                      "the alert uses the authored confirm label")
        FeatureHost.answer(alert, alert.actions.first { $0.style == .cancel }?.title)
        save.cancel()
        _ = await save.result
        screen.window.isHidden = true
    }

    func testCameraFlowForcesTheFullModalDetent() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852))
        XCTAssertEqual(screen.renderer.modal?.options.height, .full)
        screen.window.isHidden = true
    }

    func testStepFooterRemainsHittableAfterBlockingOperationFinishes() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852), variant: "timeout", timeoutMS: 150)
        let scanning = Task { await screen.session.scan("12345") }
        let becameBusy = await FeatureHost.settleAsync(until: { screen.session.isBusy })
        XCTAssertTrue(becameBusy)
        screen.page.refreshChrome()
        screen.page.view.layoutIfNeeded()
        XCTAssertNil(FeatureHost.view("formflow.primary", in: screen.page.view)?.window,
                     "no step footer is mounted while a blocking operation runs")
        await scanning.value
        let ready = await FeatureHost.settleAsync(until: {
            !screen.session.isBusy && FeatureHost.view("formflow.primary", in: screen.page.view)?.window != nil
        })
        XCTAssertTrue(ready)
        screen.page.refreshChrome()
        screen.page.view.layoutIfNeeded()
        let primary = try XCTUnwrap(FeatureHost.view("formflow.primary", in: screen.page.view))
        XCTAssertFalse(primary.isHidden)
        XCTAssertFalse(primary.bounds.isEmpty)
        let center = primary.convert(CGPoint(x: primary.bounds.midX, y: primary.bounds.midY), to: screen.page.view)
        let hit = screen.page.view.hitTest(center, with: nil)
        XCTAssertTrue(hit === primary || hit?.isDescendant(of: primary) == true,
                      "primary footer button must not be covered by a fallback button after busy ends")
        screen.window.isHidden = true
    }

    func testProductionProvidersPreflightAcceptsFormFlowPublication() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent("formflow-providers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = HouseConfigCache(fileURL: directory.appendingPathComponent("house.json"))
        let server = HassServer(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:1")))
        try cache.save(DemoHouse.config, hash: "synthetic", server: server)
        let session = AppSession(
            tokenStore: InMemoryTokenStore(),
            snapshotCache: EntitySnapshotCache(fileURL: directory.appendingPathComponent("entities.json")),
            houseConfigCache: cache, buildDefault: nil, launchArguments: []
        )
        try session.didSignIn(server: server, tokens: .init(accessToken: "synthetic", expiresAt: .distantFuture,
                                                          refreshToken: "synthetic"))
        defer { session.signOut() }
        guard case .signedIn(let connection, _) = session.phase else { return XCTFail("Missing synthetic session") }
        session.setPublicationUser(try XCTUnwrap(DemoHouse.config.chores.people.first).haUserId, connection: connection)
        let providers = UKServerUIProductionProviders(session: session, connection: connection)
        let publication = try ServerUICompositionPublication.decode(UKFormFlowGallery.publicationData())
        XCTAssertNoThrow(try providers.prepare(publication),
                         "production preflight must supply formFlowHost when validating authored form-flow publications")
    }

    func testCameraSurvivesTransientDetachDuringLiveStart() async throws {
        for photo in [false, true] {
            var starts = 0
            var stops = 0
            var resumeStart: CheckedContinuation<Void, Never>?
            let live = FormCameraController.LiveHarness(
                start: { _, _, _ in
                    starts += 1
                    await withCheckedContinuation { continuation in resumeStart = continuation }
                },
                stop: { stops += 1 },
                capturePhoto: { _, _ in Data([0xFF, 0xD8]) },
                setOnBarcode: { _ in },
                resumeScanning: {}
            )
            let camera = FormCameraController(source: .live, live: live)
            let row: UIView = photo
                ? UKServerUIPhotoCaptureRow(
                    configuration: .init(maxSide: 1600, quality: 0.8, shutterLabel: "Read Date", onCapture: []),
                    identifier: "formflow.expiry.photo", camera: camera, onCapture: { _ in }
                )
                : UKServerUIBarcodeScannerRow(
                    configuration: .init(symbologies: [.ean13], cooldownMilliseconds: 800, armedWhen: nil, onValue: []),
                    identifier: "formflow.barcode.barcode", camera: camera, armed: { true }, onScan: { _ in }
                )
            let host = UIViewController()
            host.view.addSubview(row)
            row.frame = CGRect(x: 16, y: 16, width: 361, height: 500)
            let window = HostedPage.show(host, size: CGSize(width: 393, height: 852))
            (row as? UKServerUIBarcodeScannerRow)?.update(enabled: true)
            (row as? UKServerUIPhotoCaptureRow)?.update(enabled: true)
            let started = await FeatureHost.settleAsync(until: { resumeStart != nil })
            XCTAssertTrue(started)
            // Simulate a self-sizing collection cell detaching and immediately reattaching mid-start.
            row.removeFromSuperview()
            host.view.addSubview(row)
            resumeStart?.resume()
            resumeStart = nil
            let ready = await FeatureHost.settleAsync(until: { camera.status == .ready })
            XCTAssertTrue(ready, photo ? "photo camera must reach ready after transient detach" : "barcode camera must reach ready after transient detach")
            XCTAssertEqual(starts, 1)
            XCTAssertEqual(stops, 0)
            (row as? any UKFormCameraControl)?.stopCamera()
            window.isHidden = true
        }
    }

    func testConfirmingDiscardDismissesDirtyFormFlowModal() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852))
        await screen.session.press("manualName")
        let dirty = await FeatureHost.settleAsync(until: { screen.session.hasChanges })
        XCTAssertTrue(dirty)
        let cancel = try XCTUnwrap(screen.page.navigationItem.leftBarButtonItem)
        XCTAssertTrue(FeatureHost.press(cancel))
        let asked = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: screen.renderer) != nil })
        XCTAssertTrue(asked)
        let alert = try XCTUnwrap(FeatureHost.alert(on: screen.renderer))
        FeatureHost.answer(alert, alert.actions.first { $0.style == .destructive }?.title)
        let dismissed = await FeatureHost.settleAsync(until: { screen.renderer.modal == nil })
        XCTAssertTrue(dismissed, "confirming Discard Changes must dismiss the modal")
        XCTAssertNil(screen.renderer.lastDiscardReplayError)
        screen.window.isHidden = true
    }

    func testScanAgainReturnsFromManualEntryToBarcodeCamera() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852))
        XCTAssertTrue(FeatureHost.press("formflow.barcode.manualName", in: screen.page.view))
        let manualShown = await FeatureHost.settleAsync(until: {
            FeatureHost.view("formflow.barcode.scanAgain", in: screen.page.view) != nil
        })
        XCTAssertTrue(manualShown)
        XCTAssertTrue(FeatureHost.press("formflow.barcode.scanAgain", in: screen.page.view))
        let cameraReturned = await FeatureHost.settleAsync(until: {
            FeatureHost.view("formflow.barcode.barcode", in: screen.page.view) != nil
        })
        XCTAssertTrue(cameraReturned, "tapping Scan Barcode Again must return to the barcode scanner")
        XCTAssertEqual(screen.session.engine.draft["manual"], .bool(false))
        screen.window.isHidden = true
    }

    func testConfirmingBusyExitAlertDismissesModal() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852), hang: "add",
                                       confirmLabel: "End Operation")
        await screen.session.scan("12345")
        await screen.session.press("primary")
        await screen.session.capture("data:image/jpeg;base64,AAA=")
        await screen.session.press("primary")
        let save = Task { try await screen.session.save() }
        let busy = await FeatureHost.settleAsync(until: { screen.session.isBusy })
        XCTAssertTrue(busy)
        let back = try XCTUnwrap(screen.page.navigationItem.leftBarButtonItem)
        XCTAssertTrue(FeatureHost.press(back))
        let asked = await FeatureHost.settleAsync(until: { FeatureHost.alert(on: screen.renderer) != nil })
        XCTAssertTrue(asked)
        let alert = try XCTUnwrap(FeatureHost.alert(on: screen.renderer))
        FeatureHost.answer(alert, "End Operation")
        let dismissed = await FeatureHost.settleAsync(until: { screen.renderer.modal == nil })
        XCTAssertTrue(dismissed, "confirming busy-exit alert must dismiss the modal")
        XCTAssertNil(screen.renderer.lastDiscardReplayError)
        save.cancel()
        _ = await save.result
        screen.window.isHidden = true
    }

    func testReviewStepShowsPriorEnsureFailureAndAllowsRetryToComplete() async throws {
        GalleryHouse.install()
        let publication = try ServerUICompositionPublication.decode(UKFormFlowGallery.publicationData())
        let store = EntityStore()
        let userID = try XCTUnwrap(DemoHouse.config.chores.people.first?.haUserId)
        let fixtures = try UKServerUIPreviewFixtures(
            configuration: .init(viewerUserID: userID, administrator: true), store: store
        )
        let backdrop = try ServerUIRendererFixture.backdrop()
        try fixtures.prepare(publication, backdrop: backdrop)
        final class RetryHost: ServerUIFormFlowHost {
            var prepareAttempts = 0
            func call(_ request: ServerUIFormFlowCallRequest) async throws -> JSONValue {
                switch request.id {
                case "resolve":
                    return .object(["found": .bool(false)])
                case "prepare":
                    prepareAttempts += 1
                    if prepareAttempts == 1 {
                        return .object(["success": .bool(false), "message": .string("Temporary prepare hiccup.")])
                    }
                    return .object(["success": .bool(true), "id": .number(42),
                                    "product_fingerprint": .string(String(repeating: "a", count: 64)),
                                    "prepared_food": .bool(false)])
                case "suggest":
                    return .object(["success": .bool(true), "location": .string("dispensa")])
                case "add":
                    return .object(["success": .bool(true)])
                default:
                    return .object([:])
                }
            }
            func now() -> Date { Date(timeIntervalSince1970: 1_769_904_000) }
            var timeZone: TimeZone { TimeZone(secondsFromGMT: 0)! }
            func uuid() -> String { "retry-uuid" }
            func refresh(_ target: ServerUIFormFlow.Refresh) async throws {}
            func sleep(_ duration: Duration) async throws { try await Task.sleep(for: duration) }
            func serviceNames() async throws -> Set<String> {
                ["evershelf.resolve_barcode", "evershelf.prepare_scanned_product",
                 "evershelf.suggest_location", "evershelf.read_expiry_image", "evershelf.add_scanned_item"]
            }
        }
        let host = RetryHost()
        let renderer = try UKServerUIRenderer(
            publication: publication, context: fixtures.context, backdrop: backdrop,
            records: fixtures.records, formFlowHost: host, roomResidentId: { fixtures.viewerKey },
            accountProvider: fixtures, shellHeader: fixtures.header
        )
        let window = HostedPage.show(renderer, size: CGSize(width: 393, height: 852))
        let root = try ServerUIRendererFixture.root(renderer, "tab-inventory")
        try renderer.perform(.present(modalId: "modal-form-flow", arguments: .init(), ifPresented: .reject), from: root)
        XCTAssertTrue(HostedPage.until(8) { renderer.modal?.topViewController is UKServerUIPage })
        let page = try XCTUnwrap(renderer.modal?.topViewController as? UKServerUIPage)
        let opened = await FeatureHost.settleAsync(until: { page.formView?.session != nil })
        XCTAssertTrue(opened)
        let session = try XCTUnwrap(page.formView?.session as? UKServerUIFormFlowSession)

        // Scan unrecognized barcode, enter name, advance to Expiry (prepare fails in background), advance to Review.
        await session.scan("999999999999")
        session.engine.set("name", .string("Mystery Soup"))
        await session.press("primary")
        let failed = await FeatureHost.settleAsync(until: { session.engine.states["prepare"] == .failed })
        XCTAssertTrue(failed)
        await session.press("primary")
        let onReview = await FeatureHost.settleAsync(until: { session.engine.stepID == "review" })
        XCTAssertTrue(onReview)

        // Review step must clearly show the prior prepare failure AND keep Add Item enabled so ensure can retry.
        XCTAssertEqual(session.status?.message, "Temporary prepare hiccup.")
        XCTAssertTrue(session.canSave, "Add Item must remain enabled when failed prepare is in submit.ensure")
        try await session.save()
        XCTAssertTrue(session.engine.done, "Retrying Add Item re-runs prepare with numeric id and completes")
        XCTAssertEqual(host.prepareAttempts, 2)
        window.isHidden = true
    }
}
