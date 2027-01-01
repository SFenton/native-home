# Room overview sheet

W06: standalone room overview tiles remain; `powerSourceId` and room-card `props.power` are retired. Compose an explicit state tile and service instead.

> **Superseded — do not extend; delete when domain migrates to Studio.**

> **What:** the room-by-room sheets behind Home's Lights chip, and the room detail they push. **Read when:** changing any of those sheets or a room page's lights sheet. Temperature, presence, air quality, doors and windows are not kinds the app knows: the maker builds those sheets in the Studio from `state-tile` nodes with a state style.

Web source: `ha-sfenton-react-dash@f5a7bf9:src/pages/AtAGlancePage.tsx:247-1077` (`LightsSheet`), reused by `DashboardViewPage.tsx:830-847`.

| Piece | Native |
|---|---|
| Titles, sections, subtitles, colors | `HassCore/Rooms/RoomOverview.swift` (pure, unit tested) |
| Group data | `HassCore/Rooms/RoomGroups.swift` (`LIGHT_GROUPS`, one list for Home and room pages) |
| Overview grid and light tile | `HassUI/UIKitPort/Features/Home/UKRoomOverview.swift` (`UKLightGroupTileView`) |

## Behavior

- **One sheet.** It opens full height (`hassSheet(height: .full)`: it pushes pages) with Close; a room tap pushes its detail page inside the sheet's own `NavigationStack` with Back (HIG: Sheets).
- **Overview sections.** Lights split into "Lights On" / "Lights Off" (active first, an empty section dropped). Headings sit inside the grid (`gridHeader()`), so every card in the sheet shares one height.
- **Room cards.** Title is the room; subtitle per web: lights "On" / "3 On" / group state ("Off"). Direction G faces (2026-10-15): a room with lights on is the lit tile, and the rest stay dark with the family glyph. The web's per-room colour washes are gone; the HassCore colour helpers stay for the web parity tests.
- **Sheet title.** On iOS 26 and later the name is centred with its state as the navigation subtitle (`RoomOverview.sheetName` and `sheetSubtitle`, `.sheetSubtitle(_:)`): Lights "3 of 12 On" or "All Off". Earlier systems keep the web title with its count ("Lights (3 On)").
- **Sheet titles.** "Lights (3 On)" / "Lights (All Off)". Detail pages take the web group title ("Living Room Lights", "Gym Light") with the live subtitle as the page's first line.
- **Room detail.** Lights: "Lights" heading, the room's group light as one full-width brightness tile when the room has several lights on a `light.` group, then each light (`LightGroupTile`: brightness tile when dimmable, else power tile; nightstands personalize to "Your Nightstand").
- **Light commands** are explicit `turn_on` / `turn_off` and brightness through `LightControl`, never `toggle` (the web sheet sends `homeassistant.toggle`; Presence Based Lighting's Presence Lock reverts toggles). This is a recorded departure from web parity. Home's detail page shows the new power at once through `OptimisticActions` with `.liveChange` (a rejected call rolls back, a PBL revert wins).
- **Equal tile heights.** Every grid uses `DynamicGridLayout(equalRowHeights: true)` inside `.equalHeightTiles()`: the tallest tile (Primary Bedroom Closet wrapping to two lines on an iPhone) sets every row's height, measured on each layout pass so it follows Dynamic Type and rotation.
- **Chip summary:** Lights counts each room light once ("All Off" / "3 On").
- **Privacy.** With `FENTON_REDACT_PRIVATE` set, a state tile whose style has `hiddenWords` draws those words in place of the line it authors, and stays dark.
- **Identifiers.** `overview.<kind>`, `overview.<kind>.section.<title>`, `overview.<kind>.room.<room>`, `overview.detail.<room>`, `overview.detail.subtitle`, `room.lightGroup.<entity>`, `room.light.<entity>`, `room.entity.<entity>`.

## Consumers

Home (chip sheets) and room pages (lights).

## Configured UIKit consumers

Schema-2 `room-overview-tile` binds a `home-status@1` room projection to the
canonical glass tile, with authored appearance/navigation. Room and sensor tiles
without a power control wrap long readings rather than claiming extra grid
tracks; the track minimum still scales with Dynamic Type (HIG Layout and
Typography). A tile that pushes a room detail remains navigable
when its reading is unavailable; this does not enable unavailable device
commands. Projection membership is
injected, never reconstructed with `RoomOverview.groups` or room ranking.
A temperature sheet is composed from generic parts: a `room-overview-tile` on an
`entity` projection of the text that holds the room's range, `state-tile` sensors
whose authored subtitle formats the number with its own unit, and `room-card` or
`state-tile` vents. A door or window is a `state-tile` whose style names its open
and closed looks; an authored subtitle that answers blank draws no line, and
VoiceOver still says the style's word.
`home-light@1` remains the room-light source for explicit on/off, dimming,
optimism, rollback and native failure feedback. A generic `state-tile` draws the
authored state and swipe; it has no light-specific renderer. A rejected call
after the optimistic timeout still shows the failed face. Actual network
lifetime, active feedback/drag and focused controls block incompatible
publication replacement or reparenting.
An overview's optional `powerSourceId` negotiates `sh.room-light-power@1` and
must match the room status source's target and exact membership. It uses
authored state-tile controls, never a widened switch-only power model. One shared
optimistic path updates the overview, group slider and member lights together;
real call lifetime still pins the source after the overlay expires.

The full domain fixture includes overview and member/detail recipes. A modal
root can bind its navigation subtitle to the live summary's `stateText` with
`sh.sheet-subtitle@1`; a modal pushed inside it shows its own subtitle, so a
room's detail is one modal wherever it opens. Keyed groups update in the mounted sheet. Their modal/local
push uses the existing sheet contract,
preserving HIG Sheets / Anatomy:
"Previous step or parent view; not for dismissing" for Back.

The bounded schema-2 source inventory allows 512 definitions (the complete
Home/Security/Climate/Camera recipe needs more than 300); document bytes, node
count and recursion limits are unchanged. Swift and Studio test both the
accepted boundary and the first rejected source.

- **Owned files** (also in `contracts/patterns.json`): `RoomGroupDetailPage.swift`, `RoomOverviewGrid.swift`, `RoomOverviewTile.swift`.
