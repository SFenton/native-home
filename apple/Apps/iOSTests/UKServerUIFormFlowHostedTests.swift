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
                        timeoutMS: Int? = nil) async throws -> Screen {
        GalleryHouse.install()
        let publication = try ServerUICompositionPublication.decode(UKFormFlowGallery.publicationData())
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

    func testHeaderAndStatusUpdateWithoutReplacingAnUnrelatedFieldAcrossFamilies() async throws {
        for width in [393.0, 466.0, 1024.0] {
            let screen = try await screen(size: CGSize(width: width, height: 900))
            await screen.session.scan("12345")
            let statusAppeared = await FeatureHost.settleAsync(until: {
                FeatureHost.view("formflow.status", in: screen.page.view) != nil
            })
            XCTAssertTrue(statusAppeared)
            let field = try XCTUnwrap(FeatureHost.view("formflow.barcode.name", in: screen.page.view))
            screen.session.engine.set("brand", .string("Garden Market"))
            await FeatureHost.settleAsync(0.2)
            XCTAssertTrue(field === FeatureHost.view("formflow.barcode.name", in: screen.page.view),
                          "an unrelated draft key retains the width \(width) text control")
            XCTAssertNil(FeatureHost.view("formflow.status", in: screen.page.view),
                         "editing a draft clears the previous operation status in place")
            screen.window.isHidden = true
        }
    }

    func testBusyRowBackAndDoneChromeStayLive() async throws {
        let busyHost = UIViewController()
        let busyRow = UKFormBusyRow("Looking Up Product")
        busyHost.view.addSubview(busyRow)
        busyRow.ukPin(to: busyHost.view)
        let busyWindow = HostedPage.show(busyHost, size: CGSize(width: 393, height: 852))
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
            let footer = UKFormStepFooter()
            footer.update(primaryTitle: "Next", primaryEnabled: false,
                          secondaryTitle: "Skip", secondaryEnabled: true)
            host.view.addSubview(footer)
            footer.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                footer.leadingAnchor.constraint(equalTo: host.view.leadingAnchor, constant: 16),
                footer.trailingAnchor.constraint(equalTo: host.view.trailingAnchor, constant: -16),
                footer.bottomAnchor.constraint(equalTo: host.view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            ])
            let window = HostedPage.show(host, size: CGSize(width: width, height: 500))
            host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            host.view.layoutIfNeeded()
            XCTAssertTrue(footer.clearanceAnchor === footer.subviews.first?.subviews.first,
                          "clearance anchors the first visible action")
            XCTAssertLessThanOrEqual(footer.frame.maxX, host.view.bounds.maxX)
            XCTAssertGreaterThanOrEqual(footer.frame.height, 100)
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
            let window = HostedPage.show(host, size: CGSize(width: 393, height: 852))
            (row as? UKServerUIBarcodeScannerRow)?.update(enabled: true)
            (row as? UKServerUIPhotoCaptureRow)?.update(enabled: true)
            FeatureHost.settle(0.1)
            row.removeFromSuperview()
            FeatureHost.settle(0.1)
            XCTAssertGreaterThanOrEqual(stops, 1, photo ? "photo row stops off-window" : "barcode row stops off-window")
            window.isHidden = true
        }
    }

    func testCameraFlowForcesTheFullModalDetent() async throws {
        let screen = try await screen(size: CGSize(width: 393, height: 852))
        XCTAssertEqual(screen.renderer.modal?.options.height, .full)
        screen.window.isHidden = true
    }
}
