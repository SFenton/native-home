# Live Activities

## Contract v3

`HomeActivityAttributes` is the preserved Swift and APNs `attributes-type`. Each card has a `job.<id>` tag, title, SF Symbol and generic tint. `HomeActivityState` is version 3 and uses camelCase. A phase is `active`, `paused`, `waiting`, `attention` or `done`; an unknown future phase reads as active. Values are countdown, countup, percent or text. Times are Unix seconds as JSON numbers. `attention` contains severity, symbol, title, message and optional chips, never fault codes or task IDs. The APNs cap remains 4,096 bytes.

## Presentation and controls

The widget draws only published presentation and wire state. A job control with an available SF Symbol is a 44 pt round icon button; other controls are text pills. Attention always uses text pills. Pending uses the control's `pendingLabel` or `Working…`. The compact attention word is `short`, then `Help` for critical or `Check` for warning. Symbols fall back to `circle.dashed` (attention: `exclamationmark`). Generic tint tokens are `neutral`, `teal`, `cyan`, `blue`, `purple`, `pink`, `green`, `orange`, `yellow`; custom `#RRGGBB` is lifted to at least 4.5:1 on black. Publication tint `engine` preserves the engine's tint.

The attention symbol is monochrome white, centered in its severity shape at every family size; the Lock Screen and island render the same symbol. The gallery's `headline-single` scenario shows the matching Lock Screen, compact/minimal/expanded island and small surfaces together.

Only `stop`, `cancel`, `pause`, `resume`, `return`, `done` and `try_again` may run from the Lock Screen. The compiled allowlist is checked by the intent, action handler and card; publication cannot extend it. The handler checks that the live card still offers the control. Service calls stay in Home Assistant. The existing `fenton_live_activity_action` and `fenton_live_activity_dismissed` events are preserved.

## Platform and verification

The iOS widget uses ActivityKit, WidgetKit and SwiftUI; the watchOS build consumes shared Core and does not implement a separate live activity. No local entity inference is permitted. The neutral gallery is available with `FENTON_GALLERY=live-activity`; groups are `stack`, `jobs`, `headline`, `detail`, `states`, `done` and `attention`. Shared APNs fixtures are mirrored from `ha-fenton-home/tests/fixtures`; use `swift test --package-path apple` and the Live Activity journey with mocks, never live mutations.
