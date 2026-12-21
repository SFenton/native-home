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
- The swipe band is inset 3 pt, with a continuous radius up to 19 pt, and stops 8 pt before inline controls or above a below rail. The grabber is a sharp 11 by 30 pt capsule (13 by 36 pt while dragging), 5 pt inside the band edge and at least 6 pt inside the track; it mirrors in RTL. The grabber sits above the band and finish but below glyph and text, which keep their normal clearance from controls. It uses cached sharp and frosted sprites; rectangular clips split it at the tight ink range, with no live blur or masks. The frosted sprite is 24%/30% (rest/drag) under white ink and 62%/72% under dark ink; High Contrast and Reduce Transparency use a sharp sprite at 16%/30% (plus 6% while dragging) instead. Releasing immediately restores rest size and opacity. Inline discs sit on the resting ground.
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

## Guards

- `tile-swipe/no-live-tile-blur-or-masks`: The tile face uses cached sprites and rectangular scissors, never live blur, layer masks or layer shadows.

## Rung 0

Apple's [CALayer](https://developer.apple.com/documentation/quartzcore/calayer) provides `masksToBounds` and `cornerRadius`; UIKit provides `UIVisualEffectView` for live materials; [Accelerate](https://developer.apple.com/documentation/accelerate) provides `vImageBoxConvolve_ARGB8888`. The rectangular scissor uses `masksToBounds` only on axis-aligned, square clips; the pill's blur is pre-baked with three Accelerate box passes, not a live material or a tile-layer mask. A live material would add a backdrop dependency and render cost to each 120 Hz drag, and a mask would add an offscreen pass to the tile; the split instead shares two cached sprites and keeps ink above them.
