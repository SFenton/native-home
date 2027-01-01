# Action toast

> **What:** one scene-owned floating card for successful action Undo and action failures. **Read when:** changing action feedback, layout notices, or the toast's accessibility and motion.

- **Canonical:** `UKActionToastView` and `UKActionToastHost` in `HassUI/UIKitPort/Design/UKActionToast.swift`; `UKNoticeCard` in `UKNoticeCard.swift` shares the Liquid Glass material with layout notices.
- **Geometry:** 52 pt minimum, 420 pt maximum, 26 pt radius, 16 pt leading and 8 pt trailing padding, 10 pt vertical padding. The Undo button has a 44 pt target. At accessibility text sizes the content stacks vertically and the message is not truncated.
- **Behavior:** only successful sequences offer Undo; a subsequent optimistic timeout withdraws it. One toast replaces another. A failed Undo replaces the button with a 4 s error card. The view does not steal focus; VoiceOver and Switch Control suppress auto-dismiss and provide Escape/Dismiss. Touch pauses the timer; a downward swipe dismisses it.
- **Motion:** `UKMotion.animate(.standard, reduced: .reducedMoment)`; a 12 pt rise and fade, with fade only under Reduce Motion.
- **Tests:** `UKActionToastHostedTests` checks geometry, Undo hit targets, Escape and the failure face. The `action-engine` gallery is isolated and never sends Home Assistant commands.

See [repeat collection](repeat-collection.md) for keyed rows, section scope and retained actions.
