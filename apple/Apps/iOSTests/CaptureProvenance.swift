import CryptoKit
import Foundation

// MARK: - Capture provenance

/// Identifies the logical capture without recording a fixture, file, device or user name.
enum TestCaptureOwner: String, Codable {
    case vacuumPage = "native.server-ui.vacuums.page"
    case vacuumSheet = "native.server-ui.vacuums.sheet"
}

/// The frozen schema-1 receipt for bytes emitted by the capture test process.
///
/// Schema 1 remains eligible for verifying its original exact-payload, app-executable and XCTest-executable claims. It does
/// not attest the loaded renderer image, capture boundary or presentation. New window captures emit schema 2 below.
struct TestCaptureProvenance: Codable, Equatable {
    static let schema = "sh.test-capture-provenance@1"

    struct Size: Codable, Equatable {
        let width: Double
        let height: Double
    }

    struct PixelSize: Codable, Equatable {
        let width: Int
        let height: Int
    }

    struct NaturalSize: Codable, Equatable {
        let naturalPointSize: Size
        let naturalPixelSize: PixelSize
        let scale: Double
    }

    struct Payload: Codable, Equatable {
        let byteCount: Int
        let sha256: String
    }

    struct Executables: Codable, Equatable {
        let appExecutableSHA256: String
        let testBundleExecutableSHA256: String
    }

    enum VerificationError: Error, Equatable, LocalizedError {
        case unsupportedSchema
        case invalidIdentifier
        case duplicateIdentifier
        case invalidDigest
        case invalidGeometry
        case invalidPNG
        case pixelSizeMismatch
        case payloadByteCountMismatch
        case payloadDigestMismatch
        case missingAppExecutable
        case missingTestBundleExecutable
        case executableURLsMatch
        case unreadableAppExecutable
        case unreadableTestBundleExecutable
        case invalidReceipt

        var errorDescription: String? {
            switch self {
            case .unsupportedSchema: "The capture provenance schema is unsupported."
            case .invalidIdentifier: "A capture identifier is invalid."
            case .duplicateIdentifier: "The run and acquisition identifiers must differ."
            case .invalidDigest: "A capture or executable digest is invalid."
            case .invalidGeometry: "The natural capture geometry is invalid."
            case .invalidPNG: "The emitted bytes are not a PNG with an IHDR."
            case .pixelSizeMismatch: "The PNG pixel size does not match the declared natural size."
            case .payloadByteCountMismatch: "The provenance byte count does not match the emitted bytes."
            case .payloadDigestMismatch: "The provenance digest does not match the emitted bytes."
            case .missingAppExecutable: "The test process app executable is unavailable."
            case .missingTestBundleExecutable: "The test bundle executable is unavailable."
            case .executableURLsMatch: "The app and test bundle executable evidence must be separate."
            case .unreadableAppExecutable: "The test process app executable could not be hashed."
            case .unreadableTestBundleExecutable: "The test bundle executable could not be hashed."
            case .invalidReceipt: "The emitted PNG or provenance receipt could not be read back."
            }
        }
    }

    let schema: String
    let logicalOwner: TestCaptureOwner
    let runID: String
    let acquisitionID: String
    let naturalSize: NaturalSize
    let payload: Payload
    let executables: Executables

    init(
        pngData: Data,
        logicalOwner: TestCaptureOwner,
        runID: UUID,
        acquisitionID: UUID,
        naturalPointWidth: Double,
        naturalPointHeight: Double,
        naturalPixelWidth: Int,
        naturalPixelHeight: Int,
        scale: Double,
        appSHA256: String,
        testBundleSHA256: String
    ) throws {
        self.schema = Self.schema
        self.logicalOwner = logicalOwner
        self.runID = runID.uuidString.lowercased()
        self.acquisitionID = acquisitionID.uuidString.lowercased()
        self.naturalSize = NaturalSize(
            naturalPointSize: Size(width: naturalPointWidth, height: naturalPointHeight),
            naturalPixelSize: PixelSize(width: naturalPixelWidth, height: naturalPixelHeight),
            scale: scale
        )
        self.payload = Payload(byteCount: pngData.count, sha256: Self.digest(pngData))
        self.executables = Executables(
            appExecutableSHA256: appSHA256,
            testBundleExecutableSHA256: testBundleSHA256
        )
        try verify(against: pngData)
    }

    /// Encodes a stable, path-free representation suitable for a sidecar receipt.
    func serialized() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Verifies a decoded sidecar against the exact PNG bytes it claims to describe.
    static func verify(serialized: Data, against pngData: Data) throws -> Self {
        let provenance: Self
        do {
            provenance = try JSONDecoder().decode(Self.self, from: serialized)
        } catch {
            throw VerificationError.invalidReceipt
        }
        try provenance.verify(against: pngData)
        return provenance
    }

    static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    fileprivate func verify(against pngData: Data) throws {
        try validate()
        guard let dimensions = Self.pngDimensions(in: pngData) else { throw VerificationError.invalidPNG }
        guard dimensions.width == naturalSize.naturalPixelSize.width,
              dimensions.height == naturalSize.naturalPixelSize.height else {
            throw VerificationError.pixelSizeMismatch
        }
        guard payload.byteCount == pngData.count else { throw VerificationError.payloadByteCountMismatch }
        guard payload.sha256 == Self.digest(pngData) else { throw VerificationError.payloadDigestMismatch }
    }

    private func validate() throws {
        guard schema == Self.schema else { throw VerificationError.unsupportedSchema }
        guard Self.isIdentifier(runID), Self.isIdentifier(acquisitionID) else {
            throw VerificationError.invalidIdentifier
        }
        guard runID != acquisitionID else { throw VerificationError.duplicateIdentifier }
        guard Self.isDigest(executables.appExecutableSHA256),
              Self.isDigest(executables.testBundleExecutableSHA256),
              Self.isDigest(payload.sha256) else {
            throw VerificationError.invalidDigest
        }
        let point = naturalSize.naturalPointSize
        let pixel = naturalSize.naturalPixelSize
        guard point.width.isFinite, point.height.isFinite, point.width > 0, point.height > 0,
              naturalSize.scale.isFinite, naturalSize.scale > 0, pixel.width > 0, pixel.height > 0,
              Self.matches(point.width, scale: naturalSize.scale, pixels: pixel.width),
              Self.matches(point.height, scale: naturalSize.scale, pixels: pixel.height) else {
            throw VerificationError.invalidGeometry
        }
        guard payload.byteCount > 0 else { throw VerificationError.payloadByteCountMismatch }
    }

    private static func isIdentifier(_ value: String) -> Bool {
        UUID(uuidString: value)?.uuidString.lowercased() == value
    }

    fileprivate static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    private static func matches(_ point: Double, scale: Double, pixels: Int) -> Bool {
        let scaled = point * scale
        guard scaled.isFinite, let exactPixels = Double(exactly: pixels) else { return false }
        return scaled.rounded() == exactPixels
    }

    private static func pngDimensions(in data: Data) -> PixelSize? {
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        let afterSignature = data.dropFirst(signature.count)
        guard data.count >= 24,
              data.prefix(signature.count).elementsEqual(signature),
              bigEndianUInt32(afterSignature.prefix(4)) == 13,
              afterSignature.dropFirst(4).prefix(4).elementsEqual("IHDR".utf8),
              let width32 = bigEndianUInt32(afterSignature.dropFirst(8).prefix(4)),
              let width = Int(exactly: width32),
              let height32 = bigEndianUInt32(afterSignature.dropFirst(12).prefix(4)),
              let height = Int(exactly: height32) else {
            return nil
        }
        return PixelSize(width: width, height: height)
    }

    private static func bigEndianUInt32<C: Collection>(_ bytes: C) -> UInt32?
        where C.Element == UInt8 {
        guard bytes.count == 4 else { return nil }
        return bytes.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}

// MARK: - Loaded-renderer receipt

enum TestCaptureBoundary: String, Codable {
    case window
}

enum TestCapturePresentation: String, Codable {
    case none
    case rendererSheet = "renderer-sheet"
}

/// An opaque value-space counterpart of a typed navigation root. It is evidence for this process, never receipt data.
enum TestCaptureNavigationRoot: Equatable, Hashable {
    case initial
    case tab(String)
}

/// The mounted page and UIWindow evidence required before an unpresented page may be captured.
struct TestCapturePageBoundary: Equatable {
    let expectedRoot: TestCaptureNavigationRoot
    let selectedRoot: TestCaptureNavigationRoot
    let expectedSurfaceID: String
    let mountedSurfaceID: String
    let presentationCount: Int
    let logicalPath: [String]
    let mountedDepth: Int
    let mountedPresentationID: UUID?
    let captureWindow: ObjectIdentifier
    let mountedWindow: ObjectIdentifier?
    let expectedWindowRoot: ObjectIdentifier
    let mountedWindowRoot: ObjectIdentifier?
    let expectedPage: ObjectIdentifier
    let mountedPage: ObjectIdentifier?
    let coveringControllers: [ObjectIdentifier]
    let isWindowVisible: Bool

    fileprivate var isAttributable: Bool {
        expectedRoot == selectedRoot
            && expectedSurfaceID == mountedSurfaceID
            && presentationCount == 0
            && logicalPath == [expectedSurfaceID]
            && mountedDepth == 0
            && mountedPresentationID == nil
            && mountedWindow == captureWindow
            && mountedWindowRoot == expectedWindowRoot
            && mountedPage == expectedPage
            && coveringControllers.isEmpty
            && isWindowVisible
    }
}

/// The exact sender destination, navigator instance, mounted modal root and UIKit presentation boundary for a sheet capture.
struct TestCaptureSheetBoundary: Equatable {
    let expectedDestinationID: String
    let actualModalID: String
    let expectedPresentationID: UUID
    let mountedPresentationID: UUID?
    let expectedRoot: TestCaptureNavigationRoot
    let presentationRoot: TestCaptureNavigationRoot
    let mountedDefinitionMatches: Bool
    let mountedSurfaceID: String
    let logicalPages: [String]
    let isColumn: Bool
    let mountedDepth: Int
    let controllerCount: Int
    let expectedPage: ObjectIdentifier
    let mountedRootPage: ObjectIdentifier?
    let mountedTopPage: ObjectIdentifier?
    let captureWindow: ObjectIdentifier
    let mountedWindow: ObjectIdentifier?
    let mountedPageWindow: ObjectIdentifier?
    let senderWindow: ObjectIdentifier?
    let expectedWindowRoot: ObjectIdentifier
    let mountedWindowRoot: ObjectIdentifier?
    let expectedModalController: ObjectIdentifier
    let mountedModalController: ObjectIdentifier?
    let allowedPresenters: Set<ObjectIdentifier>
    let actualPresenter: ObjectIdentifier?
    let ancestorPresentations: [ObjectIdentifier]
    let coveringControllers: [ObjectIdentifier]
    let nestedPresentations: [ObjectIdentifier]
    let isWindowVisible: Bool
    let isTransitionSettled: Bool

    fileprivate var isAttributable: Bool {
        expectedDestinationID == actualModalID
            && expectedPresentationID == mountedPresentationID
            && expectedRoot == presentationRoot
            && mountedDefinitionMatches
            && mountedSurfaceID == expectedDestinationID
            && logicalPages.isEmpty
            && !isColumn
            && mountedDepth == 0
            && controllerCount == 1
            && mountedRootPage == expectedPage
            && mountedTopPage == expectedPage
            && mountedWindow == captureWindow
            && mountedPageWindow == captureWindow
            && senderWindow == captureWindow
            && mountedWindowRoot == expectedWindowRoot
            && mountedModalController == expectedModalController
            && actualPresenter.map(allowedPresenters.contains) == true
            && ancestorPresentations == [expectedModalController]
            && coveringControllers == [expectedModalController]
            && nestedPresentations.isEmpty
            && isWindowVisible
            && isTransitionSettled
    }
}

/// Process-local evidence that must be valid before it can become a durable presentation tag.
enum TestCapturePresentationEvidence: Equatable {
    enum VerificationError: Error, Equatable, LocalizedError {
        case invalidPageBoundary
        case invalidSheetAttribution

        var errorDescription: String? {
            switch self {
            case .invalidPageBoundary: "The captured window is not the expected mounted page boundary."
            case .invalidSheetAttribution: "The captured window is not the sheet named by the tapped sender."
            }
        }
    }

    case page(TestCapturePageBoundary)
    case rendererSheet(TestCaptureSheetBoundary)

    func verifiedPresentation() throws -> TestCapturePresentation {
        switch self {
        case .page(let boundary):
            guard boundary.isAttributable else { throw VerificationError.invalidPageBoundary }
            return .none
        case .rendererSheet(let boundary):
            guard boundary.isAttributable else { throw VerificationError.invalidSheetAttribution }
            return .rendererSheet
        }
    }
}

/// Cumulative schema 2: the frozen schema-1 evidence plus the actual loaded renderer image and explicit capture scope.
///
/// The digests identify captured binary bytes only. A revision claim requires a separate trusted build-to-revision mapping.
struct TestCaptureProvenanceV2: Codable, Equatable {
    static let schema = "sh.test-capture-provenance@2"

    struct RendererImage: Codable, Equatable {
        let executableSHA256: String
    }

    enum VerificationError: Error, Equatable, LocalizedError {
        case unsupportedSchema
        case invalidRendererDigest
        case invalidPresentationEvidence
        case invalidReceipt

        var errorDescription: String? {
            switch self {
            case .unsupportedSchema: "The loaded-renderer capture provenance schema is unsupported."
            case .invalidRendererDigest: "The loaded renderer executable digest is invalid."
            case .invalidPresentationEvidence: "The logical surface and actual presentation evidence disagree."
            case .invalidReceipt: "The loaded-renderer capture provenance receipt could not be read back."
            }
        }
    }

    let schema: String
    let v1: TestCaptureProvenance
    let rendererImage: RendererImage
    let captureBoundary: TestCaptureBoundary
    let presentation: TestCapturePresentation

    init(
        pngData: Data,
        logicalOwner: TestCaptureOwner,
        runID: UUID,
        acquisitionID: UUID,
        naturalPointWidth: Double,
        naturalPointHeight: Double,
        naturalPixelWidth: Int,
        naturalPixelHeight: Int,
        scale: Double,
        appSHA256: String,
        testBundleSHA256: String,
        rendererSHA256: String,
        captureBoundary: TestCaptureBoundary,
        presentation: TestCapturePresentation
    ) throws {
        schema = Self.schema
        v1 = try TestCaptureProvenance(
            pngData: pngData,
            logicalOwner: logicalOwner,
            runID: runID,
            acquisitionID: acquisitionID,
            naturalPointWidth: naturalPointWidth,
            naturalPointHeight: naturalPointHeight,
            naturalPixelWidth: naturalPixelWidth,
            naturalPixelHeight: naturalPixelHeight,
            scale: scale,
            appSHA256: appSHA256,
            testBundleSHA256: testBundleSHA256
        )
        rendererImage = RendererImage(executableSHA256: rendererSHA256)
        self.captureBoundary = captureBoundary
        self.presentation = presentation
        try verify(against: pngData)
    }

    /// Encodes schema 2 with the exact schema-1 receipt nested as historical evidence.
    func serialized() throws -> Data {
        guard schema == Self.schema else { throw VerificationError.unsupportedSchema }
        guard TestCaptureProvenance.isDigest(rendererImage.executableSHA256) else {
            throw VerificationError.invalidRendererDigest
        }
        guard hasConsistentPresentation else { throw VerificationError.invalidPresentationEvidence }
        _ = try v1.serialized()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Verifies schema 2 and its embedded frozen schema-1 evidence against the exact emitted PNG.
    static func verify(serialized: Data, against pngData: Data) throws -> Self {
        let provenance: Self
        do {
            provenance = try JSONDecoder().decode(Self.self, from: serialized)
        } catch {
            throw VerificationError.invalidReceipt
        }
        try provenance.verify(against: pngData)
        return provenance
    }

    private var hasConsistentPresentation: Bool {
        switch (v1.logicalOwner, presentation) {
        case (.vacuumPage, .none), (.vacuumSheet, .rendererSheet): true
        default: false
        }
    }

    private func verify(against pngData: Data) throws {
        guard schema == Self.schema else { throw VerificationError.unsupportedSchema }
        guard TestCaptureProvenance.isDigest(rendererImage.executableSHA256) else {
            throw VerificationError.invalidRendererDigest
        }
        guard hasConsistentPresentation else { throw VerificationError.invalidPresentationEvidence }
        try v1.verify(against: pngData)
    }
}

// MARK: - Test-process writer

/// Writes the existing PNG name plus a deterministic `*.png.provenance.json` sidecar.
///
/// One instance is one capture run. It resolves executable URLs from the actual process and hashes
/// each executable once, so all acquisitions share the app, XCTest and loaded HassUI renderer digests.
final class TestCaptureProvenanceWriter {
    static let byteChunk = 1 << 20

    enum Failure: Error, Equatable, LocalizedError {
        case missingAppExecutable
        case missingTestBundleExecutable
        case missingRendererExecutable
        case executableImagesOverlap
        case unreadableAppExecutable
        case unreadableTestBundleExecutable
        case unreadableRendererExecutable
        case invalidReceipt

        var errorDescription: String? {
            switch self {
            case .missingAppExecutable: "The test process app executable is unavailable."
            case .missingTestBundleExecutable: "The test bundle executable is unavailable."
            case .missingRendererExecutable: "The loaded renderer executable is unavailable."
            case .executableImagesOverlap: "The app, test bundle and renderer executable evidence must be distinct."
            case .unreadableAppExecutable: "The test process app executable could not be hashed."
            case .unreadableTestBundleExecutable: "The test bundle executable could not be hashed."
            case .unreadableRendererExecutable: "The loaded renderer executable could not be hashed."
            case .invalidReceipt: "The emitted PNG or provenance receipt could not be read back."
            }
        }
    }

    private let runID: UUID
    private let appSHA256: String
    private let testBundleSHA256: String
    private let rendererSHA256: String
    private var acquisitionIDs = Set<UUID>()

    convenience init(rendererImageBundle: Bundle) throws {
        guard let appURL = Bundle.main.executableURL else {
            throw Failure.missingAppExecutable
        }
        guard let testBundleURL = Bundle(for: TestCaptureProvenanceWriter.self).executableURL else {
            throw Failure.missingTestBundleExecutable
        }
        guard let rendererURL = rendererImageBundle.executableURL else {
            throw Failure.missingRendererExecutable
        }
        let executableURLs = [appURL, testBundleURL, rendererURL].map {
            $0.standardizedFileURL.resolvingSymlinksInPath()
        }
        guard Set(executableURLs).count == executableURLs.count else {
            throw Failure.executableImagesOverlap
        }
        let appSHA256: String
        do {
            appSHA256 = try Self.hashFile(at: appURL)
        } catch {
            throw Failure.unreadableAppExecutable
        }
        let testBundleSHA256: String
        do {
            testBundleSHA256 = try Self.hashFile(at: testBundleURL)
        } catch {
            throw Failure.unreadableTestBundleExecutable
        }
        let rendererSHA256: String
        do {
            rendererSHA256 = try Self.hashFile(at: rendererURL)
        } catch {
            throw Failure.unreadableRendererExecutable
        }
        self.init(
            runID: UUID(),
            appSHA256: appSHA256,
            testBundleSHA256: testBundleSHA256,
            rendererSHA256: rendererSHA256
        )
    }

    /// Fixture construction accepts digests only; the real writer always resolves actual bundles.
    init(runID: UUID, appSHA256: String, testBundleSHA256: String, rendererSHA256: String) {
        self.runID = runID
        self.appSHA256 = appSHA256
        self.testBundleSHA256 = testBundleSHA256
        self.rendererSHA256 = rendererSHA256
    }

    @discardableResult
    func write(
        _ pngData: Data,
        logicalOwner: TestCaptureOwner,
        naturalPointWidth: Double,
        naturalPointHeight: Double,
        naturalPixelWidth: Int,
        naturalPixelHeight: Int,
        scale: Double,
        captureBoundary: TestCaptureBoundary,
        presentation: TestCapturePresentationEvidence,
        to url: URL
    ) throws -> TestCaptureProvenanceV2 {
        let presentation = try presentation.verifiedPresentation()
        let acquisitionID = nextAcquisitionID()
        let provenance = try TestCaptureProvenanceV2(
            pngData: pngData,
            logicalOwner: logicalOwner,
            runID: runID,
            acquisitionID: acquisitionID,
            naturalPointWidth: naturalPointWidth,
            naturalPointHeight: naturalPointHeight,
            naturalPixelWidth: naturalPixelWidth,
            naturalPixelHeight: naturalPixelHeight,
            scale: scale,
            appSHA256: appSHA256,
            testBundleSHA256: testBundleSHA256,
            rendererSHA256: rendererSHA256,
            captureBoundary: captureBoundary,
            presentation: presentation
        )
        let serialized = try provenance.serialized()
        try pngData.write(to: url, options: .atomic)
        let provenanceURL = Self.provenanceURL(for: url)
        try serialized.write(to: provenanceURL, options: .atomic)
        guard let writtenPNG = try? Data(contentsOf: url),
              let writtenProvenance = try? Data(contentsOf: provenanceURL),
              try TestCaptureProvenanceV2.verify(serialized: writtenProvenance, against: writtenPNG) == provenance else {
            throw Failure.invalidReceipt
        }
        return provenance
    }

    static func provenanceURL(for captureURL: URL) -> URL {
        URL(fileURLWithPath: captureURL.path + ".provenance.json")
    }

    static func hashFile(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: byteChunk), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func nextAcquisitionID() -> UUID {
        var candidate = UUID()
        while candidate == runID || !acquisitionIDs.insert(candidate).inserted {
            candidate = UUID()
        }
        return candidate
    }
}
