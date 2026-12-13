import Foundation
@testable import HassCore
@testable import HassUI
import Testing

/// The Add Item camera's three sources and what each does to the scan model: a camera-less device says so, the simulated
/// camera walks the whole flow, and the Simulate Scan button reads a barcode and then a date.
@MainActor
struct ScanCameraControllerTests {
    private let calendar: InventoryCalendar = {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let now = utc.date(from: DateComponents(year: 2026, month: 10, day: 11, hour: 12))!
        return InventoryCalendar(calendar: utc, now: { now })
    }()

    private func makeModel() -> ScanItemModel {
        let server = EverShelfFixtureServer(rows: [])
        let model = ScanItemModel(space: .fridge, client: EverShelfClient(caller: server), calendar: calendar)
        model.makeIdempotencyKey = { "key-1" }
        return model
    }

    @Test func noCameraSaysSoAndOffersManualEntry() async {
        let model = makeModel()
        let controller = ScanCameraController(source: .unavailable)
        await controller.sync(with: model)
        #expect(model.cameraStatus == .failed(ScanCameraController.unavailableMessage))
        #expect(ScanCameraController.unavailableMessage == "Camera unavailable. Enter the details manually.")
        #expect(!ScanCameraController.offersSettings(model.cameraStatus), "Only the permission refusal offers Settings")
        #expect(ScanCameraController.offersSettings(.failed(ScanCameraController.deniedMessage)))
        #expect(!ScanCameraController.offersSettings(.ready))
        await controller.captureExpiry(for: model) // Nothing to photograph: nothing happens.
        #expect(model.expiryStatus == .idle)
    }

    @Test func theSimulatedCameraStartsAndIsStoppedWhenTheModelWantsNone() async {
        let model = makeModel()
        let controller = ScanCameraController(source: .simulated, simulatedBarcode: "0123456789012")
        await controller.sync(with: model)
        #expect(model.cameraStatus == .ready && model.lookupStatus == .scanning)
        model.enterNameManually() // Hides the barcode camera.
        #expect(model.wantedCamera == nil)
        await controller.sync(with: model)
        controller.stop() // Harmless for a source with no hardware.
        #expect(model.cameraStatus == .ready || model.cameraStatus == .idle)
    }

    @Test func simulateScanReadsTheBarcodeThenTheDate() async {
        let model = makeModel()
        let controller = ScanCameraController(source: .simulated, simulatedBarcode: "0123456789012")
        await controller.simulate(on: model)
        #expect(model.detectedBarcode == "0123456789012")
        #expect(model.name == "Greek Yogurt", "The fixture server knows this barcode")

        model.goToExpiryStep()
        await controller.captureExpiry(for: model)
        #expect(model.expiryDate == "2030-01-15")
        #expect(model.expiryStatus == .found("2030-01-15"))

        model.goToReviewStep()
        await controller.simulate(on: model) // Review has no camera: nothing happens.
        #expect(model.step == .review && model.expiryDate == "2030-01-15")
    }

    @Test func theDefaultSourceHasNoCameraOnTheHost() {
        #expect(ScanCameraController.defaultSource != .live)
    }

    @Test func theSimulatedBarcodeDefaultsToTheFixtureYogurt() {
        let controller = ScanCameraController(source: .simulated)
        #expect(controller.simulatedBarcode == (ProcessInfo.processInfo.environment["FENTON_GALLERY_BARCODE"] ?? "0123456789012"))
        #expect(controller.source == .simulated)
    }

    @Test func barcodeThrottleDropsRepeatedCodesAndCoolsDownAfterRescan() {
        var throttle = BarcodeThrottle(cooldown: .milliseconds(800))
        let start = ContinuousClock.Instant.now
        let first = throttle.accept("1", at: start)
        let same = throttle.accept("1", at: start.advanced(by: .milliseconds(799)))
        let different = throttle.accept("2", at: start.advanced(by: .milliseconds(799)))
        throttle.resumeScanning(at: start.advanced(by: .seconds(1)))
        let early = throttle.accept("3", at: start.advanced(by: .milliseconds(1_799)))
        let ready = throttle.accept("3", at: start.advanced(by: .milliseconds(1_800)))
        #expect(first && !same && different && !early && ready)
    }

    @Test func rescanCooldownDelaysTheNextServiceCallButAcceptsOneAfterTheWindow() async throws {
        let server = EverShelfFixtureServer(rows: [])
        let model = ScanItemModel(space: .fridge, client: EverShelfClient(caller: server), calendar: calendar)
        let controller = ScanCameraController(source: .simulated, simulatedBarcode: "0123456789012")

        await controller.simulate(on: model)
        #expect(server.calls.count == 1)
        model.scanBarcodeAgain()
        controller.resumeScanning()
        await controller.sync(with: model)
        await controller.simulate(on: model)
        #expect(server.calls.count == 1, "no second lookup starts inside the cooldown")
        try await Task.sleep(for: .milliseconds(850))
        await controller.simulate(on: model)
        #expect(server.calls.count == 2, "the same barcode can be delivered after the cooldown")
    }

    @Test func stopDuringStartLeavesTheLiveBoxStopped() async {
        let model = makeModel()
        let start = SuspendedCameraStart()
        let events = BoxEvents()
        let live = ScanCameraController.LiveHarness(
            start: { _, _, _ in events.values.append("start"); await start.wait() },
            stop: { events.values.append("stop") },
            capturePhoto: { _, _ in Data() },
            setOnBarcode: { _ in },
            resumeScanning: {}
        )
        let controller = ScanCameraController(source: .live, live: live)
        let syncing = Task { await controller.sync(with: model) }
        while !start.started { await Task.yield() }
        controller.stop()
        start.resume()
        await syncing.value
        #expect(events.values == ["start", "stop", "stop"])
        #expect(model.cameraStatus != .ready)
    }

    @Test func captureAfterAnUnfinishedCaptureStillWorks() async {
        enum CaptureFailure: Error { case unfinished }
        var captures = 0
        let live = ScanCameraController.LiveHarness(
            start: { _, _, _ in }, stop: {},
            capturePhoto: { _, _ in
                captures += 1
                if captures == 1 { throw CaptureFailure.unfinished }
                return Data([0xFF, 0xD8, 0xFF, 0xD9])
            },
            setOnBarcode: { _ in }, resumeScanning: {}
        )
        let model = makeModel()
        let controller = ScanCameraController(source: .live, live: live)
        model.goToExpiryStep()
        await controller.captureExpiry(for: model)
        #expect(model.cameraStatus == .failed(ScanCameraController.unavailableMessage))
        await controller.captureExpiry(for: model)
        #expect(model.expiryStatus == .found("2030-01-15"))
    }
}

@MainActor
private final class SuspendedCameraStart {
    private(set) var started = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        started = true
        await withCheckedContinuation { self.continuation = $0 }
    }

    func resume() {
        let continuation = continuation
        self.continuation = nil
        continuation?.resume()
    }
}

@MainActor
private final class SuspendedPhotoCapture {
    private(set) var started = false
    private var continuation: CheckedContinuation<Data, Never>?

    func wait() async -> Data {
        started = true
        return await withCheckedContinuation { self.continuation = $0 }
    }

    func resume(with data: Data = Data([0xFF, 0xD8, 0xFF, 0xD9])) {
        let continuation = continuation
        self.continuation = nil
        continuation?.resume(returning: data)
    }
}

@MainActor
private final class BoxEvents {
    var values: [String] = []
}

@MainActor
struct FormCameraControllerTests {
    @Test func formFlowSymbologiesMapEveryAuthoredValue() {
        let authored: [ServerUIFormFlow.Symbology] = [.ean13, .ean8, .upcE, .upcA, .code128, .code39, .qr, .dataMatrix]
        #expect(authored.map(BarcodeSymbology.init) == [
            .ean13, .ean8, .upce, .upcA, .code128, .code39, .qr, .dataMatrix
        ])
        #expect(BarcodeSymbology.grocery.contains(.upcA))
    }

    @Test func upcOnlyDeliveryDropsTheEANLeadingZeroWithoutChangingEAN13() async {
        var upcCodes: [String] = []
        let upc = FormCameraController(
            source: .simulated,
            simulatedBarcode: "0123456789012"
        )
        upc.onBarcode = { upcCodes.append($0) }
        await upc.start(.barcode(symbologies: [.upcA], cooldown: .milliseconds(800)))
        #expect(upc.simulate() == "123456789012")
        #expect(upcCodes == ["123456789012"])

        let ean = FormCameraController(
            source: .simulated,
            simulatedBarcode: "0123456789012"
        )
        await ean.start(.barcode(symbologies: [.upcA, .ean13], cooldown: .milliseconds(800)))
        #expect(ean.simulate() == "0123456789012")

        #expect(BarcodeSymbology.captureSymbologies(for: [.ean13, .upcA, .qr, .ean13]) == [.ean13, .qr])
        #expect(BarcodeSymbology.captureSymbologies(for: [.upcA, .ean13]) == [.ean13])
        #expect(BarcodeSymbology.normalize("4006381333931", for: [.upcA]) == nil)
        #expect(BarcodeSymbology.normalize("4006381333931", for: [.upcA, .ean13]) == "4006381333931")
    }

    @Test func barcodeModeUsesCustomSymbologiesAndCooldown() async throws {
        let mode = FormCameraController.Mode.barcode(
            symbologies: [.ean8, .code128],
            cooldown: .seconds(60)
        )
        let controller = FormCameraController(source: .simulated, simulatedBarcode: "123")
        var decoded: [String] = []
        controller.onBarcode = { decoded.append($0) }

        await controller.sync(mode: mode)
        #expect(controller.mode == mode)
        #expect(controller.status == .ready)
        #expect(controller.simulate() == "123")
        try await Task.sleep(for: .milliseconds(850))
        #expect(controller.simulate() == nil, "the custom cooldown lasts beyond the default 800 ms")
        controller.resumeScanning()
        #expect(controller.simulate() == nil, "rescan starts a fresh cooldown window")
        #expect(decoded == ["123"])
    }

    @Test func syncingDoesNotResetTheActiveRescanCooldown() async throws {
        let mode = FormCameraController.Mode.barcode(
            symbologies: BarcodeSymbology.grocery,
            cooldown: .milliseconds(800)
        )
        let controller = FormCameraController(source: .simulated, simulatedBarcode: "123")
        var decoded: [String] = []
        controller.onBarcode = { decoded.append($0) }

        await controller.start(mode)
        #expect(controller.simulate() == "123")
        controller.resumeScanning()
        await controller.sync(mode: mode)
        #expect(controller.simulate() == nil)
        try await Task.sleep(for: .milliseconds(850))
        #expect(controller.simulate() == "123")
        #expect(decoded == ["123", "123"])
    }

    @Test func liveBarcodeStartReceivesConfigurationAndDeliversCodes() async {
        var barcodes: Bool?
        var symbologies: [BarcodeSymbology]?
        var cooldown: Duration?
        var delivery: (@Sendable (String) -> Void)?
        let live = FormCameraController.LiveHarness(
            start: { receivedBarcodes, receivedSymbologies, receivedCooldown in
                barcodes = receivedBarcodes
                symbologies = receivedSymbologies
                cooldown = receivedCooldown
            },
            stop: {},
            capturePhoto: { _, _ in Data() },
            setOnBarcode: { delivery = $0 },
            resumeScanning: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        var decoded: [String] = []
        controller.onBarcode = { decoded.append($0) }
        let mode = FormCameraController.Mode.barcode(
            symbologies: [.ean8, .code128],
            cooldown: .seconds(2)
        )

        await controller.start(mode)
        delivery?("123")
        await Task.yield()

        #expect(barcodes == true)
        #expect(symbologies == [.ean8, .code128])
        #expect(cooldown == .seconds(2))
        #expect(decoded == ["123"])
    }

    @Test func photoModeCapturesTheConfiguredSimulatedPhoto() async {
        let mode = FormCameraController.Mode.photo(maxSide: 900, quality: 0.65)
        let controller = FormCameraController(source: .simulated)

        await controller.start(mode)
        let photo = await controller.capturePhoto()

        #expect(controller.mode == mode)
        #expect(controller.status == .ready)
        #expect(photo == Data([0xFF, 0xD8, 0xFF, 0xD9]))
    }

    @Test func livePhotoPassesCaptureConfiguration() async {
        var maxSide: CGFloat?
        var quality: CGFloat?
        var stops = 0
        let live = FormCameraController.LiveHarness(
            start: { _, _, _ in },
            stop: { stops += 1 },
            capturePhoto: { receivedMaxSide, receivedQuality in
                maxSide = receivedMaxSide
                quality = receivedQuality
                return Data([0xFF, 0xD8])
            },
            setOnBarcode: { _ in },
            resumeScanning: {}
        )
        let controller = FormCameraController(source: .live, live: live)

        await controller.start(.photo(maxSide: 900, quality: 0.65))
        let photo = await controller.capturePhoto()

        #expect(photo == Data([0xFF, 0xD8]))
        #expect(maxSide == 900)
        #expect(quality == 0.65)
        #expect(stops == 1)
        #expect(controller.status == .off)
    }

    @Test func unavailableCameraReportsFailureAndDoesNotOfferSettings() async {
        let controller = FormCameraController(source: .unavailable)
        await controller.sync(mode: .barcode(symbologies: BarcodeSymbology.grocery, cooldown: .milliseconds(800)))

        #expect(controller.status == .failed(FormCameraController.unavailableMessage))
        #expect(!FormCameraController.offersSettings(controller.status))
        #expect(FormCameraController.offersSettings(.failed(FormCameraController.deniedMessage)))
    }

    @Test func offModeInvalidatesALiveStartStillInFlight() async {
        let start = SuspendedCameraStart()
        let events = BoxEvents()
        let live = FormCameraController.LiveHarness(
            start: { _, _, _ in events.values.append("start"); await start.wait() },
            stop: { events.values.append("stop") },
            capturePhoto: { _, _ in Data() },
            setOnBarcode: { _ in },
            resumeScanning: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        let syncing = Task {
            await controller.sync(mode: .barcode(
                symbologies: [.ean13],
                cooldown: .milliseconds(250)
            ))
        }

        while !start.started { await Task.yield() }
        controller.stop()
        start.resume()
        await syncing.value

        #expect(events.values == ["start", "stop", "stop"])
        #expect(controller.mode == .off)
        #expect(controller.status == .off)
    }

    @Test func stoppingDuringLivePhotoCaptureDoesNotReviveTheCamera() async {
        let capture = SuspendedPhotoCapture()
        var stops = 0
        let live = FormCameraController.LiveHarness(
            start: { _, _, _ in },
            stop: { stops += 1 },
            capturePhoto: { _, _ in await capture.wait() },
            setOnBarcode: { _ in },
            resumeScanning: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        await controller.start(.photo(maxSide: 1600, quality: 0.8))
        let capturing = Task { await controller.capturePhoto() }
        while !capture.started { await Task.yield() }

        controller.stop()
        capture.resume()
        let photo = await capturing.value

        #expect(photo == nil)
        #expect(stops == 1)
        #expect(controller.mode == .off)
        #expect(controller.status == .off)
    }

    @Test func resyncingDuringLivePhotoCaptureDoesNotStopTheNewSession() async {
        let capture = SuspendedPhotoCapture()
        var starts = 0
        var stops = 0
        let live = FormCameraController.LiveHarness(
            start: { _, _, _ in starts += 1 },
            stop: { stops += 1 },
            capturePhoto: { _, _ in await capture.wait() },
            setOnBarcode: { _ in },
            resumeScanning: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        let mode = FormCameraController.Mode.photo(maxSide: 1600, quality: 0.8)
        await controller.start(mode)
        let capturing = Task { await controller.capturePhoto() }
        while !capture.started { await Task.yield() }

        await controller.sync(mode: mode)
        capture.resume()
        let photo = await capturing.value

        #expect(photo == nil)
        #expect(starts == 2)
        #expect(stops == 0)
        #expect(controller.mode == mode)
        #expect(controller.status == .ready)
    }

    @Test func supersededLiveStartDoesNotStopTheNewerSession() async {
        let firstStart = SuspendedCameraStart()
        var starts = 0
        var stops = 0
        let live = FormCameraController.LiveHarness(
            start: { _, _, _ in
                starts += 1
                if starts == 1 { await firstStart.wait() }
            },
            stop: { stops += 1 },
            capturePhoto: { _, _ in Data() },
            setOnBarcode: { _ in },
            resumeScanning: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        let firstMode = FormCameraController.Mode.photo(maxSide: 1600, quality: 0.8)
        let secondMode = FormCameraController.Mode.barcode(symbologies: [.ean13], cooldown: .milliseconds(800))
        let stale = Task { await controller.sync(mode: firstMode) }
        while !firstStart.started { await Task.yield() }

        await controller.sync(mode: secondMode)
        firstStart.resume()
        await stale.value

        #expect(starts == 2)
        #expect(stops == 0)
        #expect(controller.mode == secondMode)
        #expect(controller.status == .ready)
    }

    @Test func stoppedThenRestartedLiveStartDoesNotStopTheNewerSession() async {
        let firstStart = SuspendedCameraStart()
        var starts = 0
        var stops = 0
        let live = FormCameraController.LiveHarness(
            start: { _, _, _ in
                starts += 1
                if starts == 1 { await firstStart.wait() }
            },
            stop: { stops += 1 },
            capturePhoto: { _, _ in Data() },
            setOnBarcode: { _ in },
            resumeScanning: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        let secondMode = FormCameraController.Mode.barcode(symbologies: [.ean13], cooldown: .milliseconds(800))
        let stale = Task { await controller.sync(mode: .photo(maxSide: 1600, quality: 0.8)) }
        while !firstStart.started { await Task.yield() }

        controller.stop()
        await controller.sync(mode: secondMode)
        firstStart.resume()
        await stale.value

        #expect(starts == 2)
        #expect(stops == 1)
        #expect(controller.mode == secondMode)
        #expect(controller.status == .ready)
    }

    @Test func startSimulatedArmsAndStopsSynchronously() {
        let controller = FormCameraController(source: .simulated, simulatedBarcode: "123")
        let mode = FormCameraController.Mode.barcode(symbologies: [.ean13], cooldown: .milliseconds(800))
        controller.startSimulated(mode)
        #expect(controller.mode == mode)
        #expect(controller.status == .ready)
        #expect(controller.simulate() == "123")
        controller.startSimulated(.off)
        #expect(controller.mode == .off)
        #expect(controller.status == .off)
    }

    @Test func formCameraEnvironmentFlagSelectsSimulation() {
        #if DEBUG
        #expect(FormCameraController.source(for: ["FENTON_FORM_CAMERA": "simulated"]) == .simulated)
        #endif
    }
}
