# Carousel

`UKCarouselView` owns static heterogeneous pages and data-backed repeat carousels. `ServerUICarouselLayout` is the pure, shared three-pass geometry (edges, peek, item width); `carousel-layout.json` is the lockstep Studio vector corpus. `page` has one arbitrary direct child per page; `count` and `width` chunk uniform children and records. `snap: item` is distinct from page stops, which drive chrome and accessibility.

The track measures real children; static content invalidates when child or text size changes. Repeat cells are keyed and reuse their hosts, with a 100-cell measurement window and monotonic growth. Hidden static pages are excluded from layout and VoiceOver. The footer and 44-point edge buttons use the shared [page indicator](page-indicator.md); `pill-dots` overflow switches to a count without overlapping chrome. The track recognizes tile swipes even with one page, is a width-filling stack measure, and honors RTL, keyboard, Reduce Motion and VoiceOver. HIG: Collection views, Page controls, Accessibility, Gestures.

Tests: `ServerUICarouselTests`, `UKHostedCarouselTests`.

Disabled paging controls fade once to 55%, never through a second plain button fade; disabled glyphs retain 3:1 contrast.
