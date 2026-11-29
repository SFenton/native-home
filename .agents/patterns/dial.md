# Dial and arc track

> **What:** authored display dials, stopper controls and arc tracks. **Read when:** changing `UKDialView`, `UKDialControlView`, `UKArcTrackView`, `ServerUIDial*` or `WeatherDialSpecs`.

Contract: Studio's `docs/native-composition.md` and the shared dial, dial-control and arc-track corpus.

| Piece | File |
|---|---|
| Decoded dial and arc, shape and compiler | `HassCore/ServerUIComposition/ServerUIDial.swift`, `ServerUIArcTrack.swift`, `ServerUIDialShape.swift`, `ServerUIDialCompiler.swift` |
| Geometry (share, angle, short turn, ticks, letters, flag, needle, curve, marker), shared with the Studio by the corpus | `ServerUIDialLayout.swift`, `ServerUIArcLayout.swift` |
| The weather panel's three parts as documents | `HassCore/Weather/WeatherDialSpecs.swift` |
| Dial views (display; or one or two authored stoppers) | `HassUI/UIKitPort/Design/UKDialView.swift`, `UKDialControlView.swift` |
| Dial control arithmetic and pending edits | `HassDesign/ThermostatDial/DialControlMath.swift` |
| Source and action binding | `HassUI/UIKitPort/ServerUI/UKServerUIDialControl.swift`, `UKServerUIDataParts.swift` |
| Arc view (curve, horizon, marker) | `HassUI/UIKitPort/Design/UKArcTrackView.swift` |
| Weather consumers | `UKWeatherCompassView`, `UKWeatherPressureGaugeView`, `UKWeatherSunArcView` in `HassUI/UIKitPort/Features/Home/UKWeatherViews.swift` |

- **One dial.** An authored `dial` and the weather compass and barometer are the same `UKDialView` over `ServerUIDialLayout`. The sun arc and an authored `arc-track` are the same `UKArcTrackView`.
- **Weather views hold a document.** They take a reading and draw nothing themselves. `WeatherPresentation`'s bearing helpers call `ServerUIDialLayout`, so the arithmetic exists once.
- **One interactive face.** `sh.dial-control@1` uses the thermostat's 270-degree ring and `UKDialHandleView`, taking values and closures, never an entity store. `DialControlMath` owns the grid, bounds, nearest stopper and edits. The display dial (`sh.dial@1`) remains inert.
  - The node sends all drawn stoppers in `controlValues`; a stopper sends only its own `controlValue`. Resolve again after confirmation. A node action owns one optimistic tuple; a stopper action owns only its preview.
  - Cancelling a drag sends nothing and reveals the pending submission or source. An acknowledgement does not settle pending values; an authoritative stopper change settles the tuple. Refusals roll back only the matching attempt.
  - A local rejection uses the existing error feedback. The same edit can be retried; duplicate releases inside 400 ms are ignored.
  - `sh.dial-temperature-command@1` uses typed `climate@1` instead of raw actions. Revalidate target, shape, unit and constraints before dispatch. A Home range sends one ordered command; single and Away edits send only to the selected thermostat. Topology changes invalidate held edits.
- **Values only.** Bind each entity once and update only the affected view. Unchanged readings do not redraw; layout and scrolling never write state.
- **Geometry.** Angles are degrees clockwise from 3 o'clock. The corpus pins every number to four places.
  - Ticks stand at `i / (count - 1)` of a partial sweep and `i / count` of a full turn.
  - A value is held at the ends of a partial sweep and wraps on a full turn.
  - A needle on a full turn goes the short way round (`nextTurn`: 350 to 10 is 20 degrees on).
- **Size.** A dial is as wide as its `size` (scaled with the text size to `maxPoints`) or the room it has up to `maxWidth`, `aspect` wide to 1 tall, centre `centerY` down.
  - An arc is as wide as the room up to `maxWidth`, as tall as its box's shape, at the leading edge.
  - A `UIView` draws only inside its bounds: a tick past the dial's box (the barometer's top tick) is clipped.
- **Text in the middle.** Each line is a `UKServerUIText`. The block centres on the ring unless the dial specifies a centre-text place.
- **Numeral emphasis.** The typed humidity target opts into the 76 pt readout without changing geometry or format; mist and authored defaults do not. Fit the scaled numeral and unit inside the ring, moving supporting lines below at accessibility sizes ([HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography#Supporting-Dynamic-Type)).
- **Formatted stopper caption.** An authored control can opt in with `center.caption.type: "stopper-values"` (`sh.dial-caption-context@1`). A single displayed stopper adds the dial's unit; two keep their authored order and the ` · ` separator, with no unit. Both use the authored decimal places in the device's locale. The optional exact SF Symbol is decorative.
  - In `context`, the authored name, top line and current-value template form the label. The current numeral drops trailing zeros; the caption keeps them. Caption and accessibility value use the displayed tuple through dragging, optimism, rollback and source updates.
  - At accessibility sizes, wrap the heading below the numeral and above the caption; no second VoiceOver stop ([mockup](../design/mockups/components/controls/thermostat-dial/thermostat-dial.html), [HIG VoiceOver](https://developer.apple.com/design/human-interface-guidelines/accessibility#VoiceOver)). Plain `stoppers`, text and omitted captions are unchanged.
- **Centre-text place.** A share of the height (the ring's `centerY` when absent) plus points that do not scale with text. The barometer says 0.5 and 4. A document cannot carry it yet.
  - A single line shrinks to 0.6 of its size before it is cut (`UKServerUIText.shrinksToFit`), so a value stays inside the ring at large text sizes.
- **Motion.** Only a needle moves. With `animates` on (the default) and Reduce Motion off it turns with the `standard` token, from where it stood.
  - A needle that appears (no direction, then a direction) appears in place.
  - A tick pointer, a letter, a line and an arc's marker change at once.
- **VoiceOver.** A dial or an arc is hidden, or one element named by `a11y.label` whose value is `a11y.value` or the percent of the sweep (the curve for an arc).
  - Letters and the text in the middle are never read on their own.
  - The weather panel's three are hidden: the tile that holds them carries the name and the value.
- **Direction.** A dial is an instrument in space: it keeps its places in a right-to-left layout unless `mirrors` is true. An arc mirrors unless `mirrors` is false, and then it also keeps its left-to-right place; the weather sun arc says false.
- **Authored control states.** Unavailable (no stopper value) draws only the authored unavailable readout; read-only (an unreadable or invalid limit or gap), disabled or pending hides handles and trails. A stopper handle is adjustable and has a 64 pt target. Ring-only taps move the nearest drawn stopper; inside-ring touches fall through. Selection ticks use `UKTapFeedback.step`.
  - Only humidifier dials mark the optimistic position on the rim until confirmation, refusal, expiry or unavailability. The marker has no hit target or accessibility actions ([HIG Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback)).
- **Ink.** Only a stopper rim, trail or reading may opt into `sh.dial-system-ink@1` with `{ "type": "system-ink", "role": "secondary" }`. Exact ink is unchanged. `HassTokens.RGB.Ink.secondary` follows appearance and Increase Contrast in place; the handle resolves its layer rim from its own traits.
- **Tests.** `ServerUIDialTests` (display dial), `ServerUIDialControlTests` (publication and caption cases), `ServerUIExpressionCorpusTests` and `DialControlEditorTests` (control math and editor), and `ServerUIDialHostedTests` / `ServerUIDialControlHostedTests` on iPhone, Duo and iPad. `UKHostedDialPerformanceTests` measures twenty compass needle turns on `LayoutChange` and twenty interactive control drags on the `DialDrag` signpost. No hosted dial test needs Home Assistant data.

## Where the native views differ from the Studio's preview

| What | Native | Why |
|---|---|---|
| Letter font | Semibold, rounded design, a fifth of the radius, at least 10 points | The schema has no weight or design; the compass drew this |
| Lit tick end | Round cap | The schema has no cap; the barometer drew this |
| Arc caps | Round on the curve, butt on the horizon | The schema has no cap; the sun arc drew this |
| Arc anchor | An arc that mirrors stands at the leading edge; one that does not (the weather arc) stands at the left in every direction | Production's pixels: the sun arc never moved |
| Needle glide | `standard` token: a spring of 0.3 s, no bounce, as the compass had; it also begins from the pose it is in, which only shows when a second turn interrupts the first | The contract gives no duration |
| Barometer text | Half the dial's height down plus 4 pt | A dial can state a centre-text place; the barometer does |
| Centre line fit | A single line shrinks to 0.6 before it is cut; the weather value does (as it did), the unit cuts (as it did) | A line says `overflow: truncate` to opt out |
| Amber | Integer sRGB channels in `WeatherDialSpecs` | The document owns the ink; Studio samples are illustrative |

## Weather panel

- The compass is `WeatherDialSpecs.compass()`: 104 pt scaled with `footnote` to 160, 48 ticks, north a flag, E and W only with a bearing.
- The barometer is `barometer(hasUnit:)`: 49 ticks over 250 degrees from 145, one lit, 1.4 wide, centre 0.56 down, value and unit in the middle.
- The barometer's value and unit say a scaled size (20 and 12 points) so they grow with the text as `UIFontMetrics` does. The ring fits its tile's height as well as its width.
- The sun arc is `sunArc()`: a 100 by 48 box, 200 pt at most.
- The wind tile does not measure the compass: the dial's own size is its intrinsic size.
