# Maker-built form flows

> **What:** the `sh.form-flow@1` publication contract and its native runtime boundary. **Read when:** authoring or implementing a service-backed form with steps, draft values and cancellable work.

## Contract

A `form` node has either the existing provider props or one strict `props.flow`. The two variants are mutually exclusive; `presentation` and raw publication `fallback` are invalid with a flow. Native gives a flow form the reserved provider id `form-flow:<node-id>`, flattens bound fields into its existing form record, and keeps the `success` action limited to `back`, `dismiss` or `dismiss-then-push`.

`sh.form-flow@1` owns the flow grammar, actions, operands and predicates. `sh.form-camera@1` is required for a `camera` field. Conditions, visibility, enablement and ordinary operand capabilities retain their existing ids. Pending Studio publications are lowered to an authored provider `fallback`; the native reader rejects `fallback` as an unknown field.

- **Draft.** One to 32 scalar keys: `text`, `number`, `boolean`, `date` or `choice`. A text may declare `maxLength`; a number may declare bounds; a choice requires options.
- **Steps.** One to eight steps, each with up to eight groups and 12 fields per group. A step action list ends in exactly one `next`, `goto` or `submit`.
- **Fields.** Native input controls, `date-presets`, `button`, `note` and `camera`. Controls bind to compatible scalar drafts; duplicate bindings are allowed when field ids differ.
- **Camera.** One control with two types. `detect` binds a text draft and runs `onValue` for each value read; `formats` holds the platform's own metadata type names (for example `org.iso.QRCode`), passed through unread, so a new format needs no app or Studio release. `photo` has no key and hands `onCapture` a JPEG `input`. The field label is the feed's VoiceOver label.
- **Operations.** Up to 16 `domain.service` calls. Each has a 1–60 second timeout, `response` or `fire` kind, `blocking` or `background` mode, data, failure copy and optional target, assigns, `then`, status, reuse and idempotency policy.
- **Submit.** Names one blocking operation, optional `ensure`, a prerequisite predicate and copy, completion copy, and at most eight provider or pipeline refresh targets.
- **Exit.** Each operation may override whether a busy close cancels or confirms. A flow may also confirm when the draft changed.

## Expressions

Flow-only reads use tagged JSON: `read.from.type` may be `draft`, `result` or `input`. `step` supplies the number, count or id; `touched` and `operation` are predicates. Ordinary tagged operands compose unchanged, so sources, viewer values, dates and literals still follow the shared expression grammar.

These forms are rejected outside `props.flow`. `draft[].initial` may read only open-time sources, viewer values, clocks and parameters. `input` is legal only in the data of an operation run by a photo camera's `onCapture`. `item`, `index`, `control` and `clock: now-second` do not enter a form flow.

## Runtime decisions

- **D1.** Starting a chained operation keeps the status. A user start or a new matching status replaces it.
- **D2.** `submit.requires` treats an empty or whitespace-only text value as missing. A refusal leaves the primary enabled.
- **D3.** `reopen`, `exit.confirmed` and `exit.decision` are contract events. A session exposes `clear`, `canGoBack`, `presetSelected`, `close` and `exit(options)`; a discard exit is `{reason: "discard"}`, and host calls carry an id.
- **D4.** Submit checks a false `requires` first. Otherwise it checks required fields in flow order on visited steps and reports the first missing value as `"<label> is required."`; the primary remains enabled.
- **D5.** A hidden required field never refuses submit; visibility is evaluated at submit time together with its group.

Operations are never Data Flows. Response generations are bounded, stale settles are dropped, and `input` is a JPEG data URL rather than draft state. Refresh provider ids name document-wide `collection` or `row-collection` nodes; refresh source ids name `pipeline@1` data sources.

## Boundaries

The publication owns grammar, copy, field order and service intent. Native owns camera permission and unavailable states, layout, haptics, decode throttling, transport, timing, optimistic feedback and presentation. A flow cannot author routes, executable code, local storage, page layout or optimistic Home Assistant automation.
