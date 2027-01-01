# Vacation and Solo Trip (iPhone and iPad)

> **Superseded — do not extend; delete when domain migrates to Studio.**

> **What:** Settings → Vacation: the chooser, Vacation Mode and Solo Trip. **Read when:** changing `HassUI/Features/Vacation` or `HassCore/HouseholdAway`.

Spec: [spec.md](spec.md) (web source `ha-sfenton-react-dash@9ac2a46`).

## Native

- **Entry.** Settings lists Vacation (`settings.vacation`, `VacationRoute`). `VacationScreen` re-resolves the route on live state (`Vacation.route`, web `vacationFeaturePath`): an engaged vacation or Solo Trip skips the chooser, and the root swaps if the state changes while it is shown. Once an engaged page has shown, turning that mode off keeps it (`lastEngaged`) instead of dropping the person back on the chooser, as the web stays on `vacation-mode` / `solo-trip`.
- **Logic lives in HassCore**, so it is unit tested without UI:
  - `HouseholdAwayController`: the one path to `script.demo_ext_13` (`return_response`, `HassConnection.callServiceWithResponse`, sent once with no retry), revision floor, one command at a time, 10 s timeout → unknown outcome. Shared with the bedroom pages (Bed commands can be added as new `HouseholdAway.Command` cases).
  - `VacationModeController` (web `VacationModePage`): optimistic mode and checklist (`OptimisticOverlay`, live-change clear, 2 s revert), blocked enable, confirmation draft, inline date saves and invalid-date recovery.
  - `SoloTripController` (web `SoloTripPage`): traveler selection, editor, awaiting-echo states reconciled on every sensor change, optimistic end (60 s revert), return-time edits, restore choice. `SoloTripStatus` / `SoloTripNotice` mirror `SoloTripStatusSection` / `SoloTripActiveNotice`.
- **Layout.** Each page is two sections in a `DynamicGridLayout` (min 340 pt, 2 columns), so they sit side by side on iPad and unfolded Duo and stack on iPhone and folded Duo (web `ResponsiveSectionGrid`). Not a split view: the pages are Settings details and push in every pose until the Settings leading-pane split lands (split-view.md). HIG: Layout.
- **Sheets.** Confirm Vacation and Schedule Solo Trip are `.sheet`s with Cancel (HIG: Sheets; a form sheet on iPad). The Solo Trip sheet stays open and cannot be swiped away while the schedule waits for Home Assistant's echo.
- **Controls.** Vacation Mode and Solo Trip are `GlassTile` toggles; travelers are `GlassTile`s with the `.isSelected` trait added locally until `GlassTile` gets its `.selection` kind (owned by the room pages lane); checklist rows are toggle buttons with Checked / Not checked values in a `ModuleList`, under a `PageSectionHeader` on the page (HIG: Toggles).
- **Dates** use `ScheduleDateFields` ([pattern](../../patterns/schedule-date-fields.md)). Fields that write to Home Assistant at once (Vacation Dates, Solo Trip return) commit after 0.9 s without a change, so turning a wheel sends one call (spec open question 1). The sheets keep drafts and send on confirm.
- **Departures from web (owner, 2026-10-13):**
  - Each moment is one date-and-time picker (web: four Date/Time fields). The paired control's role sets both the visible and VoiceOver labels: Vacation uses "Starts"/"Ends", Solo Trip uses "Departs"/"Returns". The single Solo return field keeps its authored title.
  - Turning an engaged Vacation Mode off asks first: alert "Turn Off Vacation Mode?" (`AlertCopy.turnOffVacation`), a plain **Turn Off** and **Cancel** (alert-conventions, 2026-10-24: only a loss of data is destructive; the owner approved "Turn Off" over "Yes", 2026-10-13).
  - No section title repeats the navigation title on Vacation Mode or Solo Trip; the description stays.
  - The Vacation Mode section shows no Household Away command error. The web's per-page controller made that error Vacation-only; the native controller is shared, so it carried Solo Trip errors ("could not apply the Solo Trip change") onto Vacation Mode.
  - Confirmed vacation dates stay on screen until both `input_datetime` helpers echo (10 s fallback). The helpers echo one at a time, and in between the new start against the previous end flashed the range error.
  - "Setup required" (alert and subtitles) waits 5 s of continuous `command_available: false` (unavailable at launch shows at once). `sensor.demo_status_1` compares status with journal only when a status arrives, so each transition can publish one mismatched status.
  - `expected_revision_mismatch`, `request_in_progress` and `invalid_journal_contract` refusals wait up to 1.5 s for the sensor and resend with its revision, up to three times; `indeterminate` (the script's own echo timeout) counts as accepted and the page waits for the sensor. The web reports all of these as "could not apply".
- Departure from web parity (decided 2026-10-24, `proposals/copy-wording` row 9): the chooser row says "Needs setup in Home Assistant", plain text. The web's "Home Assistant Setup · Learn More" reads as a link but has no target (spec open question 2).
- Departure from web parity (row 8): while a trip runs, the "<Traveler> Away" title appears once, on the notice box; the web also repeats it as the status section title. `SoloTripStatus.make` returns no title when it shows the active notice.

## Server-driven integration

`UKServerUIAwayProvider` receives one shared Household Away controller, explicit `Vacation.Targets`, the canonical Vacation
and Solo Trip models, stable resident keys and a current-session check. The document composes chooser/detail pages, date
editors, status/restore sections and the existing tile models; it cannot choose a raw service or dispatch a compiled screen.
Both compile-time domains and native target preflight must pass. Confirmations revalidate the captured plan before commands.
The publication guard includes the real command and accepted-awaiting-echo lifetimes, including confirmed vacation dates.
The existing HIG Layout, Sheets and Toggles decisions above remain the target. Shell-level conditional section headings,
route-on-engaged entry and pinned editor actions still need integration before claiming production parity.

## Tests

- Unit (`HassCoreTests`): `HouseholdAwayContractTests`, `HouseholdAwayControllerTests`, `VacationConfigTests`, `VacationModeControllerTests`, `SoloTripControllerTests`.
- Hosted (`HassUITests/VacationViewTests`): every page in every fixture scenario, both sheets, the gallery house's echoes.
- Journeys run on the `vacation` gallery page (`FENTON_GALLERY=vacation`, `FENTON_GALLERY_AWAY=<scenario>`): a fixture house that echoes like Home Assistant, so no journey changes the real house. Audits with AX5 relaunch on every page and sheet, AX5 reachability (one test per page), screenshots (`vacation-<page>-<orientation>`). One read-only live journey opens Settings → Vacation on the real server.
