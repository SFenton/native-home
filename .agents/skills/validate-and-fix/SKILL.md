---
name: validate-and-fix
description: "Validate a scoped UX or functional issue, audit duplication and over-specificity, and fix its root cause generically. Top-level, operator-initiated sessions only; never invoke as a delegated child, inside a managed tandem worktree, or when the prompt begins with `TANDEM-ROLE:` or a delegated-child header."
---

# Skill: validate and fix

> **What:** a generic delta overlay for a scoped issue. **Read when:** a top-level operator asks for issue validation and a fix; never for delegated children.

## Step 0: pin scope and role

1. Run `python3 tools/tandem_signoff.py role --json`; only an orchestrator may invoke this skill. Stop for a child or foreign checkout, and never invoke a repo skill from a child header.
2. Pin the exact issue, acceptance tests, writable checkout and read-only references. Do not broaden into unrelated cleanup. Record `GAP: <what is unavailable>` when an optional peer or reference is unavailable; never silently claim parity.
3. Follow [tandem-delegate](../tandem-delegate/SKILL.md) for isolation, single-owner duties, independent design/review/implementation/validation, and the three-round cap. This skill does not replace those gates.

## Step 1: validate the reported delta

1. Capture before evidence and reproduce against synthetic `demo_` data, DemoHouse or isolated fixtures. Never trigger live-house state changes; live Home Assistant is read-only navigation only.
2. Compare style, theory and interaction to an optional generic reference app if available. If supplied, cite its checkout SHA and file/line; never edit it. If unavailable, record `GAP:` and use the signed brief and Apple HIG.
3. Audit touched components for duplication and over-specificity. Prefer reusable, composable Studio-configurable primitives (the 99% Studio rule); only service/platform plumbing belongs in native. Delete superseded code and duplicate paths rather than keeping fallbacks.

## Step 2: fix and verify

1. Keep the implementation to the pinned files and generic boundary. Capture matched Studio preview and native simulator/device evidence when UI or interaction changes; use DemoHouse or synthetic `demo_` media, never real house data.
2. Run the named focused tests and hygiene checks. Capture after evidence matching the before path, fixture, appearance and interaction.
3. Report per-repo changes (if coordinated), rationale, exact checks, and before/after photos or videos with their paths. Distinguish unverified gaps from passing checks; do not commit, push or watch PRs as a child.
