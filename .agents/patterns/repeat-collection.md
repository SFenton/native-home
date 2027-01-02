# Repeat collection

The configured repeat is a list, grid or horizontal [carousel](carousel.md). The page host owns one vertical scroller; inline collections are measured without scrolling. Record keys are NFC-normalized and typed. A header has section scope, never item or index scope. Reuse is keyed by row identity, not by slot position. The carousel owns its non-paging scroll, page stops, placeholders and states; `repeat.props.carousel` uses the shared `count` or `width` sizing.

Controls write local state. Search and filters can produce no-match; sort alone cannot. Pull refresh preserves existing rows. A page-hosted repeat owns its collection control; inline repeats route the enclosing page's control to all opted-in flows and finish after they complete. The action layer retains confirmed removals while Undo is available, and reverses synchronously before its service call.

HIG: Lists and tables, Collection views, Search fields, Accessibility, and Undo. The UIKit list owns swipe and context menus; VoiceOver receives equivalent custom actions.
