import HassCore
import UIKit
import XCTest
@testable import HassUI

/// Representative CPU and signpost cost of Home's five rain paths while decoration is on.
///
/// The view uses Core Animation only after it is visible, so this exercises the same compositor-owned 24 Hz
/// ``UKWeatherAtmosphereView`` that Home uses without putting values on the main thread.
@MainActor
final class UKHostedWeatherAtmospherePerformanceTests: XCTestCase {
    override func tearDown() async throws {
        UKDesign.animationsPaused = false
        UKMotion.reduceMotionOverride = nil
        HostedPage.hideTracked()
        try await super.tearDown()
    }

    func testRainDecorationRunningCost() throws {
        UKDesign.animationsPaused = false
        UKMotion.reduceMotionOverride = false
        let hosted = try HostedWeatherCollectionPage.show()
        defer { hosted.window.isHidden = true }

        let decoration = try XCTUnwrap(hosted.atmosphere.subviews.first)
        let falls = decoration.layer.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        let delegate = try XCTUnwrap(hosted.scroll.delegate)
        XCTAssertEqual(falls.count, 5)
        XCTAssertTrue(HostedPage.until { falls.allSatisfy { $0.animation(forKey: "fall") != nil } })
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let options = XCTMeasureOptions()
        options.iterationCount = 3
        let signpost = XCTOSSignpostMetric(
            subsystem: "com.sfenton.home",
            category: "Performance",
            name: "WeatherAtmosphereRun"
        )
        delegate.scrollViewWillBeginDragging?(hosted.scroll)
        measure(metrics: [XCTCPUMetric(), signpost], options: options) {
            delegate.scrollViewDidEndDecelerating?(hosted.scroll)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            delegate.scrollViewWillBeginDragging?(hosted.scroll)
        }
    }
}
