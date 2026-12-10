# Maker-built form flows

> **What:** proposal for `sh.form-flow@1`, native form-flow controls and the Studio editor. **Read when:** designing a maker-authored service-backed flow with steps, a draft and cancellable work. **Status:** proposal.

## Shape

A `form` node carries an inline `flow` instead of a `providerId`. The flow owns its draft, ordered steps and operations; the publication owns copy, fields, service names and layout through the existing composition primitives.

```json
{
  "kind": "form",
  "flow": {
    "draft": {
      "barcode": {"type": "string"},
      "name": {"type": "string", "required": true},
      "quantity": {"type": "number", "default": 1, "min": 1, "max": 999},
      "expiry": {"type": "date", "optional": true},
      "location": {"type": "string", "default": "dispensa"},
      "prepared": {"type": "bool", "default": false},
      "product": {"type": "object"}
    },
    "steps": [
      {"id": "barcode", "subtitle": "Scan Barcode",
       "description": ["Point the camera at the barcode.", "Or enter the name."],
       "fields": [
         {"control": "barcode-scanner", "bind": "barcode", "cooldownMs": 800,
          "onValue": {"run": "lookup"}},
         {"control": "text", "bind": "name", "label": "What item are you adding?"}
       ],
       "forward": {"title": "Next", "skipTitle": "Skip Barcode", "to": "expiry"}},
      {"id": "expiry", "fields": [
         {"control": "photo-capture", "label": "Read Expiration Date",
          "onValue": {"run": "readExpiry", "input": "image"}},
         {"control": "date", "bind": "expiry", "optional": true}
       ],
       "forward": {"title": "Next", "skipTitle": "Skip Expiration", "to": "review"}},
      {"id": "review", "fields": ["name", "quantity", "location", "expiry", "prepared"], "submit": true}
    ],
    "operations": {
      "lookup": {"service": "evershelf.resolve_barcode", "data": {"barcode": {"draft": "barcode"}},
                 "timeoutSeconds": 15, "busy": "Looking Up Product",
                 "assign": {"product": "/", "name": "/product/name"},
                 "failure": "We couldn't find that product. Enter its name."},
      "readExpiry": {"service": "evershelf.read_expiry_image", "data": {"image": {"input": "image"}},
                     "timeoutSeconds": 45, "busy": "Reading Expiration Date",
                     "assign": {"expiry": "/expiry_date"}}
    },
    "submit": {"service": "evershelf.add_scanned_item",
               "data": {"name": {"draft": "name"}, "quantity": {"draft": "quantity"},
                        "location": {"draft": "location"}, "expiry_date": {"draft": "expiry"},
                        "prepared_food": {"draft": "prepared"}},
               "idempotencyKey": "idempotency_key", "timeoutSeconds": 20,
               "done": {"title": "Added to {location}"}},
    "cancel": {"whileBusy": "confirm-on-submit"}
  }
}
```

Values reuse the Data Flow operand and JSON-pointer grammar: `{draft}`, `{input}`, `{variable}` and absolute pointers. `setDraft` is limited to a closed expression set (`today.addDays`, `clear`); the format is not a scripting language.

## Native capabilities

- `sh.form-flow@1` parses and runs the draft, steps, operations, submit result and cancel policy in `UKServerUIFlowForm`.
- `sh.control.barcode-scanner@1` writes a string through `barcode-scanner`; it reuses the queue-confined cooldown and single-preview camera atom from Add Item.
- `sh.control.photo-capture@1` emits a downscaled JPEG data URL as operation input, never a draft value.
- Every operation has a timeout from 1 to 60 seconds, including OCR operations. Native transport enforces it with the same response path as `ServerUIFlow`.
- `cancel.whileBusy` is `cancel` or `confirm-on-submit`, never `block`. A generation counter drops late responses.
- A submit carries the same idempotency key on retry. A done result can refresh a named collection before the trailing Close action activates.
- The generic renderer reuses `UKServerUIFormView`, its progress, busy, header and status hooks, and the camera and capture controls.
  It does not add downloaded scripts or page layout.

## Studio editor

The form node's **Flow** tab contains a draft schema table, draggable step list, per-step fields bound to draft keys, an operation list and a submit editor.
Service choices include only services that declare `supports_response`. A response-path picker uses a maker-pressed sample call and states that the call can have side effects.
Preview offers a simulated scanner, entered barcode and canned responses.

Studio validation rejects an unknown bind, an operation without a timeout, an unreachable step, a cancel policy of `block`, an invalid assignment path, and a submit without an idempotency key when it mutates state. `schema.ts` gains the flow types; capability inventory names the three capabilities.

## Validation and rollout

1. Native accepts and rejects `sh.form-flow@1`, `sh.control.barcode-scanner@1` and `sh.control.photo-capture@1` through shared `ContractCorpus` fixtures.
2. Studio adds the capabilities to `capabilities.pending.json` only after native supports them.
3. Studio publishes a dual publication: the new entry uses `flow`; the fallback keeps the native provider for older builds.
4. Capability negotiation keeps the last good publication. Once the fleet floor supports all three capabilities, delete the fallback and native provider through the normal Studio publication tools.
5. A first consumer is EverShelf Add Item. Its first primitives are the service-response timeout path, `ServerUIBusyExit`, `BarcodeThrottle` and the single-preview camera.

## Boundaries

A flow can compose closed draft values, controls, conditions and Home Assistant services. It cannot author a page, route, arbitrary Swift closure, scripting language, local product database or optimistic mutation. Camera permission and unavailable states remain system-owned.
