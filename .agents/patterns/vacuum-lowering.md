# Vacuum kinds built from generic parts

> **Superseded — do not extend; delete when domain migrates to Studio.**

> **What:** the `vacuum-control` kinds the compiler rewrites into generic parts, and the ones that stay native. **Read when:** you change `ServerUIVacuumLowering` or a vacuum card, row or command.

The compiler checks the document as written, then `ServerUIVacuumLowering` rewrites the kinds below. The node type, capability ids and corpus stay as they are.
A lowered node reuses `lowered.<entity id>` only for that literal entity. If another source owns the ID, the compiler leaves it untouched and allocates an unused ID for the node's reads and optimistic feedback.
Everything a lowering emits is authorable in the Studio.

| Kind | Lowers to | Parts |
|---|---|---|
| `card` | `state-tile` over a saved `robot` style | purple fill on cleaning, returning and paused (`sh.state-style-fills@1`); subtitle, progress, two discs (`sh.tile-disc-rules@1`); the grid keeps two tracks (`sh.grid-min-columns@1`), which never cap a card's span |
| `auto-clean` | `bound-control` toggle, row surface | glyph, Enabled or Paused subtitle, hint, failure caption (`sh.bound-row-parts@1`) |
| `choice` (`autoClean`) | `bound-control` toggle, tile surface | included while the skip switch is off |

## Stays native

`status`, `consumable`, every `command`, `map`, `area-editor`, `outcomes`, `notices`, `report`, `target`, `clear-area`, the `rooms` choice and the session and dock-cleaning commands draw from the native atoms.

- They need `VacuumController` or the map, or generic parts do not yet draw the same pixels and spoken labels.
- The Status, Battery and eligible Dock wrappers report their nested tile grid's height at the proposed width before first layout. The grid owns wrapping and Dynamic Type; the wrapper has no separate fixed height.
- Each Info consumable keeps one static-text row bound to its own entity box. Its title and value are read together. The Info resolver updates the glyph and ink even when a warning threshold leaves the formatted value unchanged; an unavailable reading recovers in the same row.
- `settings` stays native too: a generic choice draws differently from the settings group, which also shows rows by mode and holds a choice until Home Assistant confirms it.

## Known differences

- The error subtitle appends the sensor's own words; the old tile capitalised each word.
- The Auto-Clean glyph is one fixed colour; the old one adapted to light and dark.
