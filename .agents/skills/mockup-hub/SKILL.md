---
name: mockup-hub
description: Builds and opens the local Storybook catalog for the mockup atlas, proposals and kit gallery. Use when adding, changing or proposing a mockup, or when asked where to view one.
---
# Mockup hub

> **What:** how the mockup atlas, proposals and kit gallery are browsed in one local Storybook catalog. **Read when:** you add, change or propose a mockup, or the owner asks where to view one.

The HTML, JavaScript, kit and `catalog.json` under `.agents/design/mockups/` remain the source of truth. Storybook renders those standalone pages in iframes, so their controls, assets and cross-navigation stay unchanged. It binds only to `127.0.0.1` and publishes nowhere.

1. **Author** the mockup as the atlas [README](../../design/mockups/README.md) requires: a folder with `<id>.html`, its README and a `catalog.json` entry with its `status`. Proposals follow the same form. Delete what is not true any more; do not annotate it.
2. **Install once:** `npm ci`.
3. **Check:** `npm run mockups:check`.
4. **Open:** run `npm run storybook` from the mockup's checkout and open `http://127.0.0.1:6006`. In T3, you can optionally configure a **Storybook** project launcher to run the same command and open Preview. `00 Hub/Atlas hub` is the searchable gallery; the sidebar lists stories by kind and area.
5. **Build:** `npm run build-storybook` writes only gitignored files to `build/storybook/`. No hosted deployment or publication step exists.

For requested browser work in T3, call `preview_status`, then open or navigate Preview to environment port `6006`. Hand off the relevant `?path=/story/...` URL, not an inline HTML render. Story files regenerate from `catalog.json` on start/build; edit their sources, not the output.
