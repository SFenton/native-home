# Server UI form flow

v2 adds `initialValues`, dynamic `optionsFrom`, `string-list`, `weekday-select`, depth-one `repeating-group`, and memory-only `attachments`. Structured values project as counts in expressions and submit through `draft`/`pluck`/`csv`; uploads precede submit and retain per-file retry. A time field binds only a `time` draft.

> **What:** a server-authored multi-step UIKit form that owns draft state and Home Assistant operations. **Read when:** adding or drawing a declarative form flow.

- Capabilities `sh.form-flow@1` and `sh.form-camera@1` admit the authored grammar. `ServerUIFormFlowEngine` is the one state machine; `ServerUIFormFlowSession` projects observable values for UIKit. `UKServerUIFormFlowFactory` opens the engine, checks submit-service availability and adapts it to `ServerUIFormSession`.
- `UKServerUIFormView` retains controls by the flow's step and field identity. `UKServerUIFormSessionViews` owns native-only rows and chrome; the generic host does not identify a feature session. `UKServerUICameraRow` draws both camera types with `FormCameraController` and `UKCameraViewfinder`. The row knows no format names or uses; it stops on every window detach, and runs JPEG encode/base64 work off the main thread.
- Controls: text, number, choice, toggle, date/time and percentage rows reuse the generic form controls. Date presets are one-choice rows with a checkmark. Button fields reuse `UKFormActionRow` (destructive fields use danger ink). Notes are wrapping footnote text. `UKFormStepFooter` owns primary and secondary actions; `UKFormBusyRow` replaces authored groups during a blocking operation.
- A primary whose last action is submit is the trailing `SheetConfirmItem` with `formflow.primary`; every other primary and the optional secondary use `UKFormStepFooter`. Disabled actions stay drawn. Later steps use the `formflow.back` chevron while Step 1 uses Cancel.
- While a flow operation is busy, Back follows the exit policy and may ask the authored confirmation.
- Cancel and swipe dismissal always enter `ServerUIFormFlowSession.exit(confirmed:)`. A busy `cancel` exits at once, `confirm` asks the authored Stop Waiting question and its authored confirm label, and a changed draft follows the authored discard policy. Done-confirm flows draw the check state and expose `formflow.done`; Done-dismiss flows run the authored success action immediately.
- Header and status copy use `UKFormChromeSections`. Status changes are announced, and status identifiers use `formflow.status`. Field identifiers are `formflow.<step>.<field>`; the gallery's simulated camera keeps `formCamera.simulate` and `formCamera.openSettings`.
- Tests: `ServerUIFormFlowEngineTests` and corpus tests own state; `UKServerUIFormFlowHostedTests` owns retained views, chrome, AX5 and camera lifecycle; `FormFlowJourneyTests` owns iPhone, Duo and iPad journeys. Reusable rows are in [form-flow-controls](../design/mockups/components/forms/form-flow-controls/README.md).

Owned files: UKAttachmentsView, UKStringListView, UKRepeatingRowsView.
