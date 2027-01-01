#if DEBUG
import Foundation
import HassCore

/// Generic offline REST fixture for a broker-backed page; never reaches a live service.
public struct DemoHouseHTTP: ServerUIHttpPerforming {
    public static let items: JSONValue = .object(["items": .array([
        .object(["id": .string("one"), "title": .string("Example item")]),
        .object(["id": .string("two"), "title": .string("Another item")])
    ])])
    public init() {}
    public func run(_ request: ServerUIHttpRequest) async throws -> ServerUIHttpResponse {
        .init(status: 200, contentType: "application/json", body: request.requestId == "demo-items" ? Self.items : .object(["ok": .bool(true)]))
    }
    public func upload(_ request: ServerUIHttpRequest, data: Data, contentType: String, filename: String?) async throws -> ServerUIHttpResponse {
        .init(status: 200, contentType: "application/json", body: .object(["bytes": .number(Double(data.count))]))
    }

    /// Inserts a generic REST-backed page into a publication base. The base supplies the neutral shell and asset manifest.
    public static func publication(_ base: JSONValue) -> JSONValue {
        guard case .object(var root) = base, case .object(var document) = root["document"] else { return base }
        document["pages"] = .array((document["pages"]?.array ?? []) + [page])
        document["dataSources"] = .array((document["dataSources"]?.array ?? []) + [source])
        root["document"] = .object(document)
        root["capabilities"] = .array((root["capabilities"]?.array ?? []) + ["sh.http-request@1", "sh.remote-image@1", "sh.pipeline@1", "sh.primary-button@1"].map(JSONValue.string).filter { !(root["capabilities"]?.array ?? []).contains($0) })
        return .object(root)
    }

    private static let source = JSONValue.object([
        "id": .string("http-demo"), "kind": .string("model"), "model": .string("pipeline@1"),
        "inputs": .object([
            "title": .string("Demo items"), "parameters": .array([]),
            "request": .object(["type": .string("http-request"), "requestId": .string("demo-items"), "params": .object([:]),
                                "timeoutSeconds": .number(10), "responseShape": responseShape]),
            "steps": .array([
                .object(["id": .string("items"), "op": .string("get"), "path": .array([.string("items")])]),
                .object(["id": .string("first"), "op": .string("first")]),
                .object(["id": .string("title"), "op": .string("get"), "path": .array([.string("title")])])
            ]), "output": .object(["kind": .string("scalar")]), "schema": .object(["kind": .string("string")]),
            "refresh": .object(["on": .array([.string("open"), .string("manual")]), "staleAfterSeconds": .number(300)])
        ])
    ])

    private static let page = JSONValue.object([
        "id": .string("page-http"), "title": .string("REST demo"), "parameters": .object([:]),
        "icon": .object(["type": .string("sf-symbol"), "name": .string("network"), "rendering": .string("canonical"), "unavailable": .string("fallback")]),
        "navigation": .object(["type": .string("stack")]), "toolbar": .object(["type": .string("inherit")]),
        "layout": .object([
            "type": .string("column"), "padding": .object(["top": token("m"), "leading": token("l"), "bottom": token("m"), "trailing": token("l")]),
            "spacing": token("xl"), "maxWidth": .object(["type": .string("unbounded")]), "scroll": .string("content-fit@1"),
            "chrome": .string("canonical-page@1"), "ground": .string("host")
        ]),
        "components": .array([
            .object(["id": .string("demo-title"), "type": .string("text"), "title": .string("Items"), "layout": .object(["span": .number(1)]),
                     "props": .object(["value": .object(["type": .string("read"), "from": .object(["type": .string("source"), "sourceId": .string("http-demo"), "path": .array([.string("value")])]), "as": .string("string"), "missing": .string("unavailable")]),
                                       "style": .string("body"), "unavailableText": .string("Items unavailable")])]),
            .object(["id": .string("demo-image"), "type": .string("remote-image"), "title": .string("Image"), "layout": .object(["span": .number(1)]),
                     "props": .object(["image": .object(["type": .string("http-request"), "requestId": .string("demo-image"), "params": .object([:])]),
                                       "aspect": .string("card"), "fit": .string("cover"), "corner": .string("card"), "placeholderSymbol": .string("photo")]),
                     "a11y": .object(["element": .string("image"), "label": .object(["type": .string("literal"), "value": .string("Demo image")])])]),
            .object(["id": .string("demo-action"), "type": .string("primary-button"), "title": .string("Refresh items"), "layout": .object(["span": .number(1)]),
                     "props": .object([:]), "action": .object(["type": .string("http-request"), "requestId": .string("demo-items"), "params": .object([:]),
                                                               "refresh": .array([.string("http-demo")])])])
        ])
    ])
    private static let responseShape: JSONValue = .object([
        "kind": .string("object"), "fields": .object([
            "items": .object(["shape": .object([
                "kind": .string("array"), "of": .object([
                    "kind": .string("object"), "fields": .object([
                        "title": .object(["shape": .object(["kind": .string("string")])])
                    ])
                ])
            ])])
        ])
    ])
    private static func token(_ name: String) -> JSONValue { .object(["type": .string("token"), "name": .string(name)]) }
}
#endif
