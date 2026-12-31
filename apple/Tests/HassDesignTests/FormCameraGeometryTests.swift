import Foundation
import Testing
@testable import HassDesign

struct FormCameraGeometryTests {
    private func input(landscape: Bool = false, rowWidth: CGFloat = 400, usesFullWidth: Bool = false,
                       rowTopAtRest: CGFloat = 0, clearBottom: CGFloat = 600, shutterHeight: CGFloat = 44,
                       displayScale: CGFloat = 1) -> FormCameraGeometry.Input {
        .init(landscape: landscape, rowWidth: rowWidth, usesFullWidth: usesFullWidth,
              rowTopAtRest: rowTopAtRest, clearBottom: clearBottom, shutterHeight: shutterHeight,
              displayScale: displayScale, floorKey: [0])
    }

    @Test func portraitAspectBoundsTheCap() {
        let output = FormCameraGeometry.resolve(input(clearBottom: 1_000), floor: { _ in 0 })
        #expect(output.cap == 400)
        #expect(abs(output.multiplier - 1.25) < 0.000_001)
    }

    @Test func footerAndShorterSheetBoundTheCap() {
        let portrait = input(rowTopAtRest: 242.5, clearBottom: 629.5)
        let shorter = input(rowTopAtRest: 242.5, clearBottom: 619.5)
        #expect(FormCameraGeometry.resolve(portrait, floor: { _ in 0 }).cap == 327)
        #expect(FormCameraGeometry.resolve(shorter, floor: { _ in 0 }).cap == 317)
    }

    @Test func floorWinsAndConverges() {
        let output = FormCameraGeometry.resolve(
            input(landscape: true, rowWidth: 390, rowTopAtRest: 220, clearBottom: 360)
        ) { width in width >= 300 ? 237 : 180 }
        #expect(output.cap == 237)
    }

    @Test func accessibilityWidthStaysAtTheMaximumDuringFloorResolution() {
        var widths: [CGFloat] = []
        let output = FormCameraGeometry.resolve(
            input(rowWidth: 390, usesFullWidth: true, rowTopAtRest: 450, clearBottom: 500)
        ) { width in
            widths.append(width)
            return width >= 300 ? 237 : 180
        }
        #expect(output.cap == 237)
        #expect(widths.allSatisfy { $0 == 390 })
    }

    @Test func capRoundsDownToTheDisplayPixel() {
        let output = FormCameraGeometry.resolve(
            input(rowTopAtRest: 100, clearBottom: 463.5, displayScale: 3), floor: { _ in 0 }
        )
        #expect(abs(output.cap * 3 - (output.cap * 3).rounded()) < 0.000_001)
        #expect(output.cap <= 303.5)
    }

    @Test func revealOffsetRoundsAndClamps() {
        let scale: CGFloat = 3
        let offset = FormCameraGeometry.revealOffset(
            current: -116, columnBottomInFrame: 600,
            clearBottom: 600 - 15.666_666_666_666_7,
            minOffset: -116, maxOffset: 20, displayScale: scale
        )
        #expect(offset != nil)
        if let offset {
            #expect(abs(offset * scale - (offset * scale).rounded()) < 0.000_001)
            #expect(600 - (offset + 116) <= 600 - 15.666_666_666_666_7 + 0.5 / scale)
        }

        #expect(FormCameraGeometry.revealOffset(
            current: 0, columnBottomInFrame: 100, clearBottom: 116,
            minOffset: -10, maxOffset: 10, displayScale: scale
        ) == nil)
        #expect(FormCameraGeometry.revealOffset(
            current: 50, columnBottomInFrame: 100, clearBottom: 50,
            minOffset: -10, maxOffset: 10, displayScale: scale
        ) == 10)
        #expect(FormCameraGeometry.revealOffset(
            current: -30, columnBottomInFrame: 100, clearBottom: 100,
            minOffset: -10, maxOffset: 10, displayScale: scale
        ) == -10)
    }

    @Test func resolveIsIdempotentAcrossARotationRoundTrip() {
        let portrait = input(rowWidth: 400, rowTopAtRest: 100, clearBottom: 560)
        let landscape = FormCameraGeometry.Input(
            landscape: true, rowWidth: 400, usesFullWidth: portrait.usesFullWidth,
            rowTopAtRest: 100, clearBottom: 360, shutterHeight: 44,
            displayScale: 3, floorKey: [0]
        )
        #expect(FormCameraGeometry.resolve(portrait, floor: { _ in 180 })
            == FormCameraGeometry.resolve(portrait, floor: { _ in 180 }))
        _ = FormCameraGeometry.resolve(landscape, floor: { _ in 180 })
        #expect(FormCameraGeometry.resolve(portrait, floor: { _ in 180 })
            == FormCameraGeometry.resolve(portrait, floor: { _ in 180 }))
    }
}
