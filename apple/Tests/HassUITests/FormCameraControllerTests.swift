import Foundation
@testable import HassCore
@testable import HassUI
import Testing

/// The form camera's sources and modes, and what a late or superseded start may do.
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
    @Test func theThrottleDropsRepeatedValuesAndCoolsDownAfterResuming() {
        var throttle = DetectionThrottle(cooldown: .milliseconds(800))
        let start = ContinuousClock.Instant.now
        let first = throttle.accept("1", at: start)
        let same = throttle.accept("1", at: start.advanced(by: .milliseconds(799)))
        let different = throttle.accept("2", at: start.advanced(by: .milliseconds(799)))
        throttle.resumeDetection(at: start.advanced(by: .seconds(1)))
        let early = throttle.accept("3", at: start.advanced(by: .milliseconds(1_799)))
        let ready = throttle.accept("3", at: start.advanced(by: .milliseconds(1_800)))
        #expect(first && !same && different && !early && ready)
    }

    @Test func theHostHasNoCameraAndTheSimulatedValueComesFromTheEnvironment() {
        #expect(FormCameraController.defaultSource != .live)
        let controller = FormCameraController(source: .simulated)
        #expect(controller.simulatedValue == (ProcessInfo.processInfo.environment["FENTON_FORM_CAMERA_VALUE"] ?? "0123456789012"))
    }

    @Test func detectModeUsesTheAuthoredCooldown() async throws {
        let mode = FormCameraController.Mode.detect(
            formats: ["demo.a", "demo.b"],
            cooldown: .seconds(60)
        )
        let controller = FormCameraController(source: .simulated, simulatedValue: "123")
        var decoded: [String] = []
        controller.onValue = { decoded.append($0) }

        await controller.start(mode)
        #expect(controller.mode == mode)
        #expect(controller.status == .ready)
        #expect(controller.simulate() == "123")
        try await Task.sleep(for: .milliseconds(850))
        #expect(controller.simulate() == nil, "the custom cooldown lasts beyond the default 800 ms")
        controller.resumeDetection()
        #expect(controller.simulate() == nil, "resuming starts a fresh cooldown window")
        #expect(decoded == ["123"])
    }

    @Test func restartingDoesNotResetTheActiveCooldown() async throws {
        let mode = FormCameraController.Mode.detect(
            formats: ["demo.a"],
            cooldown: .milliseconds(800)
        )
        let controller = FormCameraController(source: .simulated, simulatedValue: "123")
        var decoded: [String] = []
        controller.onValue = { decoded.append($0) }

        await controller.start(mode)
        #expect(controller.simulate() == "123")
        controller.resumeDetection()
        await controller.start(mode)
        #expect(controller.simulate() == nil)
        try await Task.sleep(for: .milliseconds(850))
        #expect(controller.simulate() == "123")
        #expect(decoded == ["123", "123"])
    }

    @Test func liveDetectionReceivesTheAuthoredFormatsAndDeliversValues() async {
        var formats: [String]?
        var cooldown: Duration?
        var delivery: (@Sendable (String) -> Void)?
        let live = FormCameraController.LiveHarness(
            start: { formats = $0; cooldown = $1 },
            stop: {},
            capturePhoto: { _, _ in Data() },
            setOnValue: { delivery = $0 },
            resumeDetection: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        var decoded: [String] = []
        controller.onValue = { decoded.append($0) }
        let mode = FormCameraController.Mode.detect(
            formats: ["demo.a", "demo.b"],
            cooldown: .seconds(2)
        )

        await controller.start(mode)
        delivery?("123")
        await Task.yield()

        #expect(formats == ["demo.a", "demo.b"])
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

    @Test func aPhotoStartReadsNoFormatsAndAFailedPhotoSaysTheCameraIsUnavailable() async {
        enum CaptureFailure: Error { case unfinished }
        var formats: [String]? = ["unset"]
        var captures = 0
        let live = FormCameraController.LiveHarness(
            start: { received, _ in formats = received },
            stop: {},
            capturePhoto: { _, _ in
                captures += 1
                if captures == 1 { throw CaptureFailure.unfinished }
                return Data([0xFF, 0xD8])
            },
            setOnValue: { _ in },
            resumeDetection: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        await controller.start(.photo(maxSide: 900, quality: 0.65))
        #expect(formats == nil)
        #expect(await controller.capturePhoto() == nil)
        #expect(controller.status == .failed(FormCameraController.unavailableMessage))
        #expect(await controller.capturePhoto() == Data([0xFF, 0xD8]), "a failed photo can be taken again")
    }

    @Test func livePhotoPassesCaptureConfiguration() async {
        var maxSide: CGFloat?
        var quality: CGFloat?
        var stops = 0
        let live = FormCameraController.LiveHarness(
            start: { _, _ in },
            stop: { stops += 1 },
            capturePhoto: { receivedMaxSide, receivedQuality in
                maxSide = receivedMaxSide
                quality = receivedQuality
                return Data([0xFF, 0xD8])
            },
            setOnValue: { _ in },
            resumeDetection: {}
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
        await controller.start(.detect(formats: ["demo.a"], cooldown: .milliseconds(800)))

        #expect(controller.status == .failed(FormCameraController.unavailableMessage))
        #expect(!FormCameraController.offersSettings(controller.status))
        #expect(FormCameraController.offersSettings(.failed(FormCameraController.deniedMessage)))
    }

    @Test func offModeInvalidatesALiveStartStillInFlight() async {
        let start = SuspendedCameraStart()
        let events = BoxEvents()
        let live = FormCameraController.LiveHarness(
            start: { _, _ in events.values.append("start"); await start.wait() },
            stop: { events.values.append("stop") },
            capturePhoto: { _, _ in Data() },
            setOnValue: { _ in },
            resumeDetection: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        let syncing = Task {
            await controller.start(.detect(
                formats: ["demo.a"],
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
            start: { _, _ in },
            stop: { stops += 1 },
            capturePhoto: { _, _ in await capture.wait() },
            setOnValue: { _ in },
            resumeDetection: {}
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
            start: { _, _ in starts += 1 },
            stop: { stops += 1 },
            capturePhoto: { _, _ in await capture.wait() },
            setOnValue: { _ in },
            resumeDetection: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        let mode = FormCameraController.Mode.photo(maxSide: 1600, quality: 0.8)
        await controller.start(mode)
        let capturing = Task { await controller.capturePhoto() }
        while !capture.started { await Task.yield() }

        await controller.start(mode)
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
            start: { _, _ in
                starts += 1
                if starts == 1 { await firstStart.wait() }
            },
            stop: { stops += 1 },
            capturePhoto: { _, _ in Data() },
            setOnValue: { _ in },
            resumeDetection: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        let firstMode = FormCameraController.Mode.photo(maxSide: 1600, quality: 0.8)
        let secondMode = FormCameraController.Mode.detect(formats: ["demo.a"], cooldown: .milliseconds(800))
        let stale = Task { await controller.start(firstMode) }
        while !firstStart.started { await Task.yield() }

        await controller.start(secondMode)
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
            start: { _, _ in
                starts += 1
                if starts == 1 { await firstStart.wait() }
            },
            stop: { stops += 1 },
            capturePhoto: { _, _ in Data() },
            setOnValue: { _ in },
            resumeDetection: {}
        )
        let controller = FormCameraController(source: .live, live: live)
        let secondMode = FormCameraController.Mode.detect(formats: ["demo.a"], cooldown: .milliseconds(800))
        let stale = Task { await controller.start(.photo(maxSide: 1600, quality: 0.8)) }
        while !firstStart.started { await Task.yield() }

        controller.stop()
        await controller.start(secondMode)
        firstStart.resume()
        await stale.value

        #expect(starts == 2)
        #expect(stops == 1)
        #expect(controller.mode == secondMode)
        #expect(controller.status == .ready)
    }

    @Test func startSimulatedArmsAndStopsSynchronously() {
        let controller = FormCameraController(source: .simulated, simulatedValue: "123")
        let mode = FormCameraController.Mode.detect(formats: ["demo.a"], cooldown: .milliseconds(800))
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
