# Add Item scanner (modal)
> **What:** the three-step Add Item sheet: barcode (or typed name), expiration date, review, adding and Close; one full-height production-rendered form sheet. **Read when:** you change the server-driven scan form, model or camera controller.
- Mockup: [scan-item-sheet.html](scan-item-sheet.html) · status shipped · reviewed 2026-12-07
- Sources: `apple/Sources/HassUI/UIKitPort/ServerUI/{UKServerUIFormView,UKServerUIFormFlowFactory,UKServerUIBarcodeScannerRow,UKServerUIPhotoCaptureRow,UKServerUIScanForm}.swift`, `apple/Sources/HassUI/UIKitPort/Features/Camera/UKScanViewfinder.swift`, `apple/Sources/HassUI/Features/Camera/FormCamera.swift`, `apple/Sources/HassCore/ServerUIFormFlow/ServerUIFormFlowEngine.swift`, the Studio form-flow publication
- Spec: `.agents/pages/inventory/spec.md`, `ios.md` · patterns: modal-sheet, floating-actions, info-box, server-ui-form-flow
- States: default, processing, barcode found/not found/failed, camera unavailable/denied/starting, simulated, expiry camera/manual/read/not found/failed, review in web order, add error, adding with cancel-while-busy, added with Close, AX5
- Geometry: one preview; 4:5 in portrait and 16:9 in landscape when space permits, capped at 400 pt from the sheet scroller's
  visible space after the rows above the card, manual entry and the pinned footer. A measured content floor keeps the active stack,
  status pill and spacing separate. When the floor cannot fit at default text sizes, the form scrolls only enough, once per geometry
  or step change, to keep manual entry 16 pt above the footer; a person's own scroll is never overridden. AX5 can grow the card and
  scroll the form. Geometry is recomputed after rotation, fold and text-size layout changes; the sheet uses only its full-height detent.
- Feedback: the result status row follows the header; info, warning and error carry an icon and text; scan status alone opts into AX vertical stacking; VoiceOver announces a changed status
- Motion: step changes are cuts; the camera status arc and quantity stepper keep the recorded rules
- Devices: iPhone, Duo folded and unfolded in both orientations, and iPad in both orientations are mocked.
  - Passing: the iPhone, iPad and Duo portrait simulator journeys and accessibility audits.
  - Outstanding: Duo landscape journeys and the Duo rotation round trip (blocked by the Duo pose tooling).
  - Outstanding: physical-device evidence and full accessibility-tree certification.
- Modal chrome: the full-height form keeps the shared sheet grabber and rail policy: no grabber on iPhone/iPad, a grabber on the Duo full-height sheet, none while Add is in flight, and the sheet's bar items in the Duo rail
- Copy: every location fallback says “app default”; it never says “current page default”, because the flow is publisher data and cannot know the opening page.
- Exit: lookups and reads never ask “Stop Waiting?”; a draft (a scanned barcode or typed name counts) asks “Discard changes?” on Cancel or swipe-down, also while a lookup or read runs, and discarding cancels that work; Back returns one step without asking; Add asks “Stop Waiting?” instead; Close completes a successful add
