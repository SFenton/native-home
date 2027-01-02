# Page indicator

> **What:** the one page indicator for every paging row and carousel (Food suggestions, the Weather sheet, the hourly rows). **Read when:** adding a carousel, or any control that pages.

- `PageIndicator(page:pageCount:label:identifier:ink:onSelect:)` (`HassDesign/PageIndicator.swift`). The app draws it (a wider capsule for the current page and small dots in the card's ink, `quickTransition` 0.2 s), so it follows the card ink instead of the system's `UIPageControl` colours (owner, 2026-10-24: option A of `proposals/page-indicators`).
- **Tap to move.** The strip is full width and at least 44 pt tall and is two tap zones: the leading half goes back one page, the trailing half forward (HIG, Page controls). It does nothing past either end.
- **One accessibility element.** Label (what pages, e.g. "Suggestion page"), value "Page 2 of 5", an adjustable action (swipe up and down) and the identifier. The tap zones are for touch; assistive technology pages with the adjustable action.
- **Dots up to ten pages**; from eleven pages the dots give way to a "4 of 12" label in the same strip with the same tap zones (`PageIndicator.dotLimit`, `showsCount(pageCount:)`). The hourly row reaches 12 pages at AX5.
- **The carousel** (`sh.carousel@1`, `UKCarouselView`) owns this indicator for static and repeating tracks. The document sets `sizing` (`count` or `width`), snap and peek; W18's modal carousel retains its separate `UKPagedRowView`.
- **Previous and next** (`buttons`, regular width only) default to 44 pt targets beside the indicator. UIKit dims the footer glyph to 55% when disabled; edges reserve 52 pt each when more than one page exists.
- `buttonPlacement: edges` flanks the track when it can keep a 44 pt viewport. `pill-dots` uses 18×7 active / 7×7 inactive marks and 30×44 targets, switching to count only when marks overflow; `dots` switches above ten.
  VoiceOver reads strip, buttons, then indicator; reflow retains the anchored record.
- **Repeat feedback** (`sh.repeat-presentation@1`) is opt-in. Only the loading label is spoken; the visual placeholders can page.
  Center natural-width placeholder art and start actual records on page one.
  Cell and leading-footnote minimums admit Dynamic Type growth. Hiding stale copy retains records and page
  ([HIG: Loading](https://developer.apple.com/design/human-interface-guidelines/loading), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)).
- HIG, Page controls: the indicator stays the one place that names the page. The buttons add a second route for pointer and keyboard use and never replace it.
- **Moves report back.** `UKPagedRowView` calls `onFirstVisibleChange` when a requested move settles, animated or a jump.
- Reduce Motion is read through `UKMotion.reduceMotion`, so a test can set it. The indicator, the buttons and the adjustable value then follow `page` after Next, a tap on a half, or a VoiceOver swipe.
- Consumers: `SuggestedRecipesCarousel` (Food), `WeatherPagedCarousel` (W18 Weather sheet), and `UKCarouselView`. A new carousel uses this component; never draw dots by hand.
- Tests: `PageIndicatorTests` (rules), `PageIndicatorTapTests` (hosted: one named 44 pt element; the macOS tree does not expose the adjustable value or take a click on it), `WeatherJourneyTests.testSheetCarouselScrolls` (device).

Owned files: `PagedRowMetrics.swift`, `UKPaging.swift`.
