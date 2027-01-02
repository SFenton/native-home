import Testing
@testable import HassCore
@Suite struct MapOrientationTests {
 @Test func orientationsAreGeneric() { #expect(!MapOrientation.none.flips); #expect(MapOrientation(flipHorizontal:true).affine.a == -1); #expect(MapOrientation(flipVertical:true).affine.d == -1) }
}
