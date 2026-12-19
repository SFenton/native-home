# Fenton HASS Native: current plan

> **What:** what is being built now and next. **Read when:** picking up work. Per-surface status is the mockup atlas [catalog.json](.agents/design/mockups/catalog.json).

## 1. Now

- **Server-driven UI is the only root.** The compiled shell, tab catalog and pages are removed; `UKServerUIRenderer` composes the layout from the publication in Home Assistant (`fenton_home/ui_publication`), and the Studio is the only writer ([architecture](.agents/platforms/apple/architecture.md#server-driven-root)). Reader enrollment and the publisher endpoint are gone.
- **Transport and state.** `fenton_home` 1.4.1 is deployed to prod; the prod publication is at revision 2. The last-good cache is keyed by origin and user.
- **House config at runtime:** the schema, store and transport are in `HassCore/Config/HouseConfig*.swift` and `AppSession` reads the store. Open: the mockups scrub, and renaming the house-bound names in code and tests.
- **Release pipeline:** a push to `main` bumps the version and builds a signed IPA on a hosted runner (`ios-release.yml`). Owner steps: [checklist](.agents/platforms/apple/testflight.md#release-pipeline-owner-checklist).

## 2. Next

- **Server-driven work still open:** routes; folding the house config into the publication; setup; the copy table; chrome items; retiring the fixed-shape providers; Studio ergonomics; logic coverage to 95%; the U12 renderer collaborators; unfolded Duo evidence.
- **Hosted CI:** remove the Linux skips in `test_devcap`, `test_hass_creds`, and `test_xc_watch`; the repository variables `HOSTED_MACOS` and `DENYLIST_STRICT` are the owner's to switch on.
- **Location and device sensors:** the `mobile_app` registration runs in shadow; next are the device readers and sensors ([location](.agents/platforms/apple/location.md), [mobile-app](.agents/platforms/apple/mobile-app.md)).
- **Watch app:** a target stub only; glanceable status and a handful of controls.

## 3. Backlog

- Duo Back label: the pushed page's system Back reports an empty accessibility label on the folded Duo; label it and restore the Duo assertion in the single-page motion journey.
- Lift the iPad skip in the single-page motion journey.
- Measured against felt performance: deferred by the owner.

## 4. Where to look

| Need | Read |
|---|---|
| How to work a change | [change-loop](.agents/workflow/change-loop.md) |
| How a surface looks and moves | [mockup atlas](.agents/design/mockups/README.md) |
| The rules for a screen or control | [.agents/README.md](.agents/README.md) |
| A procedure for one task | [skills](.agents/skills/README.md) |
