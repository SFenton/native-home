import Foundation

// MARK: - Closed schema-2 grammar

/// Shape validation is separate from semantic compilation so unknown/missing fields cannot be
/// lost by decoding, and shape diagnostics have deterministic JSON-pointer ordering.
enum ServerUICompositionShape {
    indirect enum Shape: Sendable {
        case object([String: Shape])
        case optional(Shape)
        case array(Shape, Int, Int)
        case text(Int, blank: Bool)
        case pattern(String, Int)
        case dictionary(Shape, Shape, Int)
        case identifier, hash, bool, trueOnly, nullableID
        case followTargets
        case json
        case scheduleEditor, scheduleScalar
        /// A number between the bounds, or `null` (`sh.chart@1` literal points: a value not known).
        case nullableNumber(Double, Double)
        case number(Double, Double, integer: Bool)
        /// A form-flow number whose out-of-range values are invalid values, not document limits.
        case rangedNumber(Double, Double, integer: Bool)
        case choice([String])
        case variant(String, [String: Shape])
        /// As ``variant``, but a tag no variant takes is refused at the value itself (the whole choice is the wrong one), as a union is.
        case closedVariant(String, [String: Shape])
        case emptyObject(String, Int)
        case unsupported(String?)
        /// As ``unsupported``, but the node that holds the tag is blamed, not the tag: the Studio's pointer for a node whose type names a
        /// capability the app does not ship, where the same word is also something else (the profile's `count` node and the `count` operand).
        case unsupportedNode(String)
        /// A text or an object, each checked by its own shape (a tone that is one word or a rule).
        case either(text: Shape, object: Shape)
        /// A rule that reports as one: any failure inside it is the slot not matching (`unknown_variant` at the slot), except an empty
        /// `cases`, which is a limit of its own. This is how the Studio reports a rule inside a union of plain and ruled forms.
        case collapsed(Shape)
        case component
        case actionTile(power: Shape, appLaunch: Shape)
        case stateTile(ordinary: Shape, wake: Shape, room: Shape, overview: Shape, camera: Shape)
        case dialControl(ordinary: Shape, bedSideTarget: Shape)
        case boundControl(
            ordinary: Shape,
            climateToggle: Shape,
            climateMenus: Shape
        )
        case stateTileBinding
        /// An authored operand, predicate or `call-service` action, checked by ``ServerUIExpressionParser``.
        case operand, dialOperand, predicate, callService, dialCallService
        /// The text `all`, or a list of one to `maximum` identifiers (`sh.tab-blocks@1`).
        case allOrIdentifiers(Int)
        /// An operand or a condition inside a Data Flow, where `item` and `param` may stand (`sh.pipeline@1`); the flow compiler types them.
        case flowOperand, flowPredicate
        /// A shape of the flow shape language (`sh.pipeline@1`).
        case flowShape
        /// Selects the provider or flow variant of a form's props and reports their exclusivity rules.
        case formProps(provider: Shape, flow: Shape)
        /// An operand or predicate in a form flow, with draft-initial scope when requested.
        case formOperand(initial: Bool), formPredicate
        case formInitialValue, structuredRead, rowPredicate
        /// One of two strict object shapes, selected by the presence of `key`.
        case objectUnion(key: String, present: Shape, absent: Shape)
        case collectionScalar, repeatCollectionAction
    }

    typealias Issue = ServerUICompositionError
    static let id = Shape.identifier
    static let label = Shape.text(80, blank: false)
    /// A route path, alias or link prefix: lower-case and hyphenated, like the authored `path`.
    static let routePath = Shape.pattern("^[a-z][a-z0-9-]{0,79}$", 80)
    static let title = Shape.text(240, blank: false)
    static func fixed(_ value: String) -> Shape { .choice([value]) }
    static func object(_ fields: [String: Shape]) -> Shape { .object(fields) }
    static func array(_ item: Shape, _ maximum: Int, minimum: Int = 0) -> Shape { .array(item, minimum, maximum) }
    static let arguments = Shape.emptyObject("sh.route-arguments@1", 32)
    static let presentArguments = Shape.dictionary(.pattern("^[A-Za-z_][A-Za-z0-9_]{0,31}$", 32), .operand, 16)
    static let modalParameters = Shape.dictionary(.pattern("^[A-Za-z_][A-Za-z0-9_]{0,31}$", 32), object([
        "type": .choice(["string", "number", "boolean", "entity-id", "record", "list"]),
        "shape": .optional(.flowShape), "optional": .optional(.bool), "default": .optional(.json), "sample": .optional(.json),
        "label": .optional(.text(240, blank: false))
    ]), 16)
    static func presentAction(allowReplace: Bool) -> Shape {
        object(["type": fixed("present"), "modalId": id, "arguments": presentArguments,
                "ifPresented": allowReplace ? .choice(["reject", "replace"]) : fixed("reject")])
    }
    static let operand = Shape.operand
    static let predicate = Shape.predicate
    static let callService = Shape.callService
    static let httpID = Shape.pattern("^[a-z][a-z0-9_-]{0,63}$", 64)
    static let httpParams = Shape.dictionary(.pattern("^[a-z][A-Za-z0-9_]{0,63}$", 64), .operand, 16)
    static let httpRef = object(["type": fixed("http-request"), "requestId": httpID, "params": httpParams])
    static let whenUnknown = Shape.choice(ServerUIVisibility.WhenUnknown.allCases.map(\.rawValue))

    static let publication: Shape = {
        object([
            "envelopeVersion": fixed("2.0"), "publisherId": id,
            "revision": .number(1, 9_007_199_254_740_991, integer: true),
            "updatedAt": .text(40, blank: false), "publishedAt": .text(40, blank: false),
            "capabilities": array(.text(160, blank: false), 1_000),
            "assetManifestSha256": .hash, "document": document
        ])
    }()
    static let document: Shape = {
        object([
            "schemaVersion": fixed("2.0"), "id": id, "name": title,
            "theme": object([
                "appearance": fixed("dark"), "tokens": fixed("canonical@1"),
                "typography": fixed("dynamic-type@1"), "background": background
            ]),
            "navigation": navigation,
            "pages": array(surface(modal: false), 256, minimum: 1),
            "modals": array(surface(modal: true), 256),
            "levels": .optional(array(surface(level: true), 256)),
            "dataSources": array(source, 1_000),
            "variables": .emptyObject("sh.local-state@1", 100),
            "localState": .optional(array(localField, 100)),
            "assets": array(asset, 100),
            "liveActivities": array(activityPresentation, 16),
            "bootstrap": .optional(bootstrap),
            "extensions": .optional(extensionPresentation),
            "stateStyles": .optional(stateStyleLibrary),
            "componentLibrary": .optional(array(componentEntry, 100))
        ])
    }()
    static let bootstrap: Shape = {
        object([
            "type": fixed("native-bootstrap@1"),
            "arrivalAnnouncement": title,
            // Never read: the app words its own recovery. Accepted only so a layout published before the field was retired still loads.
            "recovery": .optional(object([
                "loadingTitle": title, "unavailableTitle": title,
                "unavailableMessage": .text(2_000, blank: false), "retryLabel": label
            ])),
            "setup": .array(object([
                "permission": .choice(["notifications", "time-sensitive", "location"]),
                "explanation": .optional(.text(2_000, blank: false))
            ]), 3, 3)
        ])
    }()
    static let activityPresentation: Shape = {
        object([
            "id": id, "jobId": id, "type": fixed("activity-presentation@1"), "title": .text(32, blank: false),
            "glyph": .choice(["fan", "dishwasher", "dryer", "washer", "vacuum", "hot_flash", "generic"]),
            "tint": .choice(["engine", "neutral", "air", "cleaning", "water", "cooling"]),
            "source": fixed("activity-engine@1"), "privacy": fixed("system-sensitive@1"),
            "updates": fixed("engine@1"), "intents": fixed("engine-safe@1")
        ])
    }()
    static let extensionPresentation: Shape = {
        object([
            "type": fixed("native-extensions@1"), "watch": fixed("stub@1"),
            "routes": array(object([
                "id": id, "path": label, "pageId": id, "title": label, "summary": title, "icon": label,
                "tabId": .optional(id),
                "anchors": .optional(array(object(["fragment": id, "modalId": id]), 32)),
                "aliases": .optional(array(routePath, 8)),
                "keywords": .optional(array(.text(40, blank: false), 12)),
                "siri": .optional(.bool),
                "visibleWhen": .optional(predicate)
            ]), 64),
            "linkPrefixes": .optional(array(routePath, 8, minimum: 1)),
            "cameras": array(object([
                "entityId": .text(160, blank: false), "title": label,
                "liveLabel": .text(40, blank: false), "unavailableLabel": label
            ]), 32)
        ])
    }()
    static let symbol: Shape = {
        .variant("type", ["sf-symbol": object([
            "type": fixed("sf-symbol"), "name": .text(80, blank: false),
            "rendering": fixed("canonical"), "unavailable": .choice(["fallback", "reject"])
        ])])
    }()
    static let scheduleEditorShape: Shape = {
        let text = { (limit: Int) in Shape.text(limit, blank: false) }
        let scalar = Shape.scheduleScalar
        let choiceValue = Shape.either(text: text(1_000), object: .number(-Double.greatestFiniteMagnitude, .greatestFiniteMagnitude, integer: false))
        let condition = object(["field": text(64), "equals": .optional(scalar), "notEquals": .optional(scalar)])
        let option = object(["value": choiceValue, "label": text(80), "icon": .optional(symbol)])
        let trail = object(["from": .number(-Double.greatestFiniteMagnitude, .greatestFiniteMagnitude, integer: false),
                            "to": .number(-Double.greatestFiniteMagnitude, .greatestFiniteMagnitude, integer: false),
                            "color": text(64)])
        let common: [String: Shape] = ["key": .pattern(ServerUIScheduleEditor.fieldPattern, 64), "label": text(80),
            "visibleWhen": .optional(condition), "valueWhenHidden": .optional(scalar)]
        let number = Shape.number(-Double.greatestFiniteMagnitude, .greatestFiniteMagnitude, integer: false)
        let field = Shape.variant("kind", [
            "choice": object(common.merging(["kind": fixed("choice"), "style": .optional(.choice(["menu", "grid"])),
                "options": array(option, 16, minimum: 1), "defaultValue": choiceValue])),
            "number": object(common.merging(["kind": fixed("number"), "style": .optional(.choice(["dial", "stepper"])),
                "min": number, "max": number, "step": number, "unit": .optional(.text(16, blank: true)),
                "color": .optional(.text(64, blank: true)), "trails": .optional(array(trail, 6, minimum: 1)), "defaultValue": number])),
            "boolean": object(common.merging(["kind": fixed("boolean"), "icon": .optional(symbol), "defaultValue": .bool])),
            "text": object(common.merging(["kind": fixed("text"), "placeholder": .optional(.text(80, blank: true)),
                "maxLength": .optional(.number(1, 200, integer: true)), "defaultValue": .text(200, blank: true)]))
        ])
        return object([
            "storage": .optional(.choice(["ha-schedule", "json"])), "scheduleId": .optional(text(120)), "scheduleEntityId": .optional(.pattern(ServerUIScheduleEditor.schedulePattern, 1_000)),
            "enabledEntityId": .optional(.pattern(ServerUIScheduleEditor.entityPattern, 1_000)),
            "autoEnableBlockedByEntityId": .optional(.pattern(ServerUIScheduleEditor.entityPattern, 1_000)),
            "json": .optional(object(["value": .structuredRead, "format": .optional(.choice(["object", "string"])),
                "saveAction": .variant("type", ["call-service": callService, "http-request": object(["type": fixed("http-request"), "requestId": httpID,
                    "params": .optional(httpParams), "body": .optional(operand)])])])),
            "timeMode": .optional(.choice(["range", "point", "none"])), "overlap": .optional(.choice(["reject", "allow"])),
            "grouping": .optional(.choice(["rules", "weekday"])), "entryNames": .optional(.bool),
            "entryEnabled": .optional(object(["label": text(80), "defaultValue": .bool])),
            "copyToDays": .optional(object(["label": text(80), "existing": .choice(["keep", "replace"])])),
            "maxEntries": .optional(.rangedNumber(1, 100, integer: true)), "maxEntriesPerDay": .optional(.rangedNumber(1, 24, integer: true)),
            ServerUIScheduleEditor.legacyBlockerKey: .optional(.pattern(ServerUIScheduleEditor.entityPattern, 1_000)), "itemIcon": .optional(symbol),
            "labels": object(["add": text(80), "empty": text(240), "loading": text(120), "readOnly": text(240),
                "activeSuffix": text(60), "newTitle": text(80), "editTitle": text(80), "deleteConfirm": text(80), "nameLabel": text(60),
                "copyToDays": .optional(text(80)), "copyConfirm": .optional(text(80)), "overlapError": .optional(text(80)),
                "nameRequiredError": .optional(text(80)), "daysRequiredError": .optional(text(80)), "staleError": .optional(text(80))]),
            "defaults": object(["label": text(40), "days": array(.choice(ServerUIScheduleEditor.weekdays), 7, minimum: 1),
                "start": .optional(.pattern(ServerUIScheduleEditor.timePattern, 5)), "end": .optional(.pattern(ServerUIScheduleEditor.timePattern, 5)),
                "time": .optional(.pattern(ServerUIScheduleEditor.timePattern, 5))]),
            "fields": array(field, 16), "summary": array(object(["when": .optional(condition), "template": text(160)]), 8)
        ])
    }()
    static let space: Shape = {
        .variant("type", [
            "token": object(["type": fixed("token"), "name": .choice(["zero", "xs", "s", "m", "l", "xl", "section-header"])]),
            "points": object(["type": fixed("points"), "value": .number(0, 64, integer: false)])
        ])
    }()
    static let width: Shape = {
        .variant("type", [
            "unbounded": object(["type": fixed("unbounded")]),
            "points": object(["type": fixed("points"), "value": .number(320, 1_600, integer: false)])
        ])
    }()
    static let insets: Shape = object(["top": space, "leading": space, "bottom": space, "trailing": space])
    static let background: Shape = {
        .variant("type", [
            "solid": object(["type": fixed("solid"), "token": fixed("shell-base@1")]),
            "downloaded": object([
                "type": fixed("downloaded"), "assetId": id, "recipe": fixed("house-r3@1"),
                "blur": .variant("type", [
                    "fixed": object(["type": fixed("fixed"), "percent": .number(0, 100, integer: true)]),
                    "preference": object(["type": fixed("preference"), "key": fixed("backdrop-blur"),
                                          "initialPercent": .number(0, 100, integer: true)])
                ]),
                "scrim": .variant("type", [
                    "canonical@1": object(["type": fixed("canonical@1")]),
                    "gradient": object([
                        "type": fixed("gradient"), "increasedContrastBoost": .number(0, 0.1, integer: false),
                        "stops": array(object(["location": .number(0, 1, integer: false),
                                               "opacity": .number(0, 0.9, integer: false)]), 8, minimum: 2)
                    ])
                ]),
                "motion": fixed("stationary@1"), "reducedTransparency": fixed("canonical-base@1")
            ])
        ])
    }()
    static let navigation: Shape = {
        object([
            "initialPageId": id, "initialTabId": .nullableID, "initialArguments": arguments,
            "tabs": array(object(["id": id, "label": label, "icon": symbol, "pageId": id, "arguments": arguments,
                                  "visibleWhen": .optional(predicate), "whenUnknown": .optional(whenUnknown), "badge": .optional(badge)]), 8),
            "policy": object([
                "type": fixed("canonical-shell@1"), "tabSwitch": fixed("preserve-cut@1"),
                "reselect": fixed("pop-root-then-scroll@1"), "stackMotion": fixed("canonical-stack@1"),
                "restoration": fixed("scene@1"), "selectionWhileModal": fixed("reject")
            ]),
            "chrome": object(["groups": groups]),
            "tabsVisibility": .optional(.choice(["always", "root-only"]))
        ])
    }()
    static let groups: Shape = {
        array(object([
            "id": id, "placement": .choice(["leading", "trailing"]),
            "horizontal": .choice(["separate-circles@1", "shared@1"]),
            "vertical": .choice(["shared@1", "separate@1"]),
            "items": array(chromeItem, 12)
        ]), 3)
    }()
    static let chromeItem: Shape = {
        .variant("type", [
            "shell-menu": object([
                "id": id, "type": fixed("shell-menu"), "label": label, "icon": symbol,
                "visibility": fixed("root-when-menu-available")
            ]),
            "button": object([
                "id": id, "type": fixed("button"), "label": label, "menuLabel": label, "icon": symbol,
                "visibility": .choice(["always", "root-only"]), "priority": .choice(["required", "normal", "low"]),
                "rail": .choice(["eligible", "horizontal-only"]),
                "badge": .variant("type", ["none": object(["type": fixed("none")]),
                                          "count": .unsupported("sh.profile-count@1"),
                                          "value": object(["type": fixed("value"), "value": operand])]),
                "action": ruledAction
            ]),
            "shell-header": object([
                "id": id, "type": fixed("shell-header"), "visibility": .choice(["always", "root-only"]),
                "quickLinksAction": action, "profileAction": action
            ]),
            "profile": .unsupported(nil), "connection-status": .unsupported(nil)
        ])
    }()
    static let toolbar: Shape = {
        .variant("type", [
            "inherit": object(["type": fixed("inherit")]),
            "replace": object(["type": fixed("replace"), "groups": groups])
        ])
    }()
    static let body: Shape = { body(page: false) }()
    /// A page's column carries the `foldSides` switch (`sh.fold-sides@1`); a sheet's and a level's does not.
    static let pageBody: Shape = { body(page: true) }()
    /// Only a sheet root can replace its host ground with a scene (`sh.surface-ground@1`).
    static let modalBody: Shape = { body(page: false, modal: true) }()
    private static func body(page: Bool, modal: Bool = false) -> Shape {
        var fields: [String: Shape] = [
            "type": fixed("column"), "padding": insets, "spacing": space, "maxWidth": width,
            "scroll": fixed("content-fit@1"), "chrome": fixed("canonical-page@1"), "ground": .collapsed(fixed("host"))
        ]
        if page { fields["foldSides"] = .optional(.choice(["auto"])) }
        if modal {
            fields["ground"] = .either(text: fixed("host"), object: .variant("type", [
                "scene": object(["type": fixed("scene"), "preset": fixed("weather-atmosphere@1"), "sourceId": id])
            ]))
        }
        return object(fields)
    }
    /// A surface's shape: a page by default, a modal with `modal`, a level of a sheet with `level` (no route style, no presentation, no page-only fields).
    static func surface(modal: Bool = false, level: Bool = false) -> Shape {
        var fields: [String: Shape] = [
            "id": id, "title": title, "icon": symbol, "parameters": modal ? modalParameters : arguments,
            "layout": modal ? modalBody : level ? body : pageBody, "toolbar": toolbar, "components": array(.component, 100),
            "titleSourceId": .optional(id)
        ]
        if modal {
            fields["presentation"] = sheet
        } else if !level {
            fields["hides"] = .optional(object(["tabs": .optional(.bool), "items": .optional(array(id, 32))]))
            fields["wideOpen"] = .optional(.choice(["automatic", "full", "beside"]))
            fields["navigation"] = .variant("type", [
                "stack": object(["type": fixed("stack")]),
                "navigation-columns": object(["type": fixed("navigation-columns"), "placeholder": title, "standalone": .bool, "onDemand": .optional(.bool)])
            ])
        }
        return object(fields)
    }
    static let sheet: Shape = {
        .variant("type", [
            "sheet": object([
                "type": fixed("sheet"), "width": .choice(["form", "page"]),
                "adaptive": .optional(.bool), "fullScreen": .optional(.bool),
                "reveal": .optional(.choice(["grouped"])),
                "weatherModeScope": .optional(.choice(["presentation"])),
                "subtitle": .optional(textValue(.text(240, blank: true))),
                "height": .variant("type", [
                    "full": object(["type": fixed("full")]),
                    "fitted": object([
                        "type": fixed("fitted"), "follows": .choice(["root", "top-page"]),
                        "firstOpen": fixed("canonical@1")
                    ])
                ]),
                "appearance": .choice(["system", "dark"]), "placement": fixed("canonical-sheet@1"),
                "grabber": fixed("canonical"), "navigation": fixed("local-stack@1"),
                "close": .variant("type", [
                    "close": object([
                        "type": fixed("close"), "visibility": .choice(["root-only", "all-depths"]),
                        "placement": fixed("trailing"), "rail": .choice(["automatic", "keep-horizontal-when-allowed"]),
                        "guard": .variant("type", [
                            "none": object(["type": fixed("none")]), "draft": .unsupported("sh.forms@1")
                        ])
                    ]),
                    "form-actions": .unsupported("sh.forms@1")
                ])
            ]),
            "fullscreen": .unsupported("sh.fullscreen@1")
        ])
    }()

    // MARK: - Values, source descriptors and actions

    static func value(literal: Shape) -> Shape { value(literal: literal, fallback: nil) }

    /// A text slot (`sh.rules@1`): a literal, a read or an `expr` operand, the last two with the text to draw while unavailable.
    static func textValue(_ literal: Shape) -> Shape { value(literal: literal, fallback: literal) }

    private static func value(literal: Shape, fallback: Shape?) -> Shape {
        var read: [String: Shape] = [
            "type": fixed("read"), "from": .variant("type", [
                "source": object([
                    "type": fixed("source"), "sourceId": id, "path": array(.text(160, blank: false), 8, minimum: 1)
                ]),
                "local-state": object(["type": fixed("local-state"), "stateId": id])
            ]),
            "as": .choice(["string", "number", "boolean", "entity-id", "list"]), "missing": fixed("unavailable")
        ]
        var variants: [String: Shape] = ["literal": object(["type": fixed("literal"), "value": literal])]
        if let fallback {
            // `whenUnavailable` is a text slot's policy (`sh.text-keep@1`); a literal has no unavailable state, so it stays a closed object.
            let policy = Shape.optional(.choice(ServerUIUnavailablePolicy.allCases.map(\.rawValue)))
            read["fallback"] = .optional(fallback)
            read["whenUnavailable"] = policy
            variants["expr"] = object(["type": fixed("expr"), "value": operand, "fallback": .optional(fallback), "whenUnavailable": policy])
        }
        variants["read"] = object(read)
        variants["present-arg"] = object(["type": fixed("present-arg"), "name": .pattern("^[A-Za-z_][A-Za-z0-9_]{0,31}$", 32),
                                           "path": .optional(array(.text(64, blank: false), 8))])
        return .variant("type", variants)
    }
    static let source: Shape = {
        .variant("kind", [
            "ha-entity": object(["id": id, "kind": fixed("ha-entity"), "entityId": value(literal: .text(160, blank: false))]),
            "model": .variant("model", [
                "home-status@1": homeStatusSource,
                "home-weather@1": homeWeatherSource,
                "home-light@1": homeLightSource,
                "climate@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("climate@1"), "inputs": climateInputs
                ]),
                "bathroom-fan@1": roomDeviceSource("bathroom-fan@1"),
                "grill@1": roomDeviceSource("grill@1"),
                "bedroom-provider@1": bedroomSource,
                "media-remote-config@1": deviceProviderSource("media-remote-config@1"),
                "bedroom-config@1": deviceProviderSource("bedroom-config@1"),
                "custom-lights@1": deviceProviderSource("custom-lights@1"),
                "sprinkler-controller@1": deviceProviderSource("sprinkler-controller@1"),
                "media-remote@1": remoteSource,
                "vacuum@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("vacuum@1"), "inputs": vacuumDescriptor
                ]),
                "camera-stream@1": cameraSource,
                "app-state@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("app-state@1"),
                    "inputs": object(["topic": .choice(ServerUIAppState.Topic.allCases.map(\.rawValue))])
                ]),
                "power-toggle@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("power-toggle@1"),
                    "inputs": object(["entityId": value(literal: .text(160, blank: false))])
                ]),
                "household-away-status@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("household-away-status@1"),
                    "inputs": object(["entityId": literalEntity])
                ]),
                "sprinkler-state@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("sprinkler-state@1"),
                    "inputs": object([
                        "title": title, "lowBatteryPercent": .number(0, 100, integer: false),
                        "stateEntityId": literalEntity, "modeEntityId": literalEntity,
                        "batteryEntityId": literalEntity, "faultEntityId": literalEntity,
                        "nextWateringEntityId": literalEntity, "hubConnectedEntityId": literalEntity,
                        "rainDelayEntityId": literalEntity, "smartWateringEntityId": literalEntity,
                        "zones": array(object([
                            "valveEntityId": literalEntity, "programEntityId": literalEntity,
                            "historyEntityId": literalEntity
                        ]), 32, minimum: 1)
                    ])
                ]),
                "profile-account@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("profile-account@1")
                ]),
                "settings-provider@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("settings-provider@1"),
                    "inputs": object(["providerId": id,
                                      "domain": .choice(ServerUISettingsSource.Domain.allCases.map(\.rawValue))])
                ]),
                "inventory-summary@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("inventory-summary@1"),
                    "inputs": object([
                        "totalEntityId": literalEntity, "expiringEntityId": .optional(literalEntity),
                        "spaceEntityIds": array(literalEntity, 64, minimum: 1),
                        "expiringLocation": .optional(.text(80, blank: false))
                    ]),
                    "labels": object([
                        "singular": label, "plural": label, "expiringSuffix": label,
                        "separator": .text(80, blank: true), "loadingText": title, "unavailableText": title
                    ])
                ]),
                "todo-counts@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("todo-counts@1"),
                    "inputs": object(["lists": array(object(["entityId": literalEntity, "overdue": .bool]), 64, minimum: 1)]),
                    "labels": object([
                        "openSuffix": label, "overdueSuffix": label, "separator": .text(80, blank: true),
                        "zeroText": title, "loadingText": title, "unavailableText": title
                    ])
                ]),
                "room-navigation@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("room-navigation@1"),
                    "ranking": .choice(["configured", "visits-descending-configured-ties@1"]),
                    "visitScriptEntityId": .optional(literalEntity),
                    "items": array(object([
                        "id": id, "title": title, "icon": symbol, "fill": solidFill,
                        "counterEntityId": .optional(literalEntity), "visibility": .optional(roomVisibility),
                        "visitKey": .optional(.text(80, blank: false)), "action": navigationAction,
                        "bodyHint": title
                    ]), 64)
                ]),
                "inventory-list@1": object([
                    "id": id, "kind": fixed("model"), "model": fixed("inventory-list@1"),
                    "inputs": object(["space": .choice(["all-food", "pantry", "fridge", "freezer", "spice-rack", "cabinet"])])
                ]),
                "todo-collection@1": todoCollectionSource,
                "pipeline@1": pipelineSource
            ])
        ])
    }()
    static let todoCollectionSource: Shape = {
        object([
            "id": id, "kind": fixed("model"), "model": fixed("todo-collection@1"),
            "inputs": object([
                "title": title,
                "lists": array(object([
                    "title": label, "entityId": literalEntity, "completionScript": .optional(literalEntity),
                    "hideCompleted": .bool, "hideWhenNoOpenItems": .bool,
                    "visibleWhen": .optional(predicate), "whenUnknown": .optional(whenUnknown)
                ]), 32, minimum: 1),
                "addAction": .variant("type", [
                    "task": object(["type": fixed("task"), "defaultAssignee": .text(160, blank: true)]),
                    "grocery": object(["type": fixed("grocery"), "entityId": literalEntity]),
                    "admin": object(["type": fixed("admin"), "entityId": literalEntity])
                ]),
                "hideListHeaders": .bool, "hiddenByVacation": .bool,
                "empty": object(["title": title, "description": .text(2000, blank: true)]),
                "personalization": .optional(object([
                    "residentId": id, "ownTitle": title, "otherTitle": title,
                    "ownEmptyDescription": .optional(.text(2000, blank: true))
                ]))
            ])
        ])
    }()
    static let literalEntity: Shape = {
        object(["type": fixed("literal"), "value": .text(160, blank: false)])
    }()
    static let roomVisibility: Shape = {
        object(["sourceId": id, "states": array(.text(160, blank: false), 32, minimum: 1)])
    }()
    static let roomCardProps: Shape = {
        object([
            "kind": .choice(RoomCardKind.allCases.map(\.rawValue)), "showState": .bool,
            "subtitleSourceIds": array(id, 16),
            "activeStates": array(.text(160, blank: false), 32),
            "disabledStates": array(.text(160, blank: false), 32),
            "stateLabels": array(object(["state": .text(160, blank: false), "label": title]), 64),
            "visibility": .optional(roomVisibility),
            "alternate": .optional(object(["when": roomVisibility, "sourceId": id, "showState": .bool,
                                           "subtitleSourceIds": array(id, 16)])),
            "personalization": .optional(object(["residentId": id, "ownTitle": title, "otherTitle": title])),
            "stateColors": .optional(array(object(["state": .text(160, blank: false), "fill": solidSlot]), 32)),
            "action": .optional(navigationAction), "power": .optional(roomPowerAction)
        ])
    }()
    static let cameraSource: Shape = {
        object([
            "id": id, "kind": fixed("model"), "model": fixed("camera-stream@1"),
            "inputs": object([
                "entityId": literalEntity, "snapshotEntityId": literalEntity,
                "rtcStreamId": .text(160, blank: false), "aspectRatio": .number(0.25, 8, integer: false),
                "recording": .variant("type", [
                    "disabled": object(["type": fixed("disabled")]),
                    "script": object(["type": fixed("script"), "stateEntityId": literalEntity, "scriptEntityId": literalEntity])
                ])
            ]),
            "labels": object(Dictionary(uniqueKeysWithValues: [
                "loading", "unavailable", "hidden", "connecting", "live", "delayed", "snapshot", "retry",
                "recordFailed", "photosTitle", "photosMessage", "settings", "cancel"
            ].map { ($0, title) }))
        ])
    }()
    static let cameraControl: Shape = {
        object([
            "intent": .choice(["snapshot", "sound", "record"]), "title": title, "activeTitle": title,
            "busyTitle": title, "failureTitle": title, "icon": symbol, "activeIcon": symbol,
            "failureIcon": symbol, "tint": .choice(["action", "danger"])
        ])
    }()
    static let solidFill: Shape = {
        object(["type": fixed("solid-rgb"), "red": .number(0, 255, integer: true),
                "green": .number(0, 255, integer: true), "blue": .number(0, 255, integer: true)])
    }()
    static let standardFill = object(["type": fixed("standard")])
    /// A colour that differs by appearance (`sh.solid-appearance@1`): an exact colour for each of light and dark, both required. A member is a
    /// `solid-rgb`, so a standard member or a nested pair is refused at the member's first missing channel.
    static let solidAppearance: Shape = {
        object(["type": fixed("solid-appearance"), "light": solidFill, "dark": solidFill])
    }()
    /// An exact colour a slot may hold: one colour, or one for each appearance.
    static let exactSolid: Shape = .variant("type", ["solid-rgb": solidFill, "solid-appearance": solidAppearance])

    // MARK: Rules (`sh.rules@1`, `sh.enabled-when@1`)

    /// A rule's value: the first case whose condition holds gives `then`, else `otherwise`. Cases hold exact looks.
    static func conditional(_ then: Shape) -> Shape {
        object(["type": fixed("conditional"), "cases": array(object(["when": predicate, "then": then]), 16, minimum: 1),
                "otherwise": then])
    }
    /// A color named by an entity's text; the fallback is required.
    static func boundColor(_ fallback: Shape) -> Shape {
        object(["type": fixed("bound-color"), "value": operand, "fallback": fallback])
    }
    /// A fill that may follow a rule or an entity's color: standard or exact, a `conditional`, or a `bound-color`.
    static let fillSlot: Shape = {
        let both = Shape.variant("type", ["standard": standardFill, "solid-rgb": solidFill, "solid-appearance": solidAppearance])
        return .variant("type", ["standard": standardFill, "solid-rgb": solidFill, "solid-appearance": solidAppearance,
                                 "conditional": conditional(both), "bound-color": boundColor(both)])
    }()
    /// The same for a slot with no standard look: an exact color, a `conditional` of exact colors, or a `bound-color` with an exact fallback.
    static let solidSlot: Shape = {
        .variant("type", ["solid-rgb": solidFill, "solid-appearance": solidAppearance,
                          "conditional": conditional(exactSolid), "bound-color": boundColor(exactSolid)])
    }()
    /// A symbol that may follow a rule or an entity's text: exact, a `conditional`, or a `bound-symbol` with a fallback symbol.
    static let symbolSlot: Shape = {
        .variant("type", ["sf-symbol": symbol, "conditional": conditional(symbol),
                          "bound-symbol": object(["type": fixed("bound-symbol"), "value": operand, "fallback": symbol])])
    }()
    /// A readout tone: one word, or a rule whose cases each hold one.
    static let toneSlot: Shape = {
        let tone = Shape.choice(["neutral", "ok", "active", "warning", "danger", "unavailable"])
        return .either(text: tone, object: .collapsed(conditional(tone)))
    }()
    /// `enabledWhen`: a condition and what to do while it cannot be answered. Both are required.
    static let enabledWhen: Shape = {
        object(["condition": predicate, "whenUnknown": .choice(ServerUIEnabledUnknown.allCases.map(\.rawValue))])
    }()
    static let push: Shape = {
        object(["type": fixed("push"), "pageId": id, "arguments": arguments,
                "origin": fixed("sender"), "duplicate": fixed("reuse-nearest")])
    }()
    static let confirmation: Shape = {
        .variant("type", [
            "policy": object(["type": fixed("policy")]),
            "additional": object([
                "type": fixed("additional"), "style": .choice(["alert", "dialog"]), "title": title,
                "message": .optional(.text(2_000, blank: true)), "confirmLabel": title,
                "cancelLabel": fixed("Cancel"), "destructive": .bool, "when": .optional(predicate)
            ])
        ])
    }()
    static let action: Shape = {
        action(allowing: nil)
    }()
    /// A power toggle on a data source.
    static let domainAction: Shape = {
        object(["type": fixed("domain"), "sourceId": id, "intent": fixed("power.toggle"),
                "feedback": fixed("policy"), "confirmation": confirmation])
    }()
    static let roomPowerAction: Shape = {
        object(["type": fixed("domain"), "sourceId": id, "intent": fixed("power.toggle"),
                "feedback": fixed("policy"), "confirmation": confirmation, "icon": .optional(symbol)])
    }()
    static let navigationAction: Shape = {
        action(allowing: ["push", "select-tab", "present", "dismiss-then-push", "set-local"])
    }()
    /// The actions an action slot allows; `ruled` also allows the action chosen by rule (`sh.action-rules@1`).
    private static func action(allowing allowed: Set<String>?, ruled: Bool = false) -> Shape {
        let variants: [String: Shape] = [
            "push": push,
            "select-tab": object(["type": fixed("select-tab"), "tabId": id]),
            "present": presentAction(allowReplace: true),
            "back": object(["type": fixed("back")]),
            "dismiss": object(["type": fixed("dismiss"), "scope": fixed("current-modal")]),
            "dismiss-then-push": object(["type": fixed("dismiss-then-push"), "destination": push]),
            "domain": domainAction,
            "set-local": object(["type": fixed("set-local"), "stateId": id, "value": localValue]),
            "call-service": .callService,
            "sequence": .json,
            "http-request": object(["type": fixed("http-request"), "requestId": httpID, "params": httpParams,
                "body": .optional(.operand), "confirmation": .optional(confirmation), "feedback": .optional(fixed("policy")),
                "refresh": .optional(array(id, 8))])
        ]
        let plain = variants.filter { allowed?.contains($0.key) ?? true }
        guard ruled else { return .variant("type", plain) }
        // One level: a case holds a plain action, never another rule; `otherwise` may also be `none`.
        let choice = Shape.variant("type", plain.merging(["none": object(["type": fixed("none")])]))
        let rule = object(["type": fixed("conditional"),
                           "cases": array(object(["when": predicate, "then": .variant("type", plain)]), 16, minimum: 1),
                           "otherwise": choice])
        return .variant("type", plain.merging(["conditional": .collapsed(rule)]))
    }
    /// Any action, or any action chosen by rule.
    static let ruledAction: Shape = { action(allowing: nil, ruled: true) }()
    /// A navigation tile's action: any action (the compiler keeps it to navigation), or one chosen by rule.
    static let ruledNavigationAction: Shape = ruledAction
    static let component: Shape = {
        let base: [String: Shape] = [
            "id": id, "title": title, "layout": layoutSpan,
            "visibleWhen": .optional(predicate), "whenUnknown": .optional(whenUnknown)
        ]
        func node(_ type: String, _ extra: [String: Shape]) -> Shape {
            object(base.merging(["type": fixed(type)]).merging(extra))
        }
        return .variant("type", shellNodes(base: base).merging([
            "remote-image": node("remote-image", ["props": object([
                "image": httpRef, "aspect": .choice(["1:1", "4:3", "3:2", "16:9", "card"]),
                "fit": .choice(["cover", "contain"]), "corner": .choice(["none", "card"]), "placeholderSymbol": .text(80, blank: false)]),
                "a11y": .variant("element", ["hidden": object(["element": fixed("hidden")]),
                    "image": object(["element": fixed("image"), "label": textValue(.text(240, blank: false))])]),
                "action": .optional(ruledAction)]),
            "component-ref": componentRef,
            "schedule-editor": node("schedule-editor", ["props": .scheduleEditor]),
            "status-chip": node("status-chip", ["props": object(statusProps), "action": .optional(ruledHomeNavigationAction), "badge": .optional(badge)]),
            "status-rail": node("status-rail", ["props": object([:]), "children": array(.component, 20)]),
            "room-overview-tile": node("room-overview-tile", [
                "props": object(statusProps.merging(["powerSourceId": .optional(id), "words": .optional(stateWords)])),
                "action": .optional(ruledHomeNavigationAction), "badge": .optional(badge)
            ]),
            "weather-panel": node("weather-panel", ["props": weatherProps, "action": .optional(homeNavigationAction)]),
            "climate-control": node("climate-control", ["props": climateProps, "action": .optional(homeNavigationAction)]),
            "dial-control": .dialControl(
                ordinary: dialControlNode(base, title: "dial-control"),
                bedSideTarget: dialBedSideTargetNode(base)),
            "room-device-control": roomDeviceControl,
            "inline-alert": climateAwayAlertNode(base),
            "remote-control": node("remote-control", [
                "binding": object(["sourceId": id]), "props": remoteControl, "feedback": remoteFeedback
            ]),
            "vacuum-control": node("vacuum-control", [
                "props": object(["sourceId": id, "primitive": vacuumPrimitive])
            ]),
            "camera-tile": node("camera-tile", [
                "props": object(["sourceId": id, "openHint": title]), "action": action
            ]),
            "camera-video": node("camera-video", ["props": object(["sourceId": id])]),
            "camera-controls": node("camera-controls", [
                "props": object(["sourceId": id, "controls": array(cameraControl, 3, minimum: 1)])
            ]),
            "camera-viewer": node("camera-viewer", [
                "props": object(["sourceId": id, "controls": array(cameraControl, 3, minimum: 1)])
            ]),
            "video": node("video", [
                "binding": object(["sourceId": id, "projection": fixed("camera-live@1")]),
                "props": object(["controls": .optional(array(cameraControl, 3, minimum: 1))])
            ]),
            "text": node("text", [
                "props": object([
                    "value": textValue(.text(16_384, blank: true)),
                    "style": .choice(ServerUICompositionDocument.TextStyle.allCases.map(\.rawValue)),
                    "unavailableText": .text(16_384, blank: false)
                ].merging(textLookFields(adaptiveTicker: true, ruled: true)) { _, rhs in rhs })
            ]),
            "account-header": node("account-header", [
                "binding": object(["sourceId": id, "projection": fixed("profile-account@1")]),
                "props": object([
                    "fallbackName": title, "loadingText": title, "unavailableText": title
                ])
            ]),
            "settings-control": node("settings-control", [
                "icon": symbol,
                "props": object([
                    "sourceId": id, "kind": .choice(ServerUISettingsControl.Kind.allCases.map(\.rawValue)),
                    "item": .text(160, blank: true), "subtitle": .text(2_000, blank: true),
                    "destination": .optional(navigationAction)
                ])
            ]),
            "settings-link": node("settings-link", [
                "icon": symbol,
                "props": object([
                    "subtitle": .text(2_000, blank: true),
                    "hint": .optional(.text(240, blank: false)),
                    "showsChevron": .bool
                ]),
                "action": action
            ]),
            "tile-grid": node("tile-grid", [
                "binding": .optional(object(["sourceId": id, "projection": fixed("navigation-items@1")])),
                "props": object([
                    "minimum": .choice(["tile@1", "tile-dynamic-type@1", "section-wide@1"]), "maxColumns": .number(1, 4, integer: true),
                    "spacing": space, "equalRowHeights": .bool, "shortRow": .choice(["share", "leading"]),
                    "fold": .choice(["page", "container"]), "minimumColumns": .optional(.number(2, 4, integer: true)), "groups": .optional(gridGroups)
                ]),
                "children": array(.component, 100)
            ]),
            "info-box": node("info-box", [
                "props": object(["message": textValue(.text(2_000, blank: true)), "tone": .choice(["neutral", "success"]),
                                 "unavailableText": label])
            ]),
            "status-pill": node("status-pill", [
                "icon": symbol, "props": object([
                    "value": textValue(.text(2_000, blank: true)), "detail": textValue(.text(2_000, blank: true)),
                    "tone": toneSlot, "unavailableText": label
                ])
            ]),
            "paged-row": node("paged-row", [
                "props": object(["perPage": .number(1, 8, integer: true), "pageLabel": label, "showsIndicator": .bool]),
                "children": array(.component, 100)
            ]),
            "navigation-tile": node("navigation-tile", [
                "icon": symbol, "props": object([
                    "family": .choice(["neutral", "lights", "groceries", "chore-resident-1", "chore-resident-2", "chore-unassigned", "chore-home"]),
                    "selected": .choice(["navigation-path", "none"]), "titleProviderId": .optional(id),
                    "subtitle": textValue(.text(2_000, blank: true)),
                    "roomVisibility": .optional(roomVisibility),
                    "presentation": .optional(object([
                        "layout": .choice(["standard", "anchored-bottom"]),
                        "titleLines": .number(0, 2, integer: true),
                        "fill": fillSlot,
                        "bodyHint": .optional(.text(240, blank: false))
                    ]))
                ]),
                "action": ruledNavigationAction, "badge": .optional(badge)
            ]),
            "bootstrap-message": node("bootstrap-message", [
                "icon": symbol, "props": object(["message": .text(2_000, blank: true)])
            ]),
            "notification-permission-banner": node("notification-permission-banner", [
                "props": object(["message": .text(2_000, blank: false), "enableLabel": label, "dismissLabel": label])
            ]),
            "state-tile": .stateTile(
                ordinary: node("state-tile", ["icon": symbol, "props": tileParts, "binding": .stateTileBinding,
                                              "enabledWhen": .optional(enabledWhen)].merging(stateTileFields)),
                wake: node("state-tile", [
                    "icon": symbol, "binding": wakeFaceBinding, "action": navigationAction,
                    "props": object(["providerFeedback": object(["label": title, "unavailableText": title])])
                ]),
                room: node("state-tile", [
                    "icon": symbol, "badge": .optional(badge),
                    "binding": object(["sourceId": id, "projection": fixed("room-state@1")]),
                    "props": object(["roomFace": roomCardProps])
                ]),
                overview: node("state-tile", [
                    "badge": .optional(badge),
                    "binding": object(["sourceId": id, "projection": fixed("status-overview@1")]),
                    "props": object([
                        "overviewFace": object(statusProps.filter { $0.key != "sourceId" }.merging([
                            "powerSourceId": .optional(id),
                            "action": .optional(ruledHomeNavigationAction)
                        ])),
                        "words": .optional(stateWords)
                    ])
                ]),
                camera: node("state-tile", [
                    "binding": object(["sourceId": id, "projection": fixed("camera-preview@1")]),
                    "props": object(["openHint": title]),
                    "action": presentAction(allowReplace: false)
                ])),
            "action-tile": .actionTile(
                power: node("action-tile", [
                    "icon": symbol, "binding": object(["sourceId": id, "projection": fixed("power-tile@1")]),
                    "props": object([
                        "family": .choice(["neutral", "lights"]), "bodyActionId": fixed("power"),
                        "actionOrder": .array(fixed("power"), 1, 1), "stateText": fixed("provider"), "feedback": fixed("policy"),
                        "powerLabels": .optional(object(["on": title, "off": title]))
                    ]),
                    "action": domainAction
                ]),
                appLaunch: node("action-tile", [
                    "icon": symbol, "binding": object(["sourceId": id, "projection": fixed("app-launch@1")]),
                    "props": object(["appFace": object(appFaceFields)]), "feedback": remoteFeedback
                ])),
            "room-card": node("room-card", [
                "icon": symbol, "binding": object(["sourceId": id, "projection": fixed("room-state@1")]),
                "props": roomCardProps
            ]),
            "room-chip": node("room-chip", [
                "icon": symbol, "binding": object(["sourceId": id, "projection": fixed("room-state@1")]),
                "props": roomCardProps
            ]),
            "room-navigation-grid": node("room-navigation-grid", [
                "binding": object(["sourceId": id, "projection": fixed("room-navigation@1")]),
                "props": object([:])
            ]),
            "room-section": node("room-section", [
                "props": object([
                    "arrangement": .choice(["grid", "lead-row", "two-column-fill"]),
                    "leadJoinsAtRegularWidth": .bool, "visibility": .optional(roomVisibility)
                ]),
                "children": array(.component, 100)
            ]),
            "room-app-launch": .unsupported("sh.room-app-launch@1"),
            "bedroom-control": node("bedroom-control", ["props": bedroomControl]),
            "custom-light-control": deviceControlNode(base: base, domain: .lights),
            "sprinkler-control": deviceControlNode(base: base, domain: .sprinkler),
            "section-sides": .unsupported("sh.section-sides@1"),
            "content-panes": .unsupported("sh.content-panes@1"),
            // The profile's count of things, a node with an id. The `count` operand (`sh.count@1`) is an expression with `of`, not a node.
            "count": .unsupportedNode("sh.profile-count@1")
        ]).merging(styleNodes(base: base)) { _, rhs in rhs }.merging(repeatNodes(base: base)) { _, rhs in rhs }.merging(chartNodes(base: base)) { _, rhs in rhs }.merging(dialNodes(base: base)) { _, rhs in rhs })
    }()
    static let asset: Shape = {
        object([
            "id": id, "role": .choice(["backdrop", "content-image"]),
            "source": .variant("type", [
                "publisher": object(["type": fixed("publisher"), "path": .text(100, blank: false)]),
                "public-https": .unsupported("sh.public-assets@1")
            ]),
            "sha256": .hash, "mimeType": .choice(["image/png", "image/jpeg"]),
            "byteLength": .number(1, 8_388_608, integer: true),
            "pixelWidth": .number(1, 8_192, integer: true), "pixelHeight": .number(1, 8_192, integer: true)
        ])
    }()

    // MARK: - Exhaustive shape diagnostics

    static func validate(_ value: JSONValue) throws -> [Issue] {
        var issues: [Issue] = []
        var unsupported: [Issue] = []
        walk(value, shape: publication, pointer: "", issues: &issues, unsupported: &unsupported)
        if let first = first(issues) { throw first }
        return unsupported
    }
    /// Every structural issue `value` has against one `shape`; empty when it conforms.
    static func issues(of value: JSONValue, against shape: Shape, at pointer: String = "") -> [Issue] {
        var issues: [Issue] = []
        var unsupported: [Issue] = []
        walk(value, shape: shape, pointer: pointer, issues: &issues, unsupported: &unsupported)
        return issues
    }
    static func first(_ issues: [Issue]) -> Issue? {
        issues.sorted {
            if $0.pointer == $1.pointer { return $0.code.rawValue < $1.code.rawValue }
            return $0.pointer < $1.pointer
        }.first
    }
    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) == text.startIndex..<text.endIndex
    }
    static func validID(_ value: String) -> Bool {
        !ServerUICompositionJSON.reserved.contains(value) && matches(value, "^[A-Za-z0-9][A-Za-z0-9_.-]{0,79}$")
    }

    private typealias Visit = (value: JSONValue, shape: Shape, pointer: String)

    private static func walk(_ value: JSONValue, shape: Shape, pointer: String,
                             issues: inout [Issue], unsupported: inout [Issue]) {
        // A component layer traverses several shape layers. Keep that traversal off the thread stack.
        var pending: [Visit] = [(value, shape, pointer)]
        while let (value, shape, pointer) = pending.popLast() {
            check(value, shape: shape, pointer: pointer, pending: &pending, issues: &issues, unsupported: &unsupported)
        }
    }

    private static func check(_ value: JSONValue, shape: Shape, pointer: String, pending: inout [Visit],
                              issues: inout [Issue], unsupported: inout [Issue]) {
        func issue(_ code: Issue.Code, _ at: String? = nil) { issues.append(Issue(code, at ?? pointer)) }
        func visit(_ value: JSONValue, _ shape: Shape, at path: String? = nil) {
            pending.append((value, shape, path ?? pointer))
        }
        switch shape {
        case .object(let fields):
            guard case .object(let object) = value else { issue(.invalidValue); return }
            for key in object.keys where fields[key] == nil { issue(.unknownField, ServerUICompositionJSON.pointer(pointer, key)) }
            for (key, field) in fields.reversed() {
                let path = ServerUICompositionJSON.pointer(pointer, key)
                guard let child = object[key] else {
                    if case .optional = field {} else { issue(.missingRequired, path) }
                    continue
                }
                visit(child, field, at: path)
            }
        case .optional(let field):
            visit(value, field)
        case .json:
            break
        case .collectionScalar:
            switch value {
            case .string(let text): if text.isEmpty || text.utf16.count > 80 { issue(.limitExceeded) }
            case .number(let number): if !number.isFinite { issue(.invalidValue) }
            case .bool: break
            default: issue(.invalidValue)
            }
        case .repeatCollectionAction:
            visit(value, ruledAction)
            if value["type"] == .string("call-service"), let entries = value["optimistic"]?.array {
                for (index, entry) in entries.enumerated() where entry["target"]?["type"] == .string("pipeline-item") && entry["target"]?["key"]?["field"] == .string("checked") {
                    issue(.unknownVariant, pointer + "/optimistic/\(index)")
                }
            }
        case .scheduleEditor:
            visit(value, Self.scheduleEditorShape)
            issues += ServerUIScheduleEditor.validate(Cursor(value, pointer))
        case .scheduleScalar:
            if ServerUIScheduleEditor.ScalarValue(value) == nil { issue(.invalidValue) }
        case .array(let item, let minimum, let maximum):
            guard case .array(let array) = value else { issue(.invalidValue); return }
            if array.count < minimum || array.count > maximum { issue(.limitExceeded) }
            for index in array.indices.reversed() {
                visit(array[index], item, at: "\(pointer)/\(index)")
            }
        case .followTargets:
            guard case .array(let items) = value else { issue(.invalidValue); return }
            if items.isEmpty { issue(.invalidValue) }
            if items.count > 32 { issue(.limitExceeded) }
            for index in items.indices.reversed() { visit(items[index], .identifier, at: "\(pointer)/\(index)") }
        case .text(let maximum, let blank):
            guard case .string(let text) = value else { issue(.invalidValue); return }
            if text.utf16.count > maximum { issue(.limitExceeded) }
            if !blank, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issue(.invalidValue) }
        case .pattern(let pattern, let maximum):
            guard case .string(let text) = value else { issue(.invalidValue); return }
            if text.utf16.count > maximum { issue(.limitExceeded) }
            if !matches(text, pattern) { issue(.invalidValue) }
        case .dictionary(let keyShape, let childShape, let maximum):
            guard case .object(let values) = value else { issue(.invalidValue); return }
            if values.count > maximum { issue(.limitExceeded) }
            for (key, child) in values.reversed() {
                let path = ServerUICompositionJSON.pointer(pointer, key)
                visit(child, childShape, at: path)
                visit(.string(key), keyShape, at: path)
            }
        case .identifier:
            guard case .string(let text) = value, validID(text) else { issue(.invalidValue); return }
        case .nullableID:
            if value != .null { visit(value, .identifier) }
        case .nullableNumber(let minimum, let maximum):
            if value != .null { visit(value, .number(minimum, maximum, integer: false)) }
        case .hash:
            guard case .string(let text) = value, matches(text, "^[0-9a-f]{64}$") else { issue(.invalidValue); return }
        case .bool:
            guard case .bool = value else { issue(.invalidValue); return }
        case .trueOnly:
            if value != .bool(true) { issue(.invalidValue) }
        case .number(let minimum, let maximum, let integer):
            guard case .number(let number) = value, number.isFinite else { issue(.invalidValue); return }
            if integer, number.rounded() != number { issue(.invalidValue) }
            if number < minimum || number > maximum { issue(.limitExceeded) }
        case .rangedNumber(let minimum, let maximum, let integer):
            guard case .number(let number) = value, number.isFinite else { issue(.invalidValue); return }
            if (integer && number.rounded() != number) || number < minimum || number > maximum { issue(.invalidValue) }
        case .choice(let choices):
            guard case .string(let text) = value else { issue(.invalidValue); return }
            if !choices.contains(text) { issue(.unknownVariant) }
        case .variant(let key, let variants):
            guard case .object(let object) = value else { issue(.invalidValue); return }
            let path = ServerUICompositionJSON.pointer(pointer, key)
            guard let tag = object[key] else { issue(.missingRequired, path); return }
            guard case .string(let text) = tag else { issue(.invalidValue, path); return }
            guard let variant = variants[text] else { issue(.unknownVariant, path); return }
            if case .unsupported(let capability) = variant {
                unsupported.append(Issue(.unsupportedCapability, path, capability: capability))
            } else if case .unsupportedNode(let capability) = variant {
                unsupported.append(Issue(.unsupportedCapability, pointer, capability: capability))
            } else {
                visit(value, variant)
            }
        case .closedVariant(let key, let variants):
            guard case .object(let object) = value else { issue(.invalidValue); return }
            let path = ServerUICompositionJSON.pointer(pointer, key)
            guard let tag = object[key] else { issue(.missingRequired, path); return }
            guard case .string(let text) = tag else { issue(.invalidValue, path); return }
            guard let variant = variants[text] else { issue(.unknownVariant); return }
            visit(value, variant)
        case .emptyObject(let capability, let maximum):
            guard case .object(let object) = value else { issue(.invalidValue); return }
            if object.count > maximum { issue(.limitExceeded) }
            for key in object.keys where !validID(key) { issue(.invalidValue, ServerUICompositionJSON.pointer(pointer, key)) }
            if !object.isEmpty { unsupported.append(Issue(.unsupportedCapability, pointer, capability: capability)) }
        case .unsupported(let capability):
            unsupported.append(Issue(.unsupportedCapability, pointer, capability: capability))
        case .unsupportedNode(let capability):
            unsupported.append(Issue(.unsupportedCapability, pointer, capability: capability))
        case .collapsed(let inner):
            var inside: [Issue] = []
            walk(value, shape: inner, pointer: pointer, issues: &inside, unsupported: &unsupported)
            guard !inside.isEmpty else { break }
            if case .object(let object) = value, case .array(let cases)? = object["cases"], cases.isEmpty {
                issues.append(Issue(.limitExceeded, ServerUICompositionJSON.pointer(pointer, "cases")))
            } else { issue(.unknownVariant) }
        case .either(let text, let object):
            if case .string = value {
                visit(value, text)
            } else {
                visit(value, object)
            }
        case .component:
            visit(value, component)
        case .actionTile(let power, let appLaunch):
            let projection = value["binding"]?["projection"]?.string
            let isApp = projection == "app-launch@1" || (projection == nil && value["props"]?["appFace"] != nil)
            visit(value, isApp ? appLaunch : power)
        case .stateTile(let ordinary, let wake, let room, let overview, let camera):
            let projection = value["binding"]?["projection"]?.string
            let tile = if projection == "wake-tile-face@1" { wake }
                else if projection == "room-state@1" { room }
                else if projection == "status-overview@1" { overview }
                else if projection == "camera-preview@1" { camera }
                else { ordinary }
            if projection != nil, case .object(let props)? = value["props"] {
                let propsPointer = ServerUICompositionJSON.pointer(pointer, "props")
                for key in ["glyphPlacement", "bodyDiscId", "personalization"] where props[key] != nil {
                    issue(.unknownField, ServerUICompositionJSON.pointer(propsPointer, key))
                }
                if projection == "tile-face@1", case .array(let discs)? = props["discs"] {
                    for (index, disc) in discs.enumerated() where disc["holdsProgress"] != nil {
                        issue(.unknownField, ServerUICompositionJSON.pointer(propsPointer, "discs") + "/\(index)/holdsProgress")
                    }
                }
                if case .object(let swipe)? = props["swipe"] {
                    for key in ["rest", "zeroWord", "zeroAction", "enabledWhen", "onDragChange", "onRelease", "follow"] where swipe[key] != nil {
                        issue(.unknownField, ServerUICompositionJSON.pointer(ServerUICompositionJSON.pointer(propsPointer, "swipe"), key))
                    }
                    if case .object = swipe["commit"] {
                        let at = ServerUICompositionJSON.pointer(ServerUICompositionJSON.pointer(propsPointer, "swipe"), "commit")
                        var malformed: [Issue] = []
                        var ignored: [Issue] = []
                        walk(swipe["commit"]!, shape: commitPolicy, pointer: at, issues: &malformed, unsupported: &ignored)
                        if malformed.isEmpty { issue(.unknownVariant, at) }
                    }
                }
            }
            visit(value, tile)
        case .dialControl(let ordinary, let bedSideTarget):
            guard let binding = value["binding"] else {
                visit(value, ordinary)
                return
            }
            let bindingPath = ServerUICompositionJSON.pointer(pointer, "binding")
            guard case .object = binding else { issue(.invalidValue, bindingPath); return }
            let projectionPath = ServerUICompositionJSON.pointer(bindingPath, "projection")
            guard let projection = binding["projection"] else { issue(.missingRequired, projectionPath); return }
            guard case .string(let projection) = projection else { issue(.invalidValue, projectionPath); return }
            guard projection == "bed-side-target@1" else { issue(.unknownVariant, projectionPath); return }
            visit(value, bedSideTarget)
        case .boundControl(
            let ordinary,
            let climateToggle,
            let climateMenus
        ):
            guard let binding = value["binding"] else {
                let props = value["props"]
                let projectedClimate = props?["kind"] == .string("toggle")
                    && (props?["loadingText"] != nil || props?["errorText"] != nil)
                let projectedMenus = props?["menus"] != nil
                let shape = projectedClimate ? climateToggle : projectedMenus ? climateMenus : ordinary
                visit(value, shape)
                return
            }
            let bindingPath = ServerUICompositionJSON.pointer(pointer, "binding")
            guard case .object = binding else { issue(.invalidValue, bindingPath); return }
            let projectionPath = ServerUICompositionJSON.pointer(bindingPath, "projection")
            guard let projection = binding["projection"] else { issue(.missingRequired, projectionPath); return }
            guard case .string(let projection) = projection else { issue(.invalidValue, projectionPath); return }
            if projection == "climate-toggle@1" {
                visit(value, climateToggle)
                return
            }
            if projection == "climate-menus@1" {
                visit(value, climateMenus)
                return
            }
            issue(.unknownVariant, projectionPath)
        case .stateTileBinding:
            let binding = value["projection"] != nil || value["sourceId"] != nil ? bedSideFaceBinding : stateStyleBinding
            visit(value, binding)
        case .operand:
            var parser = ServerUIExpressionParser(allowControl: true, scope: .lenient)
            _ = parser.operand(value, at: pointer)
            issues += parser.issues
        case .dialOperand:
            var parser = ServerUIExpressionParser(scope: .lenient)
            _ = parser.operand(value, at: pointer)
            issues += parser.issues
        case .predicate:
            var parser = ServerUIExpressionParser(scope: .lenient)
            _ = parser.predicate(value, at: pointer)
            issues += parser.issues
        case .callService:
            var parser = ServerUIExpressionParser(allowControl: true, scope: .lenient)
            _ = parser.callService(value, at: pointer)
            issues += parser.issues
        case .dialCallService:
            var parser = ServerUIExpressionParser(allowControl: true, evaluationOnly: true, scope: .lenient)
            _ = parser.callService(value, at: pointer)
            issues += parser.issues
        case .flowOperand:
            var parser = ServerUIExpressionParser(flow: true)
            _ = parser.operand(value, at: pointer)
            issues += parser.issues
        case .flowPredicate:
            var parser = ServerUIExpressionParser(flow: true)
            _ = parser.predicate(value, at: pointer)
            issues += parser.issues
        case .flowShape:
            issues += ServerUIFlowShape.issues(in: value, at: pointer)
        case .formProps(let provider, let flow):
            guard case .object(let props) = value else { visit(value, provider); return }
            if let authoredFlow = props["flow"] {
                visit(authoredFlow, flow, at: ServerUICompositionJSON.pointer(pointer, "flow"))
                let providerKeys = ["providerId", "saveLabel", "selectionOnly", "fields"]
                if providerKeys.contains(where: { props[$0] != nil }) {
                    issue(.invalidCombination, ServerUICompositionJSON.pointer(pointer, "flow"))
                }
                if props["presentation"] != nil {
                    issue(.invalidCombination, ServerUICompositionJSON.pointer(pointer, "presentation"))
                }
                let known = Set(providerKeys + ["presentation", "flow"])
                for key in props.keys where !known.contains(key) {
                    issue(.unknownField, ServerUICompositionJSON.pointer(pointer, key))
                }
            } else {
                visit(value, provider)
            }
        case .formOperand(let initial):
            var parser = ServerUIExpressionParser(formFlow: true, formFlowInitial: initial,
                                                  formFlowCapture: true, formFlowStructureOnly: true)
            _ = parser.operand(value, at: pointer)
            issues += parser.issues
        case .formInitialValue:
            if value["type"] == .string("source") { visit(value, .structuredRead) }
            else { visit(value, .formOperand(initial: true)) }
        case .structuredRead:
            guard case .object(let object) = value else { issue(.invalidValue); return }
            let known = Set(["type", "sourceId", "path"])
            for key in object.keys where !known.contains(key) { issue(.unknownField, ServerUICompositionJSON.pointer(pointer, key)) }
            if object["type"] != .string("source") { issue(object["type"] == nil ? .missingRequired : .unknownVariant, pointer + "/type") }
            if let id = object["sourceId"] { visit(id, .identifier, at: pointer + "/sourceId") } else { issue(.missingRequired, pointer + "/sourceId") }
            if let path = object["path"] { visit(path, .array(.text(160, blank: false), 1, 8), at: pointer + "/path") } else { issue(.missingRequired, pointer + "/path") }
            if case .array(let path) = object["path"] {
                for (index, segment) in path.enumerated() {
                    if let segment = segment.string, segment.utf8.count > 160 || !matches(segment, "^[A-Za-z0-9_-]+$") ||
                        segment.allSatisfy(\.isNumber) || ["__proto__", "prototype", "constructor"].contains(segment) {
                        issue(.invalidValue, pointer + "/path/\(index)")
                    }
                }
            }
        case .rowPredicate:
            var parser = ServerUIExpressionParser(scope: .lenient)
            _ = parser.predicate(value, at: pointer)
            issues += parser.issues
        case .formPredicate:
            var parser = ServerUIExpressionParser(formFlow: true, formFlowCapture: true, formFlowStructureOnly: true)
            _ = parser.predicate(value, at: pointer)
            issues += parser.issues
        case .objectUnion(_, let present, let absent):
            guard case .object = value else { issue(.unknownVariant); return }
            if value["key"] != nil && value["draft"] != nil && value["value"] != nil {
                issue(.invalidCombination, pointer + "/key"); return
            }
            if value["key"] != nil && value["uploads"] != nil && value["value"] != nil {
                issue(.invalidCombination, pointer + "/key"); return
            }
            var firstIssues: [Issue] = [], firstUnsupported: [Issue] = []
            var secondIssues: [Issue] = [], secondUnsupported: [Issue] = []
            walk(value, shape: present, pointer: pointer, issues: &firstIssues, unsupported: &firstUnsupported)
            walk(value, shape: absent, pointer: pointer, issues: &secondIssues, unsupported: &secondUnsupported)
            if firstIssues.isEmpty && firstUnsupported.isEmpty { return }
            if secondIssues.isEmpty && secondUnsupported.isEmpty { return }
            let firstDirty = isDirtyUnionBranch(firstIssues, firstUnsupported, root: value, rootPointer: pointer)
            let secondDirty = isDirtyUnionBranch(secondIssues, secondUnsupported, root: value, rootPointer: pointer)
            if firstDirty != secondDirty {
                issues += firstDirty ? firstIssues : secondIssues
                unsupported += firstDirty ? firstUnsupported : secondUnsupported
            } else {
                issue(.unknownVariant)
            }
        case .allOrIdentifiers(let maximum):
            if value == .string("all") { return }
            visit(value, .array(.identifier, 1, maximum))
        }
    }

    private static func isDirtyUnionBranch(_ issues: [Issue], _ unsupported: [Issue],
                                           root: JSONValue, rootPointer: String) -> Bool {
        guard unsupported.isEmpty, !issues.isEmpty else { return false }
        return issues.allSatisfy { issue in
            switch issue.code {
            case .unknownField:
                return true
            case .limitExceeded:
                guard issue.pointer.hasPrefix(rootPointer + "/") else { return true }
                let parts = issue.pointer.dropFirst(rootPointer.count + 1).split(separator: "/").map(String.init)
                if isInsideLiteralValue(parts, in: root) { return true }
                if case .array(let items)? = value(at: parts, in: root), !items.isEmpty { return false }
                return true
            case .invalidValue:
                guard issue.pointer.hasPrefix(rootPointer + "/") else { return false }
                let parts = issue.pointer.dropFirst(rootPointer.count + 1).split(separator: "/").map(String.init)
                guard let leaf = value(at: parts, in: root) else { return false }
                switch parts {
                case ["days"], ["months"]:
                    if case .number(let n) = leaf { return n.isFinite && n.rounded() == n }
                    return false
                case ["providerId"], ["sourceId"], ["key"], ["from", "operation"]:
                    if case .string = leaf { return true }
                    return false
                default:
                    if parts.count == 2 && parts[0] == "pick" || parts.count == 3 && parts[0] == "from" && parts[1] == "path" {
                        if case .string = leaf { return true }
                    }
                    return false
                }
            default:
                return false
            }
        }
    }

    private static func isInsideLiteralValue(_ parts: [String], in root: JSONValue) -> Bool {
        var current = root
        for part in parts {
            switch current {
            case .object(let object):
                if object["type"] == .string("literal"), part == "value" { return true }
                guard let next = object[part] else { return false }
                current = next
            case .array(let array):
                guard let index = Int(part), array.indices.contains(index) else { return false }
                current = array[index]
            default:
                return false
            }
        }
        return false
    }

    private static func value(at parts: [String], in root: JSONValue) -> JSONValue? {
        var current = root
        for part in parts {
            switch current {
            case .object(let object):
                guard let next = object[part] else { return nil }
                current = next
            case .array(let array):
                guard let index = Int(part), array.indices.contains(index) else { return nil }
                current = array[index]
            default:
                return nil
            }
        }
        return current
    }
}

private extension Dictionary where Key == String, Value == ServerUICompositionShape.Shape {
    func merging(_ other: Self) -> Self { merging(other) { _, rhs in rhs } }
}

// MARK: - State styles (`sh.state-style@1`)

extension ServerUICompositionShape {
    private static let serviceName = Shape.pattern("^[a-z][a-z0-9_]*$", 64)
    private static let entityId = Shape.pattern("^[a-z][a-z0-9_]*\\.[a-z0-9_]+$", 160)
    private static let word = Shape.text(80, blank: false)
    private static let stateAction: Shape = {
        object([
            "verb": label, "icon": word, "service": .optional(serviceName), "tappable": .optional(.bool),
            "confirmation": .optional(object(["title": title, "message": .text(2_000, blank: false), "confirmVerb": title])),
            "requiresFeature": .optional(.number(1, 65_535, integer: true)),
            "otherwise": .optional(object(["verb": label, "icon": word, "service": .optional(serviceName)]))
        ])
    }()
    private static let stateLook: [String: Shape] = [
        "class": .choice(StateClass.allCases.map(\.rawValue)), "active": .bool,
        "icon": .optional(word), "text": .optional(word),
        "indicator": .optional(.choice(StateIndicator.allCases.map(\.rawValue))),
        "colour": .optional(.choice(StateColour.allCases.map(\.rawValue))),
        "action": .optional(stateAction), "fill": .optional(exactSolid),
        "fillInk": .optional(.collapsed(.choice(StateFillInk.allCases.map(\.rawValue)))),
        "glyphTint": .optional(exactSolid)
    ]
    private static let stateRequest: Shape = {
        object([
            "lockoutSeconds": .number(0, 60, integer: true), "ackTimeoutSeconds": .number(1, 120, integer: true),
            "settleTimeoutSeconds": .number(0, 600, integer: true), "errorHoldSeconds": .number(0, 60, integer: true),
            "onTimeout": .choice(StateRequest.OnTimeout.allCases.map(\.rawValue)),
            "pendingWords": .optional(array(object(["service": serviceName, "text": word]), 8)),
            "pendingStates": .optional(.dictionary(serviceName, word, 16)),
            "errorWords": .optional(word), "script": .optional(entityId), "errorTimer": .optional(entityId)
        ])
    }()
    static let stateStyleLibrary: Shape = {
        object([
            "type": fixed("state-styles@1"),
            "styles": array(object([
                "id": id, "name": label, "base": .optional(.choice(StateStyle.builtIn.map(\.id))),
                "domain": .pattern("^[a-z][a-z0-9_]*$", 64), "actionId": .optional(id),
                "togglesDisc": .optional(.bool), "drawsErrorDisc": .optional(.bool), "hiddenWords": .optional(word),
                "rules": array(object(stateLook.merging(["states": array(word, 16, minimum: 1)]) { $1 }), 32, minimum: 1),
                "fallback": object(stateLook), "request": .optional(stateRequest)
            ]), 32)
        ])
    }()
    private static let stateStyleBinding: Shape = {
        object([
            "entityId": entityId, "styleId": .optional(id), "builtIn": .optional(.choice(StateStyle.builtIn.map(\.id))),
            "overrides": .optional(array(object([
                "state": word, "icon": .optional(word), "text": .optional(word),
                "indicator": .optional(.choice(StateIndicator.allCases.map(\.rawValue))),
                "colour": .optional(.choice(StateColour.allCases.map(\.rawValue)))
            ]), 32))
        ])
    }()
    private static let bedSideFaceBinding = object(["sourceId": id, "projection": fixed("tile-face@1")])
    private static let wakeFaceBinding = object(["sourceId": id, "projection": fixed("wake-tile-face@1")])
}
