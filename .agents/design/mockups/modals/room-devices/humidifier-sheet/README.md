# Humidifier sheet (Controls, Schedules, Info) (modal)
> **What:** the humidifier sheet: mist dial and power, then Controls, Schedules and Info in the bottom bar; two columns where a split is allowed. **Read when:** you change `HumidifierSheet` or its tabs.
- Mockup: [humidifier-sheet.html](humidifier-sheet.html) · status shipped · reviewed 2026-10-23
- Source: `apple/Sources/HassUI/Features/RoomDevices/HumidifierSheet.swift, HumidifierDials.swift, HumidifierSchedulesTab.swift, HassUI/UIKitPort/ServerUI/UKServerUIRoomDeviceAtom.swift, HassUI/UIKitPort/Design/UKDialControlView.swift` (paths under `apple/Sources/` unless full) · Spec: `.agents/patterns/room-device-sheets.md, dial.md` · Patterns: room-device-sheets, dial, modal-sheet, status-pill
- States covered: controls (Auto, Manual, Sleep, off, target above 60%), tank removed, water low, unavailable, offline, schedules (loading, list, running, empty, vacation, not admin, error), info, ax5; medium/fitted do not exist
- Motion: dial handle (0.2 s), pill tone (0.6 s); transitions: present, dismiss, tab cut, push to editor
- Devices: iPhone, Duo folded, Duo unfolded landscape (two columns), iPad portrait, iPad landscape (two columns)
- On a configured command refusal, the dial returns to its confirmed value. The authored failure text appears only below
  the originating control; neighbors sharing the humidifier source retain their normal states.
- The shared-fault composition puts one warning in the Hero on every root tab, even without a Power control.
  A removed tank takes priority over low water; Target guidance and a submitting control's refusal stay in place.
- The configured Target Humidity atom opts into a visual standard-type section heading before the dial; AX5 omits that
  duplicate and keeps the wrapped dial support lines below the ring. The configured Power atom opts into the centered
  secondary `Turn On` / `Turn Off` capsule with a 44 pt hit floor; both keep the typed humidifier command policy.
- The Studio-authored root navigation subtitle reads the typed device `stateText`: unavailable power, Off, Tank Removed,
  Water Low, then Humidifying / On with rounded humidity. It is the system subtitle on iOS 26+, absent on older systems and
  never inherited by a pushed level; Back restores the current root status without remounting.
- Open notes: tab switch is a cut here (the vacuum sheet fades); `.page, height: .full` only. The matched signed replay
  covers edits on iPhone and all three Duo poses, plus iPhone Power, unavailable and refused commands. Both unfolded
  presentations were single-column. The two-column layout, largest text size and other fault states are not certified.
