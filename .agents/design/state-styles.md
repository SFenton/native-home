# State styles

> **What:** the authored style library, the request phase and generic tile rendering. **Read when:** changing state-tile configuration, style presets, feedback or cards built from parts.

Mockup: [state-style-library](mockups/proposals/state-style-library/state-style-library.html).

## Authored styles

- `sh.state-style@1` carries a document `stateStyles` library and each `state-tile` binds to an authored `styleId`. There are no built-in styles, `base` inheritance or `builtIn` wire fields. An unknown style is refused as `invalid_reference` at the binding; absent style data is not a fallback.
- A style names its domain, a state map and a fallback. A rule owns its state class, active face, optional words, icon, fill, ink, effects and haptics. The colour layer is cosmetic: `unlit` and `lit` choose the face of a resting or in-progress state; warning, error and unknown inks follow their classes and cannot be overridden by colour.
- `unavailable` and `unknown` are the unknown class. An unlisted state is not reported as a built-in style special case; a missing style is a validation error.
- Studio supplies presets, not native built-ins. The garage, lock, blind, alarm, robot, detector, notice and switch presets are authored copies in the Studio library; a maker can edit a copied style. The Binary Sensor template registers detector, notice and reversed connectivity looks, matching connectivity only when `device_class == "connectivity"`.
- The native models and compiler are in `StateStyle.swift`, `ServerUIStateStyles.swift` and `ServerUICompositionCompiler.swift`. Generic native-only tests use `StateStyleFixtures.swift`, and the shared corpus carries authored styles rather than a built-in style fixture.

## Request phase

- An action that authors a request phase becomes in-progress in the same frame with its pending look, until the binding reaches a class in `holdUntil`.
- The authored timings are `lockout`, `ackTimeout`, `settleTimeout`, `errorHold` and `onTimeout` (`error` or `revert`). The app keeps optimistic in-progress, acknowledgement locking and the flap guard.
- A Home Assistant script state (`on`: in-progress) and timer (`active`: error) can carry the same phase. The pending look and script rule resolve to the same four layers, so handover redraws nothing; missing or unavailable script state uses the authored client timings.
- The one-second "Sending" flap is UI feedback, not an authored timeout. `UKStateTileTransition` holds the look until acknowledgement. Moving between two in-progress states does not repeat the announcement.
- The fixed garage and lock tile shapes are gone. Their exact look and feedback live in Studio presets and generic tile parts; their private native callers use local generic copies. The Security System is a stack of generic parts, not a dedicated card kind.

## Cards built from parts

The Security System card is a Studio template: a stack with a badge, two lines of text and `button-card` rows. Each row owns its entity, call, confirmation and colors. A maker can add, remove and rewire it.

- **Colors that follow state (`sh.ink-rules@1`):** text ink, shape fill, symbol tint, disc fill and stack surface fill or border ink accept an ink or a rule of inks. The first true case wins. A state change cross-fades.
- **A symbol on a disc (`sh.symbol-disc@1`):** `disc` is an 8 to 160 pt circle behind a symbol, centered and scaled with it.
- **Kept children:** stack `groups` and `collapse` name children, and an expanded saved component renames them together.
- **Tests:** `ServerUIInkRulesTests`, `ServerUIInkRulesHostedTests` and shared `ink-rules-*` corpus.

## Tile ink and artwork

- `sh.tile-ink@1` carries glyph tint, disc glyph tint, fill ink and cell fit. The glyph tint is not applied to unavailable state, which stays muted grey at 50%. The off disc uses `discGlyphTint` on a dark face, including errors; a filled face keeps its black 18% disc and white glyph.
- `sh.tile-artwork@1` supplies optional generic `props.artwork` for a state tile: an asset with `role: "content-image"`, or a readable `ha-entity` `entity_picture`. The asset is registered in `referencedAssets`. The native pipeline uses `UKCachedImageView` and `ImagePipeline.shared`, with fallback to the authored icon if no image loads. Artwork is a backdrop, not a tappable overlay.
- `cellFit: "natural"` keeps a tile's own height, top aligned in a taller equal-height cell. A style rule's glyph tint draws where the tile's glyph tint draws.

See [state glyph tint](state-glyph-tint.md) and [the state-styled tile](state-styled-tile.md).
