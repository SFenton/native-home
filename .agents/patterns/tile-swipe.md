# Tile swipe, words and ink

> **What:** the three tile-contract capabilities the native app draws on a tile. **Read when:** touching a tile's swipe, state line or idle ink. Grid groups: [dynamic-grid](dynamic-grid.md).

Code: `UKTileSwipeController`, `HassDesign/TileSwipe`, `TileInkDefault`.

## Swipe to adjust (`sh.tile-swipe@1`)

- A horizontal drag sets the number under the finger: absolute, snapped to `step`, clamped, mirrored in right to left.
- One call on release, only if the value changed. A cancel, scroll, edge swipe, fold or leaving the app sends nothing.
- Band and state line follow the finger with no `configure`. A live state change that arrives mid-drag is drawn after release: at once when the release sends nothing, and under the optimistic value when it commits, where it shows when the hold ends.
- The tile lifts 1.03, none with Reduce Motion. A bubble names the value above the tile.
- Bubble: dark capsule, 32 pt tall, 60 pt wide at least, 12 pt padding, semibold 15 pt monospaced digits.
- Bubble at accessibility sizes: 44 pt tall, 84 pt wide at least. At most the tile's width, 8 pt clear above, 4 pt inside the scroller's top.
- A tick at each detent line crossed, ends included, one per sample, never on the first.
- Absent means off: no pan, no adjustable trait, no hint. Existing light tiles keep the 0 to 100 by 10 brightness swipe.
- A generic `state-tile` can author `rest: none | grabber`, `zeroWord`, `zeroAction` and `enabledWhen` (`sh.tile-swipe-options@2`). `none` is the default; `grabber` needs `band` and is only drawn while enabled and available. The minimum may say `zeroWord` and send `zeroAction` instead of the ordinary action.
- The grabber is a 4 pt vertical capsule (up to 24 pt tall), inside the band edge, above the band and shade but below glyph and text. At off it sits 6 pt from the leading edge; at full it clears a trailing disc or chevron by 6 pt. It mirrors in RTL. Text clears a disc by 6 pt and a chevron alone by 14 pt. It fades to a stronger alpha while dragging and follows external level changes with the band; releasing immediately restores rest alpha. High contrast and Reduce Transparency increase opacity.
- State tiles use the same regular height and layout; `glyphPlacement` is the only tile-layout option (`sh.tile-layout-options@2`). Section and stack density are separate.
- VoiceOver: adjustable, the value, increment and decrement by one detent, named actions "Increase" and "Decrease" plus the label.
- Not the swipe: a vertical start, a disc, a horizontal scroller above, the edge pans, another tile dragging.
- HIG: Sliders, Gestures, Accessibility. Volume departure: [entity-tile](entity-tile.md).

## State words (`sh.state-words@1`)

- A brightness tile and room overview tile say the document's `on`, `off`, `unavailable`, `count`, `level` as applicable.
- `count` holds `{count}`, `level` holds `{value}`. The state line, the spoken value and the bubble use them; production's text fills the rest.

## Tile ink (`sh.tile-ink-default@1`)

- A document that declares it draws an idle or tinted icon with no colour of its own, and the state line, in the primary ink.
- Primary is white on a dark face and black on a light sheet. Lit, filled, error, authored tint and family keep their ink.
- A warning's state line is primary on every dark face; its icon keeps the amber, so shape or icon carries the state beside colour.
- Unavailable stays grey at 50%, a read-only state tile included.
- A document without the id keeps today's grey.
