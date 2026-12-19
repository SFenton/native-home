---
name: pr
description: Shepherd a pull request end to end in SFenton/native-home—from branch setup, preflight checks, push and PR creation through watching CI, resolving failures or conflicts, and completing the squash merge.
---

# Skill: pull request

> **What:** the repository-safe end-to-end pull request workflow, from setup through complete merge. **Read when:** work is ready to push, open, update, watch or merge as a pull request. Rules: [pull-requests](../../workflow/pull-requests.md), [ci](../../workflow/ci.md), [versioning](../../workflow/versioning.md).

## Stage 1: prepare the branch and commits

1. Confirm work is committed on a non-`main` branch in a clean worktree. Never push to `main`, never commit paths under `build/` or house data, and never bypass `.githooks/pre-push` (`--no-verify`).
2. For any change touching app paths (`apple/`), put `Release-Note: <Category>: <text>`, `Release-Note-iOS: <text>`, or `Release-Note: none` trailers in the commit message ([versioning](../../workflow/versioning.md#release-notes)). `SFenton/native-home` squash-merges with `COMMIT_MESSAGES`, so commit trailers carry into `main`; body-only notes trigger `release-notes-body-only`.
3. Write the PR description following `.github/pull_request_template.md`: `## Summary` (two to four plain sentences) and `## Tests` (one bullet per check with the exact command and result).

## Stage 2: preflight and dry-run

1. Inspect the full plan without mutating Git or GitHub:

```bash
python3 tools/pr_code.py app --dry-run --json
```

2. Verify `guards` (`diff-clean`), `preflight` (`release-notes`, `house-scan`, `pattern-guard`, `mockups-check`, `pr-tools-tests`), `base` (`main`), and `ahead`/`behind`. Fix any refusal before pushing; never bypass dirty, secret, `build/`, `DEVELOPMENT_TEAM`, or protected-checkout guards.

## Stage 3: push, create or update, and link

1. **With T3 `pull_request_*` tools:** run `python3 tools/pr_code.py app --create none --body-file <file> --json` (or `--body` / `--release-note`), then pass the emitted `create` payload to `pull_request_create` (which links automatically) or the emitted `update` payload to `pull_request_edit` and call `link_pull_request`.
2. **With `gh` CLI:** run `python3 tools/pr_code.py app --create gh --body-file <file> --json` (add `--auto-merge` when ready to arm squash auto-merge immediately for author `SFenton`), then immediately call `link_pull_request` with the full PR URL.

## Stage 4: watch CI and resolve blockers

1. Call `watch_pull_request` on the PR and end the turn while `pr-checks` runs. Never poll with `sleep`, loops, `gh --watch`, Monitor or ScheduleWakeup.
2. When checks finish or fail, inspect state with:

```bash
python3 tools/pr_code.py status --json
```

3. Act on `nextAction`:
   - `wait-for-checks`: keep `watch_pull_request` active and end the turn.
   - `fix-checks`: read failing job logs (`ci_logs`, or `gh run view <run-id> --log-failed`). Rerun clear runner/infra flakes (`ci_rerun`, or `gh run rerun <run-id> --failed`). Fix real code, test or hygiene failures in small cohesive commits, re-run affected local checks, push via `python3 tools/pr_code.py app --json`, and resume watching.
   - `fix-conflicts`: merge `origin/main` into the topic branch cleanly (no force-push), resolve conflicts, re-run affected local checks, push via `python3 tools/pr_code.py app --json`, and resume watching.
   - `mark-ready`: mark a draft PR ready (`gh pr ready` or `tools/pr_code.py merge --ready ...`) once ready to land.
   - Address any actionable review comments with commits, push, and resume watching.

## Stage 5: complete the merge and hand back

1. When `status` reports `ready-to-merge` (`pr-checks` passing, not draft, no conflicts):
   - If auto-merge is armed, confirm the PR reached `MERGED` via `python3 tools/pr_code.py status --json`.
   - Otherwise complete the head-pinned squash merge via `pull_request_merge` (squash) or:

```bash
python3 tools/pr_code.py merge --json
```

   (Use `--auto` to arm squash auto-merge while `pr-checks` is still running, or `--ready` to promote a draft first.)
2. Confirm `state == MERGED` and capture `mergeCommit`. `delete_branch_on_merge` removes the remote branch automatically.
3. Call `unwatch_pull_request` before handback.
4. Report the merged PR URL, merge commit SHA, and check summary.

## Safety

- Never force-push, use local remotes, bypass dirty/secret/denylist/protected guards, fetch in protected or shared linked Git directories, or merge/auto-merge for any author other than `SFenton`.
- Protected checkouts and linked worktrees with a protected common Git directory use `ls-remote` and push via the selected GitHub push URL verbatim; they never fetch.
- A delegated child never watches PRs. Its final line must be `PR <full URL>, head <SHA>, checks and reviews <state>`.
