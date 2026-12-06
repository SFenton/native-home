import HassCore
import UIKit
import XCTest
@testable import HassUI

// MARK: - Vacuums page and sheet stills for the before and after pair

/// Writes a still of the owner's Vacuums page, and of the vacuum sheet its enrolled card opens, for each bootstrap file in
/// `$VAC_DIR/in` to `$VAC_DIR/out/<name>-page.png` and `-sheet.png`, at the folded Duo's width, with the window's spoken labels in
/// `<name>.ax.json`. The publication is `$VAC_DIR/publication.json`. It runs once on the tree that still has the bespoke atoms and once on
/// the lowered one, on the same simulator; `tools/expo_pair_compare.py` judges the two folders. It does nothing without the directory.
@MainActor
final class ServerUIVacuumPixelsHostedTests: XCTestCase {
    private typealias D = ServerUICompositionDocument
    private static let fixtureSenderNodeID = "device-node-bd3d50a4f8c7c30f"

    private enum CaptureFailure: Error, Equatable, LocalizedError {
        case captureBoundaryMissing
        case captureBoundaryChanged
        case invalidWindowGeometry
        case captureGeometryChanged
        case hierarchyDrawingFailed
        case relocatedFixtureDidNotMount
        case vacuumCardFixtureMissing
        case vacuumCardFixtureAmbiguous
        case vacuumCardFixtureNotOwned
        case vacuumCardFixtureSourceMissing
        case vacuumCardFixtureSourceAmbiguous
        case vacuumCardFixtureDestinationMissing
        case vacuumCardSenderNotMounted
        case rendererPageNotMounted
        case rendererSheetNotMounted

        var errorDescription: String? {
            switch self {
            case .captureBoundaryMissing: "No mounted capture boundary was available."
            case .captureBoundaryChanged: "The mounted capture boundary changed around the synchronous draw."
            case .invalidWindowGeometry: "The measured window does not support a 3x capture."
            case .captureGeometryChanged: "The encoded still does not match the measured window geometry."
            case .hierarchyDrawingFailed: "The window hierarchy was not drawn, so no capture was written."
            case .relocatedFixtureDidNotMount: "The relocated vacuum fixture content is not the selected page's mounted definition."
            case .vacuumCardFixtureMissing: "The original publication has no enrolled vacuum capture fixture."
            case .vacuumCardFixtureAmbiguous: "The original publication has multiple enrolled vacuum capture fixtures."
            case .vacuumCardFixtureNotOwned: "The enrolled capture fixture is not a robot card owned by a vacuum."
            case .vacuumCardFixtureSourceMissing: "The enrolled capture fixture has no typed vacuum source."
            case .vacuumCardFixtureSourceAmbiguous: "The enrolled capture fixture has ambiguous typed vacuum sources."
            case .vacuumCardFixtureDestinationMissing: "The enrolled capture fixture destination is not owned by its typed vacuum source."
            case .vacuumCardSenderNotMounted: "The enrolled vacuum fixture has no exact mounted present action."
            case .rendererPageNotMounted: "The expected unpresented renderer page was not mounted in the captured window."
            case .rendererSheetNotMounted: "The expected renderer-owned sheet root was not mounted in the captured window."
            }
        }
    }

    private struct VacuumCaptureOwner: Equatable {
        let nodeID: String
        let sourceID: String
        let destinationID: String
        let page: ObjectIdentifier
        let sender: ObjectIdentifier
        let senderWindow: ObjectIdentifier
    }

    private struct StillCaptureGeometry: Equatable {
        static let renderScale: CGFloat = 3
        let bounds: CGRect
        let windowScale: CGFloat
        let outputScale: CGFloat

        var pixelSize: (width: Int, height: Int)? {
            guard bounds.origin.x.isFinite, bounds.origin.y.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite,
                  bounds.size.width > 0, bounds.size.height > 0, windowScale.isFinite, windowScale > 0,
                  outputScale == Self.renderScale,
                  let width = Int(exactly: (bounds.size.width * outputScale).rounded()), width > 0,
                  let height = Int(exactly: (bounds.size.height * outputScale).rounded()), height > 0 else { return nil }
            return (width, height)
        }
    }

    private struct StillCaptureObservation: Equatable {
        let presentation: TestCapturePresentationEvidence
        let owner: VacuumCaptureOwner
        let geometry: StillCaptureGeometry
    }

    private struct EncodedStillCapture {
        let png: Data
        let naturalPointWidth: Double
        let naturalPointHeight: Double
        let naturalPixelWidth: Int
        let naturalPixelHeight: Int
        let scale: Double

        func matches(_ geometry: StillCaptureGeometry) -> Bool {
            guard let pixels = geometry.pixelSize else { return false }
            return naturalPointWidth == Double(geometry.bounds.size.width)
                && naturalPointHeight == Double(geometry.bounds.size.height)
                && scale == Double(geometry.outputScale)
                && naturalPixelWidth == pixels.width
                && naturalPixelHeight == pixels.height
        }
    }

    private struct VacuumCardEnrollment: Equatable {
        let definition: D.StateTile
        let sourceID: String
        let destinationID: String
    }

    private struct VacuumCardSender {
        let destinationID: String
        let view: UKGlassTileView
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    /// The services a connected Home Assistant lists: without them the old atoms dim every command, which a running app never shows.
    private static let services: Set<String> = {
        let byDomain = ["vacuum": ["start", "pause", "stop", "return_to_base", "locate", "clean_spot"], "script": ["turn_on"],
                        "input_boolean": ["turn_on", "turn_off"], "switch": ["turn_on", "turn_off"], "input_select": ["select_option"],
                        "input_text": ["set_value"], "automation": ["turn_on", "turn_off"]]
        return Set(byDomain.flatMap { domain, names in names.map { domain + "." + $0 } })
    }()

    private func still(
        _ window: UIWindow,
        owner: TestCaptureOwner,
        provenance: TestCaptureProvenanceWriter,
        presentation: TestCapturePresentationEvidence,
        observe: () throws -> StillCaptureObservation?,
        to url: URL
    ) throws {
        _ = try presentation.verifiedPresentation()
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = StillCaptureGeometry.renderScale
        var didDrawHierarchy = false
        var image: UIImage?
        try Self.guardedStill(
            presentation: presentation,
            observe: observe,
            draw: {
                image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                    didDrawHierarchy = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                return didDrawHierarchy
            },
            encode: {
                let image = try XCTUnwrap(image)
                let pixels = try XCTUnwrap(image.cgImage)
                return EncodedStillCapture(
                    png: try XCTUnwrap(image.pngData()),
                    naturalPointWidth: Double(image.size.width),
                    naturalPointHeight: Double(image.size.height),
                    naturalPixelWidth: pixels.width,
                    naturalPixelHeight: pixels.height,
                    scale: Double(image.scale)
                )
            },
            write: { capture, verifiedBoundary in
                try provenance.write(
                    capture.png,
                    logicalOwner: owner,
                    naturalPointWidth: capture.naturalPointWidth,
                    naturalPointHeight: capture.naturalPointHeight,
                    naturalPixelWidth: capture.naturalPixelWidth,
                    naturalPixelHeight: capture.naturalPixelHeight,
                    scale: capture.scale,
                    captureBoundary: .window,
                    presentation: verifiedBoundary,
                    to: url
                )
            }
        )
    }

    /// Compares only the two synchronous observations surrounding the draw; it does not claim an unobserved intermediate state.
    private static func guardedStill(
        presentation: TestCapturePresentationEvidence,
        observe: () throws -> StillCaptureObservation?,
        draw: () throws -> Bool,
        encode: () throws -> EncodedStillCapture,
        write: (EncodedStillCapture, TestCapturePresentationEvidence) throws -> Void
    ) throws {
        _ = try presentation.verifiedPresentation()
        let before = try verifiedObservation(observe(), matching: presentation)
        guard try draw() else { throw CaptureFailure.hierarchyDrawingFailed }
        let after = try verifiedObservation(observe())
        guard after == before else { throw CaptureFailure.captureBoundaryChanged }
        let capture = try encode()
        guard capture.matches(after.geometry) else { throw CaptureFailure.captureGeometryChanged }
        try write(capture, after.presentation)
    }

    private static func verifiedObservation(
        _ observation: StillCaptureObservation?,
        matching expected: TestCapturePresentationEvidence? = nil
    ) throws -> StillCaptureObservation {
        guard let observation else { throw CaptureFailure.captureBoundaryMissing }
        _ = try observation.presentation.verifiedPresentation()
        guard observation.geometry.pixelSize != nil else { throw CaptureFailure.invalidWindowGeometry }
        if let expected {
            guard observation.presentation == expected else {
                throw CaptureFailure.captureBoundaryChanged
            }
        }
        return observation
    }

    private func navigationRoot(_ root: ServerUINavigationState.Root) -> TestCaptureNavigationRoot {
        switch root {
        case .initial: .initial
        case .tab(let id): .tab(id)
        }
    }

    private func controllerAncestors(of controller: UIViewController) -> [UIViewController] {
        var found: [UIViewController] = []
        var current: UIViewController? = controller
        while let controller = current {
            found.append(controller)
            current = controller.parent
        }
        return found
    }

    private func presentedControllers(from controllers: [UIViewController]) -> [ObjectIdentifier] {
        controllers.compactMap(\.presentedViewController).map(ObjectIdentifier.init)
    }

    private func presentationChain(from controller: UIViewController) -> [ObjectIdentifier] {
        var found: [ObjectIdentifier] = []
        var current = controller.presentedViewController
        while let controller = current {
            found.append(ObjectIdentifier(controller))
            current = controller.presentedViewController
        }
        return found
    }

    private func windowPresentations(from root: UIViewController?) -> [ObjectIdentifier] {
        guard let root else { return [] }
        var controllers = [root]
        var visited = Set<ObjectIdentifier>()
        var found: [ObjectIdentifier] = []
        while let controller = controllers.popLast() {
            guard visited.insert(ObjectIdentifier(controller)).inserted else { continue }
            if let presented = controller.presentedViewController {
                found.append(ObjectIdentifier(presented))
                controllers.append(presented)
            }
            controllers.append(contentsOf: controller.children)
        }
        return found
    }

    private func stateTiles(in components: [D.Component]) -> [D.StateTile] {
        components.flatMap { component -> [D.StateTile] in
            var found = component.childComponents.isEmpty ? [] : stateTiles(in: component.childComponents)
            if case .stateTile(let tile) = component { found.insert(tile, at: 0) }
            return found
        }
    }

    private func vacuumControls(in components: [D.Component]) -> [D.VacuumControl] {
        components.flatMap { component -> [D.VacuumControl] in
            var found = component.childComponents.isEmpty ? [] : vacuumControls(in: component.childComponents)
            if case .vacuum(let control) = component { found.insert(control, at: 0) }
            return found
        }
    }

    private func vacuumCardEnrollment(
        in components: [D.Component],
        document: D
    ) throws -> VacuumCardEnrollment {
        let fixtures = stateTiles(in: components).filter { $0.node.id == Self.fixtureSenderNodeID }
        guard !fixtures.isEmpty else { throw CaptureFailure.vacuumCardFixtureMissing }
        guard fixtures.count == 1 else { throw CaptureFailure.vacuumCardFixtureAmbiguous }
        let fixture = fixtures[0]
        guard case .stateStyle(let binding) = fixture.binding,
              binding.builtIn == "robot",
              case .present(let destinationID, _, _)? = fixture.action else {
            throw CaptureFailure.vacuumCardFixtureNotOwned
        }

        let sources = document.dataSources.compactMap { source -> (String, ServerUIVacuumDescriptor)? in
            guard case .vacuum(let id, let descriptor) = source,
                  descriptor.entityId == binding.entityId else { return nil }
            return (id, descriptor)
        }
        guard !sources.isEmpty else { throw CaptureFailure.vacuumCardFixtureSourceMissing }
        guard sources.count == 1 else { throw CaptureFailure.vacuumCardFixtureSourceAmbiguous }
        let sourceID = sources[0].0

        let destinations = document.modals.filter { $0.id == destinationID }
        guard destinations.count == 1,
              let destination = destinations.first,
              Set(vacuumControls(in: destination.surface.components).map(\.sourceId)) == Set([sourceID]) else {
            throw CaptureFailure.vacuumCardFixtureDestinationMissing
        }
        return VacuumCardEnrollment(definition: fixture, sourceID: sourceID, destinationID: destinationID)
    }

    private func mountedInitialPage(in host: UKServerUIRenderer) throws -> UKServerUIPage {
        let root = host.navigation.snapshot.selection
        guard let page = host.logicalStacks[root]?.first else {
            throw CaptureFailure.rendererPageNotMounted
        }
        return page
    }

    private func initialSurfaceID(for root: ServerUINavigationState.Root, in document: D) throws -> String {
        switch root {
        case .initial:
            return document.navigation.initialPageId
        case .tab(let id):
            guard let tab = document.navigation.tabs.first(where: { $0.id == id }) else {
                throw CaptureFailure.rendererPageNotMounted
            }
            return tab.pageId
        }
    }

    private func assertRelocatedVacuumContent(_ source: D.Page, on destination: UKServerUIPage) throws {
        guard source.id != destination.surfaceID,
              source.surface.components == destination.definition.components else {
            throw CaptureFailure.relocatedFixtureDidNotMount
        }
    }

    private func vacuumCardSender(
        in page: UKServerUIPage,
        matching enrollment: VacuumCardEnrollment,
        document: D
    ) throws -> VacuumCardSender {
        let mountedEnrollment = try vacuumCardEnrollment(in: page.definition.components, document: document)
        guard mountedEnrollment == enrollment,
              let tile = page.nodes[enrollment.definition.node.id]?.view as? UKGlassTileView,
              tile.model.identifier == enrollment.definition.node.id,
              tile.model.behavior == .navigate else {
            throw CaptureFailure.vacuumCardSenderNotMounted
        }
        return VacuumCardSender(destinationID: enrollment.destinationID, view: tile)
    }

    private func pagePresentation(
        in host: UKServerUIRenderer,
        mountedPage: UKServerUIPage,
        window: UIWindow
    ) throws -> TestCapturePresentationEvidence {
        let snapshot = host.navigation.snapshot
        guard let stack = host.stacks[mountedPage.root],
              let path = snapshot.stacks[mountedPage.root] else {
            throw CaptureFailure.rendererPageNotMounted
        }
        let expectedSurfaceID = try initialSurfaceID(for: snapshot.selection, in: host.publication.document)
        let windowIsVisible = !window.isHidden
            && window.isKeyWindow
            && window.windowScene != nil
            && host.view.window === window
            && stack.view.window === window
            && host.tabController.selectedViewController === stack
        return .page(TestCapturePageBoundary(
            expectedRoot: navigationRoot(snapshot.selection),
            selectedRoot: navigationRoot(mountedPage.root),
            expectedSurfaceID: expectedSurfaceID,
            mountedSurfaceID: mountedPage.surfaceID,
            presentationCount: snapshot.presentations.count,
            logicalPath: path,
            mountedDepth: mountedPage.depth,
            mountedPresentationID: mountedPage.presentationID,
            captureWindow: ObjectIdentifier(window),
            mountedWindow: mountedPage.view.window.map(ObjectIdentifier.init),
            expectedWindowRoot: ObjectIdentifier(host),
            mountedWindowRoot: window.rootViewController.map(ObjectIdentifier.init),
            expectedPage: ObjectIdentifier(mountedPage),
            mountedPage: stack.topViewController.map(ObjectIdentifier.init),
            coveringControllers: windowPresentations(from: window.rootViewController),
            isWindowVisible: windowIsVisible
        ))
    }

    private func sheetPresentation(
        in host: UKServerUIRenderer,
        from sender: UKServerUIPage,
        openedBy card: VacuumCardSender,
        window: UIWindow
    ) throws -> TestCapturePresentationEvidence {
        let snapshot = host.navigation.snapshot
        guard snapshot.presentations.count == 1,
              let presentation = snapshot.presentations.first,
              let modal = host.modal,
              let modalPage = modal.viewControllers.first as? UKServerUIPage,
              let definition = host.publication.document.modals.first(where: { $0.id == card.destinationID }) else {
            throw CaptureFailure.rendererSheetNotMounted
        }
        let senderAncestors = controllerAncestors(of: sender)
        let ancestorIDs = Set(senderAncestors.map(ObjectIdentifier.init))
        let windowIsVisible = !window.isHidden
            && window.isKeyWindow
            && window.windowScene != nil
            && host.view.window === window
            && modal.view.window === window
            && modalPage.view.window === window
            && sender.view.window === window
        return .rendererSheet(TestCaptureSheetBoundary(
            expectedDestinationID: card.destinationID,
            actualModalID: presentation.modalID,
            expectedPresentationID: presentation.id,
            mountedPresentationID: modalPage.presentationID,
            expectedRoot: navigationRoot(sender.root),
            presentationRoot: navigationRoot(presentation.root),
            mountedDefinitionMatches: modalPage.definition == definition.surface,
            mountedSurfaceID: modalPage.surfaceID,
            logicalPages: presentation.pages,
            isColumn: presentation.isColumn,
            mountedDepth: modalPage.depth,
            controllerCount: modal.viewControllers.count,
            expectedPage: ObjectIdentifier(modalPage),
            mountedRootPage: modal.viewControllers.first.map(ObjectIdentifier.init),
            mountedTopPage: modal.topViewController.map(ObjectIdentifier.init),
            captureWindow: ObjectIdentifier(window),
            mountedWindow: modal.view.window.map(ObjectIdentifier.init),
            mountedPageWindow: modalPage.view.window.map(ObjectIdentifier.init),
            senderWindow: sender.view.window.map(ObjectIdentifier.init),
            expectedWindowRoot: ObjectIdentifier(host),
            mountedWindowRoot: window.rootViewController.map(ObjectIdentifier.init),
            expectedModalController: ObjectIdentifier(modal),
            mountedModalController: host.modal.map(ObjectIdentifier.init),
            allowedPresenters: ancestorIDs,
            actualPresenter: modal.presentingViewController.map(ObjectIdentifier.init),
            ancestorPresentations: presentedControllers(from: senderAncestors),
            coveringControllers: windowPresentations(from: window.rootViewController),
            nestedPresentations: presentationChain(from: modal),
            isWindowVisible: windowIsVisible,
            isTransitionSettled: modal.transitionCoordinator == nil
                && !modal.isBeingPresented
                && !modal.isBeingDismissed
        ))
    }

    private func captureOwner(
        in page: UKServerUIPage,
        matching enrollment: VacuumCardEnrollment,
        document: D,
        expectedSender: UKGlassTileView? = nil
    ) throws -> VacuumCaptureOwner {
        let sender = try vacuumCardSender(in: page, matching: enrollment, document: document)
        guard expectedSender == nil || sender.view === expectedSender,
              let senderWindow = sender.view.window,
              senderWindow === page.view.window else {
            throw CaptureFailure.vacuumCardSenderNotMounted
        }
        return VacuumCaptureOwner(
            nodeID: enrollment.definition.node.id,
            sourceID: enrollment.sourceID,
            destinationID: enrollment.destinationID,
            page: ObjectIdentifier(page),
            sender: ObjectIdentifier(sender.view),
            senderWindow: ObjectIdentifier(senderWindow)
        )
    }

    private func captureGeometry(of window: UIWindow) -> StillCaptureGeometry {
        StillCaptureGeometry(
            bounds: window.bounds,
            windowScale: window.screen.scale,
            outputScale: StillCaptureGeometry.renderScale
        )
    }

    private func pageCaptureObservation(
        in host: UKServerUIRenderer,
        mountedPage: UKServerUIPage,
        enrollment: VacuumCardEnrollment,
        window: UIWindow
    ) throws -> StillCaptureObservation {
        StillCaptureObservation(
            presentation: try pagePresentation(in: host, mountedPage: mountedPage, window: window),
            owner: try captureOwner(
                in: mountedPage,
                matching: enrollment,
                document: host.publication.document
            ),
            geometry: captureGeometry(of: window)
        )
    }

    private func sheetCaptureObservation(
        in host: UKServerUIRenderer,
        from sender: UKServerUIPage,
        openedBy card: VacuumCardSender,
        enrollment: VacuumCardEnrollment,
        window: UIWindow
    ) throws -> StillCaptureObservation {
        StillCaptureObservation(
            presentation: try sheetPresentation(in: host, from: sender, openedBy: card, window: window),
            owner: try captureOwner(
                in: sender,
                matching: enrollment,
                document: host.publication.document,
                expectedSender: card.view
            ),
            geometry: captureGeometry(of: window)
        )
    }

    private func labels(_ view: UIView) -> [String] {
        var found = [view.accessibilityLabel].compactMap { $0 }.filter { !$0.isEmpty }
        for element in view.accessibilityElements ?? [] {
            if let child = element as? UIView { found += labels(child) } else if let label = (element as? NSObject)?.accessibilityLabel { found.append(label) }
        }
        for child in view.subviews { found += labels(child) }
        return found
    }

    /// The window's labels, with the sheet's first.
    private func spoken(_ window: UIWindow) -> [String] {
        var all: [String] = []
        var controller = window.rootViewController
        while let next = controller?.presentedViewController { all += labels(next.view); controller = next }
        return all + labels(window)
    }

    private func trace(_ text: String, _ directory: URL) {
        let url = directory.appendingPathComponent("trace.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + text + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func inventedVacuumCapturePublication(
        cardsReversed: Bool = false,
        enrolledTarget: Bool = true,
        duplicateTargetSource: Bool = false,
        targetOwnsModal: Bool = true
    ) throws -> ServerUICompositionPublication {
        func json(_ text: String) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        }
        func descriptor(entityID: String) throws -> JSONValue {
            var value = try JSONDecoder().decode(JSONValue.self,
                from: JSONEncoder().encode(ConfiguredVacuumFixture.descriptor()))
            value = try ServerUIRendererFixture.changing(value, path: "/title", to: .string("Invented Vacuum"))
            return try ServerUIRendererFixture.changing(value, path: "/entityId", to: .string(entityID))
        }
        func source(_ id: String, entityID: String) throws -> JSONValue {
            .object([
                "id": .string(id), "kind": .string("model"), "model": .string("vacuum@1"),
                "inputs": try descriptor(entityID: entityID),
            ])
        }
        func card(_ id: String, sourceID: String, modalID: String) throws -> JSONValue {
            try json("""
            {"id":"\(id)","title":"Invented Vacuum","type":"vacuum-control","layout":{"span":1},
             "props":{"sourceId":"\(sourceID)","primitive":{"kind":"card",
             "icon":{"type":"sf-symbol","name":"power","rendering":"canonical","unavailable":"reject"},
             "commands":["start_pause","dock"],"destination":
             {"type":"present","modalId":"\(modalID)","arguments":{},"ifPresented":"reject"}}}}
            """)
        }
        func robotTile(_ id: String, entityID: String, modalID: String) throws -> JSONValue {
            try json("""
            {"id":"\(id)","title":"Invented Vacuum","type":"state-tile","layout":{"span":1},
             "icon":{"type":"sf-symbol","name":"power","rendering":"canonical","unavailable":"fallback"},
             "binding":{"entityId":"\(entityID)","builtIn":"robot"},"props":{},
             "action":{"type":"present","modalId":"\(modalID)","arguments":{},"ifPresented":"reject"}}
            """)
        }
        func status(_ id: String, sourceID: String) throws -> JSONValue {
            try json("""
            {"id":"\(id)","title":"Invented Vacuum Status","type":"vacuum-control","layout":{"span":1},
             "props":{"sourceId":"\(sourceID)","primitive":{"kind":"status","metric":"status"}}}
            """)
        }

        let targetSource = "invented-target-source"
        let peerSource = "invented-peer-source"
        let targetModal = "invented-target-modal"
        let peerModal = "invented-peer-modal"
        let target = try enrolledTarget
            ? card(Self.fixtureSenderNodeID, sourceID: targetSource, modalID: targetModal)
            : robotTile(Self.fixtureSenderNodeID, entityID: "vacuum.demo_invented_unenrolled", modalID: targetModal)
        let peer = try card("invented-peer-card", sourceID: peerSource, modalID: peerModal)
        let decoy = try robotTile("invented-generic-robot", entityID: "vacuum.demo_invented_decoy", modalID: peerModal)
        let cards = cardsReversed ? [decoy, peer, target] : [decoy, target, peer]

        var root = try ServerUIRendererFixture.json()
        var pages = try XCTUnwrap(root["document"]?["pages"]?.array)
        let pageIndex = try XCTUnwrap(pages.firstIndex { $0["id"]?.string == "page-orbit" })
        let originalComponents = try XCTUnwrap(pages[pageIndex]["components"]?.array)
        pages[pageIndex] = try ServerUIRendererFixture.changing(
            pages[pageIndex], path: "/components", to: .array(cards + originalComponents))
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages", to: .array(pages))

        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        if enrolledTarget {
            sources.append(try source(targetSource, entityID: "vacuum.demo_invented_target"))
            if duplicateTargetSource {
                sources.append(try source("invented-duplicate-target-source", entityID: "vacuum.demo_invented_target"))
            }
        }
        sources.append(try source(peerSource, entityID: "vacuum.demo_invented_peer"))
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))

        let modalTemplate = try XCTUnwrap(root["document"]?["modals"]?.array?.first)
        func modal(_ id: String, component: JSONValue) throws -> JSONValue {
            let modal = try ServerUIRendererFixture.changing(modalTemplate, path: "/id", to: .string(id))
            return try ServerUIRendererFixture.changing(modal, path: "/components", to: .array([component]))
        }
        var modals = try XCTUnwrap(root["document"]?["modals"]?.array)
        modals.append(try modal(targetModal, component: status("invented-target-status",
            sourceID: enrolledTarget && targetOwnsModal ? targetSource : peerSource)))
        modals.append(try modal(peerModal, component: status("invented-peer-status", sourceID: peerSource)))
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals", to: .array(modals))

        let capabilities = Set(ServerUICompositionPublication.firstSliceCapabilities
            + ["sh.vacuum@1", "sh.vacuum-controls@1", "sh.state-style@1", "sh.tile-parts@1"])
        root = try ServerUIRendererFixture.changing(
            root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(root)
    }

    func testVacuumCaptureEnrollmentUsesTheOriginalFixtureIdentity() throws {
        for cardsReversed in [false, true] {
            let publication = try inventedVacuumCapturePublication(cardsReversed: cardsReversed)
            let page = try XCTUnwrap(publication.document.pages.first { $0.id == "page-orbit" })
            let cards = stateTiles(in: page.surface.components)
            XCTAssertEqual(cards.filter { $0.node.title == "Invented Vacuum" }.count, 3)
            XCTAssertEqual(cards.first?.node.id, "invented-generic-robot")

            let enrollment = try vacuumCardEnrollment(in: page.surface.components, document: publication.document)
            XCTAssertEqual(enrollment.definition.node.id, Self.fixtureSenderNodeID)
            XCTAssertEqual(enrollment.sourceID, "invented-target-source")
            XCTAssertEqual(enrollment.destinationID, "invented-target-modal")
        }

        let missing = try inventedVacuumCapturePublication(enrolledTarget: false)
        let missingPage = try XCTUnwrap(missing.document.pages.first { $0.id == "page-orbit" })
        XCTAssertThrowsError(try vacuumCardEnrollment(
            in: missingPage.surface.components, document: missing.document)) {
            XCTAssertEqual($0 as? CaptureFailure, .vacuumCardFixtureSourceMissing)
        }

        let ambiguous = try inventedVacuumCapturePublication(duplicateTargetSource: true)
        let ambiguousPage = try XCTUnwrap(ambiguous.document.pages.first { $0.id == "page-orbit" })
        XCTAssertThrowsError(try vacuumCardEnrollment(
            in: ambiguousPage.surface.components, document: ambiguous.document)) {
            XCTAssertEqual($0 as? CaptureFailure, .vacuumCardFixtureSourceAmbiguous)
        }

        let foreign = try inventedVacuumCapturePublication(targetOwnsModal: false)
        let foreignPage = try XCTUnwrap(foreign.document.pages.first { $0.id == "page-orbit" })
        XCTAssertThrowsError(try vacuumCardEnrollment(
            in: foreignPage.surface.components, document: foreign.document)) {
            XCTAssertEqual($0 as? CaptureFailure, .vacuumCardFixtureDestinationMissing)
        }
    }

    func testStillCaptureWritesOneSettledThreeTimesBoundary() throws {
        let objects = InventedCaptureBoundaryObjects()
        let presentation = Self.inventedPagePresentation(objects)
        let observation = Self.inventedObservation(presentation, objects: objects, windowScale: 2)
        var observations = 0
        var drawings = 0
        var encodings = 0
        var writes = 0

        try Self.guardedStill(
            presentation: presentation,
            observe: {
                observations += 1
                return observation
            },
            draw: {
                drawings += 1
                return true
            },
            encode: {
                encodings += 1
                return Self.inventedEncodedCapture()
            },
            write: { capture, boundary in
                writes += 1
                XCTAssertEqual(capture.scale, 3)
                XCTAssertEqual(capture.naturalPixelWidth, 6)
                XCTAssertEqual(capture.naturalPixelHeight, 9)
                XCTAssertEqual(boundary, presentation)
            }
        )

        XCTAssertEqual(observations, 2)
        XCTAssertEqual(drawings, 1)
        XCTAssertEqual(encodings, 1)
        XCTAssertEqual(writes, 1)
    }

    func testStillCaptureRefusesEncodedSizeMismatchWithoutWriting() {
        let objects = InventedCaptureBoundaryObjects()
        let presentation = Self.inventedPagePresentation(objects)
        let observation = Self.inventedObservation(presentation, objects: objects)
        let capture = Self.inventedEncodedCapture()
        let wrongSize = EncodedStillCapture(png: capture.png, naturalPointWidth: capture.naturalPointWidth,
                                            naturalPointHeight: capture.naturalPointHeight, naturalPixelWidth: 5,
                                            naturalPixelHeight: capture.naturalPixelHeight, scale: capture.scale)
        XCTAssertThrowsError(try Self.guardedStill(
            presentation: presentation, observe: { observation }, draw: { true }, encode: { wrongSize },
            write: { _, _ in XCTFail("An incorrectly sized capture reached the writer.") }
        )) { XCTAssertEqual($0 as? CaptureFailure, .captureGeometryChanged) }
    }

    func testStillCaptureRefusesMissingAndInvalidBoundariesWithoutWriting() {
        let objects = InventedCaptureBoundaryObjects()
        let presentation = Self.inventedPagePresentation(objects)

        assertStillRefusal(
            presentation: presentation,
            observations: [nil],
            expectedDraws: 0
        ) {
            XCTAssertEqual($0 as? CaptureFailure, .captureBoundaryMissing)
        }

        let covered = Self.inventedObservation(
            Self.inventedPagePresentation(
                objects,
                coveringControllers: [ObjectIdentifier(objects.external)]
            ),
            objects: objects
        )
        assertStillRefusal(
            presentation: presentation,
            observations: [Self.inventedObservation(presentation, objects: objects), covered],
            expectedDraws: 1
        ) {
            XCTAssertEqual(
                $0 as? TestCapturePresentationEvidence.VerificationError,
                .invalidPageBoundary
            )
        }
    }

    func testStillCaptureRefusesExactOwnerOrWindowIdentityDriftWithoutWriting() throws {
        let objects = InventedCaptureBoundaryObjects()
        let presentation = Self.inventedPagePresentation(objects)
        let before = Self.inventedObservation(presentation, objects: objects)
        let changedOwner = StillCaptureObservation(
            presentation: presentation,
            owner: VacuumCaptureOwner(
                nodeID: before.owner.nodeID,
                sourceID: before.owner.sourceID,
                destinationID: before.owner.destinationID,
                page: ObjectIdentifier(objects.peerPage),
                sender: ObjectIdentifier(objects.peerSender),
                senderWindow: before.owner.senderWindow
            ),
            geometry: before.geometry
        )

        assertStillRefusal(
            presentation: presentation,
            observations: [before, changedOwner],
            expectedDraws: 1
        ) {
            XCTAssertEqual($0 as? CaptureFailure, .captureBoundaryChanged)
        }

        let changedGeometry = StillCaptureObservation(
            presentation: presentation,
            owner: before.owner,
            geometry: StillCaptureGeometry(
                bounds: CGRect(
                    origin: before.geometry.bounds.origin,
                    size: CGSize(width: 3, height: 3)
                ),
                windowScale: 2,
                outputScale: before.geometry.outputScale
            )
        )
        assertStillRefusal(
            presentation: presentation,
            observations: [before, changedGeometry],
            expectedDraws: 1
        ) {
            XCTAssertEqual($0 as? CaptureFailure, .captureBoundaryChanged)
        }

        let otherObjects = InventedCaptureBoundaryObjects()
        let changedWindow = Self.inventedPagePresentation(otherObjects)
        _ = try changedWindow.verifiedPresentation()
        assertStillRefusal(
            presentation: presentation,
            observations: [
                before,
                Self.inventedObservation(changedWindow, objects: otherObjects)
            ],
            expectedDraws: 1
        ) {
            XCTAssertEqual($0 as? CaptureFailure, .captureBoundaryChanged)
        }
    }

    func testStillCaptureRefusesInvalidGeometryBeforeDrawing() {
        let objects = InventedCaptureBoundaryObjects()
        let presentation = Self.inventedPagePresentation(objects)
        let base = Self.inventedObservation(presentation, objects: objects)
        let bounds = base.geometry.bounds
        let invalid: [StillCaptureGeometry] = [
            .init(bounds: bounds, windowScale: 0, outputScale: 3),
            .init(bounds: bounds, windowScale: .infinity, outputScale: 3),
            .init(bounds: bounds, windowScale: 2, outputScale: 2),
            .init(bounds: CGRect(x: CGFloat.infinity, y: 0, width: 2, height: 3), windowScale: 3, outputScale: 3),
            .init(bounds: CGRect(x: 0, y: 0, width: -2, height: 3), windowScale: 3, outputScale: 3),
            .init(bounds: CGRect(x: 0, y: 0, width: 2, height: 0.01), windowScale: 3, outputScale: 3),
            .init(bounds: CGRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 3), windowScale: 3, outputScale: 3)
        ]
        for geometry in invalid {
            let observation = StillCaptureObservation(presentation: presentation, owner: base.owner, geometry: geometry)
            assertStillRefusal(presentation: presentation, observations: [observation, observation], expectedDraws: 0) {
                XCTAssertEqual($0 as? CaptureFailure, .invalidWindowGeometry)
            }
        }
    }

    func testStillCaptureRefusesSameKindModalReplacementWithoutWriting() throws {
        let objects = InventedCaptureBoundaryObjects()
        let presentation = Self.inventedSheetPresentation(objects)
        let replacementObjects = InventedCaptureBoundaryObjects()
        let replacement = Self.inventedSheetPresentation(replacementObjects)
        let before = Self.inventedObservation(presentation, objects: objects)
        let after = Self.inventedObservation(replacement, objects: objects)

        XCTAssertEqual(try presentation.verifiedPresentation(), .rendererSheet)
        XCTAssertEqual(try replacement.verifiedPresentation(), .rendererSheet)
        assertStillRefusal(
            presentation: presentation,
            observations: [before, after],
            expectedDraws: 1
        ) {
            XCTAssertEqual($0 as? CaptureFailure, .captureBoundaryChanged)
        }
    }

    func testStillCaptureRefusesFailedHierarchyDrawWithoutWriting() {
        let objects = InventedCaptureBoundaryObjects()
        let presentation = Self.inventedPagePresentation(objects)

        assertStillRefusal(
            presentation: presentation,
            observations: [Self.inventedObservation(presentation, objects: objects)],
            drawSucceeds: false,
            expectedDraws: 1
        ) {
            XCTAssertEqual($0 as? CaptureFailure, .hierarchyDrawingFailed)
        }
    }

    func testWriteTheVacuumStills() async throws {
        guard let path = ProcessInfo.processInfo.environment["VAC_DIR"] else { return }
        let provenance = try TestCaptureProvenanceWriter(
            rendererImageBundle: Bundle(for: UKServerUIRenderer.self)
        )
        let directory = URL(fileURLWithPath: path)
        let out = directory.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let inputs = try FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("in"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let size = CGSize(width: 466, height: 678)
        var ax: [String: [String]] = [:]

        for input in inputs {
            let name = input.deletingPathExtension().lastPathComponent
            for appearance in [UIUserInterfaceStyle.dark, .light] where appearance == .dark || name == "stub" {
                let label = appearance == .dark ? name : name + "-light"
                var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: directory.appendingPathComponent("publication.json")))
                let originalPublication = try ServerUICompositionPublication.decode(JSONEncoder().encode(json))
                // The Vacuums page is the page the renderer opens first.
                let pages = try XCTUnwrap(json["document"]?["pages"]?.array)
                let index = try XCTUnwrap(pages.firstIndex { $0["id"]?.string == "page-vacuums" })
                let originalVacuumsPage = originalPublication.document.pages[index]
                let fixtureEnrollment = try vacuumCardEnrollment(
                    in: originalVacuumsPage.surface.components, document: originalPublication.document)
                json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: XCTUnwrap(pages[index]["components"]))
                json = try ServerUIRendererFixture.changing(json, path: "/document/pages/\(index)/components", to: XCTUnwrap(pages[0]["components"]))
                trace("before publication", out)
                let publication = try ServerUICompositionPublication.decode(JSONEncoder().encode(json))
                let states = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: input))
                let store = EntityStore()
                var entities: [EntityState] = []
                if case .object(let table)? = states["entities"] {
                    for (id, value) in table {
                        var attributes: [String: JSONValue] = [:]
                        if case .object(let found)? = value["attributes"] { attributes = found }
                        entities.append(EntityState(entityId: id, state: value["state"]?.string ?? "unknown", attributes: attributes))
                    }
                }
                store.replaceAll(entities)
                trace("before host", out)
                let host: UKServerUIRenderer
                do {
                    host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: HostedCaller()),
                                                  backdrop: ServerUIRendererFixture.backdrop(), vacuums: .init(services: Self.services))
                } catch {
                    trace("host error \(type(of: error)) \(String(reflecting: error))", out)
                    throw error
                }
                trace("before window", out)
                let window = HostedPage.show(host, size: HostedPage.inScene(size))
                window.overrideUserInterfaceStyle = appearance
                defer { HostedPage.hideTracked(); window.isHidden = true }
                await HostedPage.pump(passes: 60)
                for tile in HostedPage.descendants(of: window).compactMap({ $0 as? UKGlassTileView }) {
                    let frame = tile.convert(tile.bounds, to: nil)
                    trace("\(label) tile \(tile.model.title) frame=\(frame) minWidth=\(tile.gridMinimumWidth) fits=\(tile.gridHeight(forWidth: frame.width)) "
                        + "actions=\(tile.model.actions.count) kind=\(tile.model.kind) family=\(String(describing: tile.model.family)) "
                        + "active=\(tile.model.isActive) warn=\(tile.model.isWarning) fill=\(String(describing: tile.model.fillRGB))", out)
                }
                // Probe: does a fresh measurement of the grids change a tile's frame?
                for grid in HostedPage.descendants(of: window).compactMap({ $0 as? UKDynamicGridView }) {
                    let heights = grid.subviews.map { Int($0.frame.height) }
                    grid.invalidateMeasure(); grid.setNeedsLayout(); window.layoutIfNeeded()
                    trace("\(label) grid heights \(heights) -> \(grid.subviews.map { Int($0.frame.height) }) cfg=\(grid.configuration)", out)
                }
                trace("before page still", out)
                let root = try mountedInitialPage(in: host)
                try assertRelocatedVacuumContent(originalVacuumsPage, on: root)
                let pagePresentation = try pagePresentation(in: host, mountedPage: root, window: window)
                try still(window, owner: .vacuumPage, provenance: provenance, presentation: pagePresentation,
                          observe: {
                              try self.pageCaptureObservation(
                                  in: host,
                                  mountedPage: root,
                                  enrollment: fixtureEnrollment,
                                  window: window
                              )
                          },
                          to: out.appendingPathComponent("\(label)-page.png"))
                ax["\(label)-page"] = spoken(window)

                // The same entry point a tap uses: the card's own action.
                let card = try vacuumCardSender(in: root, matching: fixtureEnrollment, document: publication.document)
                trace("before tap", out)
                _ = card.view.perform(NSSelectorFromString("tapped"))
                HostedPage.settlePresentations(of: host)
                await HostedPage.pump(passes: 80)
                let sheetPresentation = try sheetPresentation(in: host, from: root, openedBy: card, window: window)
                trace("before sheet still", out)
                try still(window, owner: .vacuumSheet, provenance: provenance, presentation: sheetPresentation,
                          observe: {
                              try self.sheetCaptureObservation(
                                  in: host,
                                  from: root,
                                  openedBy: card,
                                  enrollment: fixtureEnrollment,
                                  window: window
                              )
                          },
                          to: out.appendingPathComponent("\(label)-sheet.png"))
                ax["\(label)-sheet"] = spoken(window)
            }
        }
        try JSONEncoder().encode(ax).write(to: out.appendingPathComponent("ax.json"))
    }

    private final class InventedCaptureBoundaryObjects {
        let window = NSObject()
        let peerWindow = NSObject()
        let windowRoot = NSObject()
        let page = NSObject()
        let peerPage = NSObject()
        let sender = NSObject()
        let peerSender = NSObject()
        let modalPage = NSObject()
        let modal = NSObject()
        let presenter = NSObject()
        let external = NSObject()
    }

    private static func inventedPagePresentation(
        _ objects: InventedCaptureBoundaryObjects,
        coveringControllers: [ObjectIdentifier] = []
    ) -> TestCapturePresentationEvidence {
        let window = ObjectIdentifier(objects.window)
        let page = ObjectIdentifier(objects.page)
        return .page(TestCapturePageBoundary(
            expectedRoot: .initial,
            selectedRoot: .initial,
            expectedSurfaceID: "invented-page",
            mountedSurfaceID: "invented-page",
            presentationCount: 0,
            logicalPath: ["invented-page"],
            mountedDepth: 0,
            mountedPresentationID: nil,
            captureWindow: window,
            mountedWindow: window,
            expectedWindowRoot: ObjectIdentifier(objects.windowRoot),
            mountedWindowRoot: ObjectIdentifier(objects.windowRoot),
            expectedPage: page,
            mountedPage: page,
            coveringControllers: coveringControllers,
            isWindowVisible: true
        ))
    }

    private static func inventedSheetPresentation(
        _ objects: InventedCaptureBoundaryObjects
    ) -> TestCapturePresentationEvidence {
        let presentationID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
        let window = ObjectIdentifier(objects.window)
        let page = ObjectIdentifier(objects.modalPage)
        let modal = ObjectIdentifier(objects.modal)
        return .rendererSheet(TestCaptureSheetBoundary(
            expectedDestinationID: "invented-modal",
            actualModalID: "invented-modal",
            expectedPresentationID: presentationID,
            mountedPresentationID: presentationID,
            expectedRoot: .initial,
            presentationRoot: .initial,
            mountedDefinitionMatches: true,
            mountedSurfaceID: "invented-modal",
            logicalPages: [],
            isColumn: false,
            mountedDepth: 0,
            controllerCount: 1,
            expectedPage: page,
            mountedRootPage: page,
            mountedTopPage: page,
            captureWindow: window,
            mountedWindow: window,
            mountedPageWindow: window,
            senderWindow: window,
            expectedWindowRoot: ObjectIdentifier(objects.windowRoot),
            mountedWindowRoot: ObjectIdentifier(objects.windowRoot),
            expectedModalController: modal,
            mountedModalController: modal,
            allowedPresenters: [
                ObjectIdentifier(objects.page),
                ObjectIdentifier(objects.presenter),
                ObjectIdentifier(objects.windowRoot)
            ],
            actualPresenter: ObjectIdentifier(objects.presenter),
            ancestorPresentations: [modal],
            coveringControllers: [modal],
            nestedPresentations: [],
            isWindowVisible: true,
            isTransitionSettled: true
        ))
    }

    private static func inventedObservation(
        _ presentation: TestCapturePresentationEvidence,
        objects: InventedCaptureBoundaryObjects,
        sourceID: String = "invented-source",
        windowScale: CGFloat = 3
    ) -> StillCaptureObservation {
        StillCaptureObservation(
            presentation: presentation,
            owner: VacuumCaptureOwner(
                nodeID: Self.fixtureSenderNodeID,
                sourceID: sourceID,
                destinationID: "invented-modal",
                page: ObjectIdentifier(objects.page),
                sender: ObjectIdentifier(objects.sender),
                senderWindow: ObjectIdentifier(objects.window)
            ),
            geometry: StillCaptureGeometry(
                bounds: CGRect(x: 0, y: 0, width: 2, height: 3),
                windowScale: windowScale,
                outputScale: 3
            )
        )
    }

    private static func inventedEncodedCapture() -> EncodedStillCapture {
        EncodedStillCapture(
            png: Data([137, 80, 78, 71]),
            naturalPointWidth: 2,
            naturalPointHeight: 3,
            naturalPixelWidth: 6,
            naturalPixelHeight: 9,
            scale: 3
        )
    }

    private func assertStillRefusal(
        presentation: TestCapturePresentationEvidence,
        observations: [StillCaptureObservation?],
        drawSucceeds: Bool = true,
        expectedDraws: Int,
        file: StaticString = #filePath,
        line: UInt = #line,
        verify: (Error) -> Void
    ) {
        var observationCount = 0
        var drawCount = 0
        var encodingCount = 0
        var writerCount = 0

        XCTAssertThrowsError(try Self.guardedStill(
            presentation: presentation,
            observe: {
                defer { observationCount += 1 }
                guard observationCount < observations.count else {
                    XCTFail("Unexpected observation", file: file, line: line)
                    return nil
                }
                return observations[observationCount]
            },
            draw: {
                drawCount += 1
                return drawSucceeds
            },
            encode: {
                encodingCount += 1
                return Self.inventedEncodedCapture()
            },
            write: { _, _ in writerCount += 1 }
        ), file: file, line: line) { error in
            verify(error)
        }

        XCTAssertEqual(observationCount, min(observations.count, expectedDraws + 1), file: file, line: line)
        XCTAssertEqual(drawCount, expectedDraws, file: file, line: line)
        XCTAssertEqual(encodingCount, 0, file: file, line: line)
        XCTAssertEqual(writerCount, 0, file: file, line: line)
    }
}
