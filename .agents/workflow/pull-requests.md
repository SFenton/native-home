# Pull requests

> **What:** safe setup, preflight, push, CI watching and squash-merge rules for S+H. **Read when:** opening, updating, shepherding or merging a pull request.

## Entry point

- [pr](../skills/pr/SKILL.md) shepherds a pull request from branch setup to complete squash merge.
- `tools/pr_code.py` provides `discover`, `app`, `all`, `status` and `merge`.
- The CLI registry is `tools/pr_repos.json`; optional host-local additions (`$SH_PR_REPOS_FILE` or `~/.sh-pr-repos.json`) merge by `key`.
- A `TANDEM-ROLE:` child or managed worktree owns only its brief: no repository skills, subagents, worktree/port allocation, commits, pushes, PRs or PR watch. Evidence goes only to `$TANDEM_EVIDENCE_DIR`; the parent owns delivery. Mutating `app`/`merge` actions in a managed checkout require explicit `--allow-managed`; a dry-run `app` remains read-only.

## Repository settings

- Base branch: `main`.
- Merge method: `squash` (`allow_squash_merge: true`, `allow_merge_commit: false`, `allow_rebase_merge: false`).
- Auto-merge: enabled (`allow_auto_merge: true`); `delete_branch_on_merge: true`.
- Required gate: `pr-checks` ([ci](ci.md#merge-gate)); zero required reviews or sign-offs.
- Author policy: `--auto-merge` and `merge` require both the current GitHub user and PR author to be `SFenton`.

## Before pushing

1. Put `Release-Note:` / `Release-Note-iOS:` / `Release-Note: none` trailers in commits for any change touching app paths ([versioning](versioning.md#release-notes)). Because `SFenton/native-home` squash-merges with `COMMIT_MESSAGES`, commit trailers preserve release notes on `main`; body-only notes emit `release-notes-body-only`.
2. Write the PR body using `.github/pull_request_template.md` (`## Summary` and `## Tests`).
3. Run `python3 tools/pr_code.py app --dry-run --json` and review `dirty`, `guards`, `preflight`, `base`, `ahead`/`behind`, and `remote`.

## Creation modes, watching and merge completion

| Mode / command | Parent action |
|---|---|
| `app --create none` | Pass emitted `create` to `pull_request_create`, or emitted `update` to `pull_request_edit` |
| `app --create gh` | Immediately call `link_pull_request` with the full PR URL |
| `status --json` | Inspect `state`, `mergeable`, `checks` (`pr-checks` gate) and `nextAction` |
| `merge --json` | Execute head-pinned squash merge (`--match-head-commit`) and verify `state == MERGED` (`--auto` arms auto-merge; `--ready` promotes a draft) |

Link every created or updated PR. Start `watch_pull_request` while checks or auto-merge are pending and end the turn instead of polling; call `unwatch_pull_request` before handback. A delegated child never watches and ends with `PR <full URL>, head <SHA>, checks and reviews <state>`.

## Safety and idempotency

- Dirty work is refused unless `--allow-dirty`; committed `HEAD` is pushed and dirty paths are warnings with advisory preflight. `--allow-protected` always requires a clean tree and cannot be combined with `--allow-dirty`.
- Protected checkouts and linked worktrees with a protected common Git directory never fetch: they use `ls-remote`, compare local objects and push to the selected remote's verbatim GitHub push URL.
- Only GitHub remotes are pushable. Local remotes, force pushes, secret-bearing additions, added `build/` paths and added `DEVELOPMENT_TEAM` settings in `apple/project.yml` are refused.
- OPEN PRs are updated only when local commits are ahead or the effective body changed. Matching MERGED work reports `already-merged`; zero-ahead work without a PR reports `no-changes`. Remote divergence, wrong bases and unavailable remote objects stop before push.
- `merge` pins `--match-head-commit` to the inspected `headRefOid`, refuses drafts (without `--ready`), conflicts, failing/pending checks (without `--auto`), and non-owner authors, and verifies `MERGED` after merging.

## Result semantics

- `0`: succeeded (or already merged for `merge`).
- `1`: partial success plus a refusal/failure in multi-repo `all` mode.
- `2`: usage, invalid config, or missing `git`/`gh`.
- `3`–`6`: first refusal or failure (`3` guard/policy refusal, `4` git failure, `5` GitHub API failure or managed child refusal, `6` preflight failure).
- `7`: every target has no changes or is already merged (`app`/`all`).
