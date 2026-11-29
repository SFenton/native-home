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
        let atmosphere = UKWeatherAtmosphereView(scene: .rain)
        atmosphere.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let host = UIViewController()
        host.view.addSubview(atmosphere)
        let window = HostedPage.show(host, size: atmosphere.bounds.size)
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()

        let decoration = try XCTUnwrap(atmosphere.subviews.first)
        let falls = decoration.layer.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        XCTAssertEqual(falls.count, 5)
        XCTAssertTrue(falls.allSatisfy { $0.animation(forKey: "fall") != nil })
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let options = XCTMeasureOptions()
        options.iterationCount = 3
        let signpost = XCTOSSignpostMetric(
            subsystem: "com.sfenton.home",
            category: "Performance",
            name: "WeatherAtmosphereRun"
        )
        atmosphere.setPageScrolling(true)
        measure(metrics: [XCTCPUMetric(), signpost], options: options) {
            atmosphere.setPageScrolling(false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            atmosphere.setPageScrolling(true)
        }
    }
}
