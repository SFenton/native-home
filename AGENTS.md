# S+H native: agent entry point

> **What:** product and architecture invariants and the workflow router. **Read when:** first; then [.agents/README.md](.agents/README.md) and [PROGRESS.md](PROGRESS.md).

## Delegated / Child-Mode Override

This block preempts all workflow routers. When the prompt begins with `TANDEM-ROLE:`, another delegated-child header, or `<gitdir>/tandem-managed.json` is present, do only the briefed role: no repository skill invocation, no subagents, no worktree/port allocation, and no commits, pushes or PRs. Write evidence only to `$TANDEM_EVIDENCE_DIR`. The parent owns coordination and delivery. `python3 tools/tandem_signoff.py role --json` reports the role; `role --shell` can recover managed environment exports.

## Invariants

- **Name.** People see **S+H**; bundle ids, groups and the `mobile_app` registration keep their technical names ([app-name](.agents/platforms/apple/app-name.md)).
- **Targets.** iPhone, iPhone Duo, iPad, Watch, widgets, Live Activities. macOS is not a target: add no macOS code, `#if os(macOS)`, destination, scheme, CI job or test step, and never extend what exists. `Package.swift` keeps `.macOS` only as the `swift test` host. Layout stays geometric, keeping a Mac possible.
- **Native.** The iOS and iPadOS app is UIKit ([uikit-port](.agents/platforms/apple/uikit-port.md)). SwiftUI serves only widgets, Live Activities, watchOS and `HassDesign`. The only WebView is the full-screen Home Assistant settings modal.
- **Apple APIs.** Confirm an unfamiliar or newer Apple API and its availability before using it (Sosumi when available, otherwise the SDK), and compile iOS code for iOS: `swift test` skips it ([api-docs](.agents/platforms/apple/api-docs.md)).
- **Source of truth.** Home Assistant owns state, automation and composition: the binary holds no page, route or layout. The app signals intent through `HassConnection.callService`, shows optimistic state only as feedback, never duplicates automation. Agents change the live server only via `tools/ha_change.py` (Studio: its CLI) ([ha-operations](.agents/platforms/apple/ha-operations.md), [studio-publication](.agents/platforms/apple/studio-publication.md)).
- **Configuration and extensibility first (99% Studio rule).** `native-home` is a pure, device-agnostic UX runtime focused on **configuration and extensibility**, **not** specific flows, devices, rooms, or non-`native-home` repos. Makers must be able to customize and build 99% of their experience in Studio (`ha-native-home-app`) out of generic base primitives and composed templates synced down as configuration; only service-level/platform plumbing (~1%, such as Sign Out, authentication, server connection, and OS permissions) belongs hardcoded here. Never add device-specific, flow-specific, or room-specific controls to the native runtime.
- **No backwards compatibility — aggressive removal.** There is one consumer of the app and one updater of configuration; backwards compatibility is **not** a requirement. When replacing or generalizing a legacy, device-specific, or duplicated control, capability shim, decoder branch, or renderer, **delete** the superseded code aggressively rather than keeping fallbacks or dual paths alive.
- **One state path.** Entity reads go through `EntityStore`, connections through `HassConnection`. No second websocket, no REST polling.
- **Main thread.** A live change to one entity costs one box update; the full-state diff runs off it; a scrolling page writes no state per frame ([performance](.agents/testing/apple/performance.md)).
- **No reload.** Views bind to per-entity boxes updated in place; a reconnect or cold launch never blanks, re-fades or reorders a screen ([connection-lifecycle](.agents/platforms/apple/connection-lifecycle.md)).
- **Layering.** `HassCore` (no UI) sits below `HassDesign` (UI over values and closures, never `EntityStore`), below `HassUI`. All form factors share Core and Design; phone and tablet share `HassUI`. Differences live in layout policies, never forked screens.
- **Layout.** iPhone is portrait-locked; Duo and iPad rotate. Folded and portrait windows are single-page; wide landscape may split. `SplitPolicy` decides by geometry, never device ([split-view](.agents/design/apple/split-view.md)).
- **Sign-in.** Sign-in uses Home Assistant's login flow; only the refresh token persists, in Keychain ([auth](.agents/platforms/apple/auth.md)).
- **Design authority.** Every UI decision cites its Apple HIG section; HIG wins over web parity, departures recorded. An optional operator-provided reference dashboard is read-only; cite `repo@sha:path:line` when supplied.
- **Pattern first.** A behavior on several screens has one record in [patterns](.agents/patterns/README.md) and one canonical component. Start at the [Generic Primitives Index](.agents/patterns/README.md#generic-primitives-index); extend it and sweep its consumers. Superseded domain patterns are not extension points.
- **Mockup atlas.** Every surface has a current iPhone, Duo and iPad mockup ([mockups](.agents/design/mockups/README.md)). Consult, update and view it in local Storybook (`npm run storybook`); never host it.
- **Tests and docs.** New logic ships with unit tests; a UI change with a UX and an accessibility test per affected family, each written for all three families. Certification needs 95% logic line coverage ([testing](.agents/testing/apple/README.md)). Swift carries DocC `///` and `// MARK: -` regions.
- **House vocabulary.** `contracts/house_scan.json` pins shrinking, exact vocabulary baselines; `python3 tools/house_scan.py --base origin/main` checks them against merge-base, and `python3 tools/house_scan.py vocabulary-baseline --write` lowers stale counts. The six pre-masked technical identifiers are `com.sfenton.home`, `group.com.sfenton.home`, `FentonHome`, `fentonhome://`, `fenton_home`, and `S+H`; never evade the scan by splitting or assembling strings.

## Workflow router

| Read | When |
|---|---|
| [change-loop](.agents/workflow/change-loop.md) | Any code change; rung 0 |
| [pull-requests](.agents/workflow/pull-requests.md), [pr](.agents/skills/pr/SKILL.md) | Setting up, watching and merging a PR |
| [tandem-delegate](.agents/skills/tandem-delegate/SKILL.md) | Multi-model design, implementation and validation (top-level operator only) |
| [validate-and-fix](.agents/skills/validate-and-fix/SKILL.md) | Scoped issue validation and generic repair (top-level operator only) |
| [ci](.agents/workflow/ci.md), [versioning](.agents/workflow/versioning.md) | Checks, releases |
| [security](.agents/workflow/security.md) | House data, credentials |
