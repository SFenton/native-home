import Foundation
import Testing
@testable import HassCore

@Suite struct ServerUIPictureSurfaceTests {
    @Test func layerItemScopeAndConditionalInkArePreserved() throws {
        let url=URL(fileURLWithPath:#filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/accept/picture-surface-basic.json")
        let root=try JSONDecoder().decode(JSONValue.self,from:Data(contentsOf:url))
        func changed(_ value:JSONValue,_ parts:[String],_ replacement:JSONValue) throws->JSONValue { guard let head=parts.first else { return replacement }; switch value { case .object(var fields): fields[head]=try changed(#require(fields[head]),Array(parts.dropFirst()),replacement); return .object(fields); case .array(var values): let i=try #require(Int(head)); values[i]=try changed(values[i],Array(parts.dropFirst()),replacement); return .array(values); default: throw ServerUICompositionError(.invalidValue,"") } }
        func literal(_ value:JSONValue)->JSONValue { .object(["type":.string("literal"),"value":value]) }
        func item(_ path:String)->JSONValue { .object(["type":.string("item"),"path":.array([.string(path)])]) }
        func ink(_ red:Int)->JSONValue { .object(["type":.string("solid-rgb"),"red":.number(Double(red)),"green":.number(0),"blue":.number(0)]) }
        let when=JSONValue.object(["type":.string("compare"),"op":.string("eq"),"left":item("tag"),"right":literal(.string("hot"))])
        let conditional=JSONValue.object(["type":.string("conditional"),"cases":.array([.object(["when":when,"then":ink(200)])]),"otherwise":ink(20)])
        let region=JSONValue.object(["id":.string("rooms"),"kind":.string("regions"),"items":literal(.array([])),"style":.object(["fill":conditional]),"badge":.object(["type":.string("value"),"value":item("tag")]),"tapEnabledWhen":.object(["type":.string("compare"),"op":.string("eq"),"left":item("canTap"),"right":literal(.bool(true))]),"onRegionTap":.object(["type":.string("back")])])
        let pin=JSONValue.object(["id":.string("pins"),"kind":.string("pins"),"items":literal(.array([])),"style":.object(["tint":conditional,"size":.number(20),"symbol":.object(["type":.string("bound-symbol"),"value":item("tag"),"fallback":.object(["type":.string("sf-symbol"),"name":.string("circle"),"rendering":.string("canonical"),"unavailable":.string("fallback")])])])])
        var fixture=try changed(root,["document","pages","0","components","0","props","layers"],.array([region,pin])); let caps=(root["capabilities"]?.array ?? [])+["sh.rules@1","sh.ink-rules@1","sh.repeat@1","sh.pipeline-operands@1","sh.conditions@1","sh.actions.navigation@1"].map(JSONValue.string); fixture=try changed(fixture,["capabilities"],.array(Array(Set(caps)).sorted { $0.string ?? "" < $1.string ?? "" })); let publication=try ServerUICompositionPublication.decode(JSONEncoder().encode(fixture)); guard case .pictureSurface(let surface)=publication.document.pages[0].surface.components[0] else { return #expect(Bool(false)) }; #expect(surface.layers[0].style.fill?.rule != nil); #expect(surface.layers[0].tapEnabledWhen != nil); #expect(surface.layers[1].tint?.rule != nil); #expect(surface.layers[1].symbol != nil)
    }
    @Test func listStateAcceptsOnlyItsShape() {
        let field = ServerUICompositionDocument.LocalField(id:"zones",initial:.list([]),rule:.list(item:.record(["rect":.array(.float),"frameId":.text]),maxItems:1))
        #expect(field.accepts(.list([])))
        #expect(field.accepts(.list([.object(["rect":.array([.number(0),.number(1)]),"frameId":.string("x")])])))
        #expect(!field.accepts(.list([.string("bad")])))
        #expect(!field.accepts(.list([.object([:]),.object([:])])))
    }
}
