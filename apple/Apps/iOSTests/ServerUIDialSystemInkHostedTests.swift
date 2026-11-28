import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

/// The generic Dial Control's opt-in system role on a mounted face: one token resolves for light and dark, normal and high contrast.
@MainActor
final class ServerUIDialSystemInkHostedTests: XCTestCase {
    private static let widths: [CGFloat] = [390, 744, 1024]
    private var window: UIWindow?

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        window = nil
        try await super.tearDown()
    }

    func testSecondaryRoleMatchesTheNativeTokenForEveryAppearanceAndContrast() throws {
        let role = ServerUIDialControl.Ink.system(.secondary)
        let color = UKStyledText.color(role)
        let dial = makeDial(color: color)

        let host = UIViewController()
        host.view.addSubview(dial)
        window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 520)))
        dial.layoutIfNeeded()
        XCTAssertTrue(try XCTUnwrap(dial.content).usesSystemInk)
        XCTAssertNotNil(dial.handleViews["target"], "the system role still follows the canonical handle path")

        let styles: [(UIUserInterfaceStyle, UIAccessibilityContrast, CGFloat, CGFloat)] = [
            (.light, .normal, 0, 0.72),
            (.light, .high, 0, 0.92),
            (.dark, .normal, 1, 0.72),
            (.dark, .high, 1, 0.92),
        ]
        for (style, contrast, channel, alpha) in styles {
            let traits = UITraitCollection { mutable in
                mutable.userInterfaceStyle = style
                mutable.accessibilityContrast = contrast
            }
            let actual = components(color.resolvedColor(with: traits))
            let token = components(UIColor(HassTokens.RGB.Ink.secondary).resolvedColor(with: traits))
            XCTAssertEqual(actual, token, accuracy: 0.001, "\(style.rawValue)/\(contrast.rawValue)")
            XCTAssertEqual(actual, [channel, channel, channel, alpha], accuracy: 0.001)
        }
    }

    func testTheMountedHandleKeepsItsTargetAndAdjustableSemanticsAtEveryFamilyWidth() throws {
        for width in Self.widths {
            let dial = makeDial(color: UKStyledText.color(.system(.secondary)))
            let host = UIViewController()
            host.view.addSubview(dial)
            window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 520)))
            dial.layoutIfNeeded()
            let handle = try XCTUnwrap(dial.handleViews["target"], "width \(width)")
            XCTAssertTrue(handle.accessibilityTraits.contains(.adjustable), "width \(width)")
            XCTAssertEqual(handle.bounds.width, 64, accuracy: 0.001, "width \(width)")
            XCTAssertEqual(handle.bounds.height, 64, accuracy: 0.001, "width \(width)")
            HostedPage.hideTracked()
        }
    }

    func testMountedMarkerAndRimRepaintOnContrastChangeWithoutChangingExactInk() throws {
        let adaptive = makeDial(color: UKStyledText.color(.system(.secondary)))
        let heat = UIColor(HassTokens.RGB.Tint.heat)
        let cool = UIColor(HassTokens.RGB.Tint.cool)
        let exact = makeDial(color: heat, marker: cool, adaptive: false)
        exact.frame.origin.y = 336
        let host = UIViewController()
        host.view.backgroundColor = UIColor(white: 0.5, alpha: 1)
        host.view.traitOverrides.preferredContentSizeCategory = .large
        host.view.addSubview(adaptive)
        host.view.addSubview(exact)
        let mounted = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 672)))
        window = mounted
        let adaptiveHandle = try XCTUnwrap(adaptive.handleViews["target"])
        let exactHandle = try XCTUnwrap(exact.handleViews["target"])

        for style: UIUserInterfaceStyle in [.light, .dark] {
            host.view.traitOverrides.userInterfaceStyle = style
            host.view.traitOverrides.accessibilityContrast = .normal
            HostedPage.wait()
            XCTAssertEqual(adaptive.faceView.traitCollection.userInterfaceStyle, style)
            XCTAssertEqual(adaptive.faceView.traitCollection.accessibilityContrast, .normal)
            let normal = try markerRGB(in: adaptive, window: mounted)
            let exactNormal = try markerRGB(in: exact, window: mounted)
            for (pixel, color) in zip(exactNormal, components(cool)) {
                XCTAssertEqual(CGFloat(pixel), color * 255, accuracy: 2)
            }
            let channel: CGFloat = style == .dark ? 1 : 0
            XCTAssertEqual(try rimComponents(adaptiveHandle), [channel, channel, channel, 0.72], accuracy: 0.001)
            XCTAssertEqual(try rimComponents(exactHandle), components(heat), accuracy: 0.001)
            let before = adaptive.faceDrawCount

            host.view.traitOverrides.accessibilityContrast = .high
            XCTAssertTrue(HostedPage.until(2) { adaptive.faceDrawCount > before }, "the mounted face should redraw")
            XCTAssertEqual(adaptive.faceView.traitCollection.accessibilityContrast, .high)
            let increased = try markerRGB(in: adaptive, window: mounted)
            for (before, after) in zip(normal, increased) {
                XCTAssertGreaterThan(style == .dark ? after - before : before - after, 10)
            }
            XCTAssertEqual(try markerRGB(in: exact, window: mounted), exactNormal)
            XCTAssertEqual(try rimComponents(adaptiveHandle), [channel, channel, channel, 0.92], accuracy: 0.001)
            XCTAssertEqual(try rimComponents(exactHandle), components(heat), accuracy: 0.001)
            XCTAssertTrue(adaptive.handleViews["target"] === adaptiveHandle)
            XCTAssertTrue(exact.handleViews["target"] === exactHandle)
        }
    }

    private func makeDial(color: UIColor, marker: UIColor? = nil, adaptive: Bool = true) -> UKDialControlView {
        let dial = UKDialControlView()
        dial.frame = CGRect(x: 20, y: 20, width: 316, height: 316)
        dial.apply(
            UKDialControlContent(
                nodeID: "system-ink",
                title: "Thermostat",
                size: .page,
                stoppers: [.init(
                    id: "target", label: "Set to", spokenValue: nil, ink: color, inkUsesSystemRole: adaptive,
                    trail: .none, trailInk: nil, trailInkUsesSystemRole: false)],
                reading: 72,
                readingInk: marker ?? color,
                readingInkUsesSystemRole: adaptive,
                bands: [],
                ticks: nil,
                center: .init(top: nil, shows: "reading", fractionDigits: 1, unit: "°F", caption: .none),
                dimmed: false,
                mirrors: false,
                enabled: true,
                unavailableText: "Unavailable",
                accessibilityLabel: "Thermostat",
                accessibilityValue: nil),
            source: .init(
                range: .init(min: 45, max: 95, step: 0.5),
                stoppers: [.init(id: "target", value: 59, limit: nil)]))
        return dial
    }

    private func rimComponents(_ handle: UKDialHandleView) throws -> [CGFloat] {
        let bordered = handle.subviews.filter { $0.layer.borderWidth > 0 }
        XCTAssertEqual(bordered.count, 1)
        let rim = try XCTUnwrap(bordered.first?.layer.borderColor)
        return components(UIColor(cgColor: rim))
    }

    private func markerRGB(in dial: UKDialControlView, window: UIWindow) throws -> [Int] {
        let face = dial.faceView
        let angle = DialControlMath.angle(try XCTUnwrap(dial.source).range, 72) * .pi / 180
        let radius = dial.dialSide * ThermostatDialGeometry.ringRadiusRatio
        let point = face.convert(CGPoint(x: face.bounds.midX + cos(angle) * radius,
                                         y: face.bounds.midY + sin(angle) * radius), to: window)
        XCTAssertTrue(window.bounds.contains(point))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let cg = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try pixel.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: -point.x.rounded(), y: point.y.rounded() - CGFloat(cg.height) + 1,
                                        width: CGFloat(cg.width), height: CGFloat(cg.height)))
        }
        return pixel.prefix(3).map(Int.init)
    }

    private func components(_ color: UIColor) -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        return [red, green, blue, alpha]
    }
}

private func XCTAssertEqual(_ actual: [CGFloat], _ expected: [CGFloat], accuracy: CGFloat, _ message: String = "",
                            file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(actual.count, expected.count, message, file: file, line: line)
    for (left, right) in zip(actual, expected) {
        XCTAssertEqual(left, right, accuracy: accuracy, message, file: file, line: line)
    }
}
