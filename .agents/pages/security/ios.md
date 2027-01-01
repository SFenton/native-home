# Security: iPhone and iPad

> **Superseded — do not extend; delete when domain migrates to Studio.**

> **What:** how the app draws the Security page. **Read when:** changing how a published page, card or tile that Security uses is drawn.

- The page, the Security System sheet and the Quick Links entry are published layouts. The app has no security screen, sheet, chip or entity setting; it draws the parts ([state-styles](../../design/state-styles.md#cards-built-from-parts)).
- **Order:** the status rail, the Security System card, Doors, guest presence, cameras, then the car tile.
- **Card:** a badge in the mode's color, the mode with "Since …" under it, and four buttons: Disarm, Home, Away, Night. The button that matches the state fills with that mode's color and has the selected trait's words as its value.
- **Door tiles:** a tile is dark while locked or closed and fills while unlocked, open or moving; a jammed lock and a failed garage command draw the red error face. Identifiers follow the authored node ids ([action-tiles](../../patterns/action-tiles.md)).
- **Safety:** arming sends at once and Disarm asks first, with Cancel on every device (HIG: Alerts). Garage doors open on tap with no confirmation ([spec](spec.md)).
- Garage doors run `StateStyle.garageDoor`: request feedback timed by the state-styled tile, announced to VoiceOver.
- `FENTON_REDACT_PRIVATE=1` hides the words of a state tile whose style has `hiddenWords`.
