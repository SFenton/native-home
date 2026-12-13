import AVFoundation
@testable import HassCore
import HassDemoHouse
import HassDesign
import UIKit
import XCTest
@testable import HassUI

/// The Add Item sheet's review step: the quantity stepper, the add error, the lookup notice and the permission shortcut.

@MainActor
private final class ProductionScanService: TodoServicing {
    let fixture = EverShelfFixtureServer.sample()
    var neverAnswers: Set<String> = []
    private(set) var calls: [String] = []

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        _ = try await callServiceForResponse(domain, service, data: data, timeout: nil)
    }

    func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable]) async throws -> JSONValue {
        try await callServiceForResponse(domain, service, data: data, timeout: nil)
    }

    func callServiceForResponse(_ domain: String, _ service: String, data: [String: any Sendable],
                                timeout: Duration?) async throws -> JSONValue {
        calls.append("\(domain).\(service)")
        if neverAnswers.contains(service) {
            try await Task.sleep(for: .seconds(86_400))
        }
        return try await fixture.callServiceForResponse(domain, service, data: data, timeout: timeout)
    }

    func todoItems(entityId: String) async throws -> [TodoItem] { [] }
    func uploadAdminTodo(_ upload: AdminTodoUpload, accessToken: String) async throws {}
}
@MainActor
final class UKHostedSharedScanTests: DemoHouseTestCase {
    private func productionForm(using service: ProductionScanService,
                                timeouts: EverShelfClient.Timeouts = .standard) throws -> UKServerUIFormFactory {
        let config = DemoHouse.config.chores
        let publication = try ServerUIRendererFixture.publication(ServerUIRendererFixture.json())
        let definition = UKServerUIRecordProviders.Definition(people: config.people, document: publication.document)
        let providers = try UKServerUIRecordProviders(
            definition: definition, authenticatedUserID: try XCTUnwrap(config.people.first?.haUserId),
            service: service, recipes: FixtureRecipeService(delay: .zero), todos: TodoStore(service: service),
            store: EntityStore(), accessToken: { "synthetic" }, isCurrentSession: { true },
            inventoryTimeouts: timeouts)
        return try XCTUnwrap(providers.records.forms["records-inventory-pantry-scan"])
    }

    private func productionHost(using service: ProductionScanService,
                                timeouts: EverShelfClient.Timeouts = .standard,
                                size: CGSize = .init(width: 393, height: 852),
                                modalHeight: JSONValue = .object(["type": .string("full")])) async throws ->
        (host: UKServerUIRenderer, window: UIWindow, page: UKServerUIPage) {
        let production = try productionForm(using: service, timeouts: timeouts)
        let session = try await production.open()
        let factory = UKServerUIFormFactory(fields: production.fields, selectionOnly: production.selectionOnly) { session }
        var json = try ServerUIRendererFixture.json()
        let fields: [JSONValue] = [
            .object(["key": .string("camera"), "label": .string("Scan"), "control": .string("scan-camera")]),
            .object(["key": .string("name"), "label": .string("Name"), "control": .string("text")]),
            .object(["key": .string("quantity"), "label": .string("How Many"), "control": .string("number")]),
            .object(["key": .string("hasExpiry"), "label": .string("Expiration Date"), "control": .string("toggle")]),
            .object(["key": .string("expiry"), "label": .string("Expires"), "control": .string("date")]),
            .object(["key": .string("quickExpiry"), "label": .string("Quick Expiration Dates"), "control": .string("options")]),
            .object(["key": .string("prepared"), "label": .string("Prepared Food"), "control": .string("toggle")]),
            .object(["key": .string("location"), "label": .string("Where should it be stored?"), "control": .string("options")]),
        ]
        let form = JSONValue.object([
            "id": .string("scan-form"), "title": .string("Add Item"), "type": .string("form"),
            "layout": .object(["span": .number(1)]),
            "props": .object([
                "providerId": .string("records-inventory-pantry-scan"), "saveLabel": .string("Add Item"),
                "selectionOnly": .bool(false), "fields": .array(fields),
            ]),
            "success": .object(["type": .string("dismiss"), "scope": .string("current-modal")]),
        ])
        json = try ServerUIRendererFixture.changing(json, path: "/document/modals/0/components", to: .array([form]))
        json = try ServerUIRendererFixture.changing(json, path: "/document/modals/0/title", to: .string("Add Item"))
        json = try ServerUIRendererFixture.changing(
            json, path: "/document/modals/0/presentation/height", to: modalHeight
        )
        var extensions = ["sh.form@1"]
        if modalHeight["type"]?.string == "fitted" { extensions.append("sh.sheet-fit@1") }
        let capabilities = Set(try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string) + extensions)
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities",
            to: .array(capabilities.sorted().map(JSONValue.string)))
        let publication = try ServerUIRendererFixture.publication(json)
        let records = UKServerUIRecords(forms: ["records-inventory-pantry-scan": factory])
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: EntityStore()),
            backdrop: ServerUIRendererFixture.backdrop(), records: records)
        var rendererErrors: [UKServerUIRendererError] = []
        host.onError = { rendererErrors.append($0) }
        let window = HostedPage.show(host, size: size)
        let root = try ServerUIRendererFixture.root(host)
        try host.perform(.present(modalId: "modal-swatch", arguments: .init(), ifPresented: .reject), from: root)
        XCTAssertTrue(HostedPage.until(8) { host.modal?.topViewController is UKServerUIPage })
        let page = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        let opened = await FeatureHost.settleAsync(until: {
            page.formView?.session is UKServerUIScanForm
                && HostedPage.descendants(of: page.view).contains {
                    $0.accessibilityIdentifier == "scan.forward" && !$0.isHidden
                }
        })
        XCTAssertTrue(opened, "form=\(String(describing: page.formView)) opening=\(page.formView?.opening == true) errors=\(rendererErrors)")
        return (host, window, page)
    }

    private func sheet(source: ScanCameraController.Source = .unavailable, size: CGSize = CGSize(width: 393, height: 2000),
                       latency: Duration = .milliseconds(10), onClose: (() -> Void)? = nil) -> (ScanItemModel, UKScanItemViewController, UIWindow, EverShelfFixtureServer) {
        let server = EverShelfFixtureServer.sample()
        server.latency = latency
        let model = ScanItemModel(space: .pantry, client: EverShelfClient(caller: server))
        let camera = ScanCameraController(source: source)
        let page = UKScanItemViewController(model: model, camera: camera, context: UKGalleryChrome.context().with { $0.surface = .sheet }) {}
        var options = UKHassModalOptions(title: "Add Item")
        options.height = .full
        options.onClose = onClose
        let modal = UKHassModalController(root: page, options: options)
        let window = HostedPage.show(modal, size: size)
        FeatureHost.settle(0.5)
        return (model, page, window, server)
    }

    func testTheStepperAndTheKeyboardBothSetTheQuantityOnTheReviewStep() {
        let (model, page, window, _) = sheet()
        defer { window.isHidden = true }
        model.enterNameManually()
        model.setName("Oat Milk")
        model.goToReviewStep()
        FeatureHost.settle(0.5)
        let stepper = FeatureHost.view("scan.quantity.stepper", in: page.view) as? UIStepper
        XCTAssertNotNil(stepper, "the review step has a quantity stepper")
        stepper?.value = 4
        stepper?.sendActions(for: .valueChanged)
        XCTAssertEqual(model.quantityText, "4", "the stepper writes the quantity")

        let field = HostedPage.descendants(of: page.view).compactMap { $0 as? UITextField }.first { $0.accessibilityIdentifier == "scan.quantity" }
        XCTAssertNotNil(field)
        field?.text = "0"
        field?.sendActions(for: .editingChanged)
        XCTAssertEqual(model.quantityText, "0")
        field?.sendActions(for: .editingDidEnd)
        FeatureHost.settle(0.3)
        XCTAssertNotNil(model.quantityError, "submitting zero shows the quantity error")
    }

    func testAnAddThatCannotStartShowsItsErrorOnTheForm() async {
        let (model, page, window, _) = sheet()
        defer { window.isHidden = true }
        model.enterNameManually()
        model.goToReviewStep()
        await model.add()
        await FeatureHost.settleAsync(0.5)
        let message = model.addError
        XCTAssertNotNil(message, "an add with no name fails")
        XCTAssertNotNil(FeatureHost.view("scan.addError", in: page.view), "and the error sits on the review page")
        XCTAssertTrue(HostedPage.labels(in: page.view).contains { $0 == message || $0.contains("Product name is required") })
    }

    func testAnUnknownBarcodeIsSaidUnderTheCamera() async {
        let (model, page, window, _) = sheet(source: .simulated)
        defer { window.isHidden = true }
        await model.didDetectBarcode("0000000000000")
        await FeatureHost.settleAsync(0.8)
        guard let message = model.statusMessage else { return XCTFail("a barcode the server cannot place leaves a notice; lookup was \(model.lookupStatus)") }
        XCTAssertEqual(model.status?.severity, .warning)
        XCTAssertNotNil(FeatureHost.view("scan.status", in: page.view), "the notice is on the page")
        XCTAssertTrue(HostedPage.labels(in: page.view).contains { $0.contains(message) }, "it reads \(message)")
    }

    func testReviewGroupOrderAndCloseUseTheWebSequence() async throws {
        let identifiers = ["scan.name", "scan.quantity", "scan.location.dispensa", "scan.hasExpiry", "scan.prepared"]
        for width in [393.0, 466.0, 1024.0] {
            var closes = 0
            let (model, page, window, _) = sheet(source: .simulated,
                size: CGSize(width: width, height: 2000), onClose: { closes += 1 })
            await model.didDetectBarcode("0123456789012")
            model.goToReviewStep()
            await FeatureHost.settleAsync(0.5)
            let scroll = try XCTUnwrap(page.collectionView)
            let frames = identifiers.compactMap { id -> CGFloat? in
                guard let view = HostedPage.descendants(of: page.view).first(where: { $0.accessibilityIdentifier == id }) else { return nil }
                return view.convert(view.bounds, to: scroll).minY + scroll.contentOffset.y
            }
            XCTAssertEqual(frames.count, identifiers.count, "width \(width) exposes every review row")
            for (index, pair) in zip(frames, frames.dropFirst()).enumerated() {
                XCTAssertLessThan(pair.0, pair.1, "width \(width): \(identifiers[index]) precedes \(identifiers[index + 1]) visually")
            }
            await model.add()
            await FeatureHost.settleAsync(0.5)
            let done = try XCTUnwrap(page.navigationItem.rightBarButtonItem)
            XCTAssertEqual(done.accessibilityLabel, "Close")
            XCTAssertEqual(done.accessibilityIdentifier, "scan.done")
            XCTAssertNil(page.navigationItem.leftBarButtonItem)
            XCTAssertTrue(FeatureHost.press(done))
            XCTAssertEqual(closes, 1, "Close dismisses the completed sheet at width \(width)")
            window.isHidden = true
        }
    }

    func testInlineAlertAccessibilityStackingIsOptIn() throws {
        let message = "A long scan status that wraps instead of truncating at the largest accessibility text size."
        let warning = UKInlineAlertView(message, severity: .warning)
        let error = UKInlineAlertView(message, severity: .error)
        let scanStatus = UKInlineAlertView(message, severity: .info, stacksAtAccessibilitySizes: true)
        let host = UIViewController()
        for (index, alert) in [warning, error, scanStatus].enumerated() {
            alert.frame = CGRect(x: 0, y: CGFloat(index * 40), width: 180, height: 20)
            host.view.addSubview(alert)
        }
        let window = HostedPage.show(host, size: CGSize(width: 220, height: 180))
        defer { window.isHidden = true }
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.view.layoutIfNeeded()

        let warningStack = try XCTUnwrap(HostedPage.descendants(of: warning).compactMap { $0 as? UIStackView }.first)
        let errorStack = try XCTUnwrap(HostedPage.descendants(of: error).compactMap { $0 as? UIStackView }.first)
        let scanStack = try XCTUnwrap(HostedPage.descendants(of: scanStatus).compactMap { $0 as? UIStackView }.first)
        XCTAssertEqual(warningStack.axis, .horizontal, "existing warning consumers keep their default layout")
        XCTAssertEqual(errorStack.axis, .horizontal, "existing error consumers keep their default layout")
        XCTAssertEqual(scanStack.axis, .vertical, "scan alone opts into accessibility-size stacking")

        let warningText = try XCTUnwrap(HostedPage.descendants(of: warning).compactMap { $0 as? UILabel }.first)
        let scanText = try XCTUnwrap(HostedPage.descendants(of: scanStatus).compactMap { $0 as? UILabel }.first)
        XCTAssertEqual(warningText.numberOfLines, 0, "the existing multiline label remains unchanged")
        XCTAssertEqual(scanText.numberOfLines, 0)
    }

    func testStatusRowsAndTheSinglePreviewLayerCoverTheVisibleStates() async {
        let (model, page, window, _) = sheet(source: .simulated)
        defer { window.isHidden = true }
        let previewLayers = HostedPage.descendants(of: page.view).filter { $0.layer is AVCaptureVideoPreviewLayer }.count
        XCTAssertEqual(previewLayers, 1)
        await model.didDetectBarcode("0123456789012")
        await FeatureHost.settleAsync(0.5)
        XCTAssertNotNil(FeatureHost.view("scan.status", in: page.view))
        XCTAssertTrue(HostedPage.labels(in: page.view).contains("Found Greek Yogurt."))
        model.goToExpiryStep()
        await FeatureHost.settleAsync(0.5)
        let afterExpiry = HostedPage.descendants(of: page.view).filter { $0.layer is AVCaptureVideoPreviewLayer }.count
        XCTAssertEqual(afterExpiry, 1, "barcode and expiry share one preview layer")
    }

    func testCancelWorksWhileLookingUp() async throws {
        var closes = 0
        let (model, page, window, server) = sheet(source: .simulated, latency: .milliseconds(600),
                                                   onClose: { closes += 1 })
        defer { window.isHidden = true }
        let lookup = Task { await model.didDetectBarcode("0123456789012") }
        let resolving = await FeatureHost.settleAsync(until: { model.lookupStatus == .resolving })
        XCTAssertTrue(resolving)
        let modal = try XCTUnwrap(page.navigationController as? UKHassModalController)
        let presentation = try XCTUnwrap(modal.presentationController)
        XCTAssertTrue(modal.isModalInPresentation, "a lookup with a draft routes swipe dismissal through the guard")
        modal.presentationControllerDidAttemptToDismiss(presentation)
        XCTAssertEqual(closes, 1, "swiping a busy lookup discards the wait without confirmation")
        XCTAssertEqual(model.isProcessing, false)
        XCTAssertEqual(model.lookupStatus, .idle)
        lookup.cancel()
        await lookup.value
        _ = server
    }

    func testCancelWhileAddingAsksFirst() async throws {
        var closes = 0
        let (model, page, window, server) = sheet(source: .simulated, latency: .milliseconds(600), onClose: { closes += 1 })
        defer { window.isHidden = true }
        model.setName("Milk")
        model.goToReviewStep()
        let adding = Task { await model.add() }
        let waiting = await FeatureHost.settleAsync(until: { model.addStatus == .adding })
        XCTAssertTrue(waiting)
        let modal = try XCTUnwrap(page.navigationController as? UKHassModalController)
        let presentation = try XCTUnwrap(modal.presentationController)
        XCTAssertTrue(modal.isModalInPresentation, "a busy sheet delegates swipe dismissal through its guard")
        modal.presentationControllerDidAttemptToDismiss(presentation)
        let dismissed = try XCTUnwrap(FeatureHost.alert(on: page))
        XCTAssertEqual(dismissed.title, "Stop Waiting?")
        XCTAssertEqual(dismissed.message, "The item may still be added to Pantry.")
        XCTAssertTrue(FeatureHost.answer(dismissed, "Cancel"))
        await FeatureHost.settleAsync(0.2)
        XCTAssertEqual(model.addStatus, .adding, "Cancel keeps waiting")
        XCTAssertNotNil(page.view.window)

        let cancel = try XCTUnwrap(page.navigationItem.leftBarButtonItem)
        XCTAssertTrue(FeatureHost.press(cancel))
        let stop = try XCTUnwrap(FeatureHost.alert(on: page))
        XCTAssertTrue(FeatureHost.answer(stop, "Stop"))
        XCTAssertEqual(closes, 1, "Stop leaves the sheet")
        adding.cancel()
        await adding.value
        _ = server
    }

    func testCameraGeometrySurvivesRotationAndAX5() async throws {
        let poses: [(name: String, portrait: CGSize, landscape: CGSize?)] = [
            ("iPhone 17e", CGSize(width: 390, height: 844), nil),
            ("iPhone 17", CGSize(width: 402, height: 874), nil),
            ("Duo folded", CGSize(width: 466, height: 678), CGSize(width: 678, height: 466)),
            ("Duo unfolded", CGSize(width: 669, height: 1338), CGSize(width: 1338, height: 669)),
            ("iPad", CGSize(width: 1024, height: 1366), CGSize(width: 1366, height: 1024)),
        ]
        for pose in poses {
            let (model, page, window, _) = sheet(source: .simulated, size: pose.portrait)
            defer { window.isHidden = true }
            let tolerance = 1 / max(1, window.traitCollection.displayScale)
            let root: UIView = page.view
            let cameraReady = await FeatureHost.settleAsync(until: {
                let liveIDs = Set(HostedPage.descendants(of: root).compactMap { view in
                    !view.isHidden && view.window != nil ? view.accessibilityIdentifier : nil
                })
                return liveIDs.contains("scan.simulate") && liveIDs.contains("scan.cameraPill")
            })
            XCTAssertTrue(cameraReady, "\(pose.name): the simulated camera and status pill finish rendering")

            func view(_ id: String) throws -> UIView {
                root.layoutIfNeeded()
                return try XCTUnwrap(HostedPage.descendants(of: root).first {
                    $0.accessibilityIdentifier == id && !$0.isHidden && $0.window != nil
                }, "\(pose.name): \(id)")
            }
            func frame(_ item: UIView) -> CGRect { item.convert(item.bounds, to: window) }
            func cameraOwning(_ item: UIView) throws -> UIView {
                var owner = item.superview
                while let current = owner, current.accessibilityIdentifier != "scan.camera" { owner = current.superview }
                return try XCTUnwrap(owner, "\(pose.name): owning camera")
            }
            func finderAndFooter() -> (UKScanViewfinder, UIView) {
                (page.scanGeometryFinder, page.scanGeometryFooterAnchor)
            }
            func layout(_ size: CGSize) {
                window.frame = CGRect(origin: .zero, size: size)
                page.view.frame = window.bounds
                window.setNeedsLayout()
                window.layoutIfNeeded()
                FeatureHost.settle(0.4)
            }
            func assertCameraFits() throws {
                root.layoutIfNeeded()
                let camera = try view("scan.camera")
                let (finder, footer) = finderAndFooter()
                let input = try XCTUnwrap(
                    finder.geometryInput(in: page.collectionView, before: footer),
                    "\(pose.name): geometry input"
                )
                let output = ScanCameraGeometry.resolve(input, floor: finder.minimumCardHeight(forWidth:))
                XCTAssertEqual(camera.bounds.height, output.cap, accuracy: tolerance,
                               "\(pose.name): camera does not match current geometry: input=\(input) output=\(output)")
            }
            func assertControlsClearPill() throws {
                let simulate = try view("scan.simulate")
                let camera = try cameraOwning(simulate)
                let pill = try XCTUnwrap(HostedPage.descendants(of: camera).first {
                    $0.accessibilityIdentifier == "scan.cameraPill" && !$0.isHidden
                }, "\(pose.name): pill in camera")
                XCTAssertLessThanOrEqual(frame(simulate).maxY, frame(pill).minY,
                                         "\(pose.name): pill overlaps Simulate Scan")
                XCTAssertLessThanOrEqual(frame(simulate).maxY, frame(camera).maxY + tolerance,
                                         "\(pose.name): Simulate Scan fits the card")
            }
            func assertManualAboveFooter() throws {
                let manual = try view("scan.manualName")
                let footer = page.scanGeometryFooterAnchor
                let camera = try view("scan.camera")
                XCTAssertLessThanOrEqual(frame(manual).maxY + HassTokens.Spacing.l,
                                         frame(footer).minY + tolerance,
                                         "\(pose.name): manual entry opened under the pinned footer: camera=\(frame(camera)) manual=\(frame(manual)) footer=\(frame(footer)) inset=\(page.collectionView.adjustedContentInset) offset=\(page.collectionView.contentOffset)")
            }
            func assertManualFitsItsRow() throws {
                let manual = try view("scan.manualName")
                let simulate = try view("scan.simulate")
                let camera = try cameraOwning(simulate)
                var columnOwner = manual.superview
                while let current = columnOwner, !(current is UKScanCameraColumn) { columnOwner = current.superview }
                let column = try XCTUnwrap(columnOwner as? UKScanCameraColumn, "\(pose.name): manual entry column")
                var cellOwner = column.superview
                while let current = cellOwner, !(current is UICollectionViewCell) { cellOwner = current.superview }
                let cell = try XCTUnwrap(cellOwner as? UICollectionViewCell, "\(pose.name): camera form cell")
                var collectionOwner: UIView? = cell.superview
                while let current = collectionOwner, !(current is UICollectionView) { collectionOwner = current.superview }
                if let collection = collectionOwner as? UICollectionView {
                    collection.collectionViewLayout.invalidateLayout()
                    collection.setNeedsLayout()
                    collection.layoutIfNeeded()
                }
                XCTAssertEqual(frame(manual).minY, frame(camera).maxY, accuracy: tolerance,
                               "\(pose.name): manual entry is directly below the camera")
                let completeHeight = ceil(camera.bounds.height + manual.bounds.height)
                let cellSettled = HostedPage.until(3) {
                    abs(cell.bounds.height - completeHeight) <= tolerance
                }
                XCTAssertTrue(cellSettled, "\(pose.name): the AX5 camera cell self-sizes after the trait pass")
                XCTAssertEqual(cell.bounds.height, completeHeight, accuracy: tolerance,
                               "\(pose.name): enclosing cell has no stale height")
                let fitting = max(HassTokens.minTarget, manual.systemLayoutSizeFitting(
                    CGSize(width: manual.bounds.width, height: 0),
                    withHorizontalFittingPriority: .required,
                    verticalFittingPriority: .fittingSizeLevel
                ).height)
                XCTAssertEqual(manual.bounds.height, fitting, accuracy: tolerance,
                               "\(pose.name): manual entry uses its fitting height")
            }
            func assertAX5LabelsFit() throws {
                let pill = try view("scan.cameraPill")
                let pillLabel = try XCTUnwrap(HostedPage.descendants(of: pill).compactMap { $0 as? UILabel }.first {
                    $0.text == "Looking for a Barcode"
                }, "\(pose.name): pill label")
                let material = try XCTUnwrap(HostedPage.descendants(of: pill).compactMap { $0 as? UIVisualEffectView }.first,
                                             "\(pose.name): pill material")
                let pillFrame = frame(pill)
                let labelFrame = frame(pillLabel)
                let curveInset = material.layer.cornerRadius * (1 - 1 / sqrt(2))
                XCTAssertGreaterThanOrEqual(labelFrame.minX, pillFrame.minX + curveInset - 1)
                XCTAssertGreaterThanOrEqual(labelFrame.minY, pillFrame.minY + curveInset - 1)
                XCTAssertLessThanOrEqual(labelFrame.maxX, pillFrame.maxX - curveInset + 1)
                XCTAssertLessThanOrEqual(labelFrame.maxY, pillFrame.maxY - curveInset + 1)
                let manual = try XCTUnwrap(try view("scan.manualName") as? UIButton)
                let titleLabel = try XCTUnwrap(manual.titleLabel)
                XCTAssertEqual(manual.configuration?.imagePlacement, .top,
                               "\(pose.name): the AX5 keyboard glyph moves above the title")
                let widestWord = try XCTUnwrap(titleLabel.text?.split(separator: " ").map { word -> CGFloat in
                    NSString(string: String(word)).boundingRect(
                        with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: [.font: titleLabel.font as Any], context: nil
                    ).width
                }.max())
                XCTAssertGreaterThanOrEqual(titleLabel.bounds.width + 1, widestWord,
                                            "\(pose.name): manual title never breaks inside a word")
            }

            let portraitSheet = page.view.bounds.size
            let portrait = frame(try view("scan.camera"))
            try assertCameraFits()
            try assertControlsClearPill()
            try assertManualAboveFooter()
            try assertManualFitsItsRow()

            if let landscape = pose.landscape {
                layout(landscape)
                try assertCameraFits()
                try assertControlsClearPill()
                try assertManualAboveFooter()
                try assertManualFitsItsRow()

                layout(pose.portrait)
                try assertCameraFits()
                try assertControlsClearPill()
                try assertManualAboveFooter()
                try assertManualFitsItsRow()
                let returned = frame(try view("scan.camera"))
                if page.view.bounds.size == portraitSheet {
                    XCTAssertEqual(returned.minX, portrait.minX, accuracy: tolerance,
                                   "\(pose.name): x returns after rotation")
                    XCTAssertEqual(returned.minY, portrait.minY, accuracy: tolerance,
                                   "\(pose.name): y returns after rotation")
                    XCTAssertEqual(returned.width, portrait.width, accuracy: tolerance,
                                   "\(pose.name): width returns after rotation")
                    XCTAssertEqual(returned.height, portrait.height, accuracy: tolerance,
                                   "\(pose.name): height returns after rotation")
                }
            }

            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            window.updateTraitsIfNeeded()
            layout(pose.portrait)
            try assertCameraFits()
            try assertControlsClearPill()
            try assertManualFitsItsRow()
            try assertAX5LabelsFit()
            if pose.name == "Duo folded" {
                XCTAssertGreaterThan((try view("scan.cameraPill")).bounds.height, 40,
                                     "the narrow camera card wraps the pill")
            }

            model.goToExpiryStep()
            let expiryCamera = await FeatureHost.settleAsync(until: {
                HostedPage.descendants(of: root).contains {
                    $0.accessibilityIdentifier == "scan.simulate" && !$0.isHidden && $0.window != nil
                }
            })
            XCTAssertTrue(expiryCamera, "\(pose.name): expiry camera row finishes rendering")
            let photo = try view("scan.simulate")
            XCTAssertLessThanOrEqual(frame(photo).maxY, frame(try cameraOwning(photo)).maxY + tolerance,
                                     "\(pose.name): Simulate Photo fits at AX5")
        }
    }

    func testManualRevealIsMinimalAndDoesNotFightUserScroll() async throws {
        func verify(root: UIView, window: UIWindow, scroller: UIScrollView,
                    trigger: () -> Void, changeStep: () -> Void, pose: String,
                    expectsReveal: Bool) async throws {
            func view(_ id: String) throws -> UIView {
                try XCTUnwrap(HostedPage.descendants(of: root).first {
                    $0.accessibilityIdentifier == id && !$0.isHidden && $0.window != nil
                }, "\(pose): \(id)")
            }
            await FeatureHost.settleAsync(0.6)
            let tolerance = 1 / max(1, window.traitCollection.displayScale)
            let finder = try XCTUnwrap(HostedPage.descendants(of: root).compactMap { $0 as? UKScanViewfinder }.first)
            let manual = try view("scan.manualName")
            let footer = try view("scan.forward")
            let manualFrame = manual.convert(manual.bounds, to: window)
            let footerFrame = footer.convert(footer.bounds, to: window)
            XCTAssertLessThanOrEqual(manualFrame.maxY + HassTokens.Spacing.l,
                                     footerFrame.minY + tolerance,
                                     "\(pose): reveal stops at the footer clearance")
            let minimumOffset = -scroller.adjustedContentInset.top
            if expectsReveal {
                XCTAssertGreaterThan(scroller.contentOffset.y, minimumOffset + tolerance,
                                     "\(pose): the test begins after a real reveal")
                scroller.setContentOffset(CGPoint(x: scroller.contentOffset.x, y: minimumOffset), animated: false)
                root.setNeedsLayout()
                root.layoutIfNeeded()
                await FeatureHost.settleAsync(0.1)
                XCTAssertEqual(scroller.contentOffset.y, minimumOffset, accuracy: tolerance,
                               "\(pose): a non-pan accessibility or programmatic scroll is not undone")
            }
            let maximumOffset = max(minimumOffset,
                scroller.contentSize.height - scroller.bounds.height + scroller.adjustedContentInset.bottom)
            if maximumOffset > minimumOffset + 1 {
                XCTAssertLessThan(scroller.contentOffset.y, maximumOffset - tolerance,
                                  "\(pose): reveal does not run to the end of content")
            }

            let range = maximumOffset - minimumOffset
            XCTAssertGreaterThanOrEqual(range, 1, "\(pose): the pose has scroll range for ownership")
            let ownedOffset = expectsReveal ? minimumOffset : minimumOffset + range
            finder.userPanned()
            scroller.setContentOffset(CGPoint(x: scroller.contentOffset.x, y: ownedOffset), animated: false)
            await FeatureHost.settleAsync(0.1)
            let userOffset = scroller.contentOffset
            trigger()
            root.setNeedsLayout()
            root.layoutIfNeeded()
            await FeatureHost.settleAsync(0.6)
            XCTAssertEqual(scroller.contentOffset.x, userOffset.x, accuracy: tolerance,
                           "\(pose): a later model update preserves the horizontal offset")
            XCTAssertEqual(scroller.contentOffset.y, userOffset.y, accuracy: tolerance,
                           "\(pose): a later model update does not fight the user's scroll")

            changeStep()
            root.setNeedsLayout()
            root.layoutIfNeeded()
            await FeatureHost.settleAsync(0.6)
            if expectsReveal {
                XCTAssertGreaterThan(scroller.contentOffset.y, minimumOffset + 1,
                                     "\(pose): a new step resets scroll ownership")
            }
        }

        for pose in [
            (name: "iPhone short", size: CGSize(width: 390, height: 480)),
            (name: "Duo folded landscape", size: CGSize(width: 678, height: 466)),
        ] {
            let (model, page, window, _) = sheet(source: .simulated, size: pose.size)
            try await verify(root: page.view, window: window, scroller: page.collectionView,
                             trigger: {
                                 model.cameraWillStart()
                                 model.cameraDidStart()
                             }, changeStep: { model.goToExpiryStep() },
                             pose: pose.name + " native", expectsReveal: pose.name == "iPhone short")
            window.isHidden = true
        }

        let service = ProductionScanService()
        let (host, window, page) = try await productionHost(using: service, size: CGSize(width: 390, height: 480))
        let form = try XCTUnwrap(page.formView)
        let session = try XCTUnwrap(form.session as? UKServerUIScanForm)
        let scroller = try XCTUnwrap(page.pageScroll)
        try await verify(root: page.view, window: window, scroller: scroller,
                         trigger: { session.model.cameraWillStart() }, changeStep: { session.model.goToExpiryStep() },
                         pose: "iPhone short server", expectsReveal: true)
        window.isHidden = true
        XCTAssertNotNil(host)
    }


    func testRubberBandOffsetDoesNotFreezeCameraHeight() async throws {
        let (model, page, window, _) = sheet(
            source: .simulated, size: CGSize(width: 678, height: 466)
        )
        defer { window.isHidden = true }
        let scroller = try XCTUnwrap(page.collectionView)
        let finder = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UKScanViewfinder }.first)
        let camera = try XCTUnwrap(HostedPage.descendants(of: page.view).first {
            $0.accessibilityIdentifier == "scan.camera" && $0.window != nil
        })
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        await FeatureHost.settleAsync(0.6)
        let tolerance = 1 / max(1, window.traitCollection.displayScale)
        let height = finder.row.preferredHeight
        let restingOffset = -scroller.adjustedContentInset.top
        let maximumOffset = max(restingOffset,
            scroller.contentSize.height - scroller.bounds.height + scroller.adjustedContentInset.bottom
        )
        scroller.setContentOffset(
            CGPoint(x: scroller.contentOffset.x, y: maximumOffset + 40), animated: false
        )
        model.cameraWillStart()
        model.cameraDidStart()
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        await FeatureHost.settleAsync(0.6)
        let rubberHeight = finder.row.preferredHeight
        scroller.setContentOffset(
            CGPoint(x: scroller.contentOffset.x, y: restingOffset), animated: false
        )
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        await FeatureHost.settleAsync(0.6)
        XCTAssertEqual(rubberHeight, height, accuracy: tolerance,
                       "rubber-banding cannot change the camera cap")
        XCTAssertEqual(finder.row.preferredHeight, height, accuracy: tolerance,
                       "rubber-banding cannot freeze a larger cap")
        XCTAssertEqual(camera.bounds.height, finder.row.preferredHeight, accuracy: tolerance,
                       "the rested camera renders its recomputed cap")
    }

    func testProductionIPadTransitionUsesWindowAspectAndRestoresFrame() async throws {
        let portrait = CGSize(width: 1024, height: 1366)
        let landscape = CGSize(width: 1366, height: 1024)
        let service = ProductionScanService()
        let (host, serverWindow, page) = try await productionHost(using: service, size: portrait)
        let (_, nativePage, nativeWindow, _) = sheet(source: .simulated, size: portrait)
        defer { serverWindow.isHidden = true; nativeWindow.isHidden = true }

        func assertGeometry(
            in root: UIView, scroller: UIScrollView, window: UIWindow, pose: String
        ) throws {
            let tolerance = 1 / max(1, window.traitCollection.displayScale)
            let finder = try XCTUnwrap(HostedPage.descendants(of: root).compactMap { $0 as? UKScanViewfinder }.first)
            let footer = try XCTUnwrap(HostedPage.descendants(of: root).compactMap { $0 as? UKScanFooterView }.first)
            let input = try XCTUnwrap(finder.geometryInput(in: scroller, before: footer.clearanceAnchor))
            let output = ScanCameraGeometry.resolve(input, floor: finder.minimumCardHeight(forWidth:))
            let camera = try XCTUnwrap(HostedPage.descendants(of: root).first {
                $0.accessibilityIdentifier == "scan.camera" && $0.window != nil
            })
            let manual = try XCTUnwrap(HostedPage.descendants(of: root).first {
                $0.accessibilityIdentifier == "scan.manualName" && $0.window != nil
            })
            let forward = try XCTUnwrap(HostedPage.descendants(of: root).first {
                $0.accessibilityIdentifier == "scan.forward" && $0.window != nil && !$0.isHidden
            })
            XCTAssertEqual(camera.bounds.height, output.cap, accuracy: tolerance,
                           "\(pose): camera does not match resolved geometry")
            XCTAssertLessThanOrEqual(
                manual.convert(manual.bounds, to: window).maxY + HassTokens.Spacing.l,
                forward.convert(forward.bounds, to: window).minY + tolerance,
                "\(pose): manual entry crosses the footer"
            )
        }
        func resizeServer(_ size: CGSize) async throws {
            let coordinator = ScanTransitionCoordinator()
            try XCTUnwrap(host.modal).viewWillTransition(to: size, with: coordinator)
            serverWindow.frame = CGRect(origin: .zero, size: size)
            serverWindow.setNeedsLayout()
            serverWindow.layoutIfNeeded()
            coordinator.finish()
            await FeatureHost.settleAsync(0.6)
        }
        func resizeNative(_ size: CGSize) async {
            nativeWindow.frame = CGRect(origin: .zero, size: size)
            nativeWindow.setNeedsLayout()
            nativeWindow.layoutIfNeeded()
            nativePage.view.setNeedsLayout()
            nativePage.view.layoutIfNeeded()
            await FeatureHost.settleAsync(0.6)
        }

        let serverCamera = try XCTUnwrap(HostedPage.descendants(of: page.view).first {
            $0.accessibilityIdentifier == "scan.camera" && $0.window != nil
        })
        let serverScroller = try XCTUnwrap(page.pageScroll)
        let nativeScroller = try XCTUnwrap(nativePage.collectionView)
        let nativeCamera = try XCTUnwrap(HostedPage.descendants(of: nativePage.view).first {
            $0.accessibilityIdentifier == "scan.camera" && $0.window != nil
        })
        let portraitSheet = page.view.bounds.size
        let portraitFrame = serverCamera.convert(serverCamera.bounds, to: serverScroller)
        let nativePortraitAspect = nativeCamera.bounds.height / nativeCamera.bounds.width
        try assertGeometry(in: page.view, scroller: serverScroller, window: serverWindow, pose: "server portrait")
        try assertGeometry(in: nativePage.view, scroller: nativeScroller, window: nativeWindow, pose: "native portrait")

        try await resizeServer(landscape)
        await resizeNative(landscape)
        try assertGeometry(in: page.view, scroller: serverScroller, window: serverWindow, pose: "server landscape")
        try assertGeometry(in: nativePage.view, scroller: nativeScroller, window: nativeWindow, pose: "native landscape")
        let serverLandscapeAspect = serverCamera.bounds.height / serverCamera.bounds.width
        let tolerance = 1 / max(1, serverWindow.traitCollection.displayScale)
        XCTAssertEqual(serverLandscapeAspect, 9.0 / 16.0, accuracy: tolerance)

        try await resizeServer(portrait)
        await resizeNative(portrait)
        try assertGeometry(in: page.view, scroller: serverScroller, window: serverWindow, pose: "server restored")
        try assertGeometry(in: nativePage.view, scroller: nativeScroller, window: nativeWindow, pose: "native restored")
        let restored = serverCamera.convert(serverCamera.bounds, to: serverScroller)
        if page.view.bounds.size == portraitSheet {
            XCTAssertEqual(restored.minX, portraitFrame.minX, accuracy: tolerance)
            XCTAssertEqual(restored.minY, portraitFrame.minY, accuracy: tolerance)
            XCTAssertEqual(restored.width, portraitFrame.width, accuracy: tolerance)
            XCTAssertEqual(restored.height, portraitFrame.height, accuracy: tolerance)
        }
        XCTAssertEqual(serverCamera.bounds.height / serverCamera.bounds.width, nativePortraitAspect,
                       accuracy: tolerance)
        XCTAssertNotNil(host)
    }

    func testDeniedCameraStackFitsAtAX5() throws {
        for (name, size) in [
            ("Duo", CGSize(width: 466, height: 678)),
            ("iPad", CGSize(width: 1024, height: 1366)),
        ] {
            let (model, page, window, _) = sheet(source: .unavailable, size: size)
            defer { window.isHidden = true }
            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            model.cameraDidFail(ScanCameraController.deniedMessage)
            FeatureHost.settle(0.5)
            let settings = try XCTUnwrap(HostedPage.descendants(of: page.view).first {
                $0.accessibilityIdentifier == "scan.openSettings" && !$0.isHidden && $0.window != nil
            }, "\(name): Open Settings")
            var owner = settings.superview
            while let current = owner, current.accessibilityIdentifier != "scan.camera" { owner = current.superview }
            let camera = try XCTUnwrap(owner, "\(name): owning camera")
            XCTAssertLessThanOrEqual(settings.convert(settings.bounds, to: window).maxY,
                                     camera.convert(camera.bounds, to: window).maxY,
                                     "\(name): Open Settings fits at AX5")
        }
    }

    /// A detached camera row must still stop the live camera when the person leaves the scan step.
    func testServerCameraStopsAfterItsRowDetaches() async throws {
        final class Events { var values: [String] = [] }
        let log = Events()
        let live = ScanCameraController.LiveHarness(
            start: { _ in log.values.append("start") }, stop: { log.values.append("stop") },
            capturePhoto: { Data() }, setOnBarcode: { _ in }, resumeScanning: {}
        )
        let model = ScanItemModel(space: .pantry, client: EverShelfClient(caller: EverShelfFixtureServer.sample()))
        let session = UKServerUIScanForm(sourceID: "records-inventory-pantry-scan", model: model,
                                         camera: ScanCameraController(source: .live, live: live)) {}
        let camera = UKServerUIScanCamera(session)
        let window = HostedPage.show(UIViewController(), size: CGSize(width: 393, height: 852))
        window.rootViewController?.view.addSubview(camera)
        let started = await FeatureHost.settleAsync(until: { log.values.contains("start") })
        XCTAssertTrue(started, "the live camera starts while its row is in a window")
        camera.removeFromSuperview()
        log.values.removeAll()
        model.enterNameManually()
        let stopped = await FeatureHost.settleAsync(until: { log.values.contains("stop") })
        XCTAssertTrue(stopped, "manual entry stops the camera even though its row left the window: \(log.values)")
        XCTAssertFalse(log.values.contains("start"), "a detached row never starts the camera")
    }

    func testServerSessionExposesWebGroupAndCompletionHooks() async throws {
        let server = EverShelfFixtureServer.sample()
        let model = ScanItemModel(space: .pantry, client: EverShelfClient(caller: server),
                                  locationOptions: [.pantry, .fridge], defaultLocation: .pantry)
        let camera = ScanCameraController(source: .simulated)
        let session = UKServerUIScanForm(sourceID: "records-inventory-pantry-scan", model: model, camera: camera) {}
        await model.didDetectBarcode("0123456789012")
        model.goToReviewStep()
        XCTAssertEqual(session.groups.map(\.id), ["item", "location", "expiration", "prepared"])
        XCTAssertEqual(model.locationOptions, [.pantry, .fridge])
        let location = try XCTUnwrap(session.groups.first { $0.id == "location" }?.fields.first { $0.key == "location" })
        guard case .choice(let options) = location.rule else { return XCTFail("Location is not a choice") }
        XCTAssertEqual(options.map(\.id), ["dispensa", "frigo"])
        try await session.save()
        XCTAssertEqual(session.progress.completionTitle, "Close")
        XCTAssertFalse(session.progress.canSubmit)
    }

    func testHungRefreshClearsSavingForRetry() async throws {
        let server = EverShelfFixtureServer.sample()
        let model = ScanItemModel(space: .pantry, client: EverShelfClient(caller: server))
        let session = UKServerUIScanForm(sourceID: "records-inventory-pantry-scan", model: model,
                                         camera: ScanCameraController(source: .simulated)) {
            try await Task.sleep(for: .milliseconds(150))
            throw URLError(.timedOut)
        }
        model.setName("Milk")
        model.goToReviewStep()
        let save = Task { try await session.save() }
        let waiting = await FeatureHost.settleAsync(until: { model.addStatus == .added && session.isBusy })
        XCTAssertTrue(waiting)
        switch await save.result {
        case .success: XCTFail("The bounded refresh failure must be surfaced")
        case .failure(let error): XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
        XCTAssertFalse(session.isBusy, "saving clears when the refresh ends")
        XCTAssertTrue(session.needsRefresh)
        XCTAssertTrue(session.canSave, "Retry Refresh remains available")
    }

    func testProductionFactoryTimesOutARefreshThatNeverAnswers() async throws {
        let service = ProductionScanService()
        service.neverAnswers = ["list_inventory"]
        let factory = try productionForm(using: service, timeouts: .init(page: .milliseconds(50)))
        let opened = try await factory.open()
        let session = try XCTUnwrap(opened as? UKServerUIScanForm)
        session.model.setName("Milk")
        session.model.goToReviewStep()

        do {
            try await session.save()
            XCTFail("The production post-add refresh must fail at its list deadline")
        } catch {
            XCTAssertTrue(error is CommandTimeout)
        }

        XCTAssertEqual(session.model.addStatus, .added)
        XCTAssertFalse(session.isBusy, "the refresh deadline clears the production saving state")
        XCTAssertTrue(session.needsRefresh)
        XCTAssertTrue(session.canSave, "Retry Refresh remains available")
        XCTAssertTrue(service.calls.contains("evershelf.list_inventory"))
    }

    func testProductionFactoryCancelsHungResolveAndAdd() async throws {
        let resolveService = ProductionScanService()
        resolveService.neverAnswers = ["resolve_barcode"]
        let resolveFactory = try productionForm(using: resolveService,
                                                timeouts: .init(resolve: .seconds(5)))
        let openedResolve = try await resolveFactory.open()
        let resolveSession = try XCTUnwrap(openedResolve as? UKServerUIScanForm)
        let lookup = Task { await resolveSession.model.didDetectBarcode("0123456789012") }
        let resolving = await FeatureHost.settleAsync(until: { resolveSession.model.lookupStatus == .resolving })
        XCTAssertTrue(resolving)
        XCTAssertEqual(resolveSession.exitWhileBusy, .cancel)
        try resolveSession.discard()
        XCTAssertFalse(resolveSession.model.isProcessing)
        XCTAssertEqual(resolveSession.model.lookupStatus, .idle)
        lookup.cancel()
        await lookup.value

        let addService = ProductionScanService()
        addService.neverAnswers = ["add_scanned_item"]
        let addFactory = try productionForm(using: addService, timeouts: .init(add: .seconds(5)))
        let openedAdd = try await addFactory.open()
        let addSession = try XCTUnwrap(openedAdd as? UKServerUIScanForm)
        addSession.model.setName("Milk")
        addSession.model.goToReviewStep()
        let save = Task { try await addSession.save() }
        let adding = await FeatureHost.settleAsync(until: { addSession.model.addStatus == .adding })
        XCTAssertTrue(adding)
        XCTAssertEqual(addSession.exitWhileBusy, .confirm(title: "Stop Waiting?", message: "The item may still be added to Pantry."))
        try addSession.discard()
        XCTAssertFalse(addSession.isBusy)
        XCTAssertEqual(addSession.model.addStatus, .idle)
        save.cancel()
        _ = await save.result
    }

    func testScanModalsPresentFullHeight() async throws {
        let gallery = try UKInventoryScanServerGallery.makePublication()
        let galleryModal = try XCTUnwrap(gallery.document.modals.first {
            $0.id == "modal-scan"
        })
        XCTAssertEqual(galleryModal.presentation.height, .full)

        let fitted: JSONValue = .object([
            "type": .string("fitted"),
            "follows": .string("top-page"),
            "firstOpen": .string("canonical@1"),
        ])
        let (host, window, _) = try await productionHost(using: ProductionScanService(), modalHeight: fitted)
        defer { window.isHidden = true }
        XCTAssertEqual(try XCTUnwrap(host.modal).options.height, .full,
                       "the renderer upgrades a Studio-authored fitted scan modal to full height")
    }

    func testIdleScanGeometryDoesNotWrite() async throws {
        func assertIdle(_ root: UIView, pose: String) async throws {
            await FeatureHost.settleAsync(0.5)
            let finder = try XCTUnwrap(
                HostedPage.descendants(of: root).compactMap { $0 as? UKScanViewfinder }.first,
                "\(pose): camera finder"
            )
            let writes = finder.geometryApplyCount
            let passes = finder.geometryLayoutPassCount
            await FeatureHost.settleAsync(1)
            XCTAssertEqual(finder.geometryApplyCount, writes, "\(pose): an idle camera performs no geometry writes")
            XCTAssertLessThanOrEqual(
                finder.geometryLayoutPassCount - passes, 4,
                "\(pose): an idle camera does not sustain a layout-pass loop"
            )
            root.setNeedsLayout()
            root.layoutIfNeeded()
            XCTAssertEqual(finder.geometryApplyCount, writes, "\(pose): a forced layout remains idempotent")
        }

        let (_, nativePage, nativeWindow, _) = sheet(
            source: .simulated, size: CGSize(width: 466, height: 678)
        )
        defer { nativeWindow.isHidden = true }
        try await assertIdle(nativePage.view, pose: "native")
        nativeWindow.isHidden = true

        let service = ProductionScanService()
        let (host, serverWindow, serverPage) = try await productionHost(using: service)
        defer { serverWindow.isHidden = true }
        let session = try XCTUnwrap(serverPage.formView?.session as? UKServerUIScanForm)
        func forward() -> UIButton? {
            HostedPage.descendants(of: serverPage.view).compactMap { $0 as? UIButton }.first {
                $0.accessibilityIdentifier == "scan.forward" && !$0.isHidden && $0.isEnabled
            }
        }
        _ = await FeatureHost.settleAsync(until: { forward() != nil })
        let next = try XCTUnwrap(forward(), "the server form shows an enabled Next")
        next.sendActions(for: .touchUpInside)
        let advanced = await FeatureHost.settleAsync(until: { session.model.step == .expiry })
        XCTAssertTrue(advanced, "the real server-form Next action advances the scan")
        try await assertIdle(serverPage.view, pose: "server after Next")
        XCTAssertNotNil(host)
    }

    func testProductionLandscapeFooterPromotesNextAfterLookup() async throws {
        let service = ProductionScanService()
        let (host, window, page) = try await productionHost(
            using: service, size: CGSize(width: 678, height: 466)
        )
        defer { window.isHidden = true }
        let form = try XCTUnwrap(page.formView)
        let session = try XCTUnwrap(form.session as? UKServerUIScanForm)
        let manual = try XCTUnwrap(HostedPage.descendants(of: page.view).first {
            $0.accessibilityIdentifier == "scan.manualName" && !$0.isHidden
        })
        let initialForward = try XCTUnwrap(HostedPage.descendants(of: page.view).first {
            $0.accessibilityIdentifier == "scan.forward" && !$0.isHidden
        })
        let pageScroll = try XCTUnwrap(page.pageScroll)
        let formScroll = try XCTUnwrap(HostedPage.descendants(of: page.view).compactMap { $0 as? UICollectionView }.first)
        let tolerance = 1 / max(1, window.traitCollection.displayScale)
        var previous: (manual: CGRect, footer: CGRect)?
        var stableSamples = 0
        for _ in 0..<40 {
            await FeatureHost.settleAsync(0.05)
            let manualFrame = manual.convert(manual.bounds, to: window)
            let footerFrame = initialForward.convert(initialForward.bounds, to: window)
            if let previous,
               abs(previous.manual.minX - manualFrame.minX) <= tolerance,
               abs(previous.manual.minY - manualFrame.minY) <= tolerance,
               abs(previous.manual.width - manualFrame.width) <= tolerance,
               abs(previous.manual.height - manualFrame.height) <= tolerance,
               abs(previous.footer.minX - footerFrame.minX) <= tolerance,
               abs(previous.footer.minY - footerFrame.minY) <= tolerance,
               abs(previous.footer.width - footerFrame.width) <= tolerance,
               abs(previous.footer.height - footerFrame.height) <= tolerance,
               !pageScroll.isDecelerating {
                stableSamples += 1
                if stableSamples >= 2 { break }
            } else {
                stableSamples = 0
                previous = (manualFrame, footerFrame)
            }
        }
        XCTAssertGreaterThanOrEqual(stableSamples, 2, "scan geometry settles before the footer assertion")
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        let manualFrame = manual.convert(manual.bounds, to: window)
        let footerFrame = initialForward.convert(initialForward.bounds, to: window)
        XCTAssertLessThanOrEqual(manualFrame.maxY + HassTokens.Spacing.l, footerFrame.minY + tolerance,
            "manual=\(manualFrame) footer=\(footerFrame) pageOffset=\(pageScroll.contentOffset) pageSize=\(pageScroll.contentSize) pageInset=\(pageScroll.adjustedContentInset) formOffset=\(formScroll.contentOffset) formSize=\(formScroll.contentSize) formInset=\(formScroll.adjustedContentInset)")
        await session.model.didDetectBarcode("0123456789012")
        await FeatureHost.settleAsync(until: {
            HostedPage.descendants(of: page.view).contains {
                $0.accessibilityIdentifier == "scan.status" && !$0.isHidden
            }
        })
        let forward = try XCTUnwrap(HostedPage.descendants(of: page.view).first {
            $0.accessibilityIdentifier == "scan.forward" && !$0.isHidden && $0.alpha > 0
        })
        XCTAssertTrue(forward.isAccessibilityElement)
        var footerOwner = forward.superview
        while let current = footerOwner, !(current is UKScanFooterView) { footerOwner = current.superview }
        let footer = try XCTUnwrap(footerOwner as? UKScanFooterView)
        XCTAssertTrue(footer.accessibilityElements?.contains { ($0 as AnyObject) === forward } == true,
                      "the promoted forward action remains in the footer accessibility order")
        XCTAssertFalse(forward.bounds.isEmpty)
        let frame = forward.convert(forward.bounds, to: window)
        XCTAssertTrue(window.bounds.contains(frame), "the promoted action stays inside the landscape window: \(frame)")
        await FeatureHost.settleAsync(0.5)
        let hit = window.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil)
        XCTAssertTrue(forward.isUserInteractionEnabled && hit?.isDescendant(of: forward) == true,
                      "the promoted action is hittable in its landscape footer; hit=\(String(describing: hit)) frame=\(frame)")
        XCTAssertNotNil(host)
    }

    func testProductionFormViewCancelsLookupRetriesRefreshAndExposesLabelledControls() async throws {
        let hung = ProductionScanService()
        hung.neverAnswers = ["resolve_barcode"]
        let (lookupHost, lookupWindow, lookupPage) = try await productionHost(using: hung,
            timeouts: .init(resolve: .seconds(5)))
        let lookupForm = try XCTUnwrap(lookupPage.formView)
        let lookupSession = try XCTUnwrap(lookupForm.session as? UKServerUIScanForm)
        let initialButtons = HostedPage.descendants(of: lookupPage.view).compactMap { $0 as? UIButton }
            .filter { !$0.isHidden && $0.alpha > 0 && $0.isUserInteractionEnabled }
        XCTAssertFalse(initialButtons.isEmpty)
        let unlabelled = initialButtons.filter {
            ($0.accessibilityLabel ?? $0.configuration?.title ?? $0.title(for: .normal) ?? "").isEmpty
        }
        XCTAssertTrue(unlabelled.isEmpty,
                      "every interactive scan control is labelled: \(unlabelled.map(String.init(describing:)))")
        let lookup = Task { await lookupSession.model.didDetectBarcode("0123456789012") }
        let resolving = await FeatureHost.settleAsync(until: { lookupSession.model.lookupStatus == .resolving })
        XCTAssertTrue(resolving)
        let cancel = try XCTUnwrap(lookupPage.navigationItem.leftBarButtonItem)
        XCTAssertTrue(cancel.isEnabled)
        XCTAssertFalse(lookupForm.blocksExit)
        XCTAssertTrue(lookupForm.needsDiscard, "the scanned barcode is a draft, so leaving a lookup asks first (modal-sheet rule 15)")
        XCTAssertNil(lookupForm.busyExitConfirmation, "a lookup cancels without the Stop Waiting question")
        XCTAssertTrue(FeatureHost.press(cancel))
        let asked = await FeatureHost.settleAsync(until: {
            guard let alert = FeatureHost.alert(on: lookupHost) else { return false }
            return !alert.isBeingPresented && alert.transitionCoordinator == nil
        })
        XCTAssertTrue(asked, "Cancel during a lookup with a draft presents Discard changes?")
        XCTAssertTrue(lookupSession.model.isProcessing, "the lookup keeps running until the draft is discarded")
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: lookupHost)), "Discard Changes", dismissing: false))
        let dismissed = await FeatureHost.settleAsync(until: { lookupHost.modal == nil })
        XCTAssertTrue(dismissed)
        XCTAssertFalse(lookupSession.model.isProcessing)
        XCTAssertEqual(lookupSession.model.lookupStatus, .idle)
        lookup.cancel()
        await lookup.value
        lookupWindow.isHidden = true

        let refresh = ProductionScanService()
        refresh.neverAnswers = ["list_inventory"]
        let (refreshHost, refreshWindow, refreshPage) = try await productionHost(using: refresh,
            timeouts: .init(page: .milliseconds(50)))
        let refreshForm = try XCTUnwrap(refreshPage.formView)
        let refreshSession = try XCTUnwrap(refreshForm.session as? UKServerUIScanForm)
        refreshSession.model.setName("Milk")
        refreshSession.model.goToReviewStep()
        let ready = await FeatureHost.settleAsync(until: {
            refreshPage.navigationItem.rightBarButtonItem?.isEnabled == true
        })
        XCTAssertTrue(ready)
        XCTAssertTrue(FeatureHost.press(try XCTUnwrap(refreshPage.navigationItem.rightBarButtonItem)))
        let timedOut = await FeatureHost.settleAsync(until: {
            refreshSession.model.addStatus == .added && !refreshSession.isBusy && refreshSession.needsRefresh
        })
        XCTAssertTrue(timedOut)
        XCTAssertEqual(refresh.calls.filter { $0 == "evershelf.add_scanned_item" }.count, 1)
        XCTAssertTrue(refresh.calls.contains("evershelf.list_inventory"))
        let retry = try XCTUnwrap(refreshPage.navigationItem.rightBarButtonItem)
        XCTAssertEqual(retry.accessibilityLabel, "Retry Refresh")
        refresh.neverAnswers.remove("list_inventory")
        XCTAssertTrue(FeatureHost.press(retry))
        let retried = await FeatureHost.settleAsync(until: {
            refreshSession.progress.completionTitle == "Close" && !refreshSession.needsRefresh
        })
        XCTAssertTrue(retried)
        XCTAssertEqual(refresh.calls.filter { $0 == "evershelf.add_scanned_item" }.count, 1,
                       "Retry refresh never submits the item again")
        XCTAssertEqual(refreshPage.navigationItem.rightBarButtonItem?.accessibilityIdentifier, "scan.done")
        XCTAssertEqual(refreshPage.navigationItem.rightBarButtonItem?.accessibilityLabel, "Close")
        let completionButtons = HostedPage.descendants(of: refreshPage.view).compactMap { $0 as? UIButton }
            .filter { !$0.isHidden && $0.alpha > 0 && $0.isUserInteractionEnabled }
        XCTAssertTrue(completionButtons.allSatisfy {
            !($0.accessibilityLabel ?? $0.configuration?.title ?? $0.title(for: .normal) ?? "").isEmpty
        })
        XCTAssertNotNil(refreshHost.modal)
        refreshWindow.isHidden = true
    }

    func testProductionSwipeDuringHungReadAsksBeforeDroppingTheDraft() async throws {
        let hung = ProductionScanService()
        hung.neverAnswers = ["read_expiry_image"]
        let (host, window, page) = try await productionHost(using: hung, timeouts: .init(readExpiry: .seconds(30)))
        defer { window.isHidden = true }
        let form = try XCTUnwrap(page.formView)
        let session = try XCTUnwrap(form.session as? UKServerUIScanForm)
        session.model.setName("Milk")
        session.model.goToExpiryStep()
        let read = Task { await session.model.readExpiry(jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9])) }
        let reading = await FeatureHost.settleAsync(until: { session.model.expiryStatus == .reading })
        XCTAssertTrue(reading)
        XCTAssertEqual(session.exitWhileBusy, .cancel)
        XCTAssertFalse(form.blocksExit, "a read never blocks the way out")
        XCTAssertTrue(form.needsDiscard, "the typed name survives a hung read until the person discards it")
        let modal = try XCTUnwrap(host.modal)
        XCTAssertTrue(modal.isModalInPresentation, "the swipe routes through the discard guard")
        modal.presentationControllerDidAttemptToDismiss(try XCTUnwrap(modal.presentationController))
        let asked = await FeatureHost.settleAsync(until: {
            guard let alert = FeatureHost.alert(on: host) else { return false }
            return !alert.isBeingPresented && alert.transitionCoordinator == nil
        })
        XCTAssertTrue(asked, "a swipe during a read with a draft presents Discard changes?")
        XCTAssertEqual(session.model.expiryStatus, .reading, "Keep Editing would still find the read running")
        XCTAssertTrue(FeatureHost.answer(try XCTUnwrap(FeatureHost.alert(on: host)), "Discard Changes", dismissing: false))
        let dismissed = await FeatureHost.settleAsync(until: { host.modal == nil })
        XCTAssertTrue(dismissed)
        XCTAssertNotEqual(session.model.expiryStatus, .reading, "discarding cancels the read")
        read.cancel()
        await read.value
    }

    func testServerSessionDiscardCancelsLookupWithoutBusyError() async throws {
        let server = EverShelfFixtureServer.sample()
        server.latency = .milliseconds(600)
        let model = ScanItemModel(space: .pantry, client: EverShelfClient(caller: server))
        let session = UKServerUIScanForm(sourceID: "records-inventory-pantry-scan",
                                         model: model, camera: ScanCameraController(source: .simulated)) {}
        let lookup = Task { await model.didDetectBarcode("0123456789012") }
        let resolving = await FeatureHost.settleAsync(until: { model.lookupStatus == .resolving })
        XCTAssertTrue(resolving)
        XCTAssertEqual(session.exitWhileBusy, .cancel)
        try session.discard()
        XCTAssertFalse(model.isProcessing)
        lookup.cancel()
        await lookup.value
    }

}


private final class ScanTransitionCoordinator: NSObject, UIViewControllerTransitionCoordinator {
    private var completions: [(UIViewControllerTransitionCoordinatorContext) -> Void] = []

    func finish() { completions.forEach { $0(self) } }

    func animate(alongsideTransition animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
                 completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)? = nil) -> Bool {
        if let completion { completions.append(completion) }
        return true
    }
    func animateAlongsideTransition(in view: UIView?, animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
                                    completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)? = nil) -> Bool { true }
    func notifyWhenInteractionEnds(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
    func notifyWhenInteractionChanges(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}

    var isAnimated: Bool { true }
    var presentationStyle: UIModalPresentationStyle { .none }
    var initiallyInteractive: Bool { false }
    var isInterruptible: Bool { false }
    var isInteractive: Bool { false }
    var isCancelled: Bool { false }
    var transitionDuration: TimeInterval { 0 }
    var percentComplete: CGFloat { 0 }
    var completionVelocity: CGFloat { 0 }
    var completionCurve: UIView.AnimationCurve { .linear }
    var containerView: UIView { UIView() }
    var targetTransform: CGAffineTransform { .identity }
    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { nil }
}
