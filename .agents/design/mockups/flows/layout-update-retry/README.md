# Layout update failed, and Try Again (flow)
> **What:** the glass card shown when a new layout cannot be used while the last good one stays on screen, and what Try Again does. **Read when:** you touch `UKServerUILayoutNotice.swift`, the host's `showNotice` or `retryLayout`, or the runtime's `retry`.
- Mockup: [layout-update-retry.html](layout-update-retry.html) · status shipped · reviewed 2026-12-29
- Source: `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUILayoutNotice.swift`, `UKServerUIProductionHost.swift`, `UKServerUIProductionRuntime.swift`, `apple/Sources/HassCore/ServerUI/ServerUIPublicationStore.swift`
- Spec: `.agents/design/server-ui-boundary.md` · Patterns: state-message, copy, motion, hinge-avoidance
- States covered: failed, retrying, updated, no answer, refused again, unusable layout, image, storage, other failure, house settings no longer fit, update required, AX5
- Motion: card in and out (0.3 s slide and fade), busy button; Reduce Motion fades only
- Devices: iPhone, Duo folded and unfolded, iPad
- Open notes: none
