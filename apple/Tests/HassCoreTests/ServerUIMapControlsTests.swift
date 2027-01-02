import Testing
@testable import HassCore
@Suite struct ServerUIMapControlsTests {
 @Test func genericSurfaceControls() { #expect(ServerUIPictureSurface.SurfaceCommand.allCases.count == 5); #expect(ServerUIMapControls.maximumButtons == 8) }
}
