---
name: tandem-delegate
description: "Run an operator-requested multi-model design, cross-review, implementation and validation pass. Top-level, operator-initiated sessions only; never invoke as a delegated child, inside a managed tandem worktree, or when the prompt begins with `TANDEM-ROLE:` or a delegated-child header."
---

# Skill: tandem delegate

> **What:** the operator-invoked multi-model delivery protocol. **Read when:** the operator explicitly asks for a tandem, cross-review, or independently validated pass.

## Step 0: role and operator gate

1. Run `python3 tools/tandem_signoff.py role --json` from the target checkout; `role --shell` emits `source "<envShellPath>"` when managed and its file exists. A `child` or `foreign-repo` result means stop: do not invoke this skill or start a workflow.
2. Only a top-level operator request can start a tandem. A delegated child owns only its briefed role, never invokes this or another repository skill, starts no subagents, allocates no worktree or port, and does not commit, push, watch or open a PR. Child evidence goes only to `$TANDEM_EVIDENCE_DIR`.
3. The orchestrator is thin: own routing, the signed spec, evidence, gates and delivery; never implement or validate in place of a delegate. Use `orchestrator_capabilities` once per T3 thread before the first `delegate_task`; use only returned provider IDs and models, never silently fall back. The clean roster is Opus (`claude-opus-5.6` at medium reasoning effort) and Neon for design/cross-review, MAI-Code-2.1 for implementation, and `gpt-6.1-terra` for validation; select exact returned IDs, not hardcoded provider identifiers. Follow a running delegate's `next`; never poll. Cancel superseded work with `task_cancel`.
4. Keep the UI/PR work visible. Park only when explicitly waiting for a delegate or operator; record the next action and preserve evidence so another turn can resume. Do not silently replace a running delegate or start a second owner for the same phase.

## Phase 0: scope and isolation

Pin the brief, acceptance criteria, writable checkout, evidence path and read-only references. Use the T3 worktree allocator (never create a worktree in a shell); start `agent/*` branches, never `tandem/*` and never under `<parent>/.worktrees/`. The parent owns commits, pushes and PRs. Mutating tools in managed public checkouts require explicit `--allow-managed`.

## Phase 1: design and diagnosis

1. Start two independent designers (Opus `claude-opus-5.6` at medium reasoning effort, and Neon) in parallel with the same signed brief and boundaries. Require file-by-file design, invariants, rejection of unsafe options and acceptance tests.
2. Diagnose the observed issue before implementing. Require a terminal `ROOT-CAUSE: PROVEN`, `ROOT-CAUSE: REROUTE` or `ROOT-CAUSE: UNPROVEN`. Gate with `python3 tools/tandem_signoff.py check --kind diagnosis --json <files...>`; reroute on `REROUTE`.
3. Merge proposals into a single written Unified Spec; resolve disagreements explicitly, never average incompatible contracts. Keep file boundaries and test commands in the spec.

## Phase 2: cross-review

1. Start fresh independent reviewers (Opus `claude-opus-5.6` at medium reasoning effort, and Neon) against the signed spec and prior findings. Each finishes with `SIGN-OFF: APPROVED` or `SIGN-OFF: CHANGES_REQUESTED`.
2. Use `BLOCKER: <id> <finding>` for blockers; `NIT:` and `OUT-OF-SCOPE:` are advisory only. Gate with `python3 tools/tandem_signoff.py check --kind signoff --round N --max 3 --json <files...>`.
3. Fix valid findings and rerun a fresh round. The cap is three rounds: `cap_reached` escalates fixed options with HIG and owner precedence, never silently approves.

## Phase 3: implementation

1. Start one fresh implementer (MAI-Code-2.1) at high reasoning effort from the unanimous spec. Give it writable boundaries, evidence and exact checks; it starts no subagents and does not commit or push.
2. The implementer reports changed files, exact checks and unresolved blockers. The parent alone owns remaining Git operations.

## Phase 4: validation

1. Start one fresh read-only validator (`gpt-6.1-terra`) at medium reasoning effort against the full diff and signed spec, with all named checks. Require `VALIDATION: PASS` or `VALIDATION: FAIL`; a failure must include a `BLOCKER:` line.
2. Gate with `python3 tools/tandem_signoff.py check --kind validation --round N --max 3 --json <file>`. Only `PASS` advances to delivery. A failure returns to the smallest implementation fix and fresh validation; cap at three rounds.

## Phase 5: delivery

The parent commits only when requested, then follows [pr](../pr/SKILL.md) for push, creation, CI watch and squash merge. Report the signed spec, changed files, exact checks and evidence; never claim a gate or a merge that did not run.

## Lite mode

For a tightly scoped change, explicitly select Lite: one independent reviewer may sign off with `--min 1`; implementation and validation remain separate owners. Record the mode in the spec and ledger. The three-round cap still applies.

## Delegated-child brief template

```text
TANDEM-ROLE: <designer|reviewer|implementer|validator>
Goal/acceptance: <...>
Writable: <checkout and file boundaries>
Read-only: <references>
Evidence: <path; child writes only to $TANDEM_EVIDENCE_DIR>
Constraints: only this role; no repo skills, subagents, worktree/port allocation, commits, pushes or PRs.
Exit: <terminal verdict or changed files, exact checks and blockers>
```
