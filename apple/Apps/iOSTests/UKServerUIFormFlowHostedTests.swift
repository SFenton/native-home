@testable import HassCore
import HassDemoHouse
import HassDesign
import UIKit
import XCTest
@testable import HassUI

/// The generic authored form rows: retained chrome, live busy/completion states, camera geometry and all-family accessibility.
@MainActor
final class UKServerUIFormFlowHostedTests: DemoHouseTestCase {
    private static let detect = ServerUIFormFlow.Camera.detect(.init(formats: ["demo.format"], cooldownMilliseconds: 800, onValue: []))
    private static let photo = ServerUIFormFlow.Camera.photo(.init(maxSide: 1600, quality: 0.8, shutterLabel: "Read Date", onCapture: []))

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
        var records = fixtures.records; UKFormFlowGallery.register(&records)
        var environment = ProcessInfo.processInfo.environment
        if let variant { environment["FENTON_FORMFLOW_VARIANT"] = variant }
        if let hang { environment["FENTON_GALLERY_HANG"] = hang }
        if let timeoutMS { environment["FENTON_FORMFLOW_TIMEOUT_MS"] = String(timeoutMS) }
        let host = try ServerUIFormFlowFixtureHost(environment: environment)
        let renderer = try UKServerUIRenderer(
            publication: publication, context: fixtures.context, backdrop: backdrop,
            records: records, formFlowHost: host, viewerResidentId: { fixtures.viewerKey },
            accountProvider: fixtures, shellHeader: fixtures.header
        )
        let window = HostedPage.show(renderer, size: size)
        let root = try ServerUIRendererFixture.root(renderer, "tab-items")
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
                       try Data(contentsOf: corpus.appendingPathComponent("accept/form-flow-add-item.json")))
        XCTAssertEqual(UKServerUIFormFlowFixtures.evaluation,
                       try Data(contentsOf: corpus.appendingPathComponent("evaluation/form-flow-add-item-happy.json")))
    }

    func testAttachmentFactoryImmediatelyPurgesDetachedRowsAndNotifiesObservation() async throws {
        let config = ServerUIFormFlow.Attachments(sources: ["files"], accept: ["application/pdf"], maxFiles: 2, maxFileBytes: 100,
                                                  addLabel: "Add", operation: "upload")
        let field = ServerUIFormFlow.Field(id: "files", key: nil, label: "Files", control: .attachments(config), placeholder: nil,
                                           required: false, visibleWhen: nil, enabledWhen: nil)
        let upload = ServerUIFormFlow.Operation(id: "upload", kind: .response, service: "", target: nil, data: [], timeoutSeconds: 1,
            mode: .blocking, busyText: nil, when: nil, reuse: false, idempotencyKey: nil, failWhen: nil,
            failureText: .literal(.string("Upload failed")), blocksSubmit: false, assign: [], then: [], status: [], exitWhileBusy: nil,
            http: .init(requestId: "demo-upload", upload: true))
        let save = ServerUIFormFlow.Operation(id: "save", kind: .response, service: "demo_catalog.save_entry", target: nil,
            data: [.uploads(key: "files", field: "files", path: ["id"], when: nil)], timeoutSeconds: 1, mode: .blocking,
            busyText: nil, when: nil, reuse: false, idempotencyKey: nil, failWhen: nil,
            failureText: .literal(.string("Save failed")), blocksSubmit: false, assign: [], then: [], status: [], exitWhileBusy: nil)
        let step = ServerUIFormFlow.Step(id: "details", title: "Details", instructions: [], groups: [.init(id: "main", title: nil, footer: nil,
            visibleWhen: nil, fields: [field])], primary: .init(label: .literal(.string("Save")), actions: [.submit], enabledWhen: nil),
            secondary: nil, onEnter: [])
        let flow = ServerUIFormFlow(title: "Attachments", subtitle: nil, draft: [], steps: [step], operations: [upload, save],
            submit: .init(operation: "save", ensure: [], requires: nil, requiresText: nil, done: .init(mode: .confirm,
            title: .literal(.string("Done")), message: nil), refresh: []), exit: nil, unavailableText: nil)
        var definition = ServerUICompositionDocument.Form(node: .init(id: "formflow", title: "Attachments", span: 1), providerId: "",
            fields: [.init(key: "files", label: "Files", control: .text)], saveLabel: "Save", selectionOnly: false, success: nil)
        definition.flow = flow
        let factory = UKServerUIFormFlowFactory.make(definition, flow: flow, host: try ServerUIFormFlowFixtureHost(), reader: AttachmentReading())
        let opened = try await factory.open()
        let session = try XCTUnwrap(opened as? UKServerUIFormFlowSession)
        let value = try XCTUnwrap(session.groups.first?.fields.first)
        let identifier = "formflow.details.files"
        let control = try XCTUnwrap(session.control(for: value, identifier: identifier) { _ in })
        let row = try XCTUnwrap(control.view as? UKAttachmentsView)
        control.update(value, true)
        var updates = 0
        let observation = UKObservation(track: { _ = session.hasChanges }, apply: { updates += 1; control.update(value, true) })
        defer { observation.cancel() }
        let file = ServerUIUploadPayload(id: "file", identity: "file", data: Data([1, 2, 3]), contentType: "application/pdf", filename: "file.pdf")

        row.picked(file)
        XCTAssertEqual(session.engine.attachments("files"), [file])
        XCTAssertEqual(row.rowFiles["file"]?.data, file.data)
        XCTAssertNotNil(FeatureHost.view(identifier + ".file", in: row))
        let attached = await FeatureHost.settleAsync(until: { updates >= 2 })
        XCTAssertTrue(attached, "attaching must wake a form view tracking only hasChanges")

        let remove = try XCTUnwrap(HostedPage.descendants(of: row).compactMap { $0 as? UIButton }.first { $0.title(for: .normal) == "Remove" })
        remove.sendActions(for: .touchUpInside)
        XCTAssertTrue(session.engine.attachments("files").isEmpty)
        XCTAssertNil(row.rowFiles["file"], "detach must synchronously release the payload before observation runs")
        XCTAssertNil(FeatureHost.view(identifier + ".file", in: row))
        let detached = await FeatureHost.settleAsync(until: { updates >= 3 })
        XCTAssertTrue(detached, "detach must wake observation even though hasChanges remains true")

        row.picked(file)
        let reattached = await FeatureHost.settleAsync(until: { updates >= 4 })
        XCTAssertTrue(reattached)
        await session.engine.retry("files", id: "file")
        XCTAssertEqual(session.engine.failedAttachment("files"), "file")
        let retried = await FeatureHost.settleAsync(until: { updates >= 5 && FeatureHost.view(identifier + ".file.retry", in: row) != nil })
        XCTAssertTrue(retried, "retry failure must wake observation and draw the per-file Retry action")

        session.engine.detach("files", id: "file")
        row.picked(.init(id: "bad", identity: "", data: Data([1]), contentType: "text/plain", filename: "bad.txt"))
        let error = try XCTUnwrap(FeatureHost.view(identifier + ".error", in: row) as? UILabel)
        XCTAssertEqual(error.text, "This file type is not supported.")
        XCTAssertFalse(error.isHidden)
        XCTAssertTrue(session.canSave)
        var started: [String] = []
        var resume: CheckedContinuation<ServerUIUploadPayload?, Never>?
        let loading = Task {
            await row.load(["first", "second"]) { id in
                started.append(id)
                if id == "first" { return await withCheckedContinuation { resume = $0 } }
                return .init(id: id, identity: "", data: Data([2]), contentType: "application/pdf", filename: "\(id).pdf")
            }
        }
        let waiting = await FeatureHost.settleAsync(until: { resume != nil && !session.canSave })
        XCTAssertTrue(waiting)
        XCTAssertEqual(session.loadingAttachmentFields, ["files"])
        XCTAssertEqual(started, ["first"])
        XCTAssertTrue(error.isHidden)
        resume?.resume(returning: .init(id: "first", identity: "", data: Data([1]), contentType: "application/pdf", filename: "first.pdf"))
        await loading.value
        XCTAssertTrue(session.canSave)
        XCTAssertTrue(session.loadingAttachmentFields.isEmpty)
        XCTAssertEqual(started, ["first", "second"])
        XCTAssertEqual(session.engine.attachments("files").map(\.id), ["first", "second"])
    }

    private struct AttachmentReading: ServerUIReading {
        var viewer: ServerUIViewer? { nil }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
    }

    func testHeaderAndStatusUpdateWithoutReplacingOrTouchingAnUnrelatedFieldAcrossFamilies() async throws {
        var announcements: [String] = []
        UKFormAnnouncements.sink = { announcements.append($0) }
        defer { UKFormAnnouncements.sink = nil }
        for width in [393.0, 466.0, 1024.0] {
            let screen = try await screen(size: CGSize(width: width, height: 900))
            await screen.session.detect("12345")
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
        await screen.session.detect("12345")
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
        XCTAssertEqual(screen.session.engine.stepID, "review")
        XCTAssertFalse(screen.page.formView?.hostsCamera == true, "review has no active camera step")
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
            let row = UKServerUICameraRow(
                configuration: Self.detect, label: "Camera", identifier: "formflow.test.camera",
                camera: FormCameraController(source: .simulated), onOutput: { _ in }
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
            let finder = try XCTUnwrap(FeatureHost.view("formflow.test.camera", in: host.view) as? UKCameraViewfinder)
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
                start: { _, _ in },
                stop: { stops += 1 },
                capturePhoto: { _, _ in Data([0xFF, 0xD8]) },
                setOnValue: { _ in },
                resumeDetection: {}
            )
            let camera = FormCameraController(source: .live, live: live)
            let row = UKServerUICameraRow(
                configuration: photo ? Self.photo : Self.detect, label: "Camera", identifier: "formflow.test.camera",
                camera: camera, onOutput: { _ in }
            )
            let host = UIViewController()
            host.view.addSubview(row)
            row.frame = CGRect(x: 16, y: 16, width: 361, height: 500)
            let window = HostedPage.show(host, size: CGSize(width: 393, height: 852))
            row.update(enabled: true)
            FeatureHost.settle(0.1)
            let before = stops
            row.removeFromSuperview()
            FeatureHost.settle(0.1)
            XCTAssertEqual(stops, before + 1, photo ? "a photo camera stops once off-window" : "a reading camera stops once off-window")
            window.isHidden = true
        }
    }

    func testBusyExitAlertUsesTheAuthoredConfirmationLabel() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852), hang: "add",
                                       confirmLabel: "End Operation")
        await screen.session.detect("12345")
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
        let detecting = Task { await screen.session.detect("12345") }
        let becameBusy = await FeatureHost.settleAsync(until: { screen.session.isBusy })
        XCTAssertTrue(becameBusy)
        screen.page.refreshChrome()
        screen.page.view.layoutIfNeeded()
        XCTAssertNil(FeatureHost.view("formflow.primary", in: screen.page.view)?.window,
                     "no step footer is mounted while a blocking operation runs")
        await detecting.value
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
                start: { _, _ in
                    starts += 1
                    await withCheckedContinuation { continuation in resumeStart = continuation }
                },
                stop: { stops += 1 },
                capturePhoto: { _, _ in Data([0xFF, 0xD8]) },
                setOnValue: { _ in },
                resumeDetection: {}
            )
            let camera = FormCameraController(source: .live, live: live)
            let row = UKServerUICameraRow(
                configuration: photo ? Self.photo : Self.detect, label: "Camera", identifier: "formflow.test.camera",
                camera: camera, onOutput: { _ in }
            )
            let host = UIViewController()
            host.view.addSubview(row)
            row.frame = CGRect(x: 16, y: 16, width: 361, height: 500)
            let window = HostedPage.show(host, size: CGSize(width: 393, height: 852))
            row.update(enabled: true)
            let started = await FeatureHost.settleAsync(until: { resumeStart != nil })
            XCTAssertTrue(started)
            // Simulate a self-sizing collection cell detaching and immediately reattaching mid-start.
            row.removeFromSuperview()
            host.view.addSubview(row)
            resumeStart?.resume()
            resumeStart = nil
            let ready = await FeatureHost.settleAsync(until: { camera.status == .ready })
            XCTAssertTrue(ready, photo ? "a photo camera must reach ready after transient detach" : "a reading camera must reach ready after transient detach")
            XCTAssertEqual(starts, 1)
            XCTAssertEqual(stops, 0)
            row.stopCamera()
            window.isHidden = true
        }
    }

    func testFormDetachStopsItsRetainedCameraBeforeWindowRemoval() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852))
        let finder = try XCTUnwrap(FeatureHost.view("formflow.barcode.barcode", in: screen.page.view) as? UKCameraViewfinder)
        let row = try XCTUnwrap(finder.row.superview?.superview as? UKServerUICameraRow)
        let form = try XCTUnwrap(screen.page.formView)
        let started = await FeatureHost.settleAsync(until: { row.camera.mode != .off })
        XCTAssertTrue(started)
        XCTAssertNotEqual(row.camera.mode, .off)
        form.detach()
        XCTAssertEqual(row.camera.mode, .off)
        XCTAssertEqual(row.camera.status, .off)
        screen.window.isHidden = true
    }

    func testConfirmingDiscardDismissesDirtyFormFlowModal() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852))
        await screen.session.press("manualName")
        let dirty = await FeatureHost.settleAsync(until: { screen.session.hasChanges })
        XCTAssertTrue(dirty, "manual=\(String(describing: screen.session.engine.draft["manual"])) touched=\(screen.session.engine.touched) step=\(screen.session.engine.stepID)")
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

    func testTheCameraReturnsAfterManualEntry() async throws {
        let arc = UKArcSpinnerView(.compact)
        let shapes = arc.layer.sublayers?.first?.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        XCTAssertEqual(shapes.count, 3)
        for width: CGFloat in [0, 1, 40, 0] {
            arc.frame = CGRect(x: 0, y: 0, width: width, height: width)
            arc.layoutSubviews()
            XCTAssertTrue(shapes.allSatisfy { ($0.path != nil) == (width == 40) }, "an empty arc must not draw a null geometry")
        }

        let screen = try await screen(size: CGSize(width: 393, height: 852))
        let barcode = try XCTUnwrap(FeatureHost.view("formflow.barcode.barcode", in: screen.page.view) as? UKCameraViewfinder)
        let barcodeRow = try XCTUnwrap(barcode.row.superview?.superview as? UKServerUICameraRow)
        XCTAssertTrue(screen.page.formView?.hostsCamera == true, "the barcode camera starts active")
        XCTAssertTrue(FeatureHost.press("formflow.barcode.manualName", in: screen.page.view))
        let manualShown = await FeatureHost.settleAsync(until: {
            FeatureHost.view("formflow.barcode.scanAgain", in: screen.page.view) != nil
        })
        XCTAssertTrue(manualShown)
        XCTAssertFalse(screen.page.formView?.hostsCamera == true, "hiding the barcode camera ends ownership")
        XCTAssertTrue(FeatureHost.press("formflow.barcode.scanAgain", in: screen.page.view))
        let cameraReturned = await FeatureHost.settleAsync(until: {
            FeatureHost.view("formflow.barcode.barcode", in: screen.page.view) != nil
        })
        XCTAssertTrue(cameraReturned, "tapping Scan Barcode Again must return to the camera")
        XCTAssertEqual(screen.session.engine.draft["manual"], .bool(false))
        XCTAssertTrue(screen.page.formView?.hostsCamera == true, "showing the barcode camera restores ownership")

        await screen.session.press("manualName")
        screen.session.engine.set("name", .string("Oat Milk"))
        await screen.session.press("primary")
        XCTAssertEqual(screen.session.engine.stepID, "expiry")
        XCTAssertTrue(screen.page.formView?.hostsCamera == true, "the expiry step has a camera")
        let photoShown = await FeatureHost.settleAsync(until: {
            FeatureHost.view("formflow.expiry.photo.shutter", in: screen.page.view) != nil
        })
        XCTAssertTrue(photoShown)
        let photo = try XCTUnwrap(FeatureHost.view("formflow.expiry.photo", in: screen.page.view) as? UKCameraViewfinder)
        let photoRow = try XCTUnwrap(photo.row.superview?.superview as? UKServerUICameraRow)

        await screen.session.press("manualDate")
        XCTAssertFalse(screen.page.formView?.hostsCamera == true, "hiding the expiry camera ends ownership immediately")
        await screen.session.press("readAgain")
        XCTAssertTrue(screen.page.formView?.hostsCamera == true, "showing the expiry camera restores ownership")

        await screen.session.press("primary")
        XCTAssertEqual(screen.session.engine.stepID, "review")
        XCTAssertFalse(screen.page.formView?.hostsCamera == true, "review owns no camera even if UIKit retains a row")
        let reviewShown = await FeatureHost.settleAsync(until: {
            FeatureHost.view("formflow.review.name", in: screen.page.view) != nil
        })
        XCTAssertTrue(reviewShown)
        XCTAssertEqual(barcodeRow.camera.mode, .off, "the previous step's retained camera stops")
        XCTAssertEqual(photoRow.camera.mode, .off, "the outgoing step's retained camera stops")

        await screen.session.press("__flow-back__")
        XCTAssertEqual(screen.session.engine.stepID, "expiry")
        XCTAssertTrue(screen.page.formView?.hostsCamera == true, "Back to expiry restores its camera")
        screen.window.isHidden = true
    }

    func testConfirmingBusyExitAlertDismissesModal() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852), hang: "add",
                                       confirmLabel: "End Operation")
        await screen.session.detect("12345")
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

    // MARK: Camera geometry

    private func finder(in screen: Screen) throws -> UKCameraViewfinder {
        try XCTUnwrap(HostedPage.descendants(of: screen.page.view).compactMap { $0 as? UKCameraViewfinder }.first)
    }

    /// The card matches the geometry resolved from the current layout, and its controls clear the pill inside it.
    private func assertCameraFits(_ screen: Screen, _ pose: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let root: UIView = screen.page.view
        root.layoutIfNeeded()
        let tolerance = 1 / max(1, screen.window.traitCollection.displayScale)
        let finder = try finder(in: screen)
        let scroller = try XCTUnwrap(screen.page.pageScroll)
        let footer = (screen.session as any UKServerUIFormSessionViews).footerView(forwardAction: {})?.clearanceAnchor
        let input = try XCTUnwrap(finder.geometryInput(in: scroller, before: footer), pose, file: file, line: line)
        let output = FormCameraGeometry.resolve(input, floor: finder.minimumCardHeight(forWidth:))
        XCTAssertEqual(finder.bounds.height, output.cap, accuracy: tolerance, "\(pose): the card matches \(input)", file: file, line: line)
        let simulate = try XCTUnwrap(FeatureHost.view("formCamera.simulate", in: finder))
        let pill = try XCTUnwrap(FeatureHost.view("formCamera.activity", in: finder))
        let buttonBottom = simulate.convert(simulate.bounds, to: finder).maxY
        XCTAssertLessThanOrEqual(buttonBottom, pill.frame.minY, "\(pose): the pill overlaps Simulate", file: file, line: line)
        XCTAssertLessThanOrEqual(pill.frame.maxY, finder.bounds.maxY + tolerance, "\(pose): the pill leaves the card", file: file, line: line)
    }

    private func resize(_ screen: Screen, to size: CGSize) async {
        screen.window.frame = CGRect(origin: .zero, size: size)
        screen.window.setNeedsLayout()
        screen.window.layoutIfNeeded()
        screen.page.view.setNeedsLayout()
        screen.page.view.layoutIfNeeded()
        await FeatureHost.settleAsync(0.4)
    }

    func testCameraGeometrySurvivesRotationAndAX5() async throws {
        setenv("FENTON_FORM_CAMERA", "simulated", 1)
        defer { unsetenv("FENTON_FORM_CAMERA") }
        let poses: [(name: String, portrait: CGSize, landscape: CGSize?)] = [
            ("phone", CGSize(width: 390, height: 844), nil),
            ("folded", CGSize(width: 466, height: 678), CGSize(width: 678, height: 466)),
            ("iPad", CGSize(width: 1024, height: 1366), CGSize(width: 1366, height: 1024)),
        ]
        for pose in poses {
            let screen = try await screen(size: pose.portrait)
            defer { screen.window.isHidden = true }
            await FeatureHost.settleAsync(0.4)
            try assertCameraFits(screen, pose.name)
            let portrait = try finder(in: screen).bounds.size
            if let landscape = pose.landscape {
                await resize(screen, to: landscape)
                try assertCameraFits(screen, pose.name + " landscape")
                await resize(screen, to: pose.portrait)
                try assertCameraFits(screen, pose.name + " restored")
                let restored = try finder(in: screen).bounds.size
                XCTAssertEqual(restored.width, portrait.width, accuracy: 0.5, "\(pose.name): width returns after rotation")
                XCTAssertEqual(restored.height, portrait.height, accuracy: 0.5, "\(pose.name): height returns after rotation")
            }
            screen.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            screen.window.updateTraitsIfNeeded()
            await resize(screen, to: pose.portrait)
            try assertCameraFits(screen, pose.name + " AX5")
        }
    }

    func testRubberBandOffsetDoesNotFreezeTheCameraHeight() async throws {
        let screen = try await screen(size: CGSize(width: 678, height: 466))
        defer { screen.window.isHidden = true }
        await FeatureHost.settleAsync(0.5)
        let finder = try finder(in: screen)
        let scroller = try XCTUnwrap(screen.page.pageScroll)
        let height = finder.row.preferredHeight
        let resting = -scroller.adjustedContentInset.top
        let bottom = max(resting, scroller.contentSize.height - scroller.bounds.height + scroller.adjustedContentInset.bottom)
        for offset in [bottom + 40, resting] {
            scroller.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            screen.page.view.setNeedsLayout()
            screen.page.view.layoutIfNeeded()
            await FeatureHost.settleAsync(0.4)
            XCTAssertEqual(finder.row.preferredHeight, height, accuracy: 0.5, "scrolling to \(offset) changed the camera's height")
        }
    }

    func testIdleCameraGeometryDoesNotWrite() async throws {
        let screen = try await screen(size: CGSize(width: 466, height: 678))
        defer { screen.window.isHidden = true }
        await FeatureHost.settleAsync(0.5)
        let finder = try finder(in: screen)
        let writes = finder.geometryApplyCount, passes = finder.geometryLayoutPassCount
        await FeatureHost.settleAsync(1)
        XCTAssertEqual(finder.geometryApplyCount, writes, "an idle camera performs no geometry writes")
        XCTAssertLessThanOrEqual(finder.geometryLayoutPassCount - passes, 4, "an idle camera does not sustain a layout-pass loop")
        screen.page.view.setNeedsLayout()
        screen.page.view.layoutIfNeeded()
        XCTAssertEqual(finder.geometryApplyCount, writes, "a forced layout remains idempotent")
    }

    func testTheRefusedCameraFitsItsSettingsButtonAtAX5() throws {
        for size in [CGSize(width: 466, height: 678), CGSize(width: 1024, height: 1366)] {
            let host = UIViewController()
            let scroller = UIScrollView()
            let finder = UKCameraViewfinder(label: "Camera")
            finder.apply(.init(source: .live, label: "Camera", status: .failed(FormCameraController.deniedMessage), offersSettings: true))
            let column = UKCameraColumn(finder: finder, showsShutter: false)
            host.view.addSubview(scroller)
            scroller.addSubview(column)
            let window = HostedPage.show(host, size: size)
            defer { window.isHidden = true }
            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            window.updateTraitsIfNeeded()
            scroller.frame = host.view.bounds
            for _ in 0..<3 {
                column.frame = CGRect(x: 16, y: 16, width: min(600, size.width - 32), height: column.minimumHeight)
                host.view.layoutIfNeeded()
                _ = finder.applyGeometry(in: scroller, before: nil)
            }
            host.view.layoutIfNeeded()
            let settings = try XCTUnwrap(FeatureHost.view("formCamera.openSettings", in: finder))
            XCTAssertFalse(settings.isHidden)
            XCTAssertLessThanOrEqual(settings.convert(settings.bounds, to: finder).maxY, finder.bounds.maxY, "Open Settings fits at \(size)")
        }
    }

    func testInlineAlertAccessibilityStackingIsOptIn() throws {
        let message = "A long form status that wraps instead of truncating at the largest accessibility text size."
        let warning = UKInlineAlertView(message, severity: .warning)
        let error = UKInlineAlertView(message, severity: .error)
        let formStatus = UKInlineAlertView(message, severity: .info, stacksAtAccessibilitySizes: true)
        let host = UIViewController()
        for (index, alert) in [warning, error, formStatus].enumerated() {
            alert.frame = CGRect(x: 0, y: CGFloat(index * 40), width: 180, height: 20)
            host.view.addSubview(alert)
        }
        let window = HostedPage.show(host, size: CGSize(width: 220, height: 180))
        defer { window.isHidden = true }
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.view.layoutIfNeeded()

        let warningStack = try XCTUnwrap(HostedPage.descendants(of: warning).compactMap { $0 as? UIStackView }.first)
        let errorStack = try XCTUnwrap(HostedPage.descendants(of: error).compactMap { $0 as? UIStackView }.first)
        let formStack = try XCTUnwrap(HostedPage.descendants(of: formStatus).compactMap { $0 as? UIStackView }.first)
        XCTAssertEqual(warningStack.axis, .horizontal, "existing warning consumers keep their default layout")
        XCTAssertEqual(errorStack.axis, .horizontal, "existing error consumers keep their default layout")
        XCTAssertEqual(formStack.axis, .vertical, "a form status alone opts into accessibility-size stacking")

        let warningText = try XCTUnwrap(HostedPage.descendants(of: warning).compactMap { $0 as? UILabel }.first)
        let formText = try XCTUnwrap(HostedPage.descendants(of: formStatus).compactMap { $0 as? UILabel }.first)
        XCTAssertEqual(warningText.numberOfLines, 0, "the existing multiline label remains unchanged")
        XCTAssertEqual(formText.numberOfLines, 0)
    }
}
