# Form-flow controls (component)

> **What:** the native UIKit controls used by every server-authored multi-step form. **Read when:** changing a form-flow row, action, busy state or completion state.

- Mockup: [form-flow-controls.html](form-flow-controls.html) · status shipped
- Sources: `UKServerUIBarcodeScannerRow.swift`, `UKServerUIPhotoCaptureRow.swift`, `UKFormStepFooter.swift`, `UKFormBusyRow.swift`, `UKFormActionRow.swift`, `UKFormDatePresetsView.swift`, `UKServerUIFormView.swift`
- Spec: `.agents/patterns/server-ui-form-flow.md` · Patterns: server-ui-form-flow, modal-sheet, option-picker, info-box
- States: armed/starting/denied/unavailable/simulated barcode; photo and shutter; date presets (none/selected/disabled); action (default/destructive/disabled); note; busy; one- and two-button footer; error/status; Done; AX5
- Motion: step changes are cuts. The native camera arc and system progress indicator keep their system motion; all camera actions stop when detached.
- Devices: iPhone, Duo folded and unfolded in both orientations, and iPad portrait/landscape.
- Accessibility: field identifiers are `formflow.<step>.<field>`; camera simulation is `scan.simulate`; primary, secondary, Back, status, busy and Done use stable shared identifiers. AX5 wraps and moves pinned footer actions into the form.
