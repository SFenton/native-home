# Badges

> **What:** a count or short text on the top trailing corner of a tile or chip. **Read when:** a node shows a count or word about itself.

- `sh.badges@1`: `ServerUILayoutRules.badgeFace` gives text and optional spoken words; `UKServerUIBadgeViews.show(_:on:)` draws the capsule (HIG, Badging). `sh.badge-nodes@1` adds settings links and avatar surfaces; `sh.badge-spoken@1` adds spoken words; `sh.shell-profile@1` authors the header profile look and badge.
- A badge run that finds the text it already shows draws nothing and counts `logic.skippedEqual` ([logic-evaluation](../testing/apple/logic-evaluation.md)).
- A value of 0 or empty text draws nothing. The badge keeps what it showed while its value loads, so a reconnect never blanks it.
- A badge can be a count of several entities (`sh.count@1`, [logic-evaluation](../testing/apple/logic-evaluation.md)). A person-filtered count keeps what it showed until the viewer is known; a count nothing can answer yet keeps it too, and one it cannot answer at all draws nothing.
- VoiceOver reads it as its own element, labelled "Badge, 3"; with no text it is not an element.
- Tests: `ServerUILayoutTests`, `ServerUIParityRoundOneHostedTests`, `ServerUICountHostedTests` (a count badge, with and without a viewer filter, on iPhone, Duo and iPad).
