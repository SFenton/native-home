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
