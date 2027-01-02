import Foundation

// MARK: - Negotiated shell grammar

extension ServerUICompositionShape {
    static let localField: Shape = {
        .variant("type", [
            "string": object(["id": id, "type": fixed("string"), "initial": .text(16_384, blank: true),
                              "maxLength": .number(1, 16_384, integer: true)]),
            "boolean": object(["id": id, "type": fixed("boolean"), "initial": .bool]),
            "list": object(["id": id, "type": fixed("list"), "item": .flowShape, "maxItems": .number(1, 256, integer: true), "initial": array(.json, 0)]),
            "number": object(["id": id, "type": fixed("number"), "initial": .number(-1_000_000, 1_000_000, integer: false),
                              "minimum": .number(-1_000_000, 1_000_000, integer: false),
                              "maximum": .number(-1_000_000, 1_000_000, integer: false),
                              "step": .number(0.000_001, 1_000_000, integer: false)]),
            "choice": object(["id": id, "type": fixed("choice"), "initial": id,
                              "options": array(choiceOption, 12, minimum: 2)])
        ])
    }()

    static let localValue: Shape = {
        .variant("type", [
            "string": object(["type": fixed("string"), "value": .text(16_384, blank: true)]),
            "boolean": object(["type": fixed("boolean"), "value": .bool]),
            "number": object(["type": fixed("number"), "value": .number(-1_000_000, 1_000_000, integer: false)])
        ])
    }()

    // MARK: - Form-flow grammar

    private static let formFlowAction: Shape = {
        .variant("type", [
            "set": object(["type": fixed("set"), "key": flowDraftKey,
                "value": .variant("type", [
                    "clear": object(["type": fixed("clear")]),
                    "operand": object(["type": fixed("operand"), "value": .formOperand(initial: false)]),
                    "today": object(["type": fixed("today"), "add": .optional(.objectUnion(key: "days",
                        present: object(["days": .rangedNumber(-3650, 3650, integer: true)]),
                        absent: object(["months": .rangedNumber(-120, 120, integer: true)])))])
                ])]),
            "run": object(["type": fixed("run"), "operation": id]),
            "cancel": object(["type": fixed("cancel"), "operation": id]),
            "next": object(["type": fixed("next")]),
            "goto": object(["type": fixed("goto"), "step": id]),
            "back": object(["type": fixed("back")]),
            "submit": object(["type": fixed("submit")])
        ])
    }()

    private static let flowDraftKey = Shape.pattern("^[A-Za-z][A-Za-z0-9_]{0,39}$", 40)
    private static let formFlowDateOffset: Shape = .objectUnion(key: "days",
        present: object(["days": .rangedNumber(0, 3650, integer: true)]),
        absent: object(["months": .rangedNumber(1, 120, integer: true)]))
    private static let formFlowResultReference = object(["operation": id, "path": array(.text(160, blank: false), 8, minimum: 1)])
    private static let formFlowDataEntry: Shape = .objectUnion(key: "key",
        present: .objectUnion(key: "draft",
            present: object(["key": .text(64, blank: false), "draft": flowDraftKey, "as": .optional(.choice(["json", "csv"])), "pluck": .optional(flowDraftKey), "when": .optional(.formPredicate)]),
            absent: .objectUnion(key: "uploads",
                present: object(["key": .text(64, blank: false), "uploads": id, "path": .optional(array(.text(160, blank: false), 8, minimum: 1)), "when": .optional(.formPredicate)]),
                absent: object(["key": .text(64, blank: false), "value": .formOperand(initial: false), "when": .optional(.formPredicate)]))),
        absent: object(["pick": array(.text(64, blank: false), 16, minimum: 1), "from": formFlowResultReference]))
    private static let formFlowOperation: Shape = object([
        "id": id, "kind": .choice(["response", "fire"]),
        "service": .optional(.pattern("^[a-z0-9_]+\\.[a-z0-9_]+$", Int.max)),
        "http": .optional(object(["type": fixed("http-request"), "requestId": httpID,
            "body": .optional(.formOperand(initial: false)), "upload": .optional(.trueOnly)])),
        "target": .optional(.formOperand(initial: false)),
        "data": array(formFlowDataEntry, ServerUIFormFlow.Limits.data),
        "timeoutSeconds": .rangedNumber(1, 60, integer: true),
        "mode": .choice(["blocking", "background"]),
        "busyText": .optional(.formOperand(initial: false)), "when": .optional(.formPredicate),
        "reuse": .optional(fixed("same-input")), "idempotencyKey": .optional(id),
        "failWhen": .optional(.formPredicate), "failureText": .formOperand(initial: false),
        "blocksSubmit": .optional(.bool),
        "assign": .optional(array(object(["key": flowDraftKey, "value": .formOperand(initial: false),
                                          "policy": .choice(["always", "untouched"]), "when": .optional(.formPredicate)]), ServerUIFormFlow.Limits.assigns)),
        "then": .optional(array(id, ServerUIFormFlow.Limits.then)),
        "status": .optional(array(object(["when": .optional(.formPredicate), "text": .formOperand(initial: false),
                                          "severity": .choice(["info", "warning", "error"])]), ServerUIFormFlow.Limits.status, minimum: 1)),
        "exitWhileBusy": .optional(.choice(["cancel", "confirm"]))
    ])

    private static let rowField: Shape = object([
        "key": flowDraftKey, "label": label, "control": .choice(["text", "multiline", "number", "toggle", "choice", "segmented", "date", "time", "percent", "weekday-select"]),
        "placeholder": .optional(label), "required": .optional(.bool), "visibleWhen": .optional(.rowPredicate), "enabledWhen": .optional(.rowPredicate)
    ])
    private static let formFlowField: Shape = object([
        "id": .optional(id), "key": .optional(flowDraftKey), "label": label,
        "control": .choice(["text", "multiline", "number", "toggle", "choice", "date", "time", "percent", "segmented",
                             "date-presets", "button", "note", "camera", "string-list", "weekday-select", "repeating-group", "attachments"]),
        "placeholder": .optional(label), "required": .optional(.bool),
        "visibleWhen": .optional(.formPredicate), "enabledWhen": .optional(.formPredicate),
        "list": .optional(object(["addLabel": .text(40, blank: false), "placeholder": .optional(label), "emptyText": .optional(label)])),
        "repeat": .optional(object(["itemTitle": label, "addLabel": .text(40, blank: false), "removeLabel": .text(40, blank: false),
            "emptyText": .optional(label), "reorder": .optional(.bool), "fields": array(rowField, 8, minimum: 1)])),
        "attachments": .optional(object(["sources": array(.choice(["photos", "files"]), 2, minimum: 1),
            "accept": array(.text(160, blank: false), 16, minimum: 1), "maxFiles": .rangedNumber(1, 10, integer: true),
            "maxFileBytes": .rangedNumber(1, 15_728_640, integer: true), "addLabel": .text(40, blank: false), "operation": id])),
        "value": .optional(.formOperand(initial: false)),
        "presets": .optional(array(object(["label": .text(40, blank: false), "add": formFlowDateOffset]),
                                   ServerUIFormFlow.Limits.presets, minimum: 1)),
        "also": .optional(array(formFlowAction, 2)),
        "do": .optional(array(formFlowAction, 6, minimum: 1)),
        "role": .optional(.choice(["default", "destructive"])),
        "camera": .optional(.variant("type", [
            "detect": object([
                "type": fixed("detect"),
                "formats": array(.text(80, blank: false), ServerUIFormFlow.Limits.cameraFormats, minimum: 1),
                "cooldownMs": .rangedNumber(250, 5000, integer: true), "activityText": .optional(.text(80, blank: false)),
                "armedWhen": .optional(.formPredicate), "onValue": array(formFlowAction, 6)
            ]),
            "photo": object([
                "type": fixed("photo"),
                "maxSide": .rangedNumber(640, 2048, integer: true),
                "quality": .rangedNumber(0.3, 0.95, integer: false),
                "shutterLabel": .text(40, blank: false), "onCapture": array(formFlowAction, 6, minimum: 1)
            ])
        ]))
    ])

    private static let formFlowStepAction = object([
        "label": .formOperand(initial: false), "do": array(formFlowAction, 6, minimum: 1),
        "enabledWhen": .optional(.formPredicate)
    ])
    private static let formFlowStep = object([
        "id": id, "title": .optional(.text(80, blank: false)),
        "instructions": .optional(array(.formOperand(initial: false), ServerUIFormFlow.Limits.instructions)),
        "groups": array(object([
            "id": id, "title": .optional(.formOperand(initial: false)), "footer": .optional(.formOperand(initial: false)),
            "visibleWhen": .optional(.formPredicate),
            "fields": array(formFlowField, ServerUIFormFlow.Limits.groupFields, minimum: 1)
        ]), ServerUIFormFlow.Limits.groups, minimum: 1),
        "primary": formFlowStepAction, "secondary": .optional(formFlowStepAction),
        "onEnter": .optional(array(formFlowAction, 4))
    ])

    private static let formFlowShape: Shape = object([
        "title": .optional(.text(80, blank: false)), "subtitle": .optional(.formOperand(initial: false)),
        "draft": array(object([
            "key": flowDraftKey, "kind": .choice(["text", "number", "boolean", "date", "time", "choice", "string-list", "weekdays", "records"]),
            "initial": .optional(.formOperand(initial: true)),
            "maxLength": .optional(.rangedNumber(1, 2000, integer: true)),
            "minItems": .optional(.rangedNumber(0, 64, integer: true)), "maxItems": .optional(.rangedNumber(1, 64, integer: true)),
            "itemMaxLength": .optional(.rangedNumber(1, 500, integer: true)),
            "fields": .optional(array(object(["key": flowDraftKey, "kind": .choice(["text", "number", "boolean", "date", "time", "choice", "weekdays"]),
                "initial": .optional(.formOperand(initial: true)), "maxLength": .optional(.rangedNumber(1, 2000, integer: true)),
                "minItems": .optional(.rangedNumber(0, 7, integer: true)),
                "bounds": .optional(object(["min": .number(-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude, integer: false),
                    "max": .number(-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude, integer: false),
                    "step": .optional(.rangedNumber(Double.leastNonzeroMagnitude, Double.greatestFiniteMagnitude, integer: false))])),
                "options": .optional(array(object(["value": id, "label": label]), 24, minimum: 1))]), 8, minimum: 1)),
            "optionsFrom": .optional(object(["from": .objectUnion(key: "providerId",
                present: object(["type": fixed("records"), "providerId": id]), absent: .structuredRead),
                "valuePath": .optional(array(.text(160, blank: false), 8, minimum: 1)), "labelPath": .optional(array(.text(160, blank: false), 8, minimum: 1)),
                "labels": .optional(.choice(["as-is", "title-case"])), "loadingText": label, "emptyText": label, "errorText": label])),
            "bounds": .optional(object(["min": .number(-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude, integer: false),
                                        "max": .number(-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude, integer: false),
                                        "step": .optional(.rangedNumber(Double.leastNonzeroMagnitude, Double.greatestFiniteMagnitude, integer: false))])),
            "options": .optional(array(object(["value": id, "label": .text(80, blank: false)]), 24, minimum: 1))
        ]), ServerUIFormFlow.Limits.draft, minimum: 1),
        "initialValues": .optional(.dictionary(flowDraftKey, .formInitialValue, 32)),
        "steps": array(formFlowStep, ServerUIFormFlow.Limits.steps, minimum: 1),
        "operations": .optional(array(formFlowOperation, ServerUIFormFlow.Limits.operations)),
        "submit": object([
            "operation": id, "ensure": .optional(array(id, ServerUIFormFlow.Limits.ensure)),
            "requires": .optional(.formPredicate), "requiresText": .optional(.formOperand(initial: false)),
            "done": object(["mode": .choice(["confirm", "dismiss"]), "title": .formOperand(initial: false),
                            "message": .optional(.formOperand(initial: false))]),
            "refresh": .optional(array(.objectUnion(key: "providerId",
                present: object(["providerId": id]), absent: object(["sourceId": id])), ServerUIFormFlow.Limits.refresh))
        ]),
        "exit": .optional(object([
            "whileBusy": .choice(["cancel", "confirm"]),
            "confirm": .optional(object(["title": .text(80, blank: false), "message": .text(300, blank: false),
                                         "confirmLabel": .text(40, blank: false)])),
            "withChanges": .optional(.choice(["discard", "confirm"]))
        ])),
        "unavailableText": .optional(.text(200, blank: false))
    ])

    static func shellNodes(base: [String: Shape]) -> [String: Shape] {
        func node(_ type: String, _ extra: [String: Shape]) -> Shape {
            object(base.merging(["type": fixed(type)]) { _, rhs in rhs }.merging(extra) { _, rhs in rhs })
        }
        let controlAction = Shape.variant("type", ["call-service": callService, "player": object(["type": fixed("player"), "sourceId": id, "command": .choice(["mute", "unmute", "save-frame", "start-pip", "stop-pip", "retry"])]), "set-local": object(["type": fixed("set-local"), "stateId": id, "value": localValue])])
        let boundControl = node("bound-control", [
            "icon": .optional(symbol),
            "props": object([
                "kind": .choice(ServerUICompositionDocument.BoundControl.Kind.allCases.map(\.rawValue)),
                "surface": .optional(.choice(["row", "tile", "key"])),
                "key": .optional(object(["size": .optional(.choice(["compact", "regular"])), "activeIcon": .optional(symbol),
                    "activeLabel": .optional(label), "activeFill": .optional(exactSolid)])),
                "isOn": .optional(predicate), "value": .optional(operand),
                "range": .optional(object(["min": .number(-1_000_000, 1_000_000, integer: false),
                                           "max": .number(-1_000_000, 1_000_000, integer: false),
                                           "step": .rangedNumber(0.000_001, 1_000_000, integer: false)])),
                "ticks": .optional(object(["interval": .rangedNumber(Double.leastNonzeroMagnitude, Double.greatestFiniteMagnitude, integer: false),
                    "labels": .optional(array(object(["value": .number(-1_000_000, 1_000_000, integer: false), "label": .text(40, blank: false)]), 11, minimum: 1))])),
                "holdRepeat": .optional(object(["initialDelayMs": .rangedNumber(200, 2000, integer: true), "repeatIntervalMs": .rangedNumber(100, 2000, integer: true)])),
                "input": .optional(object(["placeholder": .optional(label), "submitLabel": .text(40, blank: false),
                    "maxLength": .rangedNumber(1, 1000, integer: true), "trim": .optional(.bool), "clearOnSubmit": .optional(.bool), "autocorrect": .optional(.bool)])),
                "limits": .optional(object(["min": .optional(operand), "max": .optional(operand)])),
                "color": .optional(object(["channels": array(object(["mode": .choice(["rgb", "hs", "kelvin"]),
                    "value": .formInitialValue, "action": callService, "range": .optional(object(["min": .rangedNumber(1000, 20000, integer: true),
                    "max": .rangedNumber(1000, 20000, integer: true), "step": .rangedNumber(1, 2000, integer: true)]))]), 2, minimum: 1),
                    "activeMode": .optional(operand), "presets": .optional(array(object(["id": id, "label": .text(40, blank: false),
                    "mode": .choice(["rgb", "hs", "kelvin"]), "value": .json]), 12, minimum: 1))])),
                "format": .optional(.text(240, blank: false)),
                "commit": .optional(commitPolicy),
                "follow": .optional(followPolicy),
                "options": .optional(array(object(["id": id, "label": label, "selectedWhen": predicate,
                                                    "action": callService]), 12)),
                "optionsFrom": .optional(optionsFrom),
                "unavailableText": title
            ].merging(boundRowParts) { lhs, _ in lhs }),
            "onAction": .optional(controlAction), "offAction": .optional(controlAction), "action": .optional(controlAction),
            "onDragChange": .optional(continuousAction), "onRelease": .optional(continuousAction),
            "enabledWhen": .optional(enabledWhen)
        ])
        return [
            "section": node("section", [
                "props": object(["header": .text(240, blank: true), "footer": .text(2_000, blank: true),
                                 "headerDetail": .optional(.text(2_000, blank: false)),
                                 "style": .choice(["plain", "module-list"]), "density": .choice(["thin", "dense"]),
                                 "hasGlyphs": .bool, "spacing": space, "presentationProviderId": .optional(id)]),
                "children": array(.component, 100)
            ]),
            "row": node("row", [
                "props": object(["primary": textValue(.text(2_000, blank: false)),
                                 "secondary": textValue(.text(2_000, blank: true)),
                                 "value": textValue(.text(2_000, blank: true)),
                                 "icon": .optional(symbol), "accessory": .choice(["none", "disclosure"]),
                                 "loadingText": title, "unavailableText": title]),
                "action": .optional(ruledAction), "enabledWhen": .optional(enabledWhen)
            ]),
            "local-tabs": node("local-tabs", [
                "props": object(["stateId": id, "scopeProviderId": .optional(id), "transition": fixed("canonical-swap@1"), "resetOnPresentation": .optional(.bool), "pinned": .optional(.bool),
                                 "showsSelector": .optional(.bool), "retainsAutomaticSelection": .optional(.bool),
                                 "automatic": .optional(array(object(["tabId": id, "selectedWhen": predicate]), 5)),
                                 "fallbackTabId": .optional(id), "tabBar": .optional(tabBar)]),
                "tabs": array(object(["id": id, "label": label, "children": array(.component, 100),
                                     "icon": .optional(symbol), "badge": .optional(badge), "centerWhenFits": .optional(.bool)].merging(tabRule) { _, rhs in rhs }), 5, minimum: 2),
                "blocks": .optional(array(tabBlock, 40))
            ]),
            "overlay": node("overlay", overlayFields),
            "local-control": node("local-control", [
                "props": object(["stateId": id, "kind": .choice(["toggle", "stepper", "choice", "text-field", "segmented-choice"]),
                                 "placeholder": .text(240, blank: true)])
            ]),
            "bound-control": .boundControl(
                ordinary: boundControl,
                climateToggle: boundClimateToggleNode(base),
                climateMenus: boundClimateMenusNode(base)),
            "primary-button": node("primary-button", ["props": object([:]), "icon": .optional(symbol), "action": ruledAction,
                                                       "enabledWhen": .optional(enabledWhen)]),
            "row-collection": node("row-collection", [
                "props": object(["providerId": id, "loadingText": title, "emptyText": title,
                                 "unavailableText": title, "errorText": title, "staleText": title,
                                 // The list's own parts (`sh.list-parts@1`), each optional.
                                 "rowAction": .optional(ruledAction), "refreshable": .optional(.bool),
                                 "emptyMessage": .optional(textValue(.text(2_000, blank: true)))])
            ]),
            "collection": node("collection", [
                "props": object(["providerId": id, "template": .choice(["rows", "inventory", "recipes", "carousel"]),
                                 "loadingText": title, "emptyText": title, "pullToRefresh": .optional(.bool),
                                 "listAppearance": .optional(.choice(["inset-grouped"])),
                                 "bedroomLinks": .optional(array(object(["side": .choice(["left", "right"]), "label": title,
                                                                          "action": navigationAction]), 2, minimum: 1))]),
                "selection": .optional(action)
            ]),
            "form": node("form", [
                "props": .formProps(
                    provider: object(["providerId": id, "saveLabel": label, "selectionOnly": .bool,
                        "presentation": .optional(object([
                            "initialFocus": .optional(id), "sectionHeader": .optional(title),
                            "sectionFooter": .optional(.text(500, blank: false)), "subtitle": .optional(title),
                            "submitOnReturn": .optional(.trueOnly)
                        ])),
                        "fields": array(object(["key": id, "label": label,
                            "control": .choice(["text", "multiline", "number", "toggle", "choice",
                                                 "date", "time", "weekdays", "attachment", "options", "percent", "segmented", "schedule-date-time"]),
                            "value": .optional(id),
                            "options": .optional(array(object(["id": id, "label": label]), 64, minimum: 1))]), 32, minimum: 1)]),
                    flow: formFlowShape
                ),
                "success": .optional(action)
            ]),
            "recipe-part": node("recipe-part", [
                "props": object(["providerId": id, "part": .choice(["hero", "general", "ingredients", "instructions"])])
            ]),
            "pinned-actions": node("pinned-actions", [
                "props": object(["searchProviderId": .optional(id), "searchPrompt": label, "style": .optional(.choice(["floating", "form"])),
                                 "items": array(object(["id": id, "title": label, "icon": symbol,
                                     "prominent": .bool, "showsTitle": .bool, "action": action,
                                     "role": .optional(.choice(["sort", "filter", "create"])), "stateProviderId": .optional(id)]), 4)]),
                "children": .optional(array(.component, 1))
            ]),
            "info-box": .unsupported("sh.info-box@1"),
            "content-unavailable": .unsupported("sh.content-unavailable@1"),
            "arc-spinner": .unsupported("sh.arc-spinner@1"),
            "pending-value-bar": .unsupported("sh.pending-value-bar@1"),
            "modal-tab-bar": .unsupported("sh.modal-tab-bar@1"),
            "sheet-edit-toolbar": .unsupported("sh.forms@1"),
            "floating-action-bar": .unsupported("sh.floating-action-bar@1"),
            "schedule-date-fields": .unsupported("sh.schedule-date-fields@1"),
            "content-image": .unsupported("sh.content-image@1")
        ]
    }
}
