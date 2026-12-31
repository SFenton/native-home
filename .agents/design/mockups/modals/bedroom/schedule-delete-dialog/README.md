# Delete alarm? (modal)
> **What:** the one confirmation-dialog pattern used by the wake alarm editor and the bed alarm editor. **Read when:** you change any delete confirmation for a schedule.
- Mockup: [schedule-delete-dialog.html](schedule-delete-dialog.html) · status shipped · reviewed 2026-10-23
- Source: `apple/Sources/HassUI/Features/Bedroom/WakeLightEditor.swift`, `apple/Sources/HassUI/Features/Bedroom/BedAlarmsTab.swift` · Spec: .agents/patterns/bedroom-devices.md, room-device-sheets.md · Patterns: bedroom-devices, room-device-sheets, modal-sheet
- States covered: default (wake alarm), bed, ax5; dark and light
- Motion: dialog in (system)
- Devices: iPhone, Duo, iPad (popover drawn centred)
- Open notes: none
