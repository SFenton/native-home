# Occupancy overview (modal)
> **What:** Home's Occupancy sheet groups rooms into Occupied, Clear, and Unavailable. **Read when:** changing its authored layout, subtitle or the redacted build.
- Mockup: [room-overview-occupancy.html](room-overview-occupancy.html) · status shipped · reviewed 2026-10-23
- Source: `HassUI/UIKitPort/ServerUI/UKServerUIPage.swift`, `HassCore/ServerUIComposition/ServerUIHomeStatus.swift`, `ServerUIGridGroups.swift` · Spec: `.agents/pages/home/spec.md`, `.agents/pages/home/ios.md`, `.agents/patterns/room-overview-sheet.md` · Patterns: room-overview-sheet, modal-sheet, dynamic-grid, entity-tile, status-rail
- States covered: default (large, the one detent), loading (empty store), error (unavailable entities), offline, reconnecting, long-text (xxxLarge), ax5, pushed room, closed (the presenter); dark and light side by side in the States gallery; quiet (all clear), redacted (FENTON_REDACT_PRIVATE)
- Motion: room becomes occupied, moves groups and updates the mounted navigation subtitle. Transitions: present, push, pop, dismiss
- Devices: iPhone, Duo folded, Duo unfolded landscape, iPad portrait and landscape (704 pt page sheet on iPad and the unfolded Duo)
- Notes: unavailable room cards still push; the detail is read-only. Debug redaction hides the count, room and sensor readings and keeps one neutral Rooms group.
