# Task sheet (create and edit) (modal)
> **What:** New Task and Edit Task for Choreapp chores, with recurrence, due date and delete. **Read when:** you change the task form, its footers or its delete flow.
- Mockup: [donetick-task-sheet.html](donetick-task-sheet.html) · status shipped · reviewed 2026-10-23
- Source: `apple/Sources/HassUI/UIKitPort/Features/Chores/UKTodoForms.swift`, `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIFormView.swift`, `apple/Sources/HassUI/Features/Chores/DonetickTaskFields.swift` (the publication authors the layout) · Spec: `.agents/pages/chores/spec.md`, `ios.md`, patterns `schedule-date-fields` · Patterns: modal-sheet, schedule-date-fields
- States covered: default (create), loading task, load error, offline, create-filled, due, interval, days of week, edit, edit-changed, saving, create error, delete confirm, full sheet, closed, ax5; dark and light
- Motion: confirm busy arc; present and dismiss
- Devices: iPhone, Duo folded and unfolded, iPad portrait and landscape. The Chores root uses a trailing column with Close in split windows, a full form sheet with Cancel elsewhere.
- Open notes: the delete popover anchor on iPad is not verified.
