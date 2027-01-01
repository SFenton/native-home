# Bedroom devices (wake light, bed sides)

> **Superseded — do not extend; delete when domain migrates to Studio.**

> **What:** the Primary Bedroom's Wake-Light Alarms and bed sides: tiles, sheets, alarm editors, the active alarm and the Tonight/All Nights prompt. **Read when:** placing these on a page, touching wake-light or bed alarms, or changing Solo Trip bed behavior.

Web source: `ha-sfenton-react-dash@9ac2a46:src/components/hass/wakeLights/*`, `src/pages/DashboardViewPage.tsx:3522-6318` (Bed), `src/components/hass/{BedTemperatureScopePrompt,SleepypodActiveAlarmSection}.tsx`. Spec: `plans/bedroom-devices-spec.md` in the project files. Integrations: `SFenton/ha-wake-light`, `SFenton/eight_sleep`.

| Piece | File |
|---|---|
| Entity ids, sides, wake-light sources | `HassCore/Bedroom/BedroomConfig.swift` |
| Stages, levels, alarm records, schedule payloads | `HassCore/Bedroom/SleepypodSchedule.swift` |
| Wake-light contract (snapshot, commands, copy) and "Add to bed" planning | `HassCore/Bedroom/WakeLightContract.swift` |
| `return_response` service calls and command outcomes | `HassCore/Bedroom/ServiceResponses.swift` |
| Solo Trip bed scope (stand-in until the Vacation lane's `HouseholdAwayController` lands) | `HassCore/Bedroom/HouseholdAwayScope.swift` |
| Wake-light controller (optimistic intents, serialized queue) | `HassCore/Bedroom/WakeLightController.swift` |
| Bed side controller | `HassCore/Bedroom/BedSideController.swift` |
| Room bundle (wake light + both beds, provisioning) | `HassCore/Bedroom/BedroomDevices.swift` |
| Wake-light sheet shell and Wake Alarms tab | `HassUI/Features/Bedroom/WakeLightSheet.swift` |
| Wake-light Defaults tab | `HassUI/Features/Bedroom/WakeLightDefaultsTab.swift` |
| Wake-light alarm editor | `HassUI/Features/Bedroom/WakeLightEditor.swift` |
| Wake-light room tile | the room page card (`UKRoomSectionContent`); there is no dedicated tile view |
| Bed sheet shell (hero, tabs, pushed routes, power-off prompt) | `HassUI/Features/Bedroom/BedSideSheet.swift` |
| Bed dial mapping | `HassUI/Features/Bedroom/BedDial.swift` |
| Tonight or All Nights copy | `HassUI/Features/Bedroom/BedScopeCopy.swift` |
| Active alarm card (Snooze, Stop) | `HassUI/Features/Bedroom/BedActiveAlarm.swift` |
| Temperature tab (stage levels) | `HassUI/Features/Bedroom/BedScheduleTab.swift` |
| Special Modes tab (Hot Flash) | `HassUI/Features/Bedroom/BedSpecialModesTab.swift` |
| Alarms tab, day page, alarm editor | Superseded; shared controls remain in `HassUI/Features/Bedroom/BedroomComponents.swift` |
| Status tab | `HassUI/Features/Bedroom/BedStatusTab.swift` |
| Bed side room tile | the room page card (`UKRoomSectionContent`); there is no dedicated tile view |
| Shared rows, notices, choice grid, day picker | `HassUI/Features/Bedroom/BedroomComponents.swift` |

## Using it

- **Selection checkmarks (one rule).** The selected choice in a `ChoiceGrid` tile or a `WeekdayPicker` chip always draws a checkmark, with a bold (weekday) or semibold (tile) label, whatever the Differentiate Without Color setting (`selectionShowsCheckmark`). Selection is never fill and ink alone.

The room authors the wake light and each bed's navigation tile. With `sh.bedside-power-disc@1`, the attached bed controller handles Power: On is immediate; Off asks once and revalidates. A refusal restores live Power and shows "Didn't Respond" only on the submitting tile. "Open Linked-Device Alarm Editor" closes the wake-light sheet and opens that bed on Alarms (`present` with `ifPresented: "replace"`).
One `BedroomDevices` serves the page, not each tile, so both sheets share pending edits.

## Behavior

The server-driven bedroom atoms (`bedroom-provider@1`, `bedroom-config@1`, the session, drafts, editor admission and wake links) are described in [the ServerUI README](../../apple/Sources/HassUI/UIKitPort/ServerUI/README.md#bedroom-composition-atoms). The rules below hold for both the authored and the native bedroom.

- **Home Assistant wins.** Every control shows its change at once and gives way to the live state when it confirms, when a call fails or is refused, or after its revert time (wake light 8 s; bed power, target and stages 30 s; snooze/stop 10 s; alarm lists 30 s or the schedule echo).
  Bed entities keep their last state for 10 s of unavailability.
- **Wake-light commands** go through `wake_light.command` with `return_response`; `accepted` and `no_change` count as success (`no_change` drops the edit quietly), anything else rolls back and shows the copy for its error code, 10 s without a reply is a transport error. Configuration commands run one at a time; Stop Wake-Light Episode skips the queue.
  A revision conflict on the edited alarm offers "Open Latest Alarm, Replace Draft".
- **Bed target.** The dial commits on release (no debounce). During a stage it sets tonight's target only if it differs from live,
  then asks even if no write was needed. All Nights also sets that stage's `input_number`; Tonight and Cancel send nothing further.
  Outside a stage it calls the outside-schedule script only for a changed target. A phase, grid, provider or Solo Trip change drops a stale request.
  The projected dial hands its pending value to the Bed controller so an echo or refusal settles the face; an older refusal cannot take over a newer edit.
  `dial-control` with `bed-side-target@1` and legacy `bed-target` / `bed-stage` scopes may opt into `bed-scope` (`sh.bed-scope-context@1`).
  `{bed}`, `{phase}` and `{target}` resolve from the exact pending request; literal scopes remain compatible.
  The UIKit question stays an [action sheet](https://developer.apple.com/design/human-interface-guidelines/action-sheets), not a stacked page sheet.
  Anchor to the visible target handle when the full dial leaves too little room; re-evaluate that anchor when UIKit repositions the open question.
  At accessibility text sizes on iOS 26+, the dial uses UIKit's source-free action sheet with explicit Cancel and scrollable copy and actions. Earlier systems use the handle anchor.
- **Stage steppers** batch presses for 300 ms, then `input_number.demo_level_1` plus an MQTT schedule rewrite; stepping the running stage goes through tonight's target and the question.
- **Bed alarms** batch for 450 ms, then publish the side's full alarm list on `sleepypod/eight-pod/cmd/set-schedules`. Saving or deleting first sets the wake-light link for that day and time and saves nothing if that is refused.
- A weekday alarm list with an available but empty schedule shows its authored message in Dynamic Type subheadline. An unavailable schedule or failed command keeps body text rather than looking like an empty day.
- **"Add to <bed>"** (new weekly wake alarms) creates missing bed alarms and turns links on; turned off, it turns existing links off. It never deletes bed alarms. One-time alarms send `bed_sides`.
- **Solo Trip.** The home resident's side controls the whole bed through `script.demo_ext_13` (`sleepypod_command`: `set_power`, `set_outside_level`, `set_tonight_level`, `set_stage_level`, `replace_alarms`, `snooze_alarm`, `stop_alarm`); the traveler's side is read-only.
- **Layout.** Bed sheet: hero (dial, power, hint, active alarm) beside the tabs only where a split is allowed (iPad and unfolded Duo in landscape, sheet ≥ 640 pt); stacked everywhere else. Alarm day pages and editors push inside the sheet. Tabs are the sheet's bottom `modalTabBar` (`bed.tabs`, `wake.tabs`), a menu at accessibility text sizes.
- **Contrast.** The app accent (light blue) fails as text on the cards: links use `HassTokens.Ink.primary`; the wake light's Stop and Delete use `BedroomStyle.danger` filled (deep red, white label ~6:1, not system red at 3.6:1). Snooze and the power button are grey bordered capsules with primary ink;
  Add, Save and Stop Alarm use `PrimaryButtonStyle` (#0071E3, white label) and selected chips `HassTokens.Ink.actionFill`. Cards and rows sit on `HassTokens.Surface.sheetCell`; bed tiles fill with the side's action family (heating or cooling), Hot Flash with cooling, the wake light with lights (direction G).
- **Accessibility.** Dial handle reads "<Name>'s Bed target level, +3" and adjusts by one step; stage rows are adjustable; confirmation dialogs guard turning a side off and deleting alarms; every control is ≥ 44 pt.
- **Departures from web.** Bed climate mode only (the legacy Free Sleep path and its Settings tab are not ported); no debug MQTT topic; the 3 s target confirmation hold is dropped because the dial commits on release; tile titles use the bed name, not "Your Side"; the wake-light bar titles drop the room name ("Primary Bedroom Wake-Light Alarms" clipped at AX5); the traveler's side shows no disabled power button during a Solo Trip, only the "Away · Read Only" hint.
- **Tests.** `HassCoreTests/BedroomContractTests.swift`, `HassCoreTests/BedroomControllerTests.swift`, hosted renders in `HassUITests/BedroomViewTests.swift`.
