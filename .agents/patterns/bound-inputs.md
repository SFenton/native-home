# Bound inputs

`sh.bound-input@1` extends the canonical bound control: color, hold-repeat, text-submit, time/date and decimal stepped sliders. JSON values cross `UKServerUIControlBinding`; scene-local values stay scalar. Number grids use `ServerUINumberGrid`: finite values, at most 10,000 steps, and decimal-safe output. A slider runs on step indexes. Color and time/date commit in a quiet period; text submits only explicitly. Hold-repeat fires first at its delay, skips while in flight, and stops on release or leaving.

Owned files: UKColorPickerControl, UKHoldRepeat, UKTextSubmitRow.
