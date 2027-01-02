import CoreGraphics
import Foundation
import HassCore
import HassDesign
import SwiftUI
import Testing
@testable import HassUI
import HassTestSupport

/// Snapshot feedback and the camera split rule: what the UIKit
/// pages ask `HassUI/Features` for.
@MainActor
@Suite(.demoHouse)
struct SharedFeatureRoutingAndFormsTests {
    // MARK: Custom lights

    @Test func aCustomLightSheetSubtitleSaysUnavailableOnOrOffWithPercent() {
        #expect(CustomLightSheet.subtitle(nil) == "Unavailable")
        #expect(CustomLightSheet.subtitle(EntityState(entityId: "light.demo_a", state: "unavailable")) == "Unavailable")
        #expect(CustomLightSheet.subtitle(EntityState(entityId: "light.demo_a", state: "off")) == "Off")
        #expect(CustomLightSheet.subtitle(EntityState(entityId: "light.demo_a", state: "on", attributes: ["brightness": .number(128)])) == "On · 50%")
        #expect(CustomLightSheet.subtitle(EntityState(entityId: "light.demo_a", state: "on")) == "On · 100%")
    }

    @Test func aSwiftUIColourBecomesEightBitSRGBChannels() throws {
        let rgb = try #require(CustomLightsConfig.RGB(color: Color(.sRGB, red: 1, green: 0.5, blue: 0, opacity: 1)))
        #expect(rgb == CustomLightsConfig.RGB(255, 128, 0))
    }

    // MARK: Camera snapshot and split

    @Test func aSnapshotNeedsAFrameOrAReachableStill() async throws {
        #expect(await StreamSnapshotSaver.save(frame: nil, fallbackURL: nil) == .failed)
        let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let jpeg = try #require(StreamSnapshotSaver.jpeg(image))
        #expect(jpeg.prefix(2) == Data([0xFF, 0xD8]), "a JPEG")
        // The Mac host has no Photos library to add to.
        #expect(await StreamSnapshotSaver.save(frame: image, fallbackURL: nil) == .failed)
    }

}
