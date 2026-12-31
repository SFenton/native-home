# Status pill

> **What:** a read-only labeled value with a toned icon. **Read when:** showing a status value (battery, next run, connection) that is not a control.

- `StatusPill(label:value:detail:symbol:tone:)` (`HassDesign/StatusPill.swift`, web `src/components/core/StatusPill.tsx`). Tones: neutral, ok (`Ink.success`), active (`Tint.water`), warning (`Ink.warning`), danger (`Ink.danger`), unavailable (`Ink.unavailable`, 4.5:1 or better on every ground); the tone colors the icon only, text stays `HassTokens.Ink`. The vacuum map's `VacuumStatusChip` (a value-only capsule) is a different shape, not a copy; it shares the tone tokens.
- One accessibility element: label, then "value, detail". Not a button; never put an action on it (use `GlassTile`).
- The authored room-device pill takes the resolved SF Symbol, including the device fallback. It does not translate it again from a web icon name.
- Lay pills out in a `DynamicGridLayout` (about 150 pt minimum, scaled with Dynamic Type) so they wrap at large text sizes.
- First used by Sprinklers.
- In a grouped `List` (for example a sheet), pass `surface: .groupedList`, which draws a solid row fill. A material over a sheet's glass smeared the content behind it (seen 2026-10-11 in the sprinkler sheet).
- Lay-out sizes: pill titles are `.footnote` or larger, never `.caption` (owner, 2026-10-24: value text stays off the smallest styles).
- **A pill that changes size tells its container (2026-11-05).** `UKStatusPillView.refresh` and `didMoveToWindow` call `ukRemeasureContainers(ifSizeChangedFrom:atWidth:)` (the pill's current width, since it wraps): a value that now wraps grows the pill and the `UKDynamicGridView` above it drops its cached tracks, also when the change happened while the page was off-window. A live tick that keeps the size does nothing. Tests: `UKHostedChipUndersizedTests` (pills in a grid, changed hosted and off-window).
