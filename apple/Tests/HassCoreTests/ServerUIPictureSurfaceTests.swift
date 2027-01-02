import Foundation
import Testing
@testable import HassCore

@Suite struct ServerUIPictureSurfaceTests {
    @Test func listStateAcceptsOnlyItsShape() {
        let field = ServerUICompositionDocument.LocalField(id:"zones",initial:.list([]),rule:.list(item:.record(["rect":.array(.float),"frameId":.text]),maxItems:1))
        #expect(field.accepts(.list([])))
        #expect(field.accepts(.list([.object(["rect":.array([.number(0),.number(1)]),"frameId":.string("x")])])))
        #expect(!field.accepts(.list([.string("bad")])))
        #expect(!field.accepts(.list([.object([:]),.object([:])])))
    }
}
