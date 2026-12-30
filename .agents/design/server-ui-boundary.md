# Layout recovery boundary

> **What:** what the server-driven root shows while no published layout is on screen: its states, their actions, placement and words. **Read when:** you touch `UKServerUIRecoveryBoundary.swift`, the production host's recovery ground, or the boundary copy.

- Mockup: [server-ui-boundary](mockups/pages/shell/server-ui-boundary/server-ui-boundary.html). Earlier wording round: [server-ui-boundary-copy](mockups/proposals/server-ui-boundary-copy/server-ui-boundary-copy.html).
- Transport and cache: [architecture](../platforms/apple/architecture.md#server-driven-root).
- HIG: Loading, Feedback, Writing, Buttons, Alerts, Designing for iPhone Duo.

## When it shows

- Only while the root has no layout on screen. A last good layout stays on screen through every state below; a problem then shows as [the notice](#the-notice).
- After sign-in the sign-in layer holds until a layout commits or the first-load deadline passes (`awaitFirstLayout`), so the waiting state is seen only when the layout is late.

## States

`UKServerUIProductionHost.Boundary` picks one state from the publication's remote state and status.

| State | When | Glyph | Title | Try Again |
|---|---|---|---|---|
| Waiting | The subscription has not answered, or a published layout is being prepared | `arrow.down.circle` | Getting Your Layout… | no |
| Nothing published | Home Assistant answered and holds no layout | `exclamationmark.triangle` | No Layout Published | yes |
| Update | The published layout names a capability this build lacks | `arrow.down.app` | Update Required | no |
| No answer | The first-load deadline passed | `exclamationmark.triangle` | Couldn't Get Layout | yes |
| Refused | Home Assistant refused the request, as it does while it restarts | `exclamationmark.triangle` | Couldn't Get Layout | yes |
| Failed | The layout was rejected or could not be saved, or a downloaded replacement for an undrawable saved copy failed too | `exclamationmark.triangle` | Couldn't Open Layout | yes |

The messages are the strings in `UKServerUIRecoveryBoundary.swift`.

## Rules

1. **One component.** Each state is a `UKStateMessageView` ([state-message](../patterns/state-message.md)) on the backdrop's base colour, with no header, tab bar or wallpaper.
2. **Placement.** The state is centred in the space above the plain buttons. The column scrolls when large text makes it taller than the safe area.
3. **Hinge.** On a window with a hinge band the whole column sits in the leading region ([hinge-avoidance](../patterns/hinge-avoidance.md)). Lying flat it is centred.
4. **One prominent action.** Try Again is the only prominent button, and it shows only where a retry can help. The update state has none. While a retry runs the state stays up and the button shows its busy title, "Trying Again…" (`BoundaryCopy.tryingAgain`).
5. **Sign Out** is a red pill (`UKPrimaryButton`, `prominence: .destructive`: the 50 pt capsule filled `#D93025` with a white label), as wide as its title and centred below the state, on every state, because the boundary has no other way out.
6. **It asks first** with an alert that has Cancel and a destructive confirming button ([alerts](../patterns/alerts.md)). It presents `AlertCopy.signOut`, and its failure presents `AlertCopy.signOutFailed(device:)`, which names "this iPhone" or "this iPad".
7. **No spinner and no skeleton.** The waiting state is a still glyph and words. When the deadline passes it becomes the failed state, which says what to do.
8. **A message names only the actions on screen.**
9. **Words.** The strings are compiled boundary copy (`UKServerUIProductionHost.BoundaryCopy` and `Boundary`, in `UKServerUIRecoveryBoundary.swift`; [copy](../patterns/copy.md#inline-or-slot)): never in the table, never a literal in the host. A visible progress title ends in `…`.
10. **Motion.** A change of state swaps the view in place with no animation.
11. **The saved copy is the app's business.** The person is never asked to clear it. One that passes its checks but cannot be drawn is dropped and downloaded again by itself while the waiting state shows. Try Again drops one that was refused before it asks again. A refusal or silence from Home Assistant never drops it.

## The notice

While a layout is on screen a problem is a glass card (`UKServerUILayoutNoticeView`) above the tab bar, never an alert and never a replacement for the page. Mockup: [layout-update-retry](mockups/flows/layout-update-retry/layout-update-retry.html).

1. **Words are compiled** (`UKServerUILayoutNotice`), one message per cause: a reason, then something to do, never the app's name (owner, 2026-12-29). The boundary's messages follow the same rule. A publication's `bootstrap.recovery` is accepted and ignored; the Studio does not offer it.
2. **Try Again starts over like a new sign-in, keeping the page** (`UKServerUIProductionRuntime.retry`): it verifies the signed-in user if that had failed, forgets that content was refused earlier, resubscribes, and returns only when the answer was accepted or refused, or after 15 s.
3. **Progress sits on the button** for at least 0.6 s. The card keeps its words and Close is off meanwhile. A repeat failure is announced again.
4. **A second refusal** after Try Again no longer blames a restart: it asks for the integration to be checked.
5. **Update Required** shows when the new layout needs a newer app. It has Close and no Try Again.
6. **A confirmed layout clears an earlier failure.** When Home Assistant answers that the layout on screen is its newest, the status is ready.
7. **Close** hides that problem until it changes or happens again.
8. **Placement.** 8 pt above the tab bar or home indicator, 16 pt side margins, at most 420 pt wide, centred; partly folded it is centred in the leading region. At the accessibility text sizes the words sit below the glyph and Close, at the card's full width.
9. **Identifiers.** `server-ui.production.status` (the card), `.refresh` (Try Again), `.dismiss` (Close).

10. **A changed house configuration waits by itself.** If someone is editing or a command is running, it applies when that ends, with no card. The card shows only when the configuration no longer fits the layout.
11. **A link is never a card.** It closes what is open and asks with the form's own discard prompt ([routes](../patterns/routes.md#leaving-what-is-open)).

## Identifiers and VoiceOver

| Element | Identifier | VoiceOver |
|---|---|---|
| The state | `server-ui.production.recovery` | The title is a heading, then the message; the glyph is hidden |
| Try Again | `server-ui.production.retry` | Its title |
| Sign Out | `server-ui.production.signOut` | Its title |

Reading order: title, message, Try Again, Sign Out.
