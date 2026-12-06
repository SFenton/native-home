import Foundation
import XCTest

// MARK: - Capture provenance values

final class CaptureProvenanceTests: XCTestCase {
    func testSerializesOneDeterministicPathFreeReceiptForInventedBytes() throws {
        let png = Self.png(width: 2, height: 3)
        let provenance = try Self.provenance(for: png)
        let first = try provenance.serialized()
        let second = try provenance.serialized()

        XCTAssertEqual(first, second)
        let text = try XCTUnwrap(String(data: first, encoding: .utf8))
        XCTAssertEqual(text, """
        {"acquisitionID":"22222222-2222-4222-8222-222222222222","executables":{"appExecutableSHA256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","testBundleExecutableSHA256":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},"logicalOwner":"native.server-ui.vacuums.page","naturalSize":{"naturalPixelSize":{"height":3,"width":2},"naturalPointSize":{"height":1.5,"width":1},"scale":2},"payload":{"byteCount":34,"sha256":"\(TestCaptureProvenance.digest(png))"},"runID":"11111111-1111-4111-8111-111111111111","schema":"sh.test-capture-provenance@1"}
        """)
        XCTAssertFalse(text.contains("/"), "The durable receipt contains neither source nor executable paths.")
        XCTAssertEqual(try TestCaptureProvenance.verify(serialized: first, against: png), provenance)
    }

    func testVerificationRejectsDifferentOrInconsistentlySizedEmittedBytes() throws {
        let original = Self.png(width: 2, height: 3)
        let receipt = try Self.provenance(for: original).serialized()

        XCTAssertThrowsError(try TestCaptureProvenance.verify(serialized: receipt, against: Self.png(width: 2, height: 3, tail: 9))) {
            XCTAssertEqual($0 as? TestCaptureProvenance.VerificationError, .payloadDigestMismatch)
        }
        XCTAssertThrowsError(try TestCaptureProvenance.verify(serialized: receipt, against: Self.png(width: 4, height: 3))) {
            XCTAssertEqual($0 as? TestCaptureProvenance.VerificationError, .pixelSizeMismatch)
        }
    }

    func testVerificationRejectsMissingAndAmbiguousEvidence() throws {
        let png = Self.png(width: 2, height: 3)
        let identifier = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        XCTAssertThrowsError(try TestCaptureProvenance(
            pngData: png,
            logicalOwner: .vacuumSheet,
            runID: identifier,
            acquisitionID: identifier,
            naturalPointWidth: 1,
            naturalPointHeight: 1.5,
            naturalPixelWidth: 2,
            naturalPixelHeight: 3,
            scale: 2,
            appSHA256: String(repeating: "a", count: 64),
            testBundleSHA256: String(repeating: "b", count: 64)
        )) {
            XCTAssertEqual($0 as? TestCaptureProvenance.VerificationError, .duplicateIdentifier)
        }
        XCTAssertThrowsError(try TestCaptureProvenance(
            pngData: png,
            logicalOwner: .vacuumSheet,
            runID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            acquisitionID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            naturalPointWidth: 1,
            naturalPointHeight: 1.5,
            naturalPixelWidth: 2,
            naturalPixelHeight: 3,
            scale: 2,
            appSHA256: "",
            testBundleSHA256: String(repeating: "b", count: 64)
        )) {
            XCTAssertEqual($0 as? TestCaptureProvenance.VerificationError, .invalidDigest)
        }
        XCTAssertThrowsError(try TestCaptureProvenance(
            pngData: png,
            logicalOwner: .vacuumSheet,
            runID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            acquisitionID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            naturalPointWidth: 1,
            naturalPointHeight: 1.5,
            naturalPixelWidth: 3,
            naturalPixelHeight: 3,
            scale: 2,
            appSHA256: String(repeating: "a", count: 64),
            testBundleSHA256: String(repeating: "b", count: 64)
        )) {
            XCTAssertEqual($0 as? TestCaptureProvenance.VerificationError, .invalidGeometry)
        }
        XCTAssertThrowsError(try TestCaptureProvenance(
            pngData: Data("not a png".utf8),
            logicalOwner: .vacuumPage,
            runID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            acquisitionID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            naturalPointWidth: 1,
            naturalPointHeight: 1.5,
            naturalPixelWidth: 2,
            naturalPixelHeight: 3,
            scale: 2,
            appSHA256: String(repeating: "a", count: 64),
            testBundleSHA256: String(repeating: "b", count: 64)
        )) {
            XCTAssertEqual($0 as? TestCaptureProvenance.VerificationError, .invalidPNG)
        }
    }

    func testSchemaOneRejectsFiniteUnrepresentableGeometryWithoutTrapping() throws {
        let png = Self.png(width: 2, height: 3)
        for (point, scale) in [
            (Double.greatestFiniteMagnitude, 1.0),
            (Double.greatestFiniteMagnitude, 2.0)
        ] {
            XCTAssertThrowsError(try TestCaptureProvenance(
                pngData: png,
                logicalOwner: .vacuumPage,
                runID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
                acquisitionID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
                naturalPointWidth: point,
                naturalPointHeight: 1.5,
                naturalPixelWidth: 2,
                naturalPixelHeight: 3,
                scale: scale,
                appSHA256: String(repeating: "a", count: 64),
                testBundleSHA256: String(repeating: "b", count: 64)
            )) {
                XCTAssertEqual($0 as? TestCaptureProvenance.VerificationError, .invalidGeometry)
            }
        }
    }

    func testSchemaOneVerifierAcceptsADataSliceOfInventedPNGBytes() throws {
        let png = Self.png(width: 2, height: 3)
        var framed = Data([17, 18])
        framed.append(png)
        framed.append(19)
        let sliced = framed[2..<(framed.count - 1)]
        let provenance = try Self.provenance(for: sliced)

        XCTAssertEqual(
            try TestCaptureProvenance.verify(serialized: provenance.serialized(), against: sliced),
            provenance
        )
    }

    func testSchemaTwoNestsFrozenSchemaOneAndAddsLoadedRendererWindowEvidence() throws {
        let png = Self.png(width: 2, height: 3)
        let v1 = try Self.provenance(for: png)
        let v2 = try Self.provenanceV2(for: png, owner: .vacuumSheet, presentation: .rendererSheet)
        let serialized = try v2.serialized()
        let text = try XCTUnwrap(String(data: serialized, encoding: .utf8))

        XCTAssertEqual(v2.v1, try Self.provenance(for: png, owner: .vacuumSheet))
        XCTAssertEqual(v2.captureBoundary, .window)
        XCTAssertEqual(v2.rendererImage.executableSHA256, String(repeating: "c", count: 64))
        XCTAssertTrue(text.contains("\"schema\":\"sh.test-capture-provenance@2\""))
        XCTAssertTrue(text.contains("\"schema\":\"sh.test-capture-provenance@1\""))
        XCTAssertTrue(text.contains("\"captureBoundary\":\"window\""))
        XCTAssertTrue(text.contains("\"presentation\":\"renderer-sheet\""))
        XCTAssertFalse(text.contains("/"), "The cumulative receipt remains path-free.")
        XCTAssertEqual(try TestCaptureProvenanceV2.verify(serialized: serialized, against: png), v2)
        XCTAssertEqual(try TestCaptureProvenance.verify(serialized: v1.serialized(), against: png), v1)
    }

    func testSchemaTwoRejectsInvalidRendererAndInconsistentPresentationEvidence() throws {
        let png = Self.png(width: 2, height: 3)
        XCTAssertThrowsError(try Self.provenanceV2(
            for: png,
            owner: .vacuumPage,
            rendererSHA256: "",
            presentation: .none
        )) {
            XCTAssertEqual($0 as? TestCaptureProvenanceV2.VerificationError, .invalidRendererDigest)
        }
        XCTAssertThrowsError(try Self.provenanceV2(
            for: png,
            owner: .vacuumPage,
            presentation: .rendererSheet
        )) {
            XCTAssertEqual($0 as? TestCaptureProvenanceV2.VerificationError, .invalidPresentationEvidence)
        }
    }

    func testSheetAttributionRejectsPeerModalOnTheSameRoot() throws {
        let objects = BoundaryObjects()
        let valid = try TestCapturePresentationEvidence.rendererSheet(Self.sheetBoundary(objects)).verifiedPresentation()
        XCTAssertEqual(valid, .rendererSheet)

        let peer = Self.sheetBoundary(objects, actualModalID: "modal-beta")
        XCTAssertThrowsError(try TestCapturePresentationEvidence.rendererSheet(peer).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidSheetAttribution)
        }
    }

    func testSheetAttributionRejectsWrongDefinitionForTheSameLogicalInstance() throws {
        let objects = BoundaryObjects()
        let wrongDefinition = Self.sheetBoundary(objects, mountedDefinitionMatches: false)

        XCTAssertThrowsError(try TestCapturePresentationEvidence.rendererSheet(wrongDefinition).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidSheetAttribution)
        }
    }

    func testAttributionRejectsIncorrectMountedBoundaries() throws {
        let pageObjects = BoundaryObjects()
        let wrongPage = Self.pageBoundary(pageObjects, mountedPage: ObjectIdentifier(pageObjects.peerPage))
        XCTAssertThrowsError(try TestCapturePresentationEvidence.page(wrongPage).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidPageBoundary)
        }

        let externalCover = Self.pageBoundary(pageObjects, coveringControllers: [ObjectIdentifier(pageObjects.external)])
        XCTAssertThrowsError(try TestCapturePresentationEvidence.page(externalCover).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidPageBoundary)
        }

        let sheetObjects = BoundaryObjects()
        let detached = Self.sheetBoundary(sheetObjects, mountedWindow: ObjectIdentifier(sheetObjects.peerWindow))
        XCTAssertThrowsError(try TestCapturePresentationEvidence.rendererSheet(detached).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidSheetAttribution)
        }

        let unrelatedPresenter = Self.sheetBoundary(
            sheetObjects,
            actualPresenter: ObjectIdentifier(sheetObjects.external)
        )
        XCTAssertThrowsError(try TestCapturePresentationEvidence.rendererSheet(unrelatedPresenter).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidSheetAttribution)
        }

        let nested = Self.sheetBoundary(sheetObjects, nestedPresentations: [ObjectIdentifier(sheetObjects.external)])
        XCTAssertThrowsError(try TestCapturePresentationEvidence.rendererSheet(nested).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidSheetAttribution)
        }

        let pushed = Self.sheetBoundary(sheetObjects, controllerCount: 2)
        XCTAssertThrowsError(try TestCapturePresentationEvidence.rendererSheet(pushed).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidSheetAttribution)
        }

        let externalSheetCover = Self.sheetBoundary(
            sheetObjects,
            coveringControllers: [ObjectIdentifier(sheetObjects.modal), ObjectIdentifier(sheetObjects.external)]
        )
        XCTAssertThrowsError(try TestCapturePresentationEvidence.rendererSheet(externalSheetCover).verifiedPresentation()) {
            XCTAssertEqual($0 as? TestCapturePresentationEvidence.VerificationError, .invalidSheetAttribution)
        }
    }

    func testWriterEmitsTheSameBytesAndAReadableSidecarWithoutAUIHost() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent("CaptureProvenanceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("invented-page.png")
        let png = Self.png(width: 2, height: 3)
        let writer = TestCaptureProvenanceWriter(
            runID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            appSHA256: String(repeating: "a", count: 64),
            testBundleSHA256: String(repeating: "b", count: 64),
            rendererSHA256: String(repeating: "c", count: 64)
        )
        let objects = BoundaryObjects()

        let receipt = try writer.write(
            png,
            logicalOwner: .vacuumPage,
            naturalPointWidth: 1,
            naturalPointHeight: 1.5,
            naturalPixelWidth: 2,
            naturalPixelHeight: 3,
            scale: 2,
            captureBoundary: .window,
            presentation: .page(Self.pageBoundary(objects)),
            to: output
        )

        XCTAssertEqual(try Data(contentsOf: output), png)
        let sidecar = try Data(contentsOf: TestCaptureProvenanceWriter.provenanceURL(for: output))
        XCTAssertEqual(try TestCaptureProvenanceV2.verify(serialized: sidecar, against: png), receipt)
        XCTAssertEqual(receipt.v1.runID, "11111111-1111-4111-8111-111111111111")
        XCTAssertNotEqual(receipt.v1.runID, receipt.v1.acquisitionID)
        let second = try writer.write(
            png,
            logicalOwner: .vacuumSheet,
            naturalPointWidth: 1,
            naturalPointHeight: 1.5,
            naturalPixelWidth: 2,
            naturalPixelHeight: 3,
            scale: 2,
            captureBoundary: .window,
            presentation: .rendererSheet(Self.sheetBoundary(objects)),
            to: directory.appendingPathComponent("invented-sheet.png")
        )
        XCTAssertEqual(second.v1.runID, receipt.v1.runID)
        XCTAssertNotEqual(second.v1.acquisitionID, receipt.v1.acquisitionID)
    }

    func testHashFileReadsInventedExecutableBytesAcrossChunks() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent("CaptureProvenanceHashTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data(repeating: 90, count: TestCaptureProvenanceWriter.byteChunk + 17)
        let inventedExecutable = directory.appendingPathComponent("invented-binary")
        try bytes.write(to: inventedExecutable)

        XCTAssertEqual(try TestCaptureProvenanceWriter.hashFile(at: inventedExecutable),
                       TestCaptureProvenance.digest(bytes))
    }

    private static func provenance(
        for png: Data,
        owner: TestCaptureOwner = .vacuumPage
    ) throws -> TestCaptureProvenance {
        try TestCaptureProvenance(
            pngData: png,
            logicalOwner: owner,
            runID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            acquisitionID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            naturalPointWidth: 1,
            naturalPointHeight: 1.5,
            naturalPixelWidth: 2,
            naturalPixelHeight: 3,
            scale: 2,
            appSHA256: String(repeating: "a", count: 64),
            testBundleSHA256: String(repeating: "b", count: 64)
        )
    }

    private static func provenanceV2(
        for png: Data,
        owner: TestCaptureOwner,
        rendererSHA256: String = String(repeating: "c", count: 64),
        presentation: TestCapturePresentation
    ) throws -> TestCaptureProvenanceV2 {
        try TestCaptureProvenanceV2(
            pngData: png,
            logicalOwner: owner,
            runID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            acquisitionID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            naturalPointWidth: 1,
            naturalPointHeight: 1.5,
            naturalPixelWidth: 2,
            naturalPixelHeight: 3,
            scale: 2,
            appSHA256: String(repeating: "a", count: 64),
            testBundleSHA256: String(repeating: "b", count: 64),
            rendererSHA256: rendererSHA256,
            captureBoundary: .window,
            presentation: presentation
        )
    }

    private final class BoundaryObjects {
        let window = NSObject()
        let peerWindow = NSObject()
        let windowRoot = NSObject()
        let page = NSObject()
        let peerPage = NSObject()
        let modal = NSObject()
        let sender = NSObject()
        let presenter = NSObject()
        let external = NSObject()
    }

    private static func pageBoundary(
        _ objects: BoundaryObjects,
        mountedPage: ObjectIdentifier? = nil,
        coveringControllers: [ObjectIdentifier] = []
    ) -> TestCapturePageBoundary {
        let window = ObjectIdentifier(objects.window)
        let page = ObjectIdentifier(objects.page)
        return TestCapturePageBoundary(
            expectedRoot: .initial,
            selectedRoot: .initial,
            expectedSurfaceID: "surface-page",
            mountedSurfaceID: "surface-page",
            presentationCount: 0,
            logicalPath: ["surface-page"],
            mountedDepth: 0,
            mountedPresentationID: nil,
            captureWindow: window,
            mountedWindow: window,
            expectedWindowRoot: ObjectIdentifier(objects.windowRoot),
            mountedWindowRoot: ObjectIdentifier(objects.windowRoot),
            expectedPage: page,
            mountedPage: mountedPage ?? page,
            coveringControllers: coveringControllers,
            isWindowVisible: true
        )
    }

    private static func sheetBoundary(
        _ objects: BoundaryObjects,
        actualModalID: String = "modal-alpha",
        mountedDefinitionMatches: Bool = true,
        controllerCount: Int = 1,
        mountedWindow: ObjectIdentifier? = nil,
        actualPresenter: ObjectIdentifier? = nil,
        coveringControllers: [ObjectIdentifier]? = nil,
        nestedPresentations: [ObjectIdentifier] = []
    ) -> TestCaptureSheetBoundary {
        let presentationID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
        let window = ObjectIdentifier(objects.window)
        let page = ObjectIdentifier(objects.page)
        let modal = ObjectIdentifier(objects.modal)
        let presenter = ObjectIdentifier(objects.presenter)
        return TestCaptureSheetBoundary(
            expectedDestinationID: "modal-alpha",
            actualModalID: actualModalID,
            expectedPresentationID: presentationID,
            mountedPresentationID: presentationID,
            expectedRoot: .initial,
            presentationRoot: .initial,
            mountedDefinitionMatches: mountedDefinitionMatches,
            mountedSurfaceID: "modal-alpha",
            logicalPages: [],
            isColumn: false,
            mountedDepth: 0,
            controllerCount: controllerCount,
            expectedPage: page,
            mountedRootPage: page,
            mountedTopPage: page,
            captureWindow: window,
            mountedWindow: mountedWindow ?? window,
            mountedPageWindow: window,
            senderWindow: window,
            expectedWindowRoot: ObjectIdentifier(objects.windowRoot),
            mountedWindowRoot: ObjectIdentifier(objects.windowRoot),
            expectedModalController: modal,
            mountedModalController: modal,
            allowedPresenters: [
                ObjectIdentifier(objects.sender),
                presenter,
                ObjectIdentifier(objects.windowRoot)
            ],
            actualPresenter: actualPresenter ?? presenter,
            ancestorPresentations: [modal],
            coveringControllers: coveringControllers ?? [modal],
            nestedPresentations: nestedPresentations,
            isWindowVisible: true,
            isTransitionSettled: true
        )
    }

    private static func png(width: UInt32, height: UInt32, tail: UInt8 = 0) -> Data {
        var bytes: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13]
        bytes += Array("IHDR".utf8)
        bytes += withUnsafeBytes(of: width.bigEndian, Array.init)
        bytes += withUnsafeBytes(of: height.bigEndian, Array.init)
        bytes += [8, 6, 0, 0, 0, 0, 0, 0, 0, tail]
        return Data(bytes)
    }
}
