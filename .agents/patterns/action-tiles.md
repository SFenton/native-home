# Action tiles

> **What:** the generic tile action and navigation surfaces, their feedback and accessibility. **Read when:** authoring or changing tile actions, discs or navigation.

Decision: [action-navigation-tiles](../design/action-navigation-tiles.md). Architecture and tests: [architecture](../design/mockups/proposals/action-navigation-tiles/architecture.md).

## Authored surfaces

- **State tile:** `state-tile` is a generic node. It binds an entity and an authored style id; its optional discs are authored in `props` and use `action` rules. The body may run a named disc through `bodyDiscId`. The wire does not name devices, room power or preset action kinds.
- **Navigation tile:** `navigation-tile` supplies a chevron and optional discs; its action is navigation. Optional `titleProviderId` resolves a title from the configured source. `props.family` is not supported.
- **Inline alert:** `inline-alert` is an independent generic node. It carries severity, a message, optional title and symbol, and an optional labelled action. It is not an action tile. See [the inline alert design](../design/action-navigation-tiles.md).
- **Retained standalone nodes:** `room-card` (no `props.power`), `room-chip`, `room-overview-tile` (no `props.powerSourceId`), `camera-tile` and `remote-control(kind: "app")` remain. Explicit generic service actions replace retired power, script, source-selection and action tile providers.
- **Security System:** an authored stack of generic parts, not an application-specific node. See [cards built from parts](../design/state-styles.md#cards-built-from-parts).

## Actions and feedback

- A disc is a momentary action by default, and waits only for its own call. `holdsProgress` makes it tracked by the state style: the arc and tap lock stay while the class is `in-progress`, regardless of who initiated it.
- An action tile is the body plus the disc's action; a navigation tile is glyph, text and chevron; a read-only tile has no actionable disc. The body and disc never race separate optimistic commands.
- The source and authored control stay pinned during a pending command. `TileActionConfirmation.required` handles confirmation both for a disc and for a body running that same action. The 44 pt minimum hit target applies to the disc and to an inline alert's action.
- The native generic tile models and views are in HassCore `TileActions/`, HassDesign `TileActions/`, and HassUI `Features/TileActions/`. `UKServerUIStateTileParts` renders authored discs; `UKInlineAlertView` renders inline alert actions.
- The state-tile feedback and state-style request phases are described in [state styles](../design/state-styles.md).

## Layout and accessibility

- Every tile has the same minimum width (150 pt). The grid fits up to four tracks, leading aligned, with no wider tile for long text. A natural one-line face gives way to a ticker, then a ticker with the strip below when the 96 pt text floor would otherwise be crossed. See [dynamic grid](dynamic-grid.md).
- A single-action tile is one accessibility element when the disc repeats the body exactly; otherwise the body and each disc are separate elements labelled "verb title". Identifiers are `<tile-id>.action.<spec.id>`.
- A navigation tile with a disc has no outside hint; the disc's own label describes it. Selection is a selected trait, never a switch or On/Off value.
- Availability dims in place. The action set animates height on full-row tiles; ordinary tile changes use the motion rules in [motion](../design/motion.md).

**Owned files:** `StateTileLook.swift`, `StateTileLookChange.swift`, `TileActionButtonStyle.swift`, `TileActionFace.swift`, `TileActionInk.swift`, `TileActionItem.swift`, `TileActionPlacement.swift`, `TileActionSetTransition.swift`, `TileActionShape.swift`, `TileActionSlot.swift`, `TileActionStrip.swift`, `TileBehavior.swift`, `TileSelection.swift`, `TileSelectionIndicator.swift`, `TileVolumeInteraction.swift`, `TileVolumeSlider.swift`.
