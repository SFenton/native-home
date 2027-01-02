import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

/// What a needle turn costs when a live update turns many compasses at once (`.agents/testing/apple/performance.md`, Dial needle).
///
/// Twenty weather compasses turn between two bearings, three times per iteration, with Reduce Motion off and on. Each turn is one box update
/// per dial, and each animated turn opens one `LayoutChange` interval (page `Dial`) that ends when the glide settles. Metrics: `XCTCPUMetric`
/// and `XCTOSSignpostMetric` on `LayoutChange`. Run it hosted by naming the class in `FENTON_HOSTED_FILTER`; the simulator's numbers are for
/// comparison, not for hitches.
@MainActor
final class UKHostedDialPerformanceTests: XCTestCase {
    private static let dialCount = 20
    private static let turnsPerIteration = 3

    override func tearDown() async throws {
        UKMotion.reduceMotionOverride = nil
        try await super.tearDown()
    }

    func testTwentyNeedlesTurningCost() {
        measureTurns(reduceMotion: false)
    }

    func testTwentyNeedlesTurningCostReduceMotion() {
        measureTurns(reduceMotion: true)
    }

    func testTwentyDialControlDragsCost() {
        let controller = UIViewController()
        let window = HostedPage.show(controller, size: CGSize(width: 393, height: 1_400))
        defer { window.isHidden = true }
        let source = DialControlMath.Input(
            range: .init(min: 40, max: 80, step: 1),
            stoppers: [.init(id: "target", value: 50)]
        )
        let content = UKDialControlContent(
            nodeID: "performance-dial", title: "Target", size: .compact,
            stoppers: [.init(id: "target", label: "Target", spokenValue: nil, ink: .systemBlue, trail: .fromStart, trailInk: nil)],
            reading: nil, readingInk: nil, bands: [], ticks: 5,
            center: .init(top: "Target", shows: "target", fractionDigits: 0, unit: "%", caption: .stoppers),
            dimmed: false, mirrors: false, enabled: true, unavailableText: "Unavailable",
            accessibilityLabel: "Target humidity", accessibilityValue: nil
        )
        let dials = (0..<Self.dialCount).map { index -> UKDialControlView in
            let dial = UKDialControlView(frame: CGRect(x: 20 + CGFloat(index % 2) * 180,
                                                      y: 10 + CGFloat(index / 2) * 132,
                                                      width: 160, height: 120))
            dial.apply(content, source: source)
            controller.view.addSubview(dial)
            return dial
        }
        controller.view.layoutIfNeeded()

        func point(_ value: Double, in dial: UKDialControlView) -> CGPoint {
            let face = dial.faceView
            let radians = DialControlMath.angle(source.range, value) * .pi / 180
            let radius = dial.dialSide * CGFloat(ThermostatDialGeometry.ringRadiusRatio)
            return CGPoint(
                x: face.bounds.midX + cos(radians) * radius,
                y: face.bounds.midY + sin(radians) * radius
            )
        }

        var destination = 55.0
        func dragAll() {
            destination = destination == 55 ? 62 : 55
            for dial in dials {
                let handle = try? XCTUnwrap(dial.handleViews["target"])
                guard let handle else { continue }
                handle.onDrag(point(destination - 1, in: dial))
                handle.onDrag(point(destination, in: dial))
                handle.onCancel?()
            }
        }

        dragAll()
        let draws = dials.map(\.drawCount)
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        let signpost = XCTOSSignpostMetric(
            subsystem: "com.sfenton.home",
            category: "Performance",
            name: "DialDrag"
        )
        measure(metrics: [XCTCPUMetric(), signpost], options: options) {
            for _ in 0..<Self.turnsPerIteration { dragAll() }
        }
        XCTAssertTrue(zip(dials, draws).allSatisfy { $0.drawCount > $1 }, "every dial repaints through the representative drag path")
    }

    // MARK: Private

    private func measureTurns(reduceMotion: Bool) {
        UKMotion.reduceMotionOverride = reduceMotion
        let controller = UIViewController()
        let window = HostedPage.show(controller, size: CGSize(width: 393, height: 1200))
        defer { window.isHidden = true }
        let fixture = try! JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: ServerUIRendererFixture.corpus("accept/dial-needle.json")))
        let publication = try! ServerUIRendererFixture.publication(fixture)
        var dial: ServerUIDial?
        for page in publication.document.pages { for component in page.surface.components { if case .dial(let value) = component { dial = value } } }
        let definition = dial!
        let compasses = (0..<Self.dialCount).map { index -> UKDialView in
            let compass = UKDialView()
            compass.apply(definition, reading: UKDialReading(value: 350), speech: .hidden)
            compass.frame = CGRect(x: 20, y: 4 + CGFloat(index) * 58, width: 52, height: 52)
            controller.view.addSubview(compass)
            return compass
        }
        controller.view.layoutIfNeeded()
        var east = false

        func turn() {
            east.toggle()
            for compass in compasses { compass.apply(definition, reading: UKDialReading(value: east ? 10 : 350), speech: .hidden) }
            // The 0.3 s glide and the interval's end land within this wait.
            RunLoop.main.run(until: Date().addingTimeInterval(reduceMotion ? 0.1 : 0.5))
        }

        turn(); turn() // warm up: the first turns build the transitions
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        let signpost = XCTOSSignpostMetric(subsystem: "com.sfenton.home", category: "Performance", name: "LayoutChange")
        measure(metrics: [XCTCPUMetric(), signpost], options: options) {
            for _ in 0..<Self.turnsPerIteration { turn() }
        }
        XCTAssertTrue(compasses.allSatisfy { $0.isNeedleShown }, "every compass still shows a needle")
    }
}
