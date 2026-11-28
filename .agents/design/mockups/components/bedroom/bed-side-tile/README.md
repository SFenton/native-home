# Bed side and wake light tiles (component)
> **What:** Bedroom 1's bed side and provider-backed Wake tiles, using GlassTile in the heating, cooling and lights families. A bed side has a Power disc; Wake has a separate provider feedback line and no disc. **Read when:** you change the Bedroom 1 tiles or their subtitles.
- Mockup: [bed-side-tile.html](bed-side-tile.html) · status in-flight:claude/tile-rollout · reviewed 2026-10-23
- Source: `apple/Sources/HassUI/UIKitPort/Design/UKGlassTileView.swift`, `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIStateTileViews.swift` (the generic and legacy Wake projections share the controller face) · Spec: .agents/patterns/bedroom-devices.md, entity-tile.md · Patterns: bedroom-devices, entity-tile, motion
- States covered: bed states (heating, idle, cooling, off, unavailable, ringing, hot flash, Solo Trip, Power refused), wake states (armed, active, recovering, none, blocked, vacation, unavailable), in the Sleep & Wake grid, ax5
- Motion: tile colour fade (state 0.6 s), countdown tick (no animation)
- Devices: iPhone and iPad size classes
- Open notes: idle tile is filled (doc says dark); ringing does not change the tile
- Change log: 2026-10-28 tile rollout R: bed sides gain a toggle-styled Power disc (off is confirmed); BedSideTile and WakeLightTile deleted, the gallery draws the room page's cards.
